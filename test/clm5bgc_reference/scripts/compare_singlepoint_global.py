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
LAND = ["TSOI", "H2OSOI", "SOILLIQ", "T_SCALAR", "W_SCALAR", "O_SCALAR",
        "SOIL1C_vr", "LITR1C_vr", "HR_vr"]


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


def gridcell_index(files, j, i):
    """Position of the (j, i) cell in a tape written on the gridcell dimension."""
    with nc.Dataset(files[0]) as ds:
        ixy = np.asarray(ds.variables["grid1d_ixy"][:], dtype=int)
        jxy = np.asarray(ds.variables["grid1d_jxy"][:], dtype=int)
    hits = np.where((ixy == i + 1) & (jxy == j + 1))[0]
    if len(hits) != 1:
        raise ValueError(f"expected one gridcell at (j={j}, i={i}), found {len(hits)}")
    return int(hits[0])


def select_cell(data, dims, index):
    """Reduce a tape variable to (time,) or (time, lev) at one gridcell/column."""
    axis = None
    for name in ("gridcell", "column"):
        if name in dims:
            axis = dims.index(name)
            break
    if axis is None:
        return None
    return np.take(data, index, axis=axis)


def compare(a, b):
    good = np.isfinite(a) & np.isfinite(b) & (np.abs(a) < 1e30) & (np.abs(b) < 1e30)
    if not good.any():
        return None
    diff = np.abs(a[good] - b[good])
    scale = np.max(np.abs(b[good]))
    return float(diff.max()), float(diff.max() / scale) if scale > 0 else 0.0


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

        gidx = gridcell_index(gfiles, meta["j"], meta["i"])
        fields = FORCING + (LAND if args.land else [])
        for var in fields:
            gdata, gdims = read(gfiles, var)
            pdata, pdims = read(pfiles, var)
            if gdata is None or pdata is None:
                print(f"    {var:12s} not on both tapes")
                continue
            g = select_cell(gdata, gdims, gidx)
            # the single-point tape has exactly one gridcell and one soil column
            q = select_cell(pdata, pdims, 0)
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
