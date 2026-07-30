#!/usr/bin/env python
"""
Establish, from the data, what a record on the timestep history tape means.

The whole driven comparison rests on two claims that are easy to assume and
expensive to get wrong: that a flux on the tape is that timestep's flux and not
a mean over several, and that a state on the tape is the value at the END of the
timestep rather than at its start or averaged across it. If a state were a
mid-step average, a translation stepping from it would be half a timestep out of
phase for the whole window, and the disagreement would look like a physics error.

Each check below is decisive on its own:

  1. record count            len(h1) == simulated_seconds / dtime
  2. window width            every h1 time_bounds interval is exactly dtime
  3. averaging is a no-op    h1 ('A') equals h2 ('I') bit for bit, so a record
                             holds one sample, not a mean of several
  4. records compose         the mean of a day of h1 records equals the h3
                             daily-mean record, so the records tile the day
                             without gaps or double counting
  5. state is END of step    the h1 record at time T equals the restart file
                             written at time T, on the CLM column, to double
                             precision -- an independent source for the same
                             instant
  6. state is not START      the first h1 record differs from the run's initial
                             restart, which rules out a beginning-of-step sample
  7. fluxes are per-step     consecutive HR_vr records differ, which rules out a
                             running accumulation

Check 5 is the reason the timestep tapes are written with hist_dov2xy = .false.
and hist_ndens = 1: on the CLM column at double precision the tape and the
restart are the same numbers, so the comparison is exact rather than a
tolerance.

Usage:
  verify_tape_semantics.py --rundir DIR --case NAME [--days N] [--dtime 1800]
"""

import argparse
import glob
import os
import sys

import numpy as np
import netCDF4 as nc

# Reported in bytes; the tape cost per simulated day sets the production window.
BYTES_PER_GB = 1024.0 ** 3


class Report:
    """Collects pass/fail lines so every check runs even after the first failure."""

    def __init__(self):
        self.rows = []

    def check(self, name, ok, detail=""):
        self.rows.append((name, bool(ok), detail))
        print(f"  [{'PASS' if ok else 'FAIL'}] {name}" + (f"  {detail}" if detail else ""))
        return ok

    def failed(self):
        return [r for r in self.rows if not r[1]]


def tape_files(rundir, case, tape):
    return sorted(glob.glob(os.path.join(rundir, f"{case}.clm2.{tape}.*.nc")))


def concat(files, var):
    """Read one variable across a tape's files, concatenated along time."""
    parts = []
    for f in files:
        with nc.Dataset(f) as ds:
            if var not in ds.variables:
                raise KeyError(f"{var} not on {os.path.basename(f)}")
            parts.append(np.asarray(ds.variables[var][:], dtype=np.float64))
    return np.concatenate(parts, axis=0)


def tape_time(files):
    t, tb = [], []
    for f in files:
        with nc.Dataset(f) as ds:
            t.append(np.asarray(ds.variables["time"][:], dtype=np.float64))
            tb.append(np.asarray(ds.variables["time_bounds"][:], dtype=np.float64))
    return np.concatenate(t), np.concatenate(tb, axis=0)


def column_axis(path, var):
    """Index of the CLM column dimension in a history variable, or None."""
    with nc.Dataset(path) as ds:
        dims = ds.variables[var].dimensions
    return dims.index("column") if "column" in dims else None


def restart_at(rundir, case, date):
    return os.path.join(rundir, f"{case}.clm2.r.{date}-00000.nc")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--rundir", required=True)
    p.add_argument("--case", required=True)
    p.add_argument("--days", type=int, default=2)
    p.add_argument("--dtime", type=float, default=1800.0)
    p.add_argument("--end-of-day1-date", default="0021-01-02")
    # On a branch run the initial restart still carries the parent case's name.
    p.add_argument("--initial-restart", required=True,
                   help="restart file the branch started from")
    args = p.parse_args()

    rep = Report()
    h1 = tape_files(args.rundir, args.case, "h1")
    h2 = tape_files(args.rundir, args.case, "h2")
    h3 = tape_files(args.rundir, args.case, "h3")
    if not h1:
        print(f"no h1 files in {args.rundir}", file=sys.stderr)
        return 2

    steps_per_day = int(round(86400.0 / args.dtime))
    expected = args.days * steps_per_day

    print("1. record count")
    t1, tb1 = tape_time(h1)
    rep.check("h1 has one record per timestep", len(t1) == expected,
              f"{len(t1)} records, expected {expected}")

    print("2. averaging window width")
    widths = (tb1[:, 1] - tb1[:, 0]) * 86400.0
    rep.check("every h1 window is exactly dtime",
              np.allclose(widths, args.dtime, rtol=0, atol=1e-6),
              f"min {widths.min():.6f}s max {widths.max():.6f}s")

    print("3. time-averaging is a no-op (h1 'A' vs h2 'I')")
    if h2:
        for var in ("SOIL1C_vr", "LITR1C_vr", "TSOI", "HR_vr", "T_SCALAR"):
            try:
                a, i = concat(h1, var), concat(h2, var)
            except KeyError as exc:
                rep.check(f"{var} present on both tapes", False, str(exc))
                continue
            same = a.shape == i.shape and np.array_equal(a, i)
            rep.check(f"{var}: 'A' record identical to 'I' record", same,
                      "" if same else f"max |A-I| = {np.nanmax(np.abs(a - i)):.6e}")
    else:
        rep.check("h2 verification tape present", False, "no h2 files")

    print("4. records tile the day (mean of h1 == h3 daily mean)")
    if h3:
        _, tb3 = tape_time(h3)
        for var in ("HR_vr", "T_SCALAR", "TSOI"):
            try:
                fine, coarse = concat(h1, var), concat(h3, var)
            except KeyError as exc:
                rep.check(f"{var} present on both tapes", False, str(exc))
                continue
            nday = min(len(coarse), args.days)
            ok, worst = True, 0.0
            for d in range(nday):
                block = fine[d * steps_per_day:(d + 1) * steps_per_day]
                got, want = np.nanmean(block, axis=0), coarse[d]
                scale = np.nanmax(np.abs(want)) or 1.0
                err = np.nanmax(np.abs(got - want)) / scale
                worst = max(worst, float(err))
                ok = ok and err < 1e-10
            rep.check(f"{var}: daily mean of h1 reproduces h3", ok,
                      f"worst relative error {worst:.3e}")
    else:
        rep.check("h3 verification tape present", False, "no h3 files")

    print("5. state fields are end-of-timestep samples (tape == restart)")
    rst = restart_at(args.rundir, args.case, args.end_of_day1_date)
    if os.path.exists(rst):
        pairs = [("SOIL1C_vr", "soil1c_vr"), ("LITR1C_vr", "litr1c_vr")]
        with nc.Dataset(rst) as rds:
            ncol_r = rds.dimensions["column"].size
            for hname, rname in pairs:
                if rname not in rds.variables:
                    rep.check(f"{rname} on restart", False, "absent")
                    continue
                try:
                    tape = concat(h1, hname)
                except KeyError as exc:
                    rep.check(f"{hname} on h1", False, str(exc))
                    continue
                axis = column_axis(h1[0], hname)
                if axis is None:
                    rep.check(f"{hname} written on the CLM column", False,
                              "tape is gridcell-averaged; check 5 needs hist_dov2xy=.false.")
                    continue
                last = tape[steps_per_day - 1]           # record at end of day 1
                # history is (time, lev, column); restart is (column, lev)
                last = np.moveaxis(last, axis - 1, 0)     # -> (column, lev)
                ref = np.asarray(rds.variables[rname][:], dtype=np.float64)
                nlev = min(last.shape[1], ref.shape[1])
                rep.check(f"{hname}: column count matches restart",
                          last.shape[0] == ncol_r, f"{last.shape[0]} vs {ncol_r}")
                a = last[:, :nlev]
                b = ref[:last.shape[0], :nlev]
                good = np.isfinite(a) & np.isfinite(b) & (np.abs(b) < 1e30)
                if not good.any():
                    rep.check(f"{hname}: comparable points exist", False, "")
                    continue
                scale = np.max(np.abs(b[good])) or 1.0
                err = float(np.max(np.abs(a[good] - b[good])) / scale)
                rep.check(f"{hname}: end-of-day record equals restart", err < 1e-12,
                          f"max relative difference {err:.3e}")
    else:
        rep.check(f"restart at {args.end_of_day1_date} present", False, rst)

    print("6. state fields are not beginning-of-timestep samples")
    rst0 = args.initial_restart
    if os.path.exists(rst0):
        with nc.Dataset(rst0) as rds:
            ref = np.asarray(rds.variables["litr1c_vr"][:], dtype=np.float64)
        tape = concat(h1, "LITR1C_vr")
        axis = column_axis(h1[0], "LITR1C_vr")
        if axis is not None:
            first = np.moveaxis(tape[0], axis - 1, 0)
            nlev = min(first.shape[1], ref.shape[1])
            a, b = first[:, :nlev], ref[:first.shape[0], :nlev]
            good = np.isfinite(a) & np.isfinite(b) & (np.abs(b) < 1e30)
            differ = float(np.max(np.abs(a[good] - b[good])))
            rep.check("first h1 record differs from the initial restart", differ > 0.0,
                      f"max |tape - initial restart| = {differ:.6e}")
    else:
        rep.check("initial restart present", False, rst0)

    print("7. flux fields are per-step, not a running accumulation")
    hr = concat(h1, "HR_vr")
    d = np.diff(hr, axis=0)
    monotone = float(np.mean(d >= 0))
    rep.check("consecutive HR_vr records are not monotonically increasing",
              monotone < 0.99, f"fraction of non-decreasing steps {monotone:.3f}")

    print("8. storage cost")
    for tape in ("h1", "h2", "h3"):
        files = tape_files(args.rundir, args.case, tape)
        total = sum(os.path.getsize(f) for f in files)
        print(f"     {tape}: {total / BYTES_PER_GB:.3f} GiB over {args.days} day(s)"
              f" = {total / BYTES_PER_GB / max(args.days, 1):.3f} GiB/day"
              f" = {total / BYTES_PER_GB / max(args.days, 1) * 365:.1f} GiB/yr")

    bad = rep.failed()
    print()
    if bad:
        print(f"{len(bad)} check(s) FAILED:")
        for name, _, detail in bad:
            print(f"  - {name} {detail}")
        return 1
    print("all tape-semantics checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
