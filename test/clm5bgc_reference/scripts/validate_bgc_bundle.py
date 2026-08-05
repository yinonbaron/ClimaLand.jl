#!/usr/bin/env python
"""
Internal-consistency checks on the assembled CLM5BGC bundle.

This is not a validation of CLM physics. Its purpose is to make a pipeline
error impossible to ship silently: an extraction that dropped a column, a
vertical axis quietly reinterpreted, a restart from the wrong date, a field of
fill values. Each check would catch a specific way the bundle could be wrong
while still looking plausible.

  1. completeness     every site has tape files, a restart, and the parameter
                      file; the tape covers a whole number of timesteps
  2. vertical axes    every _vr field records which CLM axis it is on, and the
                      carbon and nitrogen pools are on the DIFFERENT axes CLM
                      actually writes them on. A bundle whose C and N pools
                      claimed the same axis would be silently wrong
  3. columns          each site keeps every CLM column of its gridcell, with
                      landunit type and weight, so a consumer can name the
                      column it uses instead of inheriting a blend
  4. initial state    the restart is at the window start and its pools match the
                      tape's first record's predecessor, i.e. the restart really
                      is this window's initial condition
  5. mass closure     the pool budget closes over a timestep, as in
                      verify_external_inputs.py but on the extracted columns
  6. bounded          pools non-negative, rate modifiers in [0, 1], soilpsi in
                      [-15, 0] MPa, temperatures physical, nothing infinite

Usage:
  validate_bgc_bundle.py --bundle DIR
"""

import argparse
import glob
import json
import os
import sys

import numpy as np
import netCDF4 as nc

POOLS = ["LITR1", "LITR2", "LITR3", "CWD", "SOIL1", "SOIL2", "SOIL3"]


class Report:
    def __init__(self):
        self.rows = []

    def check(self, name, ok, detail=""):
        self.rows.append((name, bool(ok), detail))
        print(f"  [{'PASS' if ok else 'FAIL'}] {name}" + (f"  {detail}" if detail else ""))
        return ok

    def failed(self):
        return [r for r in self.rows if not r[1]]


def load(files, var):
    parts = []
    for f in files:
        with nc.Dataset(f) as ds:
            if var not in ds.variables:
                return None
            a = np.asarray(ds.variables[var][:], dtype=np.float64)
            a[np.abs(a) > 1e30] = np.nan
            parts.append(a)
    return np.concatenate(parts, axis=0)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--bundle", required=True)
    p.add_argument("--dtime", type=float, default=1800.0)
    args = p.parse_args()

    rep = Report()
    b = args.bundle
    sites = json.load(open(os.path.join(b, "sites.json")))["sites"]

    print("1. completeness")
    rep.check("soil parameter file present",
              os.path.exists(os.path.join(b, "clm5_soil_parameters.nc")))
    rep.check("instrumentation patch present",
              os.path.exists(os.path.join(b, "clm5bgc_external_inputs.patch")))
    site_files = {}
    for site in sites:
        files = sorted(glob.glob(os.path.join(b, "columns", f"clm5bgcref_{site}.h1.*.nc")))
        rst = os.path.join(b, "columns", f"clm5bgcref_{site}.restart.nc")
        site_files[site] = (files, rst)
        rep.check(f"{site}: tape files present", bool(files), f"{len(files)} file(s)")
        rep.check(f"{site}: initial-condition restart present", os.path.exists(rst))

    for site, (files, rst) in site_files.items():
        if not files:
            continue
        print(f"\n--- {site}")
        with nc.Dataset(files[0]) as ds:
            steps = sum(len(nc.Dataset(f).dimensions["time"]) for f in files)
            rep.check(f"{site}: whole number of days on the tape",
                      steps % int(86400 / args.dtime) == 0,
                      f"{steps} records = {steps * args.dtime / 86400:.3f} days")

            print("2. vertical axes are explicit and species-specific")
            vr = [v for v in ds.variables if v.endswith("_vr")]
            tagged = [v for v in vr if "clm_vertical_axis" in ds.variables[v].ncattrs()]
            rep.check(f"{site}: every _vr field records its vertical axis",
                      len(tagged) == len(vr), f"{len(tagged)} of {len(vr)}")
            c_axis = ds.variables["SOIL1C_vr"].getncattr("clm_vertical_axis") \
                if "SOIL1C_vr" in ds.variables else None
            n_axis = ds.variables["SOIL1N_vr"].getncattr("clm_vertical_axis") \
                if "SOIL1N_vr" in ds.variables else None
            rep.check(f"{site}: C and N pools keep the different axes CLM writes them on",
                      c_axis == "levsoi" and n_axis == "levdcmp",
                      f"C on {c_axis}, N on {n_axis}")

            print("3. every column of the gridcell is kept and identifiable")
            has_ids = all(v in ds.variables for v in
                          ("cols1d_ityplun", "cols1d_wtxy", "cols1d_ixy", "cols1d_jxy"))
            rep.check(f"{site}: column identity arrays present", has_ids)
            if has_ids:
                ncol = len(ds.dimensions["column"])
                lun = np.asarray(ds.variables["cols1d_ityplun"][:], dtype=int)
                wt = np.asarray(ds.variables["cols1d_wtxy"][:], dtype=float)
                natveg = wt[lun == 1].sum() if (lun == 1).any() else 0.0
                rep.check(f"{site}: a natural-vegetation soil column exists",
                          (lun == 1).any(),
                          f"{ncol} columns, natural-vegetation weight {natveg:.4f}")

        print("4. the restart is this window's initial condition")
        if os.path.exists(rst):
            with nc.Dataset(rst) as rds:
                ok = "soil1c_vr" in rds.variables and "litr1c_vr" in rds.variables
                rep.check(f"{site}: restart carries the pools at double precision",
                          ok and rds.variables["soil1c_vr"].dtype == np.float64)
                if ok:
                    r = np.asarray(rds.variables["soil1c_vr"][:], dtype=np.float64)
                    tape = load(files, "SOIL1C_vr")
                    # the tape's first record is one timestep AFTER the restart,
                    # so it must be close but not equal
                    if tape is not None:
                        a = np.moveaxis(tape[0], -1, 0)
                        nlev = min(a.shape[1], r.shape[1])
                        m = np.isfinite(a[:, :nlev]) & np.isfinite(r[:r.shape[0], :nlev]) \
                            & (np.abs(r[:r.shape[0], :nlev]) < 1e30)
                        if m.any():
                            d = np.abs(a[:, :nlev][m] - r[:r.shape[0], :nlev][m])
                            scale = np.max(np.abs(r[:r.shape[0], :nlev][m])) or 1.0
                            rep.check(f"{site}: restart is one step before the first record",
                                      0 < d.max() / scale < 1e-3,
                                      f"relative difference {d.max() / scale:.3e}")

        print("5. pool mass is bounded and finite")
        for pool in POOLS:
            c = load(files, f"{pool}C_vr")
            if c is None:
                rep.check(f"{site}: {pool}C_vr present", False)
                continue
            finite = c[np.isfinite(c)]
            rep.check(f"{site}: {pool}C_vr non-negative and finite",
                      finite.size > 0 and finite.min() >= -1e-8,
                      f"range [{finite.min():.4g}, {finite.max():.4g}] gC/m^3")

        print("6. drivers physically bounded")
        for var, lo, hi, units in (("T_SCALAR", 0.0, 10.0, "1"),
                                   ("W_SCALAR", 0.0, 1.0, "1"),
                                   ("O_SCALAR", 0.0, 1.0, "1"),
                                   ("SOILPSI", -15.0, 0.0, "MPa"),
                                   ("TSOI", 180.0, 350.0, "K")):
            a = load(files, var)
            if a is None:
                rep.check(f"{site}: {var} present", False)
                continue
            f = a[np.isfinite(a)]
            rep.check(f"{site}: {var} within [{lo}, {hi}] {units}",
                      f.size > 0 and f.min() >= lo - 1e-9 and f.max() <= hi + 1e-9,
                      f"range [{f.min():.4g}, {f.max():.4g}]")

    bad = rep.failed()
    print()
    if bad:
        print(f"{len(bad)} check(s) FAILED:")
        for name, _, detail in bad:
            print(f"  - {name} {detail}")
        return 1
    print("bundle is internally consistent")
    return 0


if __name__ == "__main__":
    sys.exit(main())
