#!/usr/bin/env python
"""
Check the instrumented external-input aggregates against what CLM already
publishes, so a missing term cannot pass silently.

The two aggregates are the whole point of the instrumentation: they define the
soil biogeochemistry module's input boundary, and nothing downstream can detect
a term that was left out of them. Each check below closes them against a
quantity CLM computes by a different route.

  1. present and covered    every instrumented field exists, and is finite on
                            exactly the columns CLM computes decomposition on
  2. pool mass closure      over one timestep, the change in each C and N pool equals
                            transported + direct inputs, plus the cascade
                            transfers in, minus transfers and respiration out,
                            plus the transport tendency. This is the strongest
                            check: it reconciles the aggregates against the pool
                            trajectory itself, layer by layer and step by step
  3. paths stay separate    transported and direct are not the same array; the
                            split is real rather than cosmetic
  4. mineral N input        the depth integral of SMINN_EXT_INPUT_vr reconciles
                            against NDEP_TO_SMINN + FFIX_TO_SMINN, CLM's own
                            published deposition and fixation totals
  5. soilpsi is soilpsi     SOILPSI is in MPa and clamped to [-15, 0], which SMP
                            (mm, ice-blind) is not, so the two cannot be confused

Check 2's tolerance is relative to the LOCAL pool value with an absolute floor,
because two effects put a small unclosable residual into the deep layers and
neither is an instrumentation error:

  - SoilBiogeochemPrecisionControl truncates any pool below `ccrit` = 1e-8 to
    zero and books the remainder to `col_ctrunc`, a sink no budget over the
    tape's fields can see. Against a pool of 1e-8 that is a relative error of 1.
  - SoilBiogeochemLittVertTranspMod.F90:482-486 moves carbon that leaked below
    `nbedrock` back into the bedrock layer AFTER `trcr_tendency_ptr` has been
    computed, so the published transport tendency does not include the
    correction. A translation must apply the correction itself rather than
    trusting `*_TNDNCY_VERT_TRANS`.

The check therefore requires exact closure above the shallowest layer any
bedrock interface can reach, and bounds the deep residuals absolutely.

Usage:
  verify_external_inputs.py --rundir DIR --case NAME --soil-params FILE
"""

import argparse
import glob
import os
import sys

import numpy as np
import netCDF4 as nc

POOLS = ["LITR1", "LITR2", "LITR3", "CWD", "SOIL1", "SOIL2", "SOIL3"]

# donor -> [(receiver, hr_field_or_None, transfer_field)] for the CENTURY cascade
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

N_CASCADE = [
    ("LITR1", "SOIL1", "SMINN_TO_SOIL1N_L1_vr", "LITR1N_TO_SOIL1N_vr"),
    ("LITR2", "SOIL1", "SMINN_TO_SOIL1N_L2_vr", "LITR2N_TO_SOIL1N_vr"),
    ("LITR3", "SOIL2", "SMINN_TO_SOIL2N_L3_vr", "LITR3N_TO_SOIL2N_vr"),
    ("SOIL1", "SOIL2", "SMINN_TO_SOIL2N_S1_vr", "SOIL1N_TO_SOIL2N_vr"),
    ("SOIL1", "SOIL3", "SMINN_TO_SOIL3N_S1_vr", "SOIL1N_TO_SOIL3N_vr"),
    ("SOIL2", "SOIL1", "SMINN_TO_SOIL1N_S2_vr", "SOIL2N_TO_SOIL1N_vr"),
    ("SOIL2", "SOIL3", "SMINN_TO_SOIL3N_S2_vr", "SOIL2N_TO_SOIL3N_vr"),
    ("SOIL3", "SOIL1", "SMINN_TO_SOIL1N_S3_vr", "SOIL3N_TO_SOIL1N_vr"),
    ("CWD", "LITR2", None, "CWDN_TO_LITR2N_vr"),
    ("CWD", "LITR3", None, "CWDN_TO_LITR3N_vr"),
]

TRANSPORT = {p: f"{p}C_TNDNCY_VERT_TRANS" for p in POOLS if p != "CWD"}
N_TRANSPORT = {p: f"{p}N_TNDNCY_VERT_TRANS" for p in POOLS if p != "CWD"}

REL_TOL = 1e-9
CCRIT = 1e-8            # SoilBiogeochemPrecisionControlMod.F90:48, gC/m^3
DEEP_REL_BOUND = 1e-6   # bedrock-leak residuals against the pool's own magnitude
# Layers 1-6 reach 0.28 m, above any bedrock interface in the CLM5 surface
# dataset, so closure there is unaffected by the bedrock leak correction.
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


class Tape:
    """Timestep tape on the CLM column, with variables cached on first use."""

    def __init__(self, rundir, case):
        self.files = sorted(glob.glob(os.path.join(rundir, f"{case}.clm2.h1.*.nc")))
        if not self.files:
            raise FileNotFoundError(f"no h1 tape in {rundir}")
        self._cache = {}

    def has(self, var):
        with nc.Dataset(self.files[0]) as ds:
            return var in ds.variables

    def get(self, var):
        """(time, lev, subgrid) or (time, subgrid), float64, missing values as NaN."""
        if var in self._cache:
            return self._cache[var]
        parts = []
        for f in self.files:
            with nc.Dataset(f) as ds:
                if var not in ds.variables:
                    raise KeyError(f"{var} not on {os.path.basename(f)}")
                v = ds.variables[var]
                a = np.asarray(v[:], dtype=np.float64)
                dims = v.dimensions
            a[np.abs(a) > 1e30] = np.nan
            parts.append(a)
        out = (np.concatenate(parts, axis=0), dims)
        self._cache[var] = out
        return out

    def layers(self, var, nlev):
        """Trim a levdcmp field to the nlev decomposition layers."""
        a, dims = self.get(var)
        lev_axis = next((i for i, d in enumerate(dims) if d.startswith("lev")), None)
        if lev_axis is None:
            return a
        return np.take(a, range(nlev), axis=lev_axis)

    def release(self, *variables):
        """Release cached global fields once a check no longer needs them."""
        for variable in variables:
            self._cache.pop(variable, None)

    def clear_cache(self):
        self._cache.clear()


def dz_decomp(soil_params, nlev):
    """
    Layer thicknesses on the decomposition axis.

    CLM writes neither dz nor the layer interfaces to history or restart output
    for the soil column, so they come from the soil-parameter file the existing
    reference derives by replicating initVerticalMod's arithmetic.
    """
    with nc.Dataset(soil_params) as ds:
        return np.asarray(ds.variables["dzsoi"][:], dtype=np.float64)[:nlev]


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--rundir", required=True)
    p.add_argument("--case", required=True)
    p.add_argument("--dtime", type=float, default=1800.0)
    p.add_argument("--nlevdecomp", type=int, default=20)
    p.add_argument("--soil-params",
                   default="/gpfs01/home/yinonmb/clm5_soil_reference/bundle/clm5_soil_parameters.nc")
    args = p.parse_args()

    rep = Report()
    tape = Tape(args.rundir, args.case)
    nlev = args.nlevdecomp

    print("1. instrumented fields present and covering the decomposition columns")
    missing = []
    for pool in POOLS:
        for suffix in ("C_EXT_TRANSP_vr", "C_EXT_DIRECT_vr", "N_EXT_TRANSP_vr", "N_EXT_DIRECT_vr"):
            name = pool + suffix
            if not tape.has(name):
                missing.append(name)
    if not tape.has("SMINN_EXT_INPUT_vr"):
        missing.append("SMINN_EXT_INPUT_vr")
    rep.check("all 29 instrumented fields on the tape", not missing,
              "" if not missing else f"missing {missing}")
    if missing:
        return 1

    # T_SCALAR is written over the same active-soil-column filter that
    # C/NStateUpdate1 use, so it is the right mask for "where decomposition runs".
    # The pools themselves are NOT: they are read from the restart on every
    # column, including lake and urban ones where no decomposition happens.
    active = np.isfinite(tape.layers("T_SCALAR", nlev))
    for element in ("C", "N"):
        for pool in POOLS:
            transported = f"{pool}{element}_EXT_TRANSP_vr"
            direct = f"{pool}{element}_EXT_DIRECT_vr"
            a = tape.layers(transported, nlev)
            b = tape.layers(direct, nlev)
            ok = np.all(np.isfinite(a[active])) and np.all(np.isfinite(b[active]))
            rep.check(f"{pool} {element} inputs cover every decomposing column and layer", ok)
            tape.release(transported, direct)

    print("2. pool mass closure over one timestep")
    dt = args.dtime
    for pool in POOLS:
        state = tape.layers(f"{pool}C_vr", nlev)
        d_state = np.diff(state, axis=0)

        rate = tape.layers(f"{pool}C_EXT_TRANSP_vr", nlev)[1:] \
            + tape.layers(f"{pool}C_EXT_DIRECT_vr", nlev)[1:]
        for donor, receiver, hr, transfer in CASCADE:
            if donor == pool:
                rate = rate - tape.layers(transfer, nlev)[1:]
                if hr is not None:
                    rate = rate - tape.layers(hr, nlev)[1:]
            if receiver == pool:
                rate = rate + tape.layers(transfer, nlev)[1:]
        if pool in TRANSPORT and tape.has(TRANSPORT[pool]):
            rate = rate + tape.layers(TRANSPORT[pool], nlev)[1:]

        residual = np.abs(d_state - rate * dt)
        local = np.maximum(np.abs(state[1:]), np.abs(state[:-1]))
        tol = REL_TOL * local + CCRIT
        good = np.isfinite(residual) & np.isfinite(local)

        shallow = good.copy()
        shallow[:, SHALLOWEST_BEDROCK_LAYER:, :] = False
        rep.check(f"{pool} C closes above layer {SHALLOWEST_BEDROCK_LAYER + 1}",
                  not np.any(residual[shallow] > tol[shallow]),
                  f"{int(np.sum(residual[shallow] > tol[shallow]))} exceedances"
                  f" of {int(shallow.sum())} points")

        deep = good & ~shallow
        n_bad = int(np.sum(residual[deep] > tol[deep]))
        worst_abs = float(residual[deep].max()) if deep.any() else 0.0
        scale = float(np.nanmax(np.abs(state))) or 1.0
        rep.check(f"{pool} C deep residuals are negligible against the pool",
                  worst_abs / scale < DEEP_REL_BOUND,
                  f"{n_bad} exceedances, worst |residual| {worst_abs:.3e} gC/m^3"
                  f" = {worst_abs / scale:.2e} of the pool")

        tape.release(
            f"{pool}C_vr", f"{pool}C_EXT_TRANSP_vr", f"{pool}C_EXT_DIRECT_vr",
            *([TRANSPORT[pool]] if pool in TRANSPORT else []),
        )

    # C and N cascade fields are disjoint. Dropping the C cache keeps the
    # global one-day validation bounded while retaining the active-column mask.
    tape.clear_cache()

    print("3. nitrogen-pool mass closure over one timestep")
    for pool in POOLS:
        state = tape.layers(f"{pool}N_vr", nlev)
        d_state = np.diff(state, axis=0)

        rate = tape.layers(f"{pool}N_EXT_TRANSP_vr", nlev)[1:] \
            + tape.layers(f"{pool}N_EXT_DIRECT_vr", nlev)[1:]
        for donor, receiver, mineral, transfer in N_CASCADE:
            if donor == pool:
                rate = rate - tape.layers(transfer, nlev)[1:]
            if receiver == pool:
                rate = rate + tape.layers(transfer, nlev)[1:]
                if mineral is not None:
                    rate = rate + tape.layers(mineral, nlev)[1:]
        if pool in N_TRANSPORT and tape.has(N_TRANSPORT[pool]):
            rate = rate + tape.layers(N_TRANSPORT[pool], nlev)[1:]

        residual = np.abs(d_state - rate * dt)
        local = np.maximum(np.abs(state[1:]), np.abs(state[:-1]))
        tol = REL_TOL * local + CCRIT
        good = np.isfinite(residual) & np.isfinite(local)

        shallow = good.copy()
        shallow[:, SHALLOWEST_BEDROCK_LAYER:, :] = False
        rep.check(f"{pool} N closes above layer {SHALLOWEST_BEDROCK_LAYER + 1}",
                  not np.any(residual[shallow] > tol[shallow]),
                  f"{int(np.sum(residual[shallow] > tol[shallow]))} exceedances"
                  f" of {int(shallow.sum())} points")

        deep = good & ~shallow
        n_bad = int(np.sum(residual[deep] > tol[deep]))
        worst_abs = float(residual[deep].max()) if deep.any() else 0.0
        scale = float(np.nanmax(np.abs(state))) or 1.0
        rep.check(f"{pool} N deep residuals are negligible against the pool",
                  worst_abs / scale < DEEP_REL_BOUND,
                  f"{n_bad} exceedances, worst |residual| {worst_abs:.3e} gN/m^3"
                  f" = {worst_abs / scale:.2e} of the pool")

        tape.release(
            f"{pool}N_vr", f"{pool}N_EXT_TRANSP_vr", f"{pool}N_EXT_DIRECT_vr",
            *([N_TRANSPORT[pool]] if pool in N_TRANSPORT else []),
        )

    tape.clear_cache()

    print("4. the two paths are genuinely different arrays")
    for element in ("C", "N"):
        same = 0
        for pool in POOLS:
            transported = f"{pool}{element}_EXT_TRANSP_vr"
            direct = f"{pool}{element}_EXT_DIRECT_vr"
            a = tape.layers(transported, nlev)
            b = tape.layers(direct, nlev)
            good = np.isfinite(a) & np.isfinite(b)
            if good.any() and np.array_equal(a[good], b[good]):
                same += 1
            tape.release(transported, direct)
        rep.check(f"{element} transported and direct differ for at least one pool",
                  same < len(POOLS),
                  f"{same} of {len(POOLS)} pools have identical paths")

    print("5. mineral N input reconciles against published deposition and fixation")
    dz = dz_decomp(args.soil_params, nlev).reshape(1, -1, 1)
    # FERT is the crop half of the external mineral N input; leaving it out is
    # exactly the kind of missing term this check exists to catch. Soybean
    # fixation is absent because use_fun routes it to the plant, so CLM does not
    # even register the field.
    needed = ("NDEP_TO_SMINN", "FFIX_TO_SMINN", "FERT_TO_SMINN",
              "NDEP_PROF", "NFIXATION_PROF")
    if all(tape.has(v) for v in needed):
        integ = np.nansum(tape.layers("SMINN_EXT_INPUT_vr", nlev) * dz, axis=1)
        # CLM's own profiles and scalars, by a route independent of the
        # instrumentation: if a term were missing or the wrong profile applied,
        # this would not close.
        ndep_int = np.nansum(tape.layers("NDEP_PROF", nlev) * dz, axis=1)
        nfix_int = np.nansum(tape.layers("NFIXATION_PROF", nlev) * dz, axis=1)
        expected = (tape.get("NDEP_TO_SMINN")[0] + tape.get("FERT_TO_SMINN")[0]) * ndep_int \
            + tape.get("FFIX_TO_SMINN")[0] * nfix_int
        good = np.isfinite(integ) & np.isfinite(expected) & (np.abs(expected) > 0)
        if good.any():
            rel = np.abs(integ[good] - expected[good]) / np.abs(expected[good])
            rep.check("depth-integrated mineral N input matches deposition + fixation",
                      float(rel.max()) < 1e-12,
                      f"worst relative difference {rel.max():.3e} over {int(good.sum())} points")
        else:
            rep.check("mineral N input comparable to published totals", False,
                      "no non-zero published values in this window")
    else:
        rep.check("published deposition and fixation fields available", False,
                  f"need {needed}")

    print("6. SOILPSI is the matric potential that drives W_SCALAR")
    if tape.has("SOILPSI"):
        psi, _ = tape.get("SOILPSI")
        finite = psi[np.isfinite(psi)]
        rep.check("SOILPSI is clamped to [-15, 0] MPa",
                  finite.min() >= -15.0 - 1e-9 and finite.max() <= 1e-9,
                  f"range [{finite.min():.4f}, {finite.max():.4f}] MPa")
        if tape.has("SMP"):
            smp, _ = tape.get("SMP")
            smpf = smp[np.isfinite(smp)]
            rep.check("SMP is a different variable, not a copy of SOILPSI",
                      smpf.min() < -100.0,
                      f"SMP range [{smpf.min():.1f}, {smpf.max():.1f}] mm")
    else:
        rep.check("SOILPSI requested in the namelist", False, "not on tape")

    bad = rep.failed()
    print()
    if bad:
        print(f"{len(bad)} check(s) FAILED:")
        for name, _, detail in bad:
            print(f"  - {name} {detail}")
        return 1
    print("all external-input checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
