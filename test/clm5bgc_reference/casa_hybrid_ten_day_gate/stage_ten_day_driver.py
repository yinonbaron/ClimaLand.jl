#!/usr/bin/env python3
"""Stage verified ten-day Fortran columns into the issue-88 driver contract."""

import argparse
import hashlib
import json
import os
import shutil
import sys

import netCDF4 as nc
import numpy as np

try:
    import tomllib
except ModuleNotFoundError:
    import tomli as tomllib

from ten_day_gate import (
    CLM_POOLS,
    DAYS,
    DRIVER_FIELDS,
    DRIVER_MANIFEST,
    DRIVER_SCHEMA,
    INTERVAL,
    RECORDS,
    RECORDS_PER_DAY,
    SITES,
    validate_driver_manifest,
)

SOURCE_SCHEMA = "climaland-casa-clm5bgc-ten-day-fortran-source-v1"
SHA256_PATTERN = __import__("re").compile(r"^[0-9a-f]{64}$")
COPY_VARIABLES = (
    "cols1d_ixy",
    "cols1d_jxy",
    "cols1d_itype_lunit",
    *DRIVER_FIELDS,
    *(
        f"{pool}{suffix}"
        for pool in CLM_POOLS
        for suffix in ("C_vr", "C_EXT_TRANSP_vr", "C_EXT_DIRECT_vr")
    ),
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


def write_json(path, value):
    temporary = path + ".tmp"
    with open(temporary, "w", encoding="ascii", newline="\n") as stream:
        json.dump(value, stream, indent=2, sort_keys=True)
        stream.write("\n")
    os.replace(temporary, path)


def require_sha(value, label):
    value = str(value).lower()
    if not SHA256_PATTERN.fullmatch(value):
        raise ValueError(f"invalid {label} SHA-256")
    return value


def resolve(root, record, label):
    if not isinstance(record, dict) or not str(record.get("path", "")).strip():
        raise ValueError(f"{label} path is absent")
    path = os.path.abspath(os.path.join(root, record["path"]))
    if os.path.commonpath((root, path)) != root:
        raise ValueError(f"{label} path escapes the source bundle")
    expected = require_sha(record.get("sha256"), label)
    if sha256(path) != expected:
        raise ValueError(f"{label} checksum mismatch")
    return path, expected


def canonical(variable, dimensions):
    actual = variable.dimensions
    if set(actual) != set(dimensions) or len(actual) != len(dimensions):
        raise ValueError(
            f"{variable.name} dimensions are {actual}, expected {dimensions}"
        )
    permutation = tuple(actual.index(name) for name in dimensions)
    return np.transpose(np.asarray(variable[:]), permutation)


def validate_source_clock(dataset, site, day):
    expected = np.arange(
        (day - 1) * RECORDS_PER_DAY + 1,
        day * RECORDS_PER_DAY + 1,
        dtype=np.float64,
    ) * INTERVAL
    if "gate_time_seconds" in dataset.variables:
        actual = np.asarray(dataset.variables["gate_time_seconds"][:])
        if not np.array_equal(actual, expected):
            raise ValueError(f"{site} day {day}: source gate clock is not contiguous")
        return
    if "time" not in dataset.variables:
        raise ValueError(f"{site} day {day}: source clock is absent")
    variable = dataset.variables["time"]
    units = getattr(variable, "units", None)
    calendar = getattr(variable, "calendar", None)
    if not units or calendar not in ("noleap", "365_day"):
        raise ValueError(f"{site} day {day}: source clock is not explicit no-leap time")
    dates = nc.num2date(
        variable[:], units, calendar=calendar, only_use_cftime_datetimes=True
    )
    origin = nc.num2date(0, "seconds since 0021-01-01", calendar="noleap")
    actual = np.asarray([(date - origin).total_seconds() for date in dates])
    if not np.array_equal(actual, expected):
        raise ValueError(f"{site} day {day}: source clock is not contiguous")


def read_tapes(manifest_path):
    with open(manifest_path, "rb") as stream:
        manifest = tomllib.load(stream)
    if [record.get("id") for record in manifest.get("site", [])] != list(SITES):
        raise ValueError("CASA tape sites are not in canonical order")
    root = os.path.dirname(os.path.abspath(manifest_path))
    tapes = {}
    for record in manifest["site"]:
        path = os.path.abspath(os.path.join(root, record["tape"]))
        if sha256(path) != require_sha(record.get("sha256"), "CASA tape"):
            raise ValueError(f"{record['id']}: CASA tape checksum mismatch")
        with nc.Dataset(path) as dataset:
            values = canonical(
                dataset.variables["transported_carbon_input"],
                ("layer", "pool", "time"),
            )
            if values.shape[:2] != (20, 7) or values.shape[2] < RECORDS:
                raise ValueError(f"{record['id']}: CASA tape is shorter than ten days")
            tapes[record["id"]] = values[:, :, :RECORDS]
    return tapes


def verify_forcing_provenance(path, casa_manifest_path, casa_manifest_sha, restart_sha):
    provenance = load_json(path)
    if provenance.get("source_manifest_sha256") != casa_manifest_sha:
        raise ValueError("forcing provenance points to a different CASA manifest")
    if provenance.get("restart_sha256") != restart_sha:
        raise ValueError("forcing provenance points to a different CLM restart")
    tape_records = provenance.get("tapes", [])
    with open(casa_manifest_path, "rb") as stream:
        manifest = tomllib.load(stream)
    expected = [(record["id"], record["sha256"]) for record in manifest["site"]]
    actual = [(record.get("site"), record.get("sha256")) for record in tape_records]
    if actual != expected:
        raise ValueError("forcing provenance tape checksums differ from the CASA manifest")


def stage_daily_file(source, destination, site, day, expected_transport):
    os.makedirs(os.path.dirname(destination), exist_ok=True)
    with nc.Dataset(source) as source_data, nc.Dataset(destination, "w") as output:
        validate_source_clock(source_data, site, day)
        missing = set(COPY_VARIABLES) - set(source_data.variables)
        if missing:
            raise ValueError(f"{site} day {day}: missing fields: {', '.join(sorted(missing))}")
        for name in COPY_VARIABLES:
            variable = source_data.variables[name]
            for dimension in variable.dimensions:
                if dimension not in output.dimensions:
                    output.createDimension(dimension, len(source_data.dimensions[dimension]))
            copied = output.createVariable(name, variable.dtype, variable.dimensions)
            copied[:] = variable[:]
        if "time" not in output.dimensions:
            output.createDimension("time", RECORDS_PER_DAY)
        if "bounds" not in output.dimensions:
            output.createDimension("bounds", 2)
        first = (day - 1) * RECORDS_PER_DAY + 1
        steps = np.arange(first, first + RECORDS_PER_DAY, dtype=np.int32)
        times = steps.astype(np.float64) * INTERVAL
        output.createVariable("gate_step", "i4", ("time",))[:] = steps
        output.createVariable("gate_time_seconds", "f8", ("time",))[:] = times
        output.createVariable("time_bounds_seconds", "f8", ("time", "bounds"))[:] = (
            np.column_stack((times - INTERVAL, times))
        )
        output.site_id = site
        output.day_index = day

        selection = slice((day - 1) * RECORDS_PER_DAY, day * RECORDS_PER_DAY)
        for pool, name in enumerate(CLM_POOLS):
            actual = canonical(
                source_data.variables[f"{name}C_EXT_TRANSP_vr"],
                ("time", "levsoi", "column"),
            )[:, :, 0].T / 1000
            target = expected_transport[:, pool, selection]
            tolerance = 64 * np.finfo(np.float64).eps * np.maximum(abs(target), 1e-300)
            if actual.shape != target.shape or not np.all(abs(actual - target) <= tolerance):
                raise ValueError(f"{site} day {day}: transported input differs from the CASA tape")


def stage_bundle(source_manifest_path, output_root):
    source_manifest_path = os.path.abspath(source_manifest_path)
    source_root = os.path.dirname(source_manifest_path)
    source = load_json(source_manifest_path)
    expected_header = {
        "schema": SOURCE_SCHEMA,
        "interval_seconds": INTERVAL,
        "day_count": DAYS,
        "record_count": RECORDS,
        "records_per_day": RECORDS_PER_DAY,
        "site_order": list(SITES),
    }
    for key, value in expected_header.items():
        if source.get(key) != value:
            raise ValueError(f"source manifest {key} does not match the ten-day contract")
    restart_sha = require_sha(source.get("restart_sha256"), "accepted restart")
    if not str(source.get("restart_source", "")).strip():
        raise ValueError("accepted restart source is absent")
    forcing_path, forcing_sha = resolve(
        source_root, source.get("forcing_provenance"), "forcing provenance"
    )
    casa_path, casa_sha = resolve(
        source_root, source.get("casa_manifest"), "CASA manifest"
    )
    verify_forcing_provenance(
        forcing_path, casa_path, casa_sha, restart_sha
    )
    tapes = read_tapes(casa_path)
    entries = source.get("files", [])
    identities = [(record.get("site"), record.get("day")) for record in entries]
    expected_identities = [
        (site, day) for site in SITES for day in range(1, DAYS + 1)
    ]
    if identities != expected_identities:
        raise ValueError("source files are absent or not in canonical site/day order")

    output_root = os.path.abspath(output_root)
    os.makedirs(os.path.join(output_root, "driver"), exist_ok=True)
    bundled_provenance = os.path.join(output_root, "casa_litter_forcing_provenance.json")
    shutil.copyfile(forcing_path, bundled_provenance)
    bundled_source = os.path.join(output_root, "ten_day_fortran_source_manifest.json")
    shutil.copyfile(source_manifest_path, bundled_source)
    files = []
    for record in entries:
        source_path, _ = resolve(source_root, record, "Fortran daily column")
        site = record["site"]
        day = record["day"]
        relative = os.path.join("driver", f"{site}.day{day:02d}.nc")
        destination = os.path.join(output_root, relative)
        stage_daily_file(source_path, destination, site, day, tapes[site])
        files.append(
            {
                "site": site,
                "day": day,
                "path": relative,
                "sha256": sha256(destination),
                "record_count": RECORDS_PER_DAY,
                "layer_count": 20,
                "column_count": 1,
            }
        )
    manifest = {
        "schema": DRIVER_SCHEMA,
        "issue": 88,
        "interval_seconds": INTERVAL,
        "day_count": DAYS,
        "record_count": RECORDS,
        "records_per_day": RECORDS_PER_DAY,
        "site_order": list(SITES),
        "restart_source": source["restart_source"],
        "restart_sha256": restart_sha,
        "forcing_provenance": os.path.basename(bundled_provenance),
        "forcing_provenance_sha256": sha256(bundled_provenance),
        "source_fortran_manifest": os.path.basename(bundled_source),
        "source_fortran_manifest_sha256": sha256(bundled_source),
        "casa_manifest_source": source["casa_manifest"]["path"],
        "casa_manifest_sha256": casa_sha,
        "files": files,
    }
    output_path = os.path.join(output_root, DRIVER_MANIFEST)
    write_json(output_path, manifest)
    validate_driver_manifest(output_root)
    return output_path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-manifest", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    try:
        print(stage_bundle(args.source_manifest, args.output))
    except (KeyError, OSError, ValueError, json.JSONDecodeError) as error:
        print(f"ten-day driver staging failed closed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
