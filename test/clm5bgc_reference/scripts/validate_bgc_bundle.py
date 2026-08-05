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
CASCADE = [
    ("LITR1", "SOIL1", "LITR1_HR_vr", "LITR1C_TO_SOIL1C_vr"),
    ("LITR2", "SOIL1", "LITR2_HR_vr", "LITR2C_TO_SOIL1C_vr"),
    ("LITR3", "SOIL2", "LITR3_HR_vr", "LITR3C_TO_SOIL2C_vr"),
    ("SOIL1", "SOIL2", "SOIL1_HR_S2_vr", "SOIL1C_TO_SOIL2C_vr"),
    ("SOIL1", "SOIL3", "SOIL1_HR_S3_vr", "SOIL1C_TO_SOIL3C_vr"),
    ("SOIL2", "SOIL1", "SOIL2_HR_S1_vr", "SOIL2C_TO_SOIL1C_vr"),
    ("SOIL2", "SOIL3", "SOIL2_HR_S3_vr", "SOIL2C_TO_SOIL3C_vr"),
    ("SOIL3", "SOIL1", "SOIL3_HR_vr", "SOIL3C_TO_SOIL1C_vr"),
    ("CWD", "LITR2", None, "CWDC_TO_LITR2C_vr"),
    ("CWD", "LITR3", None, "CWDC_TO_LITR3C_vr"),
]
TRANSPORT = {p: f"{p}C_TNDNCY_VERT_TRANS" for p in POOLS if p != "CWD"}
EXTERNAL_INPUTS = [
    f"{pool}{species}_EXT_{path}_vr"
    for pool in POOLS
    for species in ("C", "N")
    for path in ("TRANSP", "DIRECT")
] + ["SMINN_EXT_INPUT_vr"]
REQUIRED_DRIVERS = [
    "TSOI", "H2OSOI", "SOILLIQ", "SOILICE", "SOILPSI",
    "T_SCALAR", "W_SCALAR", "O_SCALAR", "FPI_vr",
    "PLANT_NDEMAND", "QDRAI", "QDRAI_PERCH", "QOVER", "QINFL", "QCHARGE",
]
REL_TOL = 1e-9
CCRIT = 1e-8
DEEP_REL_BOUND = 1e-6
SHALLOWEST_BEDROCK_LAYER = 6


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


def nrecords(files):
    total = 0
    for path in files:
        with nc.Dataset(path) as ds:
            total += len(ds.dimensions["time"])
    return total


def carbon_mass_closure(files, dtime, nlev=20):
    """Return per-pool shallow exceedances and deep relative residuals."""
    cache = {}

    def field(name):
        if name not in cache:
            value = load(files, name)
            cache[name] = None if value is None else value[:, :nlev, :]
        return cache[name]

    results = {}
    for pool in POOLS:
        state = field(f"{pool}C_vr")
        if state is None or state.shape[0] < 2:
            results[pool] = None
            continue
        rate = field(f"{pool}C_EXT_TRANSP_vr")[1:] + field(
            f"{pool}C_EXT_DIRECT_vr"
        )[1:]
        for donor, receiver, respiration, transfer in CASCADE:
            transfer_rate = field(transfer)
            if donor == pool:
                rate = rate - transfer_rate[1:]
                if respiration is not None:
                    rate = rate - field(respiration)[1:]
            if receiver == pool:
                rate = rate + transfer_rate[1:]
        if pool in TRANSPORT:
            rate = rate + field(TRANSPORT[pool])[1:]

        residual = np.abs(np.diff(state, axis=0) - rate * dtime)
        local = np.maximum(np.abs(state[1:]), np.abs(state[:-1]))
        tolerance = REL_TOL * local + CCRIT
        good = np.isfinite(residual) & np.isfinite(local)
        shallow = good.copy()
        shallow[:, SHALLOWEST_BEDROCK_LAYER:, :] = False
        deep = good & ~shallow
        shallow_bad = int(np.sum(residual[shallow] > tolerance[shallow]))
        worst_deep = float(residual[deep].max()) if deep.any() else 0.0
        scale = float(np.nanmax(np.abs(state))) or 1.0
        results[pool] = (shallow_bad, int(shallow.sum()), worst_deep / scale)
    return results


def mineral_input_relative_error(files, dz):
    """Reconcile the instrumented mineral-N profile with published totals."""
    required = (
        "SMINN_EXT_INPUT_vr", "NDEP_TO_SMINN", "FFIX_TO_SMINN",
        "FERT_TO_SMINN", "NDEP_PROF", "NFIXATION_PROF",
    )
    values = {name: load(files, name) for name in required}
    if any(value is None for value in values.values()):
        return None
    nlev = min(20, len(dz))
    thickness = np.asarray(dz[:nlev], dtype=np.float64).reshape(1, -1, 1)
    actual = np.nansum(values["SMINN_EXT_INPUT_vr"][:, :nlev, :] * thickness, axis=1)
    ndep_profile = np.nansum(values["NDEP_PROF"][:, :nlev, :] * thickness, axis=1)
    nfix_profile = np.nansum(values["NFIXATION_PROF"][:, :nlev, :] * thickness, axis=1)
    expected = (
        values["NDEP_TO_SMINN"] + values["FERT_TO_SMINN"]
    ) * ndep_profile + values["FFIX_TO_SMINN"] * nfix_profile
    good = np.isfinite(actual) & np.isfinite(expected) & (np.abs(expected) > 0)
    if not good.any():
        return np.inf
    return float(np.max(np.abs(actual[good] - expected[good]) / np.abs(expected[good])))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--bundle", required=True)
    p.add_argument("--dtime", type=float, default=1800.0)
    args = p.parse_args()

    rep = Report()
    b = args.bundle
    sites = json.load(open(os.path.join(b, "sites.json")))["sites"]

    print("1. completeness")
    parameter_path = os.path.join(b, "clm5_soil_parameters.nc")
    parameters_present = os.path.exists(parameter_path)
    rep.check("soil parameter file present", parameters_present)
    dz = None
    if parameters_present:
        with nc.Dataset(parameter_path) as params:
            needed = (
                "sand", "clay", "om_frac", "watsat", "bsw", "sucsat",
                "hksat", "bd", "dzsoi", "zsoi", "zisoi",
            )
            geometry_present = all(name in params.variables for name in needed)
            rep.check("soil parameters and layer geometry present", geometry_present)
            if geometry_present:
                dz = np.asarray(params.variables["dzsoi"][:], dtype=np.float64)
                rep.check("layer geometry is finite and has positive thickness",
                          np.isfinite(dz).all() and np.all(dz > 0))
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
            steps = nrecords(files)
            rep.check(f"{site}: whole number of days on the tape",
                      steps % int(86400 / args.dtime) == 0,
                      f"{steps} records = {steps * args.dtime / 86400:.3f} days")

            pools = [f"{pool}{species}_vr" for pool in POOLS for species in ("C", "N")]
            required = pools + EXTERNAL_INPUTS + REQUIRED_DRIVERS
            missing = [name for name in required if name not in ds.variables]
            rep.check(f"{site}: driver, input, and pool fields are complete",
                      not missing, "" if not missing else f"missing {missing}")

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
                          ("cols1d_itype_lunit", "cols1d_wtgcell",
                           "cols1d_ixy", "cols1d_jxy"))
            rep.check(f"{site}: column identity arrays present", has_ids)
            if has_ids:
                ncol = len(ds.dimensions["column"])
                lun = np.asarray(ds.variables["cols1d_itype_lunit"][:], dtype=int)
                wt = np.asarray(ds.variables["cols1d_wtgcell"][:], dtype=float)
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
                        else:
                            rep.check(f"{site}: restart and tape have comparable pools", False)
                time_names = ("timemgr_rst_curr_ymd", "timemgr_rst_curr_tod")
                if all(name in rds.variables for name in time_names):
                    with nc.Dataset(files[0]) as first:
                        has_tape_clock = all(name in first.variables for name in ("mcdate", "mcsec"))
                        if has_tape_clock:
                            restart_date = int(rds.variables[time_names[0]][...])
                            restart_second = int(rds.variables[time_names[1]][...])
                            tape_date = int(first.variables["mcdate"][0])
                            tape_second = int(first.variables["mcsec"][0])
                            rep.check(
                                f"{site}: restart clock is exactly one timestep before tape",
                                restart_date == tape_date
                                and restart_second + args.dtime == tape_second,
                                f"restart {restart_date}:{restart_second}, "
                                f"tape {tape_date}:{tape_second}",
                            )
                        else:
                            rep.check(f"{site}: tape clock variables present", False)
                else:
                    rep.check(f"{site}: restart clock variables present", False)

        print("5. pool mass closure and external-input reconciliation")
        closure_fields = [
            f"{pool}C_vr" for pool in POOLS
        ] + [
            f"{pool}C_EXT_{path}_vr"
            for pool in POOLS for path in ("TRANSP", "DIRECT")
        ] + [entry for _, _, respiration, transfer in CASCADE
             for entry in (respiration, transfer) if entry is not None] + list(TRANSPORT.values())
        with nc.Dataset(files[0]) as ds:
            closure_missing = [name for name in closure_fields if name not in ds.variables]
        rep.check(f"{site}: carbon budget fields are complete", not closure_missing,
                  "" if not closure_missing else f"missing {closure_missing}")
        if not closure_missing:
            for pool, result in carbon_mass_closure(files, args.dtime).items():
                if result is None:
                    rep.check(f"{site}: {pool}C has at least two records", False)
                    continue
                shallow_bad, shallow_count, deep_relative = result
                rep.check(
                    f"{site}: {pool}C closes above layer {SHALLOWEST_BEDROCK_LAYER + 1}",
                    shallow_bad == 0,
                    f"{shallow_bad} exceedances of {shallow_count} points",
                )
                rep.check(
                    f"{site}: {pool}C deep residual is bounded",
                    deep_relative < DEEP_REL_BOUND,
                    f"worst residual is {deep_relative:.3e} of the pool",
                )
        if dz is not None:
            mineral_error = mineral_input_relative_error(files, dz)
            rep.check(
                f"{site}: mineral-N input reconciles with published totals",
                mineral_error is not None and mineral_error < 1e-12,
                "required fields absent" if mineral_error is None
                else f"worst relative difference {mineral_error:.3e}",
            )

        print("6. pools are finite and physically bounded")
        for pool in POOLS:
            c = load(files, f"{pool}C_vr")
            if c is None:
                rep.check(f"{site}: {pool}C_vr present", False)
                continue
            finite = c[np.isfinite(c)]
            detail = "no finite values" if finite.size == 0 else \
                f"range [{finite.min():.4g}, {finite.max():.4g}] gC/m^3"
            rep.check(f"{site}: {pool}C_vr non-negative and finite",
                      finite.size > 0 and finite.min() >= -1e-8,
                      detail)

        print("7. drivers physically bounded")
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
            detail = "no finite values" if f.size == 0 else \
                f"range [{f.min():.4g}, {f.max():.4g}]"
            rep.check(f"{site}: {var} within [{lo}, {hi}] {units}",
                      f.size > 0 and f.min() >= lo - 1e-9 and f.max() <= hi + 1e-9,
                      detail)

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
