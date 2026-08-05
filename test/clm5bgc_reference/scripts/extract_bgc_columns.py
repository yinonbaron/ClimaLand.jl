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


def subgrid_masks(ds, j, i, natural_column_only=False):
    """Boolean masks selecting one gridcell on every spatial axis present."""
    masks = {}
    for dim, prefix in (("gridcell", "grid1d_"), ("landunit", "land1d_"),
                        ("column", "cols1d_"), ("pft", "pfts1d_")):
        ix, jy = prefix + "ixy", prefix + "jxy"
        if ix in ds.variables and jy in ds.variables:
            a = np.asarray(ds.variables[ix][:], dtype=int)
            b = np.asarray(ds.variables[jy][:], dtype=int)
            masks[dim] = (a == i + 1) & (b == j + 1)
    if natural_column_only and "column" in masks:
        type_name = next(
            (name for name in ("cols1d_itype_lunit", "cols1d_ityplun")
             if name in ds.variables),
            None,
        )
        if type_name is None:
            raise ValueError("a CLM column landunit-type variable is required")
        column_type = np.asarray(ds.variables[type_name][:], dtype=int)
        masks["column"] &= column_type == 1
        if masks["column"].sum() != 1:
            raise ValueError(
                f"expected one natural-vegetation column at (j={j}, i={i}), "
                f"found {int(masks['column'].sum())}"
            )

    # WIND and FSDS are written on the history file's rectangular lat/lon axes,
    # not on CLM's gridcell axis. Slice them here as well so a per-site extract
    # never carries a hidden global field.
    for dim, index in (("lat", j), ("lon", i)):
        if dim in ds.dimensions:
            n = len(ds.dimensions[dim])
            if not 0 <= index < n:
                raise IndexError(f"{dim} index {index} is outside 0:{n - 1}")
            mask = np.zeros(n, dtype=bool)
            mask[index] = True
            masks[dim] = mask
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


def subset(var, masks, time_slice=None):
    """Read only the selected spatial indices and time interval from a variable."""
    key = []
    for name in var.dimensions:
        if name in masks:
            key.append(np.flatnonzero(masks[name]))
        elif name == "time" and time_slice is not None:
            key.append(time_slice)
        else:
            key.append(slice(None))
    # netCDF4 variables use orthogonal indexing for multiple integer-array
    # selectors. Constructing the key before the read avoids loading a global
    # 42-GiB tape variable and subsetting it in memory once per site.
    return var[tuple(key)]


def copy_variables(src, dst, masks, note, selected=None, time_slice=None):
    for name, var in src.variables.items():
        if selected is not None and name not in selected:
            continue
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
        sub = next(
            (d for d in var.dimensions if d in ("gridcell", "landunit", "column", "pft")),
            None,
        )
        if sub:
            out.setncattr("clm_subgrid_axis", sub)
        rectilinear = tuple(d for d in var.dimensions if d in ("lat", "lon"))
        if rectilinear:
            out.setncattr("clm_spatial_axes", " ".join(rectilinear))
        out[:] = subset(var, masks, time_slice=time_slice)
    dst.setncattr("extraction_note", note)


def extract(
    path,
    out_path,
    j,
    i,
    note,
    natural_column_only=False,
    selected=None,
    time_slice=None,
):
    with nc.Dataset(path) as src, nc.Dataset(out_path, "w", format="NETCDF4") as dst:
        masks = subgrid_masks(src, j, i, natural_column_only=natural_column_only)
        if not masks:
            raise ValueError(f"{os.path.basename(path)} has no subgrid index arrays; "
                             "was it written with hist_dov2xy = .true.?")
        copy_dimensions(src, dst, masks)
        copy_variables(
            src,
            dst,
            masks,
            note,
            selected=selected,
            time_slice=time_slice,
        )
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
