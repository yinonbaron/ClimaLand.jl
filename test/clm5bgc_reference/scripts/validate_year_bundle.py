#!/usr/bin/env python
"""Validate a complete multi-site, daily CLM5BGC reduced bundle.

The checks here are intentionally structural rather than scientific. They make
sure a chunked reference run produced one usable, contiguous carbon-parity
trajectory per site and that the files still match their recorded checksums.

The default contract is one no-leap year beginning at 0021-01-01. Shorter
bundles can be checked with ``--days``, for example::

    validate_year_bundle.py --bundle /path/to/bundle --days 10

Both ``BUNDLE/columns`` and a flat ``BUNDLE`` containing the daily files are
accepted. Existing text manifests and postprocessing JSON manifests are
recognized automatically.
"""

import argparse
import hashlib
import json
import os
import re
import sys

import cftime
import netCDF4 as nc
import numpy as np


SITES = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)
POOLS = ("LITR1", "LITR2", "LITR3", "CWD", "SOIL1", "SOIL2", "SOIL3")
DAILY_PATTERN = re.compile(r"^clm5bgcref_(.+)\.h1\.(\d{3})\.nc$")
SHA256_PATTERN = re.compile(r"^[0-9a-fA-F]{64}$")

REQUIRED_DIMENSIONS = {
    "time": 48,
    "hist_interval": 2,
    "levsoi": 20,
    "levdcmp": 21,
    "levgrnd": 20,
}
VARIABLE_DIMENSIONS = {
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
    "SOM_DIFFUS_COEF": ("time", "levdcmp", "column"),
    "HR_vr": ("time", "levsoi", "column"),
}
for _pool in POOLS:
    for _suffix in ("C_vr", "C_EXT_TRANSP_vr", "C_EXT_DIRECT_vr"):
        VARIABLE_DIMENSIONS[_pool + _suffix] = ("time", "levsoi", "column")

LAYER_COUNTS = {
    "TSOI": 20,
    "SOILPSI": 20,
    "O_SCALAR": 20,
    "FPI_vr": 20,
    "SOM_DIFFUS_COEF": 21,
    "HR_vr": 20,
}
for _pool in POOLS:
    for _suffix in ("C_vr", "C_EXT_TRANSP_vr", "C_EXT_DIRECT_vr"):
        LAYER_COUNTS[_pool + _suffix] = 20


class Report:
    def __init__(self):
        self.errors = []
        self.warnings = []

    def error(self, message):
        self.errors.append(message)

    def warning(self, message):
        self.warnings.append(message)


def parse_start_date(value):
    try:
        year, month, day = (int(part) for part in value.split("-"))
        return cftime.DatetimeNoLeap(year, month, day)
    except (TypeError, ValueError):
        raise argparse.ArgumentTypeError("start date must be YYYY-MM-DD")


def daily_files(columns_dir, sites, days, report):
    found = {site: {} for site in sites}
    for name in os.listdir(columns_dir):
        if not (name.startswith("clm5bgcref_") and ".h1." in name):
            continue
        match = DAILY_PATTERN.fullmatch(name)
        if match is None:
            report.error(f"malformed daily filename: {name}")
            continue
        site, index_string = match.groups()
        if site not in found:
            report.error(f"unexpected site in daily filename: {name}")
            continue
        index = int(index_string)
        if index in found[site]:
            report.error(f"duplicate day {index:03d} for {site}")
        found[site][index] = os.path.join(columns_dir, name)

    expected = set(range(days))
    for site in sites:
        actual = set(found[site])
        missing = sorted(expected - actual)
        extra = sorted(actual - expected)
        if missing:
            report.error(f"{site}: missing day indices {format_indices(missing)}")
        if extra:
            report.error(f"{site}: unexpected day indices {format_indices(extra)}")
    return found


def format_indices(indices, limit=12):
    text = ", ".join(f"{index:03d}" for index in indices[:limit])
    if len(indices) > limit:
        text += f", ... ({len(indices)} total)"
    return text


def normalize_manifest_path(path, bundle):
    path = os.path.normpath(str(path))
    if os.path.isabs(path):
        try:
            path = os.path.relpath(path, bundle)
        except ValueError:
            pass
    while path.startswith("./"):
        path = path[2:]
    return path


def parse_text_manifest(path, bundle):
    entries = {}
    with open(path, encoding="utf-8") as stream:
        for line in stream:
            fields = line.split()
            if len(fields) >= 2 and SHA256_PATTERN.fullmatch(fields[0]):
                entries[normalize_manifest_path(fields[-1], bundle)] = fields[0].lower()
    return entries


def parse_json_manifest(path, bundle):
    with open(path, encoding="utf-8") as stream:
        document = json.load(stream)
    entries = {}
    path_keys = ("path", "file", "filename", "relative_path", "output")
    checksum_keys = ("sha256", "checksum", "digest")

    days = document.get("days", {}) if isinstance(document, dict) else {}
    if isinstance(days, dict):
        for day_key, record in days.items():
            if not isinstance(record, dict):
                continue
            day_index = int(record.get("day_index", day_key))
            outputs = record.get("outputs", {})
            if not isinstance(outputs, dict):
                continue
            for site, metadata in outputs.items():
                if not isinstance(metadata, dict):
                    continue
                checksum = metadata.get("sha256", "")
                checksum = checksum.lower() if isinstance(checksum, str) else ""
                if SHA256_PATTERN.fullmatch(checksum):
                    filename = f"clm5bgcref_{site}.h1.{day_index:03d}.nc"
                    entries[os.path.join("columns", filename)] = checksum

    def visit(value):
        if isinstance(value, list):
            for item in value:
                visit(item)
            return
        if not isinstance(value, dict):
            return

        record_path = next((value[key] for key in path_keys if key in value), None)
        checksum = next((value[key] for key in checksum_keys if key in value), None)
        if record_path is not None and isinstance(checksum, str):
            checksum = checksum.removeprefix("sha256:").lower()
            if SHA256_PATTERN.fullmatch(checksum):
                entries[normalize_manifest_path(record_path, bundle)] = checksum

        for key, item in value.items():
            if isinstance(item, str):
                checksum = item.removeprefix("sha256:").lower()
                if SHA256_PATTERN.fullmatch(checksum):
                    entries[normalize_manifest_path(key, bundle)] = checksum
            elif isinstance(item, dict):
                checksum = next(
                    (item[name] for name in checksum_keys if name in item), None
                )
                if isinstance(checksum, str):
                    checksum = checksum.removeprefix("sha256:").lower()
                    if SHA256_PATTERN.fullmatch(checksum):
                        entries[normalize_manifest_path(key, bundle)] = checksum
                visit(item)
            elif isinstance(item, list):
                visit(item)
    visit(document)
    return entries


def find_manifest(bundle, requested):
    if requested == "none":
        return None
    if requested != "auto":
        return requested if os.path.isabs(requested) else os.path.join(bundle, requested)
    candidates = (
        "MANIFEST.txt",
        "manifest.json",
        "MANIFEST.json",
        "annual_manifest.json",
        "state.json",
    )
    return next(
        (os.path.join(bundle, name) for name in candidates
         if os.path.isfile(os.path.join(bundle, name))),
        None,
    )


def load_manifest(bundle, requested, report):
    path = find_manifest(bundle, requested)
    if path is None:
        if requested != "none":
            report.error("no checksum manifest found")
        return None, {}
    if not os.path.isfile(path):
        report.error(f"checksum manifest does not exist: {path}")
        return path, {}
    try:
        if path.lower().endswith(".json"):
            entries = parse_json_manifest(path, bundle)
        else:
            entries = parse_text_manifest(path, bundle)
    except (OSError, ValueError, json.JSONDecodeError) as error:
        report.error(f"cannot read checksum manifest {path}: {error}")
        return path, {}
    if not entries:
        report.error(f"checksum manifest has no recognized SHA-256 entries: {path}")
    return path, entries


def manifest_checksum(entries, path, bundle, columns_dir):
    relative_to_bundle = normalize_manifest_path(os.path.relpath(path, bundle), bundle)
    relative_to_columns = normalize_manifest_path(
        os.path.relpath(path, columns_dir), bundle
    )
    for key in (relative_to_bundle, relative_to_columns, os.path.basename(path)):
        if key in entries:
            return entries[key]
    return None


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for block in iter(lambda: stream.read(8 * 1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def unmasked_finite(value):
    array = np.ma.asarray(value)
    return not np.ma.getmaskarray(array).any() and np.isfinite(np.asarray(array)).all()


def expected_clock(start, day_index, dtime, units, calendar):
    records = int(round(86400 / dtime))
    start_number = nc.date2num(start, units=units, calendar=calendar)
    left = start_number + day_index + np.arange(records) * dtime / 86400
    right = left + dtime / 86400
    dates = nc.num2date(
        right,
        units=units,
        calendar=calendar,
        only_use_cftime_datetimes=True,
    )
    mcdate = np.asarray(
        [date.year * 10000 + date.month * 100 + date.day for date in dates],
        dtype=np.int64,
    )
    mcsec = np.asarray(
        [date.hour * 3600 + date.minute * 60 + date.second for date in dates],
        dtype=np.int64,
    )
    return left, right, mcdate, mcsec


def site_metadata(bundle, requested, sites, report):
    if requested:
        path = requested if os.path.isabs(requested) else os.path.join(bundle, requested)
    else:
        path = os.path.join(bundle, "sites.json")
    if not os.path.isfile(path):
        report.warning(f"site index metadata not found: {path}")
        return {}
    try:
        with open(path, encoding="utf-8") as stream:
            metadata = json.load(stream)["sites"]
    except (OSError, ValueError, KeyError, json.JSONDecodeError) as error:
        report.error(f"cannot read site metadata {path}: {error}")
        return {}
    missing = [site for site in sites if site not in metadata]
    if missing:
        report.error(f"site metadata is missing: {', '.join(missing)}")
    return metadata


def check_file(
    path,
    site,
    day_index,
    start,
    dtime,
    metadata,
    previous_step,
    master_clock,
    report,
):
    label = f"{site} day {day_index:03d}"
    try:
        dataset = nc.Dataset(path)
    except (OSError, RuntimeError) as error:
        report.error(f"{label}: cannot open {os.path.basename(path)}: {error}")
        return previous_step, None, None

    with dataset:
        for name, minimum in REQUIRED_DIMENSIONS.items():
            if name not in dataset.dimensions:
                report.error(f"{label}: missing dimension {name}")
            else:
                length = len(dataset.dimensions[name])
                if name in ("time", "hist_interval") and length != minimum:
                    report.error(f"{label}: dimension {name} is {length}, expected {minimum}")
                elif name not in ("time", "hist_interval") and length < minimum:
                    report.error(f"{label}: dimension {name} is {length}, expected >= {minimum}")
        if "column" not in dataset.dimensions or len(dataset.dimensions["column"]) < 1:
            report.error(f"{label}: missing or empty column dimension")

        missing = [name for name in VARIABLE_DIMENSIONS if name not in dataset.variables]
        if missing:
            report.error(f"{label}: missing variables {', '.join(missing)}")
            return previous_step, None, None
        for name, expected in VARIABLE_DIMENSIONS.items():
            actual = dataset.variables[name].dimensions
            if actual != expected:
                report.error(f"{label}: {name} dimensions are {actual}, expected {expected}")

        landunit_type = np.ma.asarray(dataset.variables["cols1d_itype_lunit"][:])
        if np.ma.getmaskarray(landunit_type).any():
            report.error(f"{label}: column landunit types contain fill values")
            return previous_step, None, None
        natural = np.flatnonzero(np.asarray(landunit_type) == 1)
        if len(natural) != 1:
            report.error(f"{label}: expected one natural column, found {len(natural)}")
            return previous_step, None, None
        natural_column = int(natural[0])

        identity = tuple(
            np.asarray(dataset.variables[name][:]).tobytes()
            for name in (
                "cols1d_ixy",
                "cols1d_jxy",
                "cols1d_itype_lunit",
                "cols1d_wtgcell",
            )
        )
        if site in metadata:
            i = int(dataset.variables["cols1d_ixy"][natural_column])
            j = int(dataset.variables["cols1d_jxy"][natural_column])
            expected_i = int(metadata[site]["i"]) + 1
            expected_j = int(metadata[site]["j"]) + 1
            if (i, j) != (expected_i, expected_j):
                report.error(
                    f"{label}: natural column is grid ({j}, {i}), "
                    f"expected ({expected_j}, {expected_i})"
                )

        time_variable = dataset.variables["time"]
        units = getattr(time_variable, "units", None)
        calendar = getattr(time_variable, "calendar", None)
        if not units:
            report.error(f"{label}: time units are absent")
            return previous_step, None, identity
        if calendar != "noleap":
            report.error(f"{label}: calendar is {calendar!r}, expected 'noleap'")
            return previous_step, None, identity

        left, right, expected_date, expected_second = expected_clock(
            start, day_index, dtime, units, calendar
        )
        time = np.ma.asarray(time_variable[:])
        bounds = np.ma.asarray(dataset.variables["time_bounds"][:])
        mcdate = np.ma.asarray(dataset.variables["mcdate"][:])
        mcsec = np.ma.asarray(dataset.variables["mcsec"][:])
        steps = np.ma.asarray(dataset.variables["nstep"][:])
        clock_values = (time, bounds, mcdate, mcsec, steps)
        if not all(unmasked_finite(value) for value in clock_values):
            report.error(f"{label}: clock variables contain fill or non-finite values")
            return previous_step, None, identity
        if not np.allclose(time, right, rtol=0, atol=1e-10):
            report.error(f"{label}: time values do not match day index")
        if not (
            np.allclose(bounds[:, 0], left, rtol=0, atol=1e-10)
            and np.allclose(bounds[:, 1], right, rtol=0, atol=1e-10)
        ):
            report.error(f"{label}: time bounds are not contiguous {dtime:g}-second intervals")
        if not np.array_equal(mcdate, expected_date):
            report.error(f"{label}: mcdate does not match the no-leap calendar")
        if not np.array_equal(mcsec, expected_second):
            report.error(f"{label}: mcsec does not match the timestep endpoints")
        steps = np.asarray(steps, dtype=np.int64)
        if not np.all(np.diff(steps) == 1):
            report.error(f"{label}: nstep is not contiguous within the file")
        if previous_step is not None and steps[0] != previous_step + 1:
            report.error(
                f"{label}: nstep starts at {steps[0]}, expected {previous_step + 1}"
            )

        clock = (
            np.asarray(time),
            np.asarray(mcdate, dtype=np.int64),
            np.asarray(mcsec, dtype=np.int64),
            steps,
        )
        if master_clock is not None:
            names = ("time", "mcdate", "mcsec", "nstep")
            for name, actual, expected in zip(names, clock, master_clock):
                if not np.array_equal(actual, expected):
                    report.error(f"{label}: {name} differs between sites")

        for name, layers in LAYER_COUNTS.items():
            values = dataset.variables[name][:, :layers, natural_column]
            if not unmasked_finite(values):
                report.error(
                    f"{label}: {name} has fill or non-finite values at the natural column"
                )
        weights = dataset.variables["cols1d_wtgcell"][:]
        if not unmasked_finite(weights):
            report.error(f"{label}: column weights contain fill or non-finite values")
        return int(steps[-1]), clock, identity


def validate(args):
    report = Report()
    bundle = os.path.abspath(args.bundle)
    if not os.path.isdir(bundle):
        report.error(f"bundle directory does not exist: {bundle}")
        return report
    columns_dir = os.path.join(bundle, "columns")
    if not os.path.isdir(columns_dir):
        columns_dir = bundle

    sites = tuple(part.strip() for part in args.sites.split(",") if part.strip())
    if len(sites) != 4 or len(set(sites)) != 4:
        report.error("exactly four unique sites are required")
        return report
    if args.dtime <= 0 or 86400 % args.dtime != 0:
        report.error("dtime must divide one day exactly")
        return report
    expected_records = int(86400 / args.dtime)
    if expected_records != REQUIRED_DIMENSIONS["time"]:
        report.error(
            f"this bundle contract requires 48 records/day, not {expected_records}"
        )
        return report

    metadata = site_metadata(bundle, args.sites_json, sites, report)
    files = daily_files(columns_dir, sites, args.days, report)
    manifest_path, manifest = load_manifest(bundle, args.manifest, report)
    print(f"bundle: {bundle}")
    print(f"daily files: {columns_dir}")
    print(f"window: {args.start_date_text} + {args.days} no-leap days")
    print(f"sites: {', '.join(sites)}")
    print(f"manifest: {manifest_path or 'disabled'}")

    master_clocks = {}
    identities = {}
    for site_index, site in enumerate(sites):
        print(f"checking {site} ({len(files[site])}/{args.days} files)")
        previous_step = None
        for day_index in range(args.days):
            path = files[site].get(day_index)
            if path is None:
                continue
            expected_checksum = manifest_checksum(manifest, path, bundle, columns_dir)
            if args.manifest != "none":
                if expected_checksum is None:
                    report.error(
                        f"{site} day {day_index:03d}: absent from checksum manifest"
                    )
                else:
                    actual_checksum = sha256(path)
                    if actual_checksum != expected_checksum:
                        report.error(
                            f"{site} day {day_index:03d}: SHA-256 mismatch "
                            f"({actual_checksum} != {expected_checksum})"
                        )
            previous_step, clock, identity = check_file(
                path,
                site,
                day_index,
                args.start_date,
                args.dtime,
                metadata,
                previous_step,
                master_clocks.get(day_index),
                report,
            )
            if site_index == 0 and clock is not None:
                master_clocks[day_index] = clock
            if identity is not None:
                if site not in identities:
                    identities[site] = identity
                elif identity != identities[site]:
                    report.error(
                        f"{site} day {day_index:03d}: column identity changed during the run"
                    )

    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--days", type=int, default=365)
    parser.add_argument("--start-date", dest="start_date_text", default="0021-01-01")
    parser.add_argument("--dtime", type=int, default=1800)
    parser.add_argument("--sites", default=",".join(SITES))
    parser.add_argument("--sites-json")
    parser.add_argument(
        "--manifest",
        default="auto",
        help="manifest path relative to the bundle, 'auto' (default), or 'none'",
    )
    args = parser.parse_args()
    if args.days <= 0:
        parser.error("--days must be positive")
    args.start_date = parse_start_date(args.start_date_text)

    report = validate(args)
    print()
    for warning in report.warnings:
        print(f"WARNING: {warning}")
    if report.errors:
        print(f"FAILED: {len(report.errors)} validation error(s)")
        for error in report.errors:
            print(f"  - {error}")
        return 1
    print(
        f"PASS: complete {args.days}-day, four-site bundle; "
        "schema, clocks, finite parity fields, and checksums agree"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
