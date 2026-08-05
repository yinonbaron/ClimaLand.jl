#!/usr/bin/env python
"""
Measure how a PTS_MODE column differs from the same column of the global run.

The production window for a multi-year driven comparison is only affordable if
single-point runs stand in for the global one: the global tape costs 9.35 GiB
per simulated day, a single point a few MB. PTS_MODE reuses the global surface
dataset, so the land configuration is the same, but DATM interpolates GSWP3 to
one target point rather than to the whole grid. That is the part that has to be
measured, and it is measurable independently of the land state because the
atmospheric forcing does not depend on it.

The script reports, per field:

  forcing   RAIN SNOW TBOT QBOT WIND FSDS FLDS PBOT, echoed back by CLM on the
            model's own time axis. Bit-identical here means DATM delivered the
            same boundary condition to both configurations.
  land      soil state, rate modifiers, pool states and heterotrophic
            respiration, per layer. Only meaningful when the two runs start from
            the same land state; reported with a warning otherwise, because a
            PTS_MODE case in this CLM version cannot be started from the global
            spun-up state (see README section 5).

Usage:
  compare_singlepoint_global.py --global-rundir DIR --global-case NAME \\
      --pts-rundir-root DIR --sites sites.json [--land]
"""

import argparse
import glob
import json
import os
import sys

import numpy as np
import netCDF4 as nc

FORCING = ["RAIN", "SNOW", "TBOT", "QBOT", "WIND", "FSDS", "FLDS", "PBOT"]
SOIL_STATE = ["TSOI", "H2OSOI", "SOILLIQ", "SOILICE"]
RATE_MODIFIERS = ["T_SCALAR", "W_SCALAR", "O_SCALAR"]
DECOMP_POOLS = [
    f"{pool}{element}_vr"
    for element in ("C", "N")
    for pool in ("LITR1", "LITR2", "LITR3", "CWD", "SOIL1", "SOIL2", "SOIL3")
]
LAND = SOIL_STATE + RATE_MODIFIERS + DECOMP_POOLS + ["HR_vr"]


def tape_files(rundir, case):
    return sorted(glob.glob(os.path.join(rundir, f"{case}.clm2.h1.*.nc")))


def read(files, var):
    parts = []
    for f in files:
        with nc.Dataset(f) as ds:
            if var not in ds.variables:
                return None, None
            parts.append(np.asarray(ds.variables[var][:], dtype=np.float64))
            dims = ds.variables[var].dimensions
    return np.concatenate(parts, axis=0), dims


def site_indices(files, j, i, single_point=False):
    """
    Index of the site on each subgrid axis the tape uses.

    CLM echoes the atmospheric forcing at COLUMN level, not gridcell level, and
    downscales it per column, so a gridcell index applied to a column axis
    silently compares two unrelated columns. The natural-vegetation soil column
    (landunit type 1) is the one both configurations have and the one the
    reference is about.

    A PTS_MODE tape carries its own 1x1 grid, so its `*1d_ixy/jxy` are 1, not the
    global indices; there the site is simply the only gridcell.
    """
    idx = {}
    with nc.Dataset(files[0]) as ds:
        for dim, prefix in (("gridcell", "grid1d_"), ("column", "cols1d_"),
                            ("pft", "pfts1d_")):
            ix, jy = prefix + "ixy", prefix + "jxy"
            if ix not in ds.variables:
                continue
            n = len(ds.dimensions[dim])
            if single_point:
                hits = np.arange(n)
            else:
                a = np.asarray(ds.variables[ix][:], dtype=int)
                b = np.asarray(ds.variables[jy][:], dtype=int)
                hits = np.where((a == i + 1) & (b == j + 1))[0]
            type_name = {
                "column": "cols1d_itype_lunit",
                "landunit": "land1d_ityplunit",
            }.get(dim)
            if type_name is not None and type_name in ds.variables:
                types = np.asarray(ds.variables[type_name][:], dtype=int)
                natveg = hits[types[hits] == 1]
                hits = natveg if len(natveg) else hits
            if len(hits) == 0:
                raise ValueError(f"no {dim} at (j={j}, i={i})")
            idx[dim] = int(hits[0])
        # WIND and FSDS retain the rectangular history lat/lon axes rather than
        # being mapped to a CLM subgrid dimension.
        if "lat" in ds.dimensions:
            idx["lat"] = 0 if single_point else j
        if "lon" in ds.dimensions:
            idx["lon"] = 0 if single_point else i
    return idx


def select_cell_with_dims(data, dims, idx):
    """Reduce a tape variable to the site and retain its remaining axes."""
    selected = data
    selected_dims = list(dims)
    found = False
    for name, index in idx.items():
        if name in selected_dims:
            axis = selected_dims.index(name)
            selected = np.take(selected, index, axis=axis)
            selected_dims.pop(axis)
            found = True
    return (selected, tuple(selected_dims)) if found else (None, None)


def select_cell(data, dims, idx):
    """Reduce a tape variable to (time,) or (time, lev) at the site."""
    return select_cell_with_dims(data, dims, idx)[0]


def compare(a, b):
    good = np.isfinite(a) & np.isfinite(b) & (np.abs(a) < 1e30) & (np.abs(b) < 1e30)
    if not good.any():
        return None
    diff = np.abs(a[good] - b[good])
    scale = np.max(np.abs(b[good]))
    return float(diff.max()), float(diff.max() / scale) if scale > 0 else 0.0


def compare_layers(a, b, dims):
    """Return the comparison for every layer of a vertically resolved field."""
    lev_axis = next((i for i, name in enumerate(dims) if name.startswith("lev")), None)
    if lev_axis is None:
        return []
    nlev = min(a.shape[lev_axis], b.shape[lev_axis])
    return [compare(np.take(a, k, axis=lev_axis), np.take(b, k, axis=lev_axis))
            for k in range(nlev)]


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--global-rundir", required=True)
    p.add_argument("--global-case", default="CLM5BGCREF_f19_tstep")
    p.add_argument("--pts-rundir-root", required=True,
                   help="scratch root holding CLM5BGCREF_pts_<site>/run")
    p.add_argument("--pts-case-prefix", default="CLM5BGCREF_ptsstub_")
    p.add_argument("--sites", required=True)
    p.add_argument("--land", action="store_true",
                   help="also compare land fields (only meaningful from a common state)")
    args = p.parse_args()

    sites = json.load(open(args.sites))["sites"]
    gfiles = tape_files(args.global_rundir, args.global_case)
    if not gfiles:
        print(f"no global h1 tape in {args.global_rundir}", file=sys.stderr)
        return 2

    worst_forcing = 0.0
    any_missing = False
    for site, meta in sites.items():
        case = args.pts_case_prefix + site
        pfiles = tape_files(os.path.join(args.pts_rundir_root, case, "run"), case)
        print(f"\n=== {site}  (j={meta['j']}, i={meta['i']})")
        if not pfiles:
            print("    no single-point tape; run create_singlepoint_cases.sh first")
            any_missing = True
            continue

        gidx = site_indices(gfiles, meta["j"], meta["i"])
        pidx = site_indices(pfiles, meta["j"], meta["i"], single_point=True)
        fields = FORCING + (LAND if args.land else [])
        for var in fields:
            gdata, gdims = read(gfiles, var)
            pdata, pdims = read(pfiles, var)
            if gdata is None or pdata is None:
                print(f"    {var:12s} not on both tapes")
                continue
            g, gdims_selected = select_cell_with_dims(gdata, gdims, gidx)
            q, pdims_selected = select_cell_with_dims(pdata, pdims, pidx)
            if g is None or q is None:
                print(f"    {var:12s} no subgrid dimension to select")
                continue
            n = min(g.shape[0], q.shape[0])
            res = compare(q[:n], g[:n])
            if res is None:
                print(f"    {var:12s} no comparable points")
                continue
            absd, reld = res
            tag = "identical" if absd == 0.0 else f"max |d| {absd:.6e}  rel {reld:.3e}"
            print(f"    {var:12s} {tag}")
            if var in LAND and gdims_selected == pdims_selected:
                for layer, layer_result in enumerate(
                        compare_layers(q[:n], g[:n], gdims_selected), start=1):
                    if layer_result is None:
                        print(f"      layer {layer:02d} no comparable points")
                        continue
                    layer_abs, layer_rel = layer_result
                    layer_tag = ("identical" if layer_abs == 0.0 else
                                 f"max |d| {layer_abs:.6e}  rel {layer_rel:.3e}")
                    print(f"      layer {layer:02d} {layer_tag}")
            if var in FORCING:
                worst_forcing = max(worst_forcing, reld)

    print()
    if any_missing:
        print("some sites had no single-point tape")
        return 1
    print(f"worst relative forcing difference across all sites: {worst_forcing:.3e}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
