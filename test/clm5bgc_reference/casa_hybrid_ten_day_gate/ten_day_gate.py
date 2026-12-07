#!/usr/bin/env python3
"""Fail-closed acceptance gate for ten-day CASA-CLM5BGC hybrid parity."""

import argparse
import hashlib
import json
import math
import os
import re
import sys

try:
    import tomllib
except ModuleNotFoundError:  # Python 3.10 and earlier
    import tomli as tomllib

import netCDF4 as nc
import numpy as np


SITES = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)
SITE_INDICES = {
    "temperate_freezethaw": (69, 110),
    "semiarid_drydown": (55, 1),
    "wet_tropical": (47, 120),
    "boreal_permafrost": (82, 40),
}
POOLS = (
    "c_litter_metabolic",
    "c_litter_cellulose",
    "c_litter_lignin",
    "c_cwd",
    "c_soil_active",
    "c_soil_slow",
    "c_soil_passive",
)
CLM_POOLS = ("LITR1", "LITR2", "LITR3", "CWD", "SOIL1", "SOIL2", "SOIL3")
POOL_TOLERANCES = {
    "c_litter_metabolic": 1e-11,
    "c_litter_cellulose": 5e-11,
    "c_litter_lignin": 2e-11,
    "c_cwd": 5e-11,
    "c_soil_active": 3e-11,
    "c_soil_slow": 3e-11,
    "c_soil_passive": 5e-13,
}
RESPIRATION_TOLERANCE = 1e-14
BUDGET_TOLERANCE = 1e-15
SOIL_BUDGET_TOLERANCE = 1e-12
INTERVAL = 1800
DAYS = 10
RECORDS_PER_DAY = 48
RECORDS = DAYS * RECORDS_PER_DAY
CHECKPOINT_RECORD = RECORDS // 2
DRIVER_SCHEMA = "climaland-casa-clm5bgc-ten-day-driver-v1"
RESULT_SCHEMA = "climaland-casa-clm5bgc-ten-day-result-v1"
SITE_RESULT_SCHEMA = "climaland-casa-clm5bgc-ten-day-site-result-v1"
REPORT_SCHEMA = "climaland-casa-clm5bgc-ten-day-gate-v1"
TWO_DAY_SCHEMA = "climaland-casa-clm5bgc-hybrid-parity-v1"
TOLERANCE_SOURCE = (
    "test/standalone/Soil/Biogeochemistry/clm5bgc_parity.jl replicating-mode envelopes"
)
DRIVER_MANIFEST = "ten_day_driver_manifest.json"
RESULT_MANIFEST = "ten_day_result_manifest.json"
REPORT_FILE = "casa_clm5bgc_ten_day_acceptance_report.json"
SHA256_PATTERN = re.compile(r"^[0-9a-f]{64}$")
DRIVER_FIELDS = (
    "TSOI",
    "SOILPSI",
    "O_SCALAR",
    "FPI_vr",
    "PCT_SAND_vr",
    "PCT_CLAY_vr",
    "SOM_DIFFUS_COEF",
    "HR_vr",
)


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
    if not SHA256_PATTERN.fullmatch(str(value)):
        raise ValueError(f"invalid {label} SHA-256")


def require_contract_header(manifest, schema):
    if manifest.get("schema") != schema:
        raise ValueError(f"unexpected schema: {manifest.get('schema')}")
    if manifest.get("interval_seconds") != INTERVAL:
        raise ValueError("interval must be 1800 seconds")
    if manifest.get("day_count") != DAYS:
        raise ValueError("day count must be ten")
    if manifest.get("record_count") != RECORDS:
        raise ValueError("record count must be 480")
    if manifest.get("records_per_day") != RECORDS_PER_DAY:
        raise ValueError("records per day must be 48")
    if tuple(manifest.get("site_order", ())) != SITES:
        raise ValueError("site order is not canonical")


def expected_driver_entries():
    return [(site, day) for site in SITES for day in range(1, DAYS + 1)]


def validate_driver_file(path, entry):
    site = entry["site"]
    day = entry["day"]
    with nc.Dataset(path) as dataset:
        if dataset.getncattr("site_id") != site:
            raise ValueError(f"{path}: site identity mismatch")
        if int(dataset.getncattr("day_index")) != day:
            raise ValueError(f"{path}: day identity mismatch")
        for dimension, expected in (
            ("time", RECORDS_PER_DAY),
            ("levsoi", 20),
            ("column", 1),
        ):
            if dimension not in dataset.dimensions or len(dataset.dimensions[dimension]) != expected:
                raise ValueError(f"{path}: {dimension} dimension mismatch")
        required = {
            "gate_time_seconds",
            "gate_step",
            "time_bounds_seconds",
            "cols1d_ixy",
            "cols1d_jxy",
            "cols1d_itype_lunit",
            *DRIVER_FIELDS,
        }
        for pool in CLM_POOLS:
            required.update(
                {
                    f"{pool}C_vr",
                    f"{pool}C_EXT_TRANSP_vr",
                    f"{pool}C_EXT_DIRECT_vr",
                }
            )
        missing = required - set(dataset.variables)
        if missing:
            raise ValueError(f"{path}: missing fields: {', '.join(sorted(missing))}")
        first_step = (day - 1) * RECORDS_PER_DAY + 1
        steps = np.arange(first_step, first_step + RECORDS_PER_DAY)
        times = steps.astype(np.float64) * INTERVAL
        if not np.array_equal(dataset.variables["gate_step"][:], steps):
            raise ValueError(f"{path}: gate steps are not contiguous")
        if not np.array_equal(dataset.variables["gate_time_seconds"][:], times):
            raise ValueError(f"{path}: gate times are not contiguous")
        bounds = np.asarray(dataset.variables["time_bounds_seconds"][:])
        expected_bounds = np.column_stack((times - INTERVAL, times))
        if bounds.shape != expected_bounds.shape or not np.array_equal(bounds, expected_bounds):
            raise ValueError(f"{path}: time bounds do not tile the day")
        j, i = SITE_INDICES[site]
        if int(dataset.variables["cols1d_ixy"][0]) != i + 1:
            raise ValueError(f"{path}: longitude identity mismatch")
        if int(dataset.variables["cols1d_jxy"][0]) != j + 1:
            raise ValueError(f"{path}: latitude identity mismatch")
        if int(dataset.variables["cols1d_itype_lunit"][0]) != 1:
            raise ValueError(f"{path}: column is not natural vegetation")
        for name in DRIVER_FIELDS:
            values = np.asarray(dataset.variables[name][:])
            if not np.all(np.isfinite(values)):
                raise ValueError(f"{path}: {name} contains nonfinite values")
        for pool in CLM_POOLS:
            state = np.asarray(dataset.variables[f"{pool}C_vr"][:])
            transported = np.asarray(dataset.variables[f"{pool}C_EXT_TRANSP_vr"][:])
            direct = np.asarray(dataset.variables[f"{pool}C_EXT_DIRECT_vr"][:])
            if not np.all(np.isfinite(state)) or not np.all(np.isfinite(transported)):
                raise ValueError(f"{path}: {pool} contains nonfinite values")
            if not np.all(direct == 0):
                raise ValueError(f"{path}: {pool} direct input is not zero")
    return steps, times


def validate_driver_manifest(root):
    path = os.path.join(root, DRIVER_MANIFEST)
    manifest = load_json(path)
    require_contract_header(manifest, DRIVER_SCHEMA)
    for name in (
        "restart_sha256",
        "forcing_provenance_sha256",
        "source_fortran_manifest_sha256",
        "casa_manifest_sha256",
    ):
        require_sha(manifest.get(name), name)
    if not isinstance(manifest.get("restart_source"), str) or not manifest[
        "restart_source"
    ]:
        raise ValueError("restart source provenance is missing")
    provenance_path = os.path.join(root, manifest["forcing_provenance"])
    if sha256(provenance_path) != manifest["forcing_provenance_sha256"]:
        raise ValueError("forcing provenance checksum mismatch")
    source_manifest_path = os.path.join(root, manifest["source_fortran_manifest"])
    if sha256(source_manifest_path) != manifest["source_fortran_manifest_sha256"]:
        raise ValueError("Fortran source manifest checksum mismatch")
    source_manifest = load_json(source_manifest_path)
    if (
        source_manifest.get("casa_manifest", {}).get("sha256")
        != manifest["casa_manifest_sha256"]
    ):
        raise ValueError("Fortran source and driver CASA manifest checksums differ")
    entries = manifest.get("files", [])
    identities = [(entry.get("site"), entry.get("day")) for entry in entries]
    if identities != expected_driver_entries():
        raise ValueError("driver files are absent or not in canonical site/day order")
    for entry in entries:
        require_sha(entry.get("sha256"), "driver file")
        if (
            entry.get("record_count") != RECORDS_PER_DAY
            or entry.get("layer_count") != 20
            or entry.get("column_count") != 1
        ):
            raise ValueError("driver file dimensions are not 48 x 20 x 1")
        file_path = os.path.join(root, entry["path"])
        if sha256(file_path) != entry["sha256"]:
            raise ValueError(f"driver checksum mismatch: {file_path}")
        validate_driver_file(file_path, entry)
    return path, manifest


def validate_two_day_report(path, expected_sha):
    require_sha(expected_sha, "two-day report")
    if sha256(path) != expected_sha:
        raise ValueError("two-day report checksum mismatch")
    with open(path, "rb") as stream:
        report = tomllib.load(stream)
    if report.get("schema") != TWO_DAY_SCHEMA:
        raise ValueError("unexpected two-day report schema")
    if report.get("accepted") is not True:
        raise ValueError("two-day report was not accepted")
    if report.get("violations") != []:
        raise ValueError("two-day report contains acceptance violations")
    sites = report.get("site")
    if not isinstance(sites, list) or [site.get("site") for site in sites] != list(SITES):
        raise ValueError("two-day report sites are absent or not in canonical order")
    for site in sites:
        if site.get("accepted") is not True:
            raise ValueError(f"two-day report site {site.get('site')} was not accepted")
        if site.get("violations") != []:
            raise ValueError(
                f"two-day report site {site.get('site')} contains acceptance violations"
            )
    if report.get("interval_seconds") != INTERVAL or report.get("record_count") != 96:
        raise ValueError("two-day report dimensions changed")
    if report.get("tolerance_source") != TOLERANCE_SOURCE:
        raise ValueError("two-day tolerance source changed")
    if report.get("pool_absolute_tolerance_kgC_m3") != POOL_TOLERANCES:
        raise ValueError("two-day pool tolerances changed")
    if report.get("respiration_absolute_tolerance_kgC_m3_s") != RESPIRATION_TOLERANCE:
        raise ValueError("two-day respiration tolerance changed")


def validate_result_manifest(root, driver_path):
    path = os.path.join(root, RESULT_MANIFEST)
    manifest = load_json(path)
    require_contract_header(manifest, RESULT_SCHEMA)
    if manifest.get("tolerance_source") != TOLERANCE_SOURCE:
        raise ValueError("ten-day tolerance source changed")
    if manifest.get("pool_absolute_tolerance_kgC_m3") != POOL_TOLERANCES:
        raise ValueError("ten-day pool tolerances changed")
    if manifest.get("respiration_absolute_tolerance_kgC_m3_s") != RESPIRATION_TOLERANCE:
        raise ValueError("ten-day respiration tolerance changed")
    if manifest.get("driver_manifest_sha256") != sha256(driver_path):
        raise ValueError("result manifest points to a different driver manifest")
    if manifest.get("driver_manifest") != DRIVER_MANIFEST:
        raise ValueError("result driver manifest path changed")
    two_day_path = os.path.join(root, manifest["source_two_day_report"])
    validate_two_day_report(two_day_path, manifest["source_two_day_report_sha256"])
    entries = manifest.get("site_results", [])
    if [entry.get("site") for entry in entries] != list(SITES):
        raise ValueError("result sites are absent or not in canonical order")
    results = []
    for entry in entries:
        require_sha(entry.get("sha256"), "site result")
        result_path = os.path.join(root, entry["path"])
        if sha256(result_path) != entry["sha256"]:
            raise ValueError(f"site result checksum mismatch: {result_path}")
        result = load_json(result_path)
        if result.get("schema") != SITE_RESULT_SCHEMA or result.get("site") != entry["site"]:
            raise ValueError(f"site result identity mismatch: {result_path}")
        results.append(result)
    return path, manifest, results


def finite_number(value, label):
    if not isinstance(value, (int, float)) or not math.isfinite(value):
        raise ValueError(f"{label} must be finite")
    return float(value)


def evaluate_site(result):
    site = result["site"]
    if result.get("interval_seconds") != INTERVAL or result.get("record_count") != RECORDS:
        raise ValueError(f"{site}: result dimensions changed")
    thickness = [finite_number(value, "layer thickness") for value in result["layer_thickness_m"]]
    if len(thickness) != 20 or any(value <= 0 for value in thickness):
        raise ValueError(f"{site}: invalid layer thickness")
    inventory_tolerance = sum(POOL_TOLERANCES.values()) * sum(thickness)
    minimum_tolerance = -max(POOL_TOLERANCES.values())
    records = result.get("records", [])
    if len(records) != RECORDS:
        raise ValueError(f"{site}: expected 480 result records")

    worst_pool = {pool: (-1.0, 0, 0) for pool in POOLS}
    worst_metrics = {
        "respiration": (-1.0, 0, 0),
        "inventory": (-1.0, 0, 0),
        "budget": (-1.0, 0, 0),
        "minimum_pool": (math.inf, 0, 0),
    }
    violations = []
    for expected_step, record in enumerate(records, start=1):
        expected_day = (expected_step - 1) // RECORDS_PER_DAY + 1
        expected_in_day = (expected_step - 1) % RECORDS_PER_DAY + 1
        if (
            record.get("step") != expected_step
            or record.get("day") != expected_day
            or record.get("timestep_in_day") != expected_in_day
            or record.get("time_seconds") != expected_step * INTERVAL
        ):
            raise ValueError(f"{site}: result chronology breaks at step {expected_step}")
        errors = record.get("pool_absolute_error_kgC_m3", {})
        if set(errors) != set(POOLS):
            raise ValueError(f"{site}: pool error keys changed")
        for pool in POOLS:
            value = finite_number(errors[pool], f"{site} {pool} error")
            if value > worst_pool[pool][0]:
                worst_pool[pool] = (value, expected_step, expected_day)
            if value > POOL_TOLERANCES[pool]:
                violations.append(f"{site} {pool} step {expected_step} exceeds tolerance")
        metrics = (
            (
                "respiration",
                "respiration_absolute_error_kgC_m3_s",
                RESPIRATION_TOLERANCE,
            ),
            ("inventory", "inventory_absolute_error_kgC_m2", inventory_tolerance),
            ("budget", "budget_residual_kgC_m2_s", BUDGET_TOLERANCE),
        )
        for key, field, tolerance in metrics:
            value = abs(finite_number(record[field], f"{site} {field}"))
            if value > worst_metrics[key][0]:
                worst_metrics[key] = (value, expected_step, expected_day)
            if value > tolerance:
                violations.append(f"{site} {field} step {expected_step} exceeds tolerance")
        minimum = finite_number(record["minimum_pool_kgC_m3"], f"{site} minimum pool")
        if minimum < worst_metrics["minimum_pool"][0]:
            worst_metrics["minimum_pool"] = (minimum, expected_step, expected_day)
        if minimum < minimum_tolerance:
            violations.append(f"{site} minimum pool step {expected_step} is negative")

    handoffs = result.get("daily_handoffs", [])
    if len(handoffs) != DAYS:
        raise ValueError(f"{site}: expected ten daily handoffs")
    for day, handoff in enumerate(handoffs, start=1):
        step = day * RECORDS_PER_DAY
        if (
            handoff.get("day") != day
            or handoff.get("fortran_step") != step
            or handoff.get("julia_step") != step
            or handoff.get("time_seconds") != step * INTERVAL
        ):
            raise ValueError(f"{site}: day {day} handoff is misaligned")

    checkpoint = result.get("checkpoint_restart", {})
    if (
        checkpoint.get("record") != CHECKPOINT_RECORD
        or checkpoint.get("time_seconds") != CHECKPOINT_RECORD * INTERVAL
        or checkpoint.get("replayed_record_count") != RECORDS - CHECKPOINT_RECORD
        or checkpoint.get("representation")
        != "standard ClimaLand HDF5 FieldVector; transient, not bundled"
    ):
        raise ValueError(f"{site}: checkpoint contract changed")
    if checkpoint.get("exact") is not True:
        violations.append(f"{site} checkpoint restart is not exact")
    restart_error = finite_number(
        checkpoint.get("maximum_state_error", math.nan),
        f"{site} checkpoint restart error",
    )
    if restart_error != 0:
        violations.append(f"{site} checkpoint restart differs from uninterrupted output")
    raw_soil_budget = finite_number(
        result["soil_budget_raw_residual_kgC_m2"],
        f"{site} raw soil budget",
    )
    soil_budget = abs(
        finite_number(
            result["soil_budget_absolute_error_kgC_m2"],
            f"{site} soil budget",
        )
    )
    if soil_budget != abs(raw_soil_budget):
        raise ValueError(f"{site}: raw soil budget fields disagree")
    numerical_adjustment = finite_number(
        result["cumulative_numerical_transport_adjustment_kgC_m2"],
        f"{site} cumulative numerical transport adjustment",
    )
    reconciled_soil_budget = abs(
        finite_number(
            result["soil_budget_reconciled_absolute_error_kgC_m2"],
            f"{site} reconciled soil budget",
        )
    )
    if reconciled_soil_budget != abs(raw_soil_budget + numerical_adjustment):
        raise ValueError(f"{site}: reconciled soil budget fields disagree")
    if reconciled_soil_budget > SOIL_BUDGET_TOLERANCE:
        violations.append(f"{site} reconciled soil budget exceeds tolerance")

    pool_rows = [
        {
            "site": site,
            "pool": pool,
            "absolute_error_kgC_m3": worst_pool[pool][0],
            "tolerance_kgC_m3": POOL_TOLERANCES[pool],
            "step": worst_pool[pool][1],
            "day": worst_pool[pool][2],
        }
        for pool in POOLS
    ]
    site_summary = {
        "site": site,
        "worst_respiration": metric_row(worst_metrics["respiration"], RESPIRATION_TOLERANCE),
        "worst_inventory": metric_row(worst_metrics["inventory"], inventory_tolerance),
        "worst_budget": metric_row(worst_metrics["budget"], BUDGET_TOLERANCE),
        "minimum_pool": metric_row(worst_metrics["minimum_pool"], minimum_tolerance),
        "soil_budget_absolute_error_kgC_m2": soil_budget,
        "soil_budget_raw_residual_kgC_m2": raw_soil_budget,
        "cumulative_numerical_transport_adjustment_kgC_m2": numerical_adjustment,
        "soil_budget_reconciled_absolute_error_kgC_m2": reconciled_soil_budget,
        "checkpoint_record": CHECKPOINT_RECORD,
        "checkpoint_restart_exact": checkpoint.get("exact") is True and restart_error == 0,
    }
    return pool_rows, site_summary, violations


def metric_row(metric, tolerance):
    return {
        "value": metric[0],
        "tolerance": tolerance,
        "step": metric[1],
        "day": metric[2],
    }


def calculate_report(root):
    driver_path, _ = validate_driver_manifest(root)
    result_path, result_manifest, results = validate_result_manifest(root, driver_path)
    pool_rows = []
    site_summaries = []
    violations = []
    for result in results:
        site_pool, site_summary, site_violations = evaluate_site(result)
        pool_rows.extend(site_pool)
        site_summaries.append(site_summary)
        violations.extend(site_violations)
    return {
        "schema": REPORT_SCHEMA,
        "issue": 88,
        "accepted": not violations,
        "interval_seconds": INTERVAL,
        "day_count": DAYS,
        "record_count": RECORDS,
        "records_per_day": RECORDS_PER_DAY,
        "site_order": list(SITES),
        "driver_manifest": DRIVER_MANIFEST,
        "driver_manifest_sha256": sha256(driver_path),
        "result_manifest": RESULT_MANIFEST,
        "result_manifest_sha256": sha256(result_path),
        "source_two_day_report": result_manifest["source_two_day_report"],
        "source_two_day_report_sha256": result_manifest[
            "source_two_day_report_sha256"
        ],
        "tolerance_source": TOLERANCE_SOURCE,
        "pool_absolute_tolerance_kgC_m3": POOL_TOLERANCES,
        "respiration_absolute_tolerance_kgC_m3_s": RESPIRATION_TOLERANCE,
        "minimum_pool_tolerance_kgC_m3": -max(POOL_TOLERANCES.values()),
        "maximum_budget_residual_tolerance_kgC_m2_s": BUDGET_TOLERANCE,
        "soil_budget_absolute_tolerance_kgC_m2": SOIL_BUDGET_TOLERANCE,
        "checkpoint_record": CHECKPOINT_RECORD,
        "worst_pool_error": pool_rows,
        "site_summary": site_summaries,
        "violations": violations,
    }


def write_report(root):
    report = calculate_report(root)
    path = os.path.join(root, REPORT_FILE)
    with open(path, "w", encoding="ascii", newline="\n") as stream:
        json.dump(report, stream, indent=2, sort_keys=True)
        stream.write("\n")
    return path, report


def validate_gate(root):
    path = os.path.join(root, REPORT_FILE)
    if not os.path.isfile(path):
        raise ValueError("ten-day acceptance report is missing")
    recorded = load_json(path)
    calculated = calculate_report(root)
    if recorded != calculated:
        raise ValueError("ten-day acceptance report is stale or inconsistent")
    if recorded.get("accepted") is not True or recorded.get("violations"):
        raise ValueError("ten-day gate did not pass")
    return recorded


def main():
    parser = argparse.ArgumentParser()
    subparsers = parser.add_subparsers(dest="command", required=True)
    evaluate_parser = subparsers.add_parser("evaluate")
    evaluate_parser.add_argument("bundle")
    validate_parser = subparsers.add_parser("validate")
    validate_parser.add_argument("bundle")
    args = parser.parse_args()
    try:
        if args.command == "evaluate":
            path, report = write_report(args.bundle)
            print(path)
            if not report["accepted"]:
                for violation in report["violations"]:
                    print(f"FAIL: {violation}", file=sys.stderr)
                return 1
        else:
            validate_gate(args.bundle)
            print("ten-day CASA-CLM5BGC gate accepted")
    except (KeyError, OSError, ValueError, tomllib.TOMLDecodeError) as error:
        print(f"ten-day gate failed closed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
