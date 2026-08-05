#!/usr/bin/env python
"""
Cut the reference columns out of a global CLM5BGC timestep tape.

The raw tape is global and disposable; the bundle is four columns and is the
deliverable. Everything about this extraction is driven by the fact that the
tape is written on the CLM column rather than as a gridcell mean:

  - a reference gridcell holds several CLM columns (14 at the temperate site),
    and they are NOT interchangeable: the natural-vegetation soil column and the
    crop columns carry different carbon and nitrogen state. Every column of the
    cell is kept, together with its landunit type and weight, so a consumer can
    say which column it is using rather than inheriting a blend.
  - carbon and nitrogen pools do not share a vertical axis (`levsoi` versus
    `levdcmp`), so the axis of every variable is preserved and recorded rather
    than silently unified.

Gridcell-level variables (the echoed forcing) and patch-level variables are
carried across on their own subgrid axes, subset to the same cell.

Usage:
  extract_bgc_columns.py --rundir DIR --case NAME --sites sites.json --out DIR
      [--tape h1] [--restart FILE]
"""

import argparse
import glob
import json
import os
import sys

import numpy as np
import netCDF4 as nc

# The 1-D subgrid index arrays CLM writes alongside column-level history.
INDEX_PREFIXES = ("grid1d_", "land1d_", "cols1d_", "pfts1d_")


def subgrid_masks(ds, j, i):
    """Boolean masks selecting one gridcell on each subgrid axis present."""
    masks = {}
    for dim, prefix in (("gridcell", "grid1d_"), ("landunit", "land1d_"),
                        ("column", "cols1d_"), ("pft", "pfts1d_")):
        ix, jy = prefix + "ixy", prefix + "jxy"
        if ix in ds.variables and jy in ds.variables:
            a = np.asarray(ds.variables[ix][:], dtype=int)
            b = np.asarray(ds.variables[jy][:], dtype=int)
            masks[dim] = (a == i + 1) & (b == j + 1)
    return masks


def copy_dimensions(src, dst, masks, extra_len=None):
    for name, dim in src.dimensions.items():
        if name in masks:
            dst.createDimension(name, int(masks[name].sum()))
        elif dim.isunlimited():
            dst.createDimension(name, None)
        else:
            dst.createDimension(name, len(dim))
    if extra_len:
        for name, n in extra_len.items():
            if name not in dst.dimensions:
                dst.createDimension(name, n)


def subset(var, masks):
    """Read a variable, keeping only the selected indices on any subgrid axis."""
    data = var[:]
    for axis, name in enumerate(var.dimensions):
        if name in masks:
            data = np.take(data, np.where(masks[name])[0], axis=axis)
    return data


def copy_variables(src, dst, masks, note):
    for name, var in src.variables.items():
        fill = var.getncattr("_FillValue") if "_FillValue" in var.ncattrs() else None
        out = dst.createVariable(name, var.datatype, var.dimensions,
                                 zlib=True, complevel=4, fill_value=fill)
        for attr in var.ncattrs():
            if attr == "_FillValue":
                continue
            out.setncattr(attr, var.getncattr(attr))
        # The vertical axis is part of the field's meaning here, not decoration.
        lev = next((d for d in var.dimensions if d.startswith("lev")), None)
        if lev:
            out.setncattr("clm_vertical_axis", lev)
        sub = next((d for d in var.dimensions if d in masks), None)
        if sub:
            out.setncattr("clm_subgrid_axis", sub)
        out[:] = subset(var, masks)
    dst.setncattr("extraction_note", note)


def extract(path, out_path, j, i, note):
    with nc.Dataset(path) as src, nc.Dataset(out_path, "w", format="NETCDF4") as dst:
        masks = subgrid_masks(src, j, i)
        if not masks:
            raise ValueError(f"{os.path.basename(path)} has no subgrid index arrays; "
                             "was it written with hist_dov2xy = .true.?")
        copy_dimensions(src, dst, masks)
        copy_variables(src, dst, masks, note)
        for attr in src.ncattrs():
            dst.setncattr(attr, src.getncattr(attr))
        return {d: int(m.sum()) for d, m in masks.items()}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--rundir", required=True)
    p.add_argument("--case", required=True)
    p.add_argument("--sites", required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--tape", default="h1")
    p.add_argument("--restart", help="restart file to subset as the initial condition")
    args = p.parse_args()

    sites = json.load(open(args.sites))["sites"]
    os.makedirs(args.out, exist_ok=True)
    files = sorted(glob.glob(os.path.join(args.rundir, f"{args.case}.clm2.{args.tape}.*.nc")))
    if not files:
        print(f"no {args.tape} tape in {args.rundir}", file=sys.stderr)
        return 2

    for site, meta in sites.items():
        for n, f in enumerate(files):
            out = os.path.join(args.out, f"clm5bgcref_{site}.{args.tape}.{n:03d}.nc")
            counts = extract(f, out, meta["j"], meta["i"],
                             f"columns of gridcell (j={meta['j']}, i={meta['i']}) "
                             f"from {os.path.basename(f)}")
            print(f"{site:22s} {os.path.basename(out)}  {counts}")
        if args.restart:
            out = os.path.join(args.out, f"clm5bgcref_{site}.restart.nc")
            counts = extract(args.restart, out, meta["j"], meta["i"],
                             "initial condition on the CLM column, double precision, "
                             f"from {os.path.basename(args.restart)}")
            print(f"{site:22s} {os.path.basename(out)}  {counts}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
