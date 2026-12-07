#!/usr/bin/env python3
"""Reduce completed CASA-forced CESM runs into ten-day or annual contracts."""

import argparse
import glob
import hashlib
import importlib.util
import json
import os
import shutil
import sys
import tomllib

import netCDF4 as nc


HERE = os.path.dirname(os.path.abspath(__file__))
REFERENCE = os.path.dirname(HERE)
SCRIPTS = os.path.join(REFERENCE, "scripts")
sys.path.insert(0, SCRIPTS)

import extract_bgc_columns as extraction  # noqa: E402
from stage_forcing import read_tape, validate_manifest_contract  # noqa: E402


SITES = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)
INTERVAL = 1800
RECORDS_PER_DAY = 48
TEN_DAY_SCHEMA = "climaland-casa-clm5bgc-ten-day-fortran-source-v1"
ANNUAL_SCHEMA = "climaland-casa-clm5bgc-hybrid-annual-input-v1"
CLM_POOLS = ("LITR1", "LITR2", "LITR3", "CWD", "SOIL1", "SOIL2", "SOIL3")
DRIVING_FIELDS = (
    "RAIN",
    "SNOW",
    "TBOT",
    "QBOT",
    "WIND",
    "FSDS",
    "FLDS",
    "PBOT",
)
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
IDENTITY_FIELDS = (
    "time",
    "time_bounds",
    "mcdate",
    "mcsec",
    "nstep",
    "cols1d_ixy",
    "cols1d_jxy",
    "cols1d_itype_lunit",
    "cols1d_wtgcell",
)


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def write_json(path, value):
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    temporary = path + ".tmp"
    with open(temporary, "w", encoding="ascii", newline="\n") as stream:
        json.dump(value, stream, indent=2, sort_keys=True)
        stream.write("\n")
    os.replace(temporary, path)


def selected_fields():
    fields = set(IDENTITY_FIELDS + DRIVING_FIELDS + DRIVER_FIELDS)
    for pool in CLM_POOLS:
        fields.add(pool + "C_vr")
        fields.add(pool + "C_EXT_TRANSP_vr")
        fields.add(pool + "C_EXT_DIRECT_vr")
    return fields


def daily_histories(rundir, case, days):
    pattern = os.path.join(os.path.abspath(rundir), f"{case}.clm2.h0.*.nc")
    paths = sorted(glob.glob(pattern))
    if len(paths) != days:
        raise ValueError(f"expected {days} daily h0 files, found {len(paths)}")
    for day, path in enumerate(paths):
        with nc.Dataset(path) as dataset:
            if "time" not in dataset.dimensions:
                raise ValueError(f"day {day}: history time dimension is absent")
            if len(dataset.dimensions["time"]) != RECORDS_PER_DAY:
                raise ValueError(f"day {day}: history does not contain 48 records")
    return paths


def load_sites(path):
    with open(path, encoding="utf-8") as stream:
        sites = json.load(stream).get("sites", {})
    if tuple(sites) != SITES:
        raise ValueError("site map is absent or not in canonical order")
    return sites


def copy_casa_bundle(manifest_path, output_root, required_records):
    manifest_path = os.path.abspath(manifest_path)
    with open(manifest_path, "rb") as stream:
        manifest = tomllib.load(stream)
    records = validate_manifest_contract(manifest)
    input_root = os.path.join(output_root, "input")
    os.makedirs(input_root, exist_ok=True)
    destination = os.path.join(input_root, os.path.basename(manifest_path))
    shutil.copyfile(manifest_path, destination)
    source_root = os.path.dirname(manifest_path)
    for record in records:
        source = os.path.abspath(os.path.join(source_root, record["tape"]))
        if sha256(source) != str(record.get("sha256", "")).lower():
            raise ValueError(f"{record['id']}: CASA tape checksum mismatch")
        time, _ = read_tape(
            source,
            record,
            manifest,
            str(record["sha256"]).lower(),
            float(manifest.get("interval_seconds", 0)),
        )
        if len(time) < required_records:
            raise ValueError(
                f"{record['id']}: CASA tape does not cover {required_records} records"
            )
        target = os.path.abspath(os.path.join(input_root, record["tape"]))
        if os.path.commonpath((input_root, target)) != input_root:
            raise ValueError("CASA tape path escapes the bundle")
        os.makedirs(os.path.dirname(target), exist_ok=True)
        shutil.copyfile(source, target)
    return destination, manifest


def verify_forcing_provenance(path, manifest_path, restart_sha):
    with open(path, encoding="utf-8") as stream:
        provenance = json.load(stream)
    if provenance.get("source_manifest_sha256") != sha256(manifest_path):
        raise ValueError("forcing provenance points to a different CASA manifest")
    if provenance.get("restart_sha256") != restart_sha:
        raise ValueError("forcing provenance points to a different CLM restart")
    return provenance


def reduce_histories(histories, sites, output_root, naming):
    columns = os.path.join(output_root, "columns")
    os.makedirs(columns, exist_ok=True)
    entries = []
    for site in SITES:
        metadata = sites[site]
        for day, source in enumerate(histories):
            filename = naming(site, day)
            destination = os.path.join(columns, filename)
            extraction.extract(
                source,
                destination,
                metadata["j"],
                metadata["i"],
                f"CASA-forced natural column for {site}, day {day + 1}",
                natural_column_only=True,
                selected=selected_fields(),
            )
            entries.append(
                {
                    "site": site,
                    "day_index": day,
                    "path": os.path.relpath(destination, output_root),
                    "sha256": sha256(destination),
                    "record_count": RECORDS_PER_DAY,
                    "layer_count": 20,
                    "column_count": 1,
                }
            )
    return entries


def reference_provenance(
    case, rundir, histories, forcing_sha, restart_sha, days, execution_lineage=None
):
    provenance = {
        "schema": "climaland-casa-forced-cesm-reference-run-v1",
        "case": case,
        "run_directory": os.path.abspath(rundir),
        "day_count": days,
        "interval_seconds": INTERVAL,
        "history_files": [os.path.basename(path) for path in histories],
        "forcing_provenance_sha256": forcing_sha,
        "accepted_restart_sha256": restart_sha,
        "boundary": "CASA transported input; direct input identically zero",
    }
    if execution_lineage is not None:
        provenance["execution_lineage"] = execution_lineage
    return provenance


def package_ten_day(args, histories, sites, restart_sha):
    output = os.path.abspath(args.output)
    os.makedirs(output, exist_ok=True)
    casa_copy, _ = copy_casa_bundle(args.casa_manifest, output, 10 * RECORDS_PER_DAY)
    provenance = verify_forcing_provenance(
        args.forcing_provenance, args.casa_manifest, restart_sha
    )
    forcing_copy = os.path.join(output, "casa_litter_forcing_provenance.json")
    shutil.copyfile(args.forcing_provenance, forcing_copy)
    entries = reduce_histories(
        histories,
        sites,
        output,
        lambda site, day: f"{site}.day{day + 1:02d}.nc",
    )
    source = {
        "schema": TEN_DAY_SCHEMA,
        "interval_seconds": INTERVAL,
        "day_count": 10,
        "record_count": 10 * RECORDS_PER_DAY,
        "records_per_day": RECORDS_PER_DAY,
        "site_order": list(SITES),
        "restart_source": provenance.get("restart", os.path.basename(args.restart)),
        "restart_sha256": restart_sha,
        "forcing_provenance": {
            "path": os.path.basename(forcing_copy),
            "sha256": sha256(forcing_copy),
        },
        "casa_manifest": {
            "path": os.path.relpath(casa_copy, output),
            "sha256": sha256(casa_copy),
        },
        "files": [
            {
                **{key: value for key, value in entry.items() if key != "day_index"},
                "day": entry["day_index"] + 1,
            }
            for entry in entries
        ],
    }
    path = os.path.join(output, "ten_day_fortran_source_manifest.json")
    write_json(path, source)
    return path


def load_module(name, path):
    specification = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(specification)
    specification.loader.exec_module(module)
    return module


def package_annual(args, histories, sites, restart_sha):
    output = os.path.abspath(args.output)
    os.makedirs(output, exist_ok=True)
    annual = load_module(
        "casa_hybrid_annual_validator",
        os.path.join(REFERENCE, "casa_hybrid_annual", "validate_inputs.py"),
    )
    gate = load_module(
        "casa_hybrid_ten_day_gate",
        os.path.join(REFERENCE, "casa_hybrid_ten_day_gate", "ten_day_gate.py"),
    )
    gate_report = gate.validate_gate(args.gate)
    with open(args.run_lineage, encoding="ascii") as stream:
        execution_lineage = json.load(stream)
    annual.validate_execution_lineage(
        {"execution_lineage": execution_lineage}
    )
    gate_path = os.path.join(args.gate, gate.REPORT_FILE)
    gate_driver = gate.load_json(os.path.join(args.gate, gate.DRIVER_MANIFEST))
    if gate_driver.get("restart_sha256") != restart_sha:
        raise ValueError("annual restart differs from the accepted ten-day gate")
    casa_provenance = annual.validate_tapes(args.casa_manifest)
    verify_forcing_provenance(args.forcing_provenance, args.casa_manifest, restart_sha)
    forcing_copy = os.path.join(output, "casa_litter_forcing_provenance.json")
    shutil.copyfile(args.forcing_provenance, forcing_copy)
    entries = reduce_histories(
        histories,
        sites,
        output,
        lambda site, day: f"clm5bgcref_{site}.h1.{day:03d}.nc",
    )
    run_provenance = reference_provenance(
        args.case,
        args.rundir,
        histories,
        sha256(forcing_copy),
        restart_sha,
        365,
        execution_lineage,
    )
    run_path = os.path.join(output, "reference_run_provenance.json")
    write_json(run_path, run_provenance)
    manifest = {
        "schema": ANNUAL_SCHEMA,
        "calendar": "365_day",
        "interval_seconds": INTERVAL,
        "day_count": 365,
        "record_count": 365 * RECORDS_PER_DAY,
        "records_per_day": RECORDS_PER_DAY,
        "site_order": list(SITES),
        "accepted_ten_day_gate_report_sha256": sha256(gate_path),
        "accepted_restart_sha256": restart_sha,
        "litter_manifest_sha256": sha256(args.casa_manifest),
        "forcing_provenance_source": os.path.basename(forcing_copy),
        "forcing_provenance_sha256": sha256(forcing_copy),
        "reference_run_provenance": {
            "source": os.path.basename(run_path),
            "sha256": sha256(run_path),
        },
        "independent_casa_source": args.independent_casa_source,
        "history_files": entries,
    }
    if casa_provenance["scope"] == "shared":
        manifest["casa_initial_checkpoint_sha256"] = casa_provenance["site"][
            SITES[0]
        ]["initial_checkpoint"]["sha256"]
    else:
        manifest["casa_site_provenance"] = [
            {"site": site, **casa_provenance["site"][site]} for site in SITES
        ]
    path = os.path.join(output, "annual_manifest.json")
    write_json(path, manifest)
    annual.validate_annual_manifest(
        output, gate_path, restart_sha, casa_provenance, args.casa_manifest
    )
    annual.validate_history_bundle(output, manifest)
    if not gate_report.get("accepted"):
        raise ValueError("ten-day gate did not pass")
    return path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("ten-day", "annual"))
    parser.add_argument("--rundir", required=True)
    parser.add_argument("--case", required=True)
    parser.add_argument("--casa-manifest", required=True)
    parser.add_argument("--forcing-provenance", required=True)
    parser.add_argument("--restart", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--sites", default=os.path.join(HERE, "sites.json"))
    parser.add_argument("--gate")
    parser.add_argument("--run-lineage")
    parser.add_argument(
        "--independent-casa-source",
        default="validated site-scoped pre-historical CASA checkpoints",
    )
    args = parser.parse_args()
    try:
        days = 10 if args.mode == "ten-day" else 365
        if args.mode == "annual" and (not args.gate or not args.run_lineage):
            parser.error("annual mode requires --gate and --run-lineage")
        restart_sha = sha256(args.restart)
        histories = daily_histories(args.rundir, args.case, days)
        sites = load_sites(args.sites)
        if args.mode == "ten-day":
            path = package_ten_day(args, histories, sites, restart_sha)
        else:
            path = package_annual(args, histories, sites, restart_sha)
        print(path)
    except (KeyError, OSError, ValueError, json.JSONDecodeError) as error:
        print(f"forced reference packaging failed closed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
