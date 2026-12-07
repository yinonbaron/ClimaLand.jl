#!/usr/bin/env python3
"""Validate every external input before a CASA-CLM5BGC annual hybrid run."""

import argparse
import datetime
import hashlib
import json
import os
import re
import subprocess
import sys

import cftime
import netCDF4 as nc
import numpy as np

try:
    import tomllib
except ModuleNotFoundError:  # Python 3.9 in the CESM workflow environment
    import tomli as tomllib


SITES = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)
POOLS = ("LITR1", "LITR2", "LITR3", "CWD", "SOIL1", "SOIL2", "SOIL3")
ANNUAL_SCHEMA = "climaland-casa-clm5bgc-hybrid-annual-input-v1"
RECEIPT_SCHEMA = "climaland-casa-clm5bgc-hybrid-annual-input-receipt-v1"
GATE_SCHEMA = "climaland-casa-clm5bgc-ten-day-gate-v1"
TAPE_SCHEMA = "climaland-casa-clm5bgc-litter-tape"
TAPE_POOL_ORDER = (
    "metabolic_litter",
    "cellulose_litter",
    "lignin_litter",
    "coarse_woody_debris",
    "active_soil",
    "slow_soil",
    "passive_soil",
)
SHA_PATTERN = re.compile(r"^[0-9a-f]{64}$")
INTERVAL = 1800
DAYS = 365
RECORDS_PER_DAY = 48
RECORDS = DAYS * RECORDS_PER_DAY
HISTORY_DIMENSIONS = {
    "time": RECORDS_PER_DAY,
    "hist_interval": 2,
    "levsoi": 20,
    "levdcmp": 21,
    "levgrnd": 20,
    "column": 1,
    "lat": 1,
    "lon": 1,
}
HISTORY_VARIABLES = {
    "RAIN": ("time", "column"),
    "SNOW": ("time", "column"),
    "TBOT": ("time", "column"),
    "QBOT": ("time", "column"),
    "WIND": ("time", "lat", "lon"),
    "FSDS": ("time", "lat", "lon"),
    "FLDS": ("time", "column"),
    "PBOT": ("time", "column"),
    "time": ("time",),
    "time_bounds": ("time", "hist_interval"),
    "mcdate": ("time",),
    "mcsec": ("time",),
    "nstep": ("time",),
    "cols1d_ixy": ("column",),
    "cols1d_jxy": ("column",),
    "cols1d_itype_lunit": ("column",),
    "cols1d_wtgcell": ("column",),
    "TSOI": ("time", "levgrnd", "column"),
    "SOILPSI": ("time", "levgrnd", "column"),
    "O_SCALAR": ("time", "levsoi", "column"),
    "FPI_vr": ("time", "levdcmp", "column"),
    "PCT_SAND_vr": ("time", "levsoi", "column"),
    "SOM_DIFFUS_COEF": ("time", "levdcmp", "column"),
    "HR_vr": ("time", "levsoi", "column"),
}
for _pool in POOLS:
    for _suffix in ("C_vr", "C_EXT_TRANSP_vr", "C_EXT_DIRECT_vr"):
        HISTORY_VARIABLES[_pool + _suffix] = ("time", "levsoi", "column")


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load_json(path):
    with open(path, encoding="utf-8") as stream:
        return json.load(stream)


def require_sha(value, label):
    value = str(value).lower()
    if not SHA_PATTERN.fullmatch(value):
        raise ValueError(f"invalid {label} SHA-256")
    return value


def bundle_path(bundle, source, label):
    if not str(source).strip():
        raise ValueError(f"{label} path is absent")
    root = os.path.abspath(bundle)
    path = os.path.abspath(os.path.join(root, source))
    if os.path.commonpath((root, path)) != root:
        raise ValueError(f"{label} path escapes the annual bundle")
    return path


def validate_provenance_artifact(bundle, source, digest, label):
    path = bundle_path(bundle, source, label)
    expected = require_sha(digest, label)
    if sha256(path) != expected:
        raise ValueError(f"{label} checksum mismatch")
    return str(source), expected


def run_validator(command, label):
    completed = subprocess.run(command, text=True, capture_output=True)
    if completed.returncode:
        detail = completed.stderr.strip() or completed.stdout.strip()
        raise ValueError(f"{label} failed: {detail}")


def validate_gate(gate_root, script_root):
    gate_script = os.path.join(
        script_root, "..", "casa_hybrid_ten_day_gate", "ten_day_gate.py"
    )
    run_validator([sys.executable, gate_script, "validate", gate_root], "ten-day gate")
    report_path = os.path.join(
        gate_root, "casa_clm5bgc_ten_day_acceptance_report.json"
    )
    driver_path = os.path.join(gate_root, "ten_day_driver_manifest.json")
    report = load_json(report_path)
    driver = load_json(driver_path)
    if report.get("schema") != GATE_SCHEMA or report.get("accepted") is not True:
        raise ValueError("ten-day gate report is not accepted")
    restart_sha = require_sha(driver.get("restart_sha256"), "accepted CLM restart")
    return report_path, restart_sha


def validate_execution_lineage(reference):
    lineage = reference.get("execution_lineage")
    if not isinstance(lineage, dict) or lineage.get("schema") != (
        "climaland-casa-forced-cesm-run-lineage-v1"
    ):
        raise ValueError("annual execution lineage schema is invalid")
    if not str(lineage.get("case", "")).strip():
        raise ValueError("annual execution lineage case is absent")
    attempts = lineage.get("attempts")
    if not isinstance(attempts, list) or len(attempts) < 2:
        raise ValueError("annual execution lineage attempts are incomplete")
    jobs = {}
    for attempt in attempts:
        job_id = str(attempt.get("job_id", "")).strip()
        if not job_id or job_id in jobs:
            raise ValueError("annual execution lineage job IDs are invalid")
        outcome = attempt.get("outcome")
        if outcome not in ("failed", "success"):
            raise ValueError("annual execution lineage outcome is invalid")
        require_sha(attempt.get("source_mod_sha256"), f"{job_id} source module")
        require_sha(attempt.get("forcing_sha256"), f"{job_id} forcing")
        jobs[job_id] = outcome
    segments = lineage.get("history_segments")
    if not isinstance(segments, list) or not segments:
        raise ValueError("annual execution lineage history segments are absent")
    expected_first = 1
    for segment in segments:
        job_id = str(segment.get("job_id", ""))
        if job_id not in jobs:
            raise ValueError("annual execution lineage segment job is unknown")
        first = segment.get("first_record")
        last = segment.get("last_record")
        if first != expected_first or not isinstance(last, int) or last < first:
            raise ValueError("annual execution lineage does not cover contiguous records")
        expected_first = last + 1
    if expected_first != RECORDS + 1:
        raise ValueError("annual execution lineage does not cover all records")
    if jobs[segments[-1]["job_id"]] != "success":
        raise ValueError("annual execution lineage endpoint segment did not succeed")
    require_sha(lineage.get("endpoint_restart_sha256"), "annual endpoint restart")
    return lineage


def validate_annual_manifest(
    bundle, gate_report_path, clm_restart_sha, casa_provenance, litter_path
):
    path = os.path.join(bundle, "annual_manifest.json")
    manifest = load_json(path)
    expected = {
        "schema": ANNUAL_SCHEMA,
        "calendar": "365_day",
        "interval_seconds": INTERVAL,
        "day_count": DAYS,
        "record_count": RECORDS,
        "records_per_day": RECORDS_PER_DAY,
        "site_order": list(SITES),
        "accepted_ten_day_gate_report_sha256": sha256(gate_report_path),
        "accepted_restart_sha256": clm_restart_sha,
        "litter_manifest_sha256": sha256(litter_path),
    }
    for key, value in expected.items():
        if manifest.get(key) != value:
            raise ValueError(f"annual manifest {key} does not match the input contract")

    site_provenance = casa_provenance["site"]
    for site in SITES:
        checkpoint_sha = site_provenance[site]["initial_checkpoint"]["sha256"]
        if clm_restart_sha == checkpoint_sha:
            raise ValueError(
                f"{site}: CASA checkpoint must be independent of the accepted CLM restart"
            )
    if casa_provenance["scope"] == "shared":
        checkpoint_sha = site_provenance[SITES[0]]["initial_checkpoint"]["sha256"]
        if manifest.get("casa_initial_checkpoint_sha256") != checkpoint_sha:
            raise ValueError(
                "annual manifest casa_initial_checkpoint_sha256 does not match the input contract"
            )
        if "casa_site_provenance" in manifest:
            raise ValueError("shared CASA provenance must not be duplicated per site")
    else:
        if "casa_initial_checkpoint_sha256" in manifest:
            raise ValueError(
                "site-scoped CASA provenance cannot be collapsed to a singular checkpoint hash"
            )
        expected_site_provenance = [
            {"site": site, **site_provenance[site]} for site in SITES
        ]
        if manifest.get("casa_site_provenance") != expected_site_provenance:
            raise ValueError(
                "annual manifest site-scoped CASA provenance does not match the litter tapes"
            )

    forcing_source, forcing_sha = validate_provenance_artifact(
        bundle,
        manifest.get("forcing_provenance_source"),
        manifest.get("forcing_provenance_sha256"),
        "forcing provenance",
    )
    provenance = manifest.get("reference_run_provenance")
    if not isinstance(provenance, dict):
        raise ValueError("annual reference-run provenance is absent")
    reference_source, reference_sha = validate_provenance_artifact(
        bundle,
        provenance.get("source"),
        provenance.get("sha256"),
        "reference-run provenance",
    )
    reference_path = bundle_path(
        bundle, reference_source, "reference-run provenance"
    )
    validate_execution_lineage(load_json(reference_path))
    if not str(manifest.get("independent_casa_source", "")).strip():
        raise ValueError("annual independent CASA source is absent")
    return path, manifest, (forcing_source, forcing_sha), (
        reference_source,
        reference_sha,
    )


def unmasked_finite(values):
    values = np.ma.asarray(values)
    return not np.ma.getmaskarray(values).any() and np.isfinite(np.asarray(values)).all()


def expected_clock(day_index, units, calendar):
    start = cftime.DatetimeNoLeap(21, 1, 1) + datetime.timedelta(days=day_index)
    start_number = nc.date2num(start, units=units, calendar=calendar)
    left = start_number + np.arange(RECORDS_PER_DAY) * INTERVAL / 86400
    right = left + INTERVAL / 86400
    dates = nc.num2date(
        right, units=units, calendar=calendar, only_use_cftime_datetimes=True
    )
    mcdate = np.asarray(
        [date.year * 10000 + date.month * 100 + date.day for date in dates]
    )
    mcsec = np.asarray(
        [date.hour * 3600 + date.minute * 60 + date.second for date in dates]
    )
    return left, right, mcdate, mcsec


def validate_history_file(path, site, day_index, previous_step, master_clock):
    label = f"{site} day {day_index:03d}"
    with nc.Dataset(path) as dataset:
        for name, expected in HISTORY_DIMENSIONS.items():
            if name not in dataset.dimensions:
                raise ValueError(f"{label}: missing {name} dimension")
            actual = len(dataset.dimensions[name])
            exact = name in ("time", "hist_interval", "column", "lat", "lon")
            if (exact and actual != expected) or (not exact and actual < expected):
                relation = "exactly" if exact else "at least"
                raise ValueError(
                    f"{label}: {name} dimension is {actual}, expected {relation} {expected}"
                )
        for name, expected in HISTORY_VARIABLES.items():
            if name not in dataset.variables:
                raise ValueError(f"{label}: missing {name} variable")
            actual = dataset.variables[name].dimensions
            if actual != expected:
                raise ValueError(
                    f"{label}: {name} dimensions are {actual}, expected {expected}"
                )

        landunit = np.ma.asarray(dataset.variables["cols1d_itype_lunit"][:])
        if not unmasked_finite(landunit) or not np.array_equal(landunit, [1]):
            raise ValueError(f"{label}: reduced column is not one natural column")
        identity = tuple(
            np.asarray(dataset.variables[name][:]).tobytes()
            for name in ("cols1d_ixy", "cols1d_jxy", "cols1d_wtgcell")
        )

        time = dataset.variables["time"]
        units = getattr(time, "units", None)
        calendar = getattr(time, "calendar", None)
        if not units or calendar not in ("noleap", "365_day"):
            raise ValueError(f"{label}: time must use an explicit no-leap calendar")
        left, right, expected_date, expected_second = expected_clock(
            day_index, units, calendar
        )
        actual_time = np.ma.asarray(time[:])
        bounds = np.ma.asarray(dataset.variables["time_bounds"][:])
        mcdate = np.ma.asarray(dataset.variables["mcdate"][:])
        mcsec = np.ma.asarray(dataset.variables["mcsec"][:])
        steps = np.ma.asarray(dataset.variables["nstep"][:])
        for name, values in (
            ("time", actual_time),
            ("time_bounds", bounds),
            ("mcdate", mcdate),
            ("mcsec", mcsec),
            ("nstep", steps),
        ):
            if not unmasked_finite(values):
                raise ValueError(f"{label}: {name} contains missing or nonfinite data")
        if not np.allclose(actual_time, right, rtol=0, atol=1e-10):
            raise ValueError(f"{label}: time chronology does not match the day index")
        if not (
            np.allclose(bounds[:, 0], left, rtol=0, atol=1e-10)
            and np.allclose(bounds[:, 1], right, rtol=0, atol=1e-10)
        ):
            raise ValueError(f"{label}: time bounds are not contiguous half-hours")
        if not np.array_equal(mcdate, expected_date) or not np.array_equal(
            mcsec, expected_second
        ):
            raise ValueError(f"{label}: CESM clock does not match the no-leap chronology")
        steps = np.asarray(steps, dtype=np.int64)
        if not np.all(np.diff(steps) == 1):
            raise ValueError(f"{label}: nstep is not contiguous")
        if previous_step is not None and steps[0] != previous_step + 1:
            raise ValueError(f"{label}: nstep is not contiguous across daily files")
        clock = (
            np.asarray(actual_time),
            np.asarray(mcdate),
            np.asarray(mcsec),
            steps,
        )
        if master_clock is not None and any(
            not np.array_equal(actual, expected)
            for actual, expected in zip(clock, master_clock)
        ):
            raise ValueError(f"{label}: clock differs between canonical sites")

        for name in HISTORY_VARIABLES:
            if name in (
                "time",
                "time_bounds",
                "mcdate",
                "mcsec",
                "nstep",
            ) or name.startswith("cols1d_"):
                continue
            if not unmasked_finite(dataset.variables[name][:]):
                raise ValueError(f"{label}: {name} contains missing or nonfinite data")
        for pool in POOLS:
            if not np.all(dataset.variables[pool + "C_EXT_DIRECT_vr"][:] == 0):
                raise ValueError(f"{label}: direct carbon input is not zero")
        return int(steps[-1]), clock, identity


def validate_history_bundle(bundle, manifest):
    entries = manifest.get("history_files")
    if not isinstance(entries, list) or len(entries) != len(SITES) * DAYS:
        raise ValueError("annual history manifest is not a complete four-site year")
    indexed = {}
    paths = set()
    for entry in entries:
        if not isinstance(entry, dict):
            raise ValueError("annual history manifest contains a malformed entry")
        site = entry.get("site")
        day = entry.get("day_index")
        if site not in SITES or not isinstance(day, int) or day not in range(DAYS):
            raise ValueError("annual history manifest contains an invalid site or day")
        key = (site, day)
        if key in indexed:
            raise ValueError(f"annual history manifest duplicates {site} day {day:03d}")
        expected_metadata = {
            "record_count": RECORDS_PER_DAY,
            "layer_count": 20,
            "column_count": 1,
        }
        if any(entry.get(name) != value for name, value in expected_metadata.items()):
            raise ValueError(f"{site} day {day:03d}: manifest dimensions are invalid")
        expected_name = f"clm5bgcref_{site}.h1.{day:03d}.nc"
        path = bundle_path(bundle, entry.get("path"), "annual history")
        if os.path.basename(path) != expected_name:
            raise ValueError(f"{site} day {day:03d}: history filename is noncanonical")
        if path in paths:
            raise ValueError("annual history manifest aliases one file to multiple records")
        paths.add(path)
        expected_sha = require_sha(entry.get("sha256"), "annual history")
        if sha256(path) != expected_sha:
            raise ValueError(f"{site} day {day:03d}: history checksum mismatch")
        indexed[key] = path

    master_clocks = {}
    site_identities = {}
    for site_index, site in enumerate(SITES):
        previous_step = None
        for day in range(DAYS):
            previous_step, clock, identity = validate_history_file(
                indexed[(site, day)],
                site,
                day,
                previous_step,
                master_clocks.get(day),
            )
            if site_index == 0:
                master_clocks[day] = clock
            if site in site_identities and site_identities[site] != identity:
                raise ValueError(f"{site}: column identity changes during the annual run")
            site_identities[site] = identity
    if len(set(site_identities.values())) != len(SITES):
        raise ValueError("annual history does not contain four distinct site columns")


def validate_tape_provenance(provenance, label):
    if not isinstance(provenance, dict):
        raise ValueError(f"{label} provenance is absent")
    checkpoint = provenance.get("initial_checkpoint", {})
    checkpoint_source = str(checkpoint.get("source", "")).strip()
    if not checkpoint_source:
        raise ValueError(f"{label} initial checkpoint source is absent")
    checkpoint_sha = require_sha(
        checkpoint.get("sha256"), f"{label} initial checkpoint"
    )
    forcing = provenance.get("forcing")
    if not isinstance(forcing, list) or not forcing:
        raise ValueError(f"{label} forcing provenance is absent")
    normalized_forcing = []
    for index, record in enumerate(forcing, start=1):
        if not isinstance(record, dict):
            raise ValueError(f"{label} forcing provenance entry {index} is malformed")
        source = str(record.get("source", "")).strip()
        if not source:
            raise ValueError(f"{label} forcing source is absent")
        normalized_forcing.append(
            {
                "source": source,
                "sha256": require_sha(record.get("sha256"), f"{label} forcing"),
            }
        )
    calendar_alignment = str(provenance.get("calendar_alignment", "")).strip()
    if not calendar_alignment:
        raise ValueError(f"{label} calendar alignment is absent")
    return {
        "initial_checkpoint": {
            "source": checkpoint_source,
            "sha256": checkpoint_sha,
        },
        "forcing": normalized_forcing,
        "calendar_alignment": calendar_alignment,
    }


def validate_tapes(manifest_path):
    with open(manifest_path, "rb") as stream:
        manifest = tomllib.load(stream)
    if manifest.get("schema") != TAPE_SCHEMA:
        raise ValueError("unexpected CASA litter manifest schema")
    if manifest.get("calendar") != "365_day":
        raise ValueError("CASA litter calendar is not 365_day")
    if manifest.get("interval_seconds") != float(INTERVAL):
        raise ValueError("CASA litter interval is not 1800 seconds")

    sites = manifest.get("site", [])
    if [site.get("id") for site in sites] != list(SITES):
        raise ValueError("CASA litter sites are absent or not in canonical order")
    scope = manifest.get("provenance_scope", "shared")
    if scope == "shared":
        shared = validate_tape_provenance(manifest.get("provenance"), "CASA litter")
        provenance_by_site = {site: shared for site in SITES}
    elif scope == "site":
        if "provenance" in manifest:
            raise ValueError("site-scoped CASA litter provenance also defines shared provenance")
        provenance_by_site = {
            record["id"]: validate_tape_provenance(
                record.get("provenance"), f"{record['id']} CASA litter"
            )
            for record in sites
        }
    else:
        raise ValueError("CASA litter provenance scope is invalid")

    for site in sites:
        site_id = site["id"]
        provenance = provenance_by_site[site_id]
        checkpoint = provenance["initial_checkpoint"]
        if site.get("record_count") != RECORDS or site.get("layer_count") != 20:
            raise ValueError(f"{site_id}: CASA tape is not one no-leap year")
        tape_path = bundle_path(
            os.path.dirname(manifest_path), site["tape"], "CASA tape"
        )
        if sha256(tape_path) != require_sha(site.get("sha256"), "CASA tape"):
            raise ValueError(f"{site_id}: CASA tape checksum mismatch")
        with nc.Dataset(tape_path) as dataset:
            if dataset.getncattr("site_id") != site_id:
                raise ValueError(f"{site_id}: CASA tape identity mismatch")
            if dataset.getncattr("initial_checkpoint_source") != checkpoint["source"]:
                raise ValueError(f"{site_id}: CASA checkpoint source mismatch")
            if dataset.getncattr("initial_checkpoint_sha256") != checkpoint["sha256"]:
                raise ValueError(f"{site_id}: CASA checkpoint checksum mismatch")
            if tuple(dataset.getncattr("pool_names").split(",")) != TAPE_POOL_ORDER:
                raise ValueError(f"{site_id}: CASA tape pool order mismatch")
            for dimension, expected in (
                ("time", RECORDS),
                ("layer", 20),
                ("pool", 7),
            ):
                if (
                    dimension not in dataset.dimensions
                    or len(dataset.dimensions[dimension]) != expected
                ):
                    raise ValueError(
                        f"{site_id}: CASA tape {dimension} dimension mismatch"
                    )
            expected_variables = {
                "time": ("time",),
                "transported_carbon_input": ("time", "pool", "layer"),
                "direct_carbon_input": ("time", "pool", "layer"),
            }
            for name, dimensions in expected_variables.items():
                if (
                    name not in dataset.variables
                    or dataset.variables[name].dimensions != dimensions
                ):
                    raise ValueError(f"{site_id}: CASA tape {name} schema mismatch")
            expected_time = np.arange(1, RECORDS + 1, dtype=np.float64) * INTERVAL
            if not np.array_equal(dataset.variables["time"][:], expected_time):
                raise ValueError(f"{site_id}: CASA tape chronology is not contiguous")
            transported = dataset.variables["transported_carbon_input"][:]
            direct = dataset.variables["direct_carbon_input"][:]
            if not unmasked_finite(transported) or not unmasked_finite(direct):
                raise ValueError(f"{site_id}: CASA tape contains invalid carbon input")
            if not np.all(direct == 0):
                raise ValueError(f"{site_id}: direct carbon input is not zero")
    return {"scope": scope, "site": provenance_by_site}


def provenance_receipt_values(casa_provenance):
    values = {"casa_provenance_scope": casa_provenance["scope"]}
    for site in SITES:
        provenance = casa_provenance["site"][site]
        checkpoint = provenance["initial_checkpoint"]
        values[f"casa_initial_checkpoint_source_{site}"] = checkpoint["source"]
        values[f"casa_initial_checkpoint_sha256_{site}"] = checkpoint["sha256"]
        values[f"casa_forcing_provenance_json_{site}"] = json.dumps(
            provenance["forcing"], sort_keys=True, separators=(",", ":")
        )
    if casa_provenance["scope"] == "shared":
        checkpoint = casa_provenance["site"][SITES[0]]["initial_checkpoint"]
        values["casa_initial_checkpoint_source"] = checkpoint["source"]
        values["casa_initial_checkpoint_sha256"] = checkpoint["sha256"]
    return values


def write_receipt(path, values):
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "w", encoding="ascii", newline="\n") as stream:
        stream.write(f'schema = {json.dumps(RECEIPT_SCHEMA)}\n')
        for key, value in values.items():
            stream.write(f"{key} = {json.dumps(str(value))}\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gate", required=True)
    parser.add_argument("--annual-bundle", required=True)
    parser.add_argument("--litter-manifest", required=True)
    parser.add_argument("--receipt", required=True)
    args = parser.parse_args()
    root = os.path.dirname(os.path.abspath(__file__))
    try:
        gate_report, clm_restart_sha = validate_gate(args.gate, root)
        casa_provenance = validate_tapes(args.litter_manifest)
        annual_manifest, annual, forcing, reference = validate_annual_manifest(
            args.annual_bundle,
            gate_report,
            clm_restart_sha,
            casa_provenance,
            args.litter_manifest,
        )
        validate_history_bundle(args.annual_bundle, annual)
        receipt_values = {
            "annual_manifest_path": os.path.abspath(annual_manifest),
            "annual_manifest_sha256": sha256(annual_manifest),
            "litter_manifest_path": os.path.abspath(args.litter_manifest),
            "litter_manifest_sha256": sha256(args.litter_manifest),
            "gate_report_path": os.path.abspath(gate_report),
            "gate_report_sha256": sha256(gate_report),
            "accepted_restart_sha256": clm_restart_sha,
            "forcing_provenance_source": forcing[0],
            "forcing_provenance_sha256": forcing[1],
            "reference_run_provenance_source": reference[0],
            "reference_run_provenance_sha256": reference[1],
            "independent_casa_source": annual["independent_casa_source"],
        }
        receipt_values.update(provenance_receipt_values(casa_provenance))
        write_receipt(args.receipt, receipt_values)
    except (
        KeyError,
        OSError,
        RuntimeError,
        ValueError,
        json.JSONDecodeError,
        tomllib.TOMLDecodeError,
    ) as error:
        print(f"annual hybrid inputs failed closed: {error}", file=sys.stderr)
        return 1
    print(args.receipt)
    return 0


if __name__ == "__main__":
    sys.exit(main())
