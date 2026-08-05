#!/usr/bin/env python
"""Extract bounded carbon-only parity fixtures from the production reference.

Each site gets one history file containing a small number of timesteps for its
natural-vegetation soil column and one restart file containing the corresponding
double-precision initial pools. The field list is intentionally explicit: these
fixtures exercise the carbon translation without turning the repository into a
second copy of the full driver tape.
"""

import argparse
import glob
import json
import os
import sys

import netCDF4 as nc

from extract_bgc_columns import INDEX_PREFIXES, extract


POOLS = ("LITR1", "LITR2", "LITR3", "CWD", "SOIL1", "SOIL2", "SOIL3")
HISTORY_FIELDS = {
    *(f"{pool}C_vr" for pool in POOLS),
    *(f"{pool}C_EXT_TRANSP_vr" for pool in POOLS),
    *(f"{pool}C_EXT_DIRECT_vr" for pool in POOLS),
    "T_SCALAR", "W_SCALAR", "O_SCALAR", "FPI_vr", "HR_vr",
    "TSOI", "H2OSOI", "SOILLIQ", "SOILICE", "SOILPSI",
    "SOM_ADV_COEF", "SOM_DIFFUS_COEF",
    "QDRAI", "QDRAI_PERCH", "QOVER", "QINFL", "QCHARGE",
    "RAIN", "SNOW", "TBOT", "QBOT", "WIND", "FSDS", "FLDS", "PBOT",
    "LITR1_HR_vr", "LITR2_HR_vr", "LITR3_HR_vr",
    "SOIL1_HR_S2_vr", "SOIL1_HR_S3_vr",
    "SOIL2_HR_S1_vr", "SOIL2_HR_S3_vr", "SOIL3_HR_vr",
    "LITR1C_TO_SOIL1C_vr", "LITR2C_TO_SOIL1C_vr",
    "LITR3C_TO_SOIL2C_vr", "SOIL1C_TO_SOIL2C_vr",
    "SOIL1C_TO_SOIL3C_vr", "SOIL2C_TO_SOIL1C_vr",
    "SOIL2C_TO_SOIL3C_vr", "SOIL3C_TO_SOIL1C_vr",
    "CWDC_TO_LITR2C_vr", "CWDC_TO_LITR3C_vr",
    "LITR1C_TNDNCY_VERT_TRANS", "LITR2C_TNDNCY_VERT_TRANS",
    "LITR3C_TNDNCY_VERT_TRANS", "SOIL1C_TNDNCY_VERT_TRANS",
    "SOIL2C_TNDNCY_VERT_TRANS", "SOIL3C_TNDNCY_VERT_TRANS",
}
RESTART_FIELDS = {f"{pool.lower()}c_vr" for pool in POOLS}


def selected_with_coordinates(path, requested):
    """Include coordinate and CLM identity variables needed to interpret fields."""
    with nc.Dataset(path) as ds:
        missing = sorted(requested - set(ds.variables))
        if missing:
            raise KeyError(f"{os.path.basename(path)} is missing {missing}")
        selected = set(requested)
        for name, variable in ds.variables.items():
            if name in ds.dimensions or name.startswith(INDEX_PREFIXES):
                selected.add(name)
            if name.startswith("timemgr_rst_"):
                selected.add(name)
            if name in ("time_bounds", "date", "datesec", "mcdate", "mcsec"):
                selected.add(name)
            if name in requested and "coordinates" in variable.ncattrs():
                selected.update(
                    coordinate
                    for coordinate in variable.getncattr("coordinates").split()
                    if coordinate in ds.variables
                )
        return selected


def annotate(path, site, steps, source_kind):
    with nc.Dataset(path, "a") as ds:
        ds.setncattr("fixture_site", site)
        ds.setncattr("fixture_scope", "carbon-only parity")
        ds.setncattr("fixture_source_kind", source_kind)
        if steps is not None:
            ds.setncattr("fixture_timestep_count", steps)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--rundir", required=True)
    parser.add_argument("--case", required=True)
    parser.add_argument("--sites", required=True)
    parser.add_argument("--restart", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--steps", type=int, default=4)
    args = parser.parse_args()

    if not 1 <= args.steps <= 48:
        parser.error("--steps must be between 1 and 48")
    tape_files = sorted(
        glob.glob(os.path.join(args.rundir, f"{args.case}.clm2.h1.*.nc"))
    )
    if not tape_files:
        print(f"no h1 tape in {args.rundir}", file=sys.stderr)
        return 2
    tape = tape_files[0]
    with nc.Dataset(tape) as ds:
        if len(ds.dimensions["time"]) < args.steps:
            parser.error(f"first tape file has fewer than {args.steps} records")

    history_selection = selected_with_coordinates(tape, HISTORY_FIELDS)
    restart_selection = selected_with_coordinates(args.restart, RESTART_FIELDS)
    sites = json.load(open(args.sites))["sites"]
    os.makedirs(args.out, exist_ok=True)

    for site, metadata in sites.items():
        j, i = metadata["j"], metadata["i"]
        history_out = os.path.join(args.out, f"clm5bgc_{site}_carbon_driver.nc")
        restart_out = os.path.join(args.out, f"clm5bgc_{site}_carbon_initial.nc")
        counts = extract(
            tape,
            history_out,
            j,
            i,
            f"{args.steps} timestep carbon fixture for {site}",
            natural_column_only=True,
            selected=history_selection,
            time_slice=slice(0, args.steps),
        )
        extract(
            args.restart,
            restart_out,
            j,
            i,
            f"double-precision carbon initial condition for {site}",
            natural_column_only=True,
            selected=restart_selection,
        )
        annotate(history_out, site, args.steps, "history")
        annotate(restart_out, site, None, "restart")
        print(f"{site:22s} {counts}  {history_out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
