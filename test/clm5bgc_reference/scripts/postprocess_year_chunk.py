#!/home/yinonmb/.conda/envs/esmvaltool/bin/python
"""Reduce, validate, and retire one chunk of annual CLM5BGC history.

CIME calls this script after a successful model run and before it decides whether
to resubmit the case.  A validation or extraction failure therefore stops the
continuation while the raw history files are still available.
"""

import argparse
import datetime as dt
import fcntl
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

import netCDF4 as nc
import numpy as np

from extract_bgc_columns import extract


BASE_DATE = dt.date(21, 1, 1)
TARGET_DATE = dt.date(22, 1, 1)
PROTECTED_RAW_DAYS = 10
DEFAULT_CHUNK_DAYS = 30
POOL_NAMES = ("LITR1", "LITR2", "LITR3", "CWD", "SOIL1", "SOIL2", "SOIL3")
REQUIRED_VARIABLES = (
    "time",
    "nstep",
    "cols1d_itype_lunit",
    "TSOI",
    "SOILPSI",
    "O_SCALAR",
    "FPI_vr",
    "SOM_DIFFUS_COEF",
    "HR_vr",
) + tuple(
    f"{pool}{suffix}"
    for pool in POOL_NAMES
    for suffix in ("C_vr", "C_EXT_TRANSP_vr", "C_EXT_DIRECT_vr")
)


def env_flag(name):
    return os.environ.get(name, "").lower() in ("1", "true", "yes", "on")


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for block in iter(lambda: stream.read(16 * 1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def atomic_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(
        prefix=path.name + ".", suffix=".tmp", dir=path.parent
    )
    try:
        with os.fdopen(descriptor, "w") as stream:
            json.dump(value, stream, indent=2, sort_keys=True)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def query_case(caseroot, name):
    result = subprocess.run(
        [str(caseroot / "xmlquery"), name, "--value"],
        cwd=caseroot,
        check=True,
        text=True,
        capture_output=True,
    )
    return result.stdout.strip()


def change_case(caseroot, name, value):
    subprocess.run(
        [str(caseroot / "xmlchange"), f"{name}={value}"],
        cwd=caseroot,
        check=True,
    )


def parse_history_path(path, case):
    pattern = re.compile(
        rf"^{re.escape(case)}\.clm2\.h1\.([0-9]{{4}}-[0-9]{{2}}-[0-9]{{2}})-[0-9]{{5}}\.nc$"
    )
    match = pattern.match(path.name)
    if match is None:
        return None
    model_date = dt.date.fromisoformat(match.group(1))
    day_index = (model_date - BASE_DATE).days
    if not 0 <= day_index < (TARGET_DATE - BASE_DATE).days:
        return None
    return model_date, day_index


def natural_column(dataset):
    values = np.asarray(dataset.variables["cols1d_itype_lunit"][:], dtype=int)
    columns = np.flatnonzero(values == 1)
    if len(columns) != 1:
        raise ValueError(f"expected one natural-vegetation column, found {len(columns)}")
    return int(columns[0])


def selected_column_values(variable, column):
    key = tuple(column if dimension == "column" else slice(None) for dimension in variable.dimensions)
    return np.ma.asarray(variable[key])


def validate_extract(path, expected_date=None):
    with nc.Dataset(path) as dataset:
        if len(dataset.dimensions.get("time", ())) != 48:
            raise ValueError(f"{path.name}: expected 48 half-hour records")
        missing = [name for name in REQUIRED_VARIABLES if name not in dataset.variables]
        if missing:
            raise ValueError(f"{path.name}: missing variables {', '.join(missing)}")
        column = natural_column(dataset)
        steps = np.asarray(dataset.variables["nstep"][:], dtype=np.int64)
        if steps.shape != (48,) or not np.all(np.diff(steps) == 1):
            raise ValueError(f"{path.name}: nstep is not a contiguous 48-record day")
        for name in REQUIRED_VARIABLES:
            if name in ("time", "nstep", "cols1d_itype_lunit"):
                continue
            values = selected_column_values(dataset.variables[name], column)
            if np.ma.count_masked(values):
                raise ValueError(f"{path.name}: {name} is masked on the natural column")
            if not np.all(np.isfinite(np.asarray(values))):
                raise ValueError(f"{path.name}: {name} is non-finite on the natural column")
        if expected_date is not None:
            source = dataset.getncattr("source") if "source" in dataset.ncattrs() else ""
            note = dataset.getncattr("extraction_note")
            date_text = expected_date.isoformat()
            if date_text not in source and date_text not in note:
                raise ValueError(f"{path.name}: provenance does not contain {date_text}")
        return {
            "first_nstep": int(steps[0]),
            "last_nstep": int(steps[-1]),
            "bytes": path.stat().st_size,
            "sha256": sha256(path),
        }


def validate_cross_day_steps(records):
    ordered = sorted(records.values(), key=lambda record: record["day_index"])
    for previous, current in zip(ordered, ordered[1:]):
        if current["day_index"] != previous["day_index"] + 1:
            continue
        if current["first_nstep"] != previous["last_nstep"] + 1:
            raise ValueError(
                "non-contiguous nstep across "
                f"{previous['model_date']} and {current['model_date']}"
            )


def process_day(source, model_date, day_index, sites, output, case, manifest):
    outputs = {}
    for site, metadata in sites.items():
        destination = output / "columns" / f"clm5bgcref_{site}.h1.{day_index:03d}.nc"
        if not destination.exists():
            destination.parent.mkdir(parents=True, exist_ok=True)
            temporary = destination.with_name(destination.name + f".partial-{os.getpid()}")
            try:
                counts = extract(
                    source,
                    temporary,
                    metadata["j"],
                    metadata["i"],
                    f"columns of gridcell (j={metadata['j']}, i={metadata['i']}) "
                    f"from {source.name}",
                )
                if counts.get("column", 0) < 1:
                    raise ValueError(f"{site}: extraction selected no CLM columns")
                validate_extract(temporary, expected_date=model_date)
                os.replace(temporary, destination)
            finally:
                if temporary.exists():
                    temporary.unlink()
        outputs[site] = validate_extract(destination, expected_date=model_date)

    first_steps = {value["first_nstep"] for value in outputs.values()}
    last_steps = {value["last_nstep"] for value in outputs.values()}
    if len(first_steps) != 1 or len(last_steps) != 1:
        raise ValueError(f"sites disagree on nstep for {model_date}")
    record = {
        "day_index": day_index,
        "model_date": model_date.isoformat(),
        "source": source.name,
        "source_bytes": source.stat().st_size,
        "source_sha256": sha256(source),
        "first_nstep": first_steps.pop(),
        "last_nstep": last_steps.pop(),
        "outputs": outputs,
        "raw_deleted": False,
    }
    manifest["days"][f"{day_index:03d}"] = record
    return record


def load_manifest(path, case, sites_path):
    if path.exists():
        with open(path) as stream:
            manifest = json.load(stream)
        if manifest["case"] != case:
            raise ValueError(f"manifest belongs to {manifest['case']}, not {case}")
        return manifest
    return {
        "schema_version": 1,
        "case": case,
        "base_date": BASE_DATE.isoformat(),
        "target_date_exclusive": TARGET_DATE.isoformat(),
        "sites_file": str(sites_path),
        "sites_sha256": sha256(sites_path),
        "days": {},
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("caseroot", type=Path)
    parser.add_argument("--rundir", type=Path)
    parser.add_argument("--case")
    parser.add_argument("--sites", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--process-limit", type=int)
    parser.add_argument("--keep-raw", action="store_true")
    parser.add_argument("--no-update-stop", action="store_true")
    args = parser.parse_args()

    caseroot = args.caseroot.resolve()
    case = args.case or query_case(caseroot, "CASE")
    rundir = (args.rundir or Path(query_case(caseroot, "RUNDIR"))).resolve()
    sites_path = (
        args.sites
        or Path(
            os.environ.get(
                "CLM5BGC_YEAR_SITES",
                "/work/yinonmb/clm5_soil_reference/scripts/sites.json",
            )
        )
    ).resolve()
    output = (
        args.output
        or Path(
            os.environ.get(
                "CLM5BGC_YEAR_OUTPUT",
                "/gpfs01/work/yinonmb/CLM5BGCREF_year_reduced",
            )
        )
    ).resolve()
    process_limit = args.process_limit
    if process_limit is None and os.environ.get("CLM5BGC_YEAR_PROCESS_LIMIT"):
        process_limit = int(os.environ["CLM5BGC_YEAR_PROCESS_LIMIT"])
    dry_run = env_flag("CLM5BGC_YEAR_DRY_RUN")
    keep_raw = args.keep_raw or dry_run
    update_stop = not (args.no_update_stop or dry_run)

    if not rundir.is_dir() or caseroot == rundir:
        raise ValueError(f"invalid run directory: {rundir}")
    output.mkdir(parents=True, exist_ok=True)
    lock_path = output / ".postprocess.lock"
    with open(lock_path, "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        with open(sites_path) as stream:
            sites = json.load(stream)["sites"]
        if len(sites) != 4:
            raise ValueError(f"expected four reference sites, found {len(sites)}")

        manifest_path = output / "manifest.json"
        manifest = load_manifest(manifest_path, case, sites_path)
        candidates = []
        for path in rundir.glob(f"{case}.clm2.h1.*.nc"):
            if path.is_symlink() or not path.is_file():
                raise ValueError(f"history path is not a regular file: {path}")
            parsed = parse_history_path(path, case)
            if parsed is not None:
                candidates.append((parsed[1], parsed[0], path.resolve()))
        candidates.sort()
        if not candidates:
            raise FileNotFoundError(f"no annual h1 history files found in {rundir}")

        processed = 0
        for day_index, model_date, source in candidates:
            key = f"{day_index:03d}"
            if key in manifest["days"]:
                record = manifest["days"][key]
                for site, metadata in record["outputs"].items():
                    path = output / "columns" / f"clm5bgcref_{site}.h1.{day_index:03d}.nc"
                    current = validate_extract(path, expected_date=model_date)
                    if current["sha256"] != metadata["sha256"]:
                        raise ValueError(f"checksum changed: {path}")
            else:
                if process_limit is not None and processed >= process_limit:
                    break
                record = process_day(
                    source, model_date, day_index, sites, output, case, manifest
                )
                processed += 1
                atomic_json(manifest_path, manifest)

            if day_index >= PROTECTED_RAW_DAYS and not keep_raw:
                source.relative_to(rundir)
                source.unlink()
                record["raw_deleted"] = True
                atomic_json(manifest_path, manifest)
                print(f"validated day {day_index:03d} ({model_date}); removed {source}")
            else:
                print(f"validated day {day_index:03d} ({model_date}); kept {source}")

        validate_cross_day_steps(manifest["days"])
        completed = sorted(record["day_index"] for record in manifest["days"].values())
        if not completed:
            raise ValueError("no annual days were validated")
        next_date = BASE_DATE + dt.timedelta(days=max(completed) + 1)
        remaining = (TARGET_DATE - next_date).days
        if remaining < 0:
            raise ValueError(f"processed beyond target date: {next_date}")
        if remaining == 0:
            expected = list(range((TARGET_DATE - BASE_DATE).days))
            if completed != expected:
                raise ValueError("target date reached without a contiguous 365-day bundle")
            if update_stop and int(query_case(caseroot, "RESUBMIT")) != 0:
                raise ValueError("target date reached while RESUBMIT is nonzero")
            validator = caseroot / "validate_year_bundle.py"
            subprocess.run(
                [sys.executable, str(validator), "--bundle", str(output)],
                check=True,
            )
            if not env_flag("CLM5BGC_YEAR_SKIP_JULIA"):
                repository = Path("/gpfs01/home/yinonmb/git/ClimaLand.jl")
                comparison_environment = os.environ.copy()
                comparison_environment.update(
                    {
                        "JULIA_DEPOT_PATH": "/gpfs01/work/yinonmb/software/Julia/.julia",
                        "CLM5BGC_YEAR_BUNDLE": str(output),
                        "CLM5BGC_YEAR_OUTPUT": "/gpfs01/work/yinonmb/CLM5BGCREF_year_results",
                    }
                )
                subprocess.run(
                    [
                        "/apps01/apps/julia-1.11.6/bin/julia",
                        "--project=.buildkite",
                        "test/clm5bgc_reference/scripts/run_year_parity.jl",
                    ],
                    cwd=repository,
                    env=comparison_environment,
                    check=True,
                )
            atomic_json(
                output / "COMPLETE.json",
                {
                    "case": case,
                    "days": len(completed),
                    "first_date": BASE_DATE.isoformat(),
                    "last_date": (TARGET_DATE - dt.timedelta(days=1)).isoformat(),
                    "manifest_sha256": sha256(manifest_path),
                },
            )
            print("annual reduced bundle is complete and validated")
        elif update_stop:
            expected_resubmits = (remaining + DEFAULT_CHUNK_DAYS - 1) // DEFAULT_CHUNK_DAYS
            actual_resubmits = int(query_case(caseroot, "RESUBMIT"))
            if actual_resubmits != expected_resubmits:
                raise ValueError(
                    f"RESUBMIT={actual_resubmits}, expected {expected_resubmits} "
                    f"with {remaining} days remaining"
                )
            next_stop = min(DEFAULT_CHUNK_DAYS, remaining)
            change_case(caseroot, "STOP_N", next_stop)
            print(f"set next STOP_N={next_stop}; {remaining} simulated days remain")
        else:
            print(f"dry run: {remaining} simulated days remain; STOP_N unchanged")
    return 0


if __name__ == "__main__":
    sys.exit(main())
