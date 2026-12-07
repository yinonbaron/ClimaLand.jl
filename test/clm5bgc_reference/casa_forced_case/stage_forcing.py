#!/usr/bin/env python3
"""Validate a four-site CASA tape bundle and stage CLM's compact runtime input."""

import argparse
import hashlib
import json
import os
import re
import tomllib

import netCDF4 as nc
import numpy as np


SITE_ORDER = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)
ANNUAL_RECORDS = 17_520
LAYER_COUNT = 20
SCHEMA_VERSION = 1
CALENDAR = "365_day"
TEMPORAL_SEMANTICS = "start-state CASA turnover; end-of-interval record"
RECEIVER_POLICY = "CASA turnover enters CLM transported carbon input only"
LAYER_GEOMETRY = "CLM 20-layer 8.6 m decomposition column"
SOURCE_ORDER = ("leaf", "wood", "fine_root")

POOL_ORDER = (
    "metabolic_litter",
    "cellulose_litter",
    "lignin_litter",
    "coarse_woody_debris",
    "active_soil",
    "slow_soil",
    "passive_soil",
)
SCHEMA = "climaland-casa-clm5bgc-litter-tape"
MAGIC = "CLIMALAND_CASA_LITTER_V1"
SHA256 = re.compile(r"^[0-9a-f]{64}$")

REQUIRED_ASSET_ROLES = (
    "meteorology",
    "soil",
    "casa_c_parameters",
    "phenology",
    "fixture_manifest",
    "checkpoint_bundle",
)
SITE_IDENTITY = {
    "temperate_freezethaw": (10630, 12, 111, 70),
    "semiarid_drydown": (152, 10, 2, 56),
    "wet_tropical": (11568, 2, 121, 48),
    "boreal_permafrost": (3923, 7, 41, 83),
}


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def canonical(variable, dimensions):
    actual = tuple(variable.dimensions)
    if set(actual) != set(dimensions) or len(actual) != len(dimensions):
        raise ValueError(f"{variable.name} dimensions are {actual}, expected {dimensions}")
    values = np.ma.asarray(variable[:], dtype=np.float64)
    return np.transpose(values, [actual.index(name) for name in dimensions])


def require_zero(dataset, name):
    values = np.ma.asarray(dataset.variables[name][:])
    if np.ma.isMaskedArray(values) and np.any(values.mask):
        raise ValueError(f"{name} contains missing values")
    if not np.all(values == 0):
        raise ValueError(f"{name} must be identically zero")


def read_tape(path, record, manifest, expected_sha, interval, record_count=None):
    site_id = record["id"]
    if sha256(path) != expected_sha:
        raise ValueError(f"checksum mismatch for {path}")
    with nc.Dataset(path) as dataset:
        expected_attrs = {
            "schema": SCHEMA,
            "schema_version": SCHEMA_VERSION,
            "site_id": site_id,
            "calendar": CALENDAR,
            "interval_seconds": interval,
            "layer_geometry": LAYER_GEOMETRY,
            "bedrock_layer": int(record["bedrock_layer"]),
            "temporal_semantics": TEMPORAL_SEMANTICS,
            "receiver_policy": RECEIVER_POLICY,
            "source_names": ",".join(SOURCE_ORDER),
            "pool_names": ",".join(POOL_ORDER),
        }
        for name, expected in expected_attrs.items():
            if dataset.getncattr(name) != expected:
                raise ValueError(f"{site_id}: tape {name} does not match the accepted contract")
        dimensions = {name: len(value) for name, value in dataset.dimensions.items()}
        expected_dimensions = {
            "layer": LAYER_COUNT,
            "pool": len(POOL_ORDER),
            "source": len(SOURCE_ORDER),
            "time": ANNUAL_RECORDS,
            "bounds": 2,
        }
        if dimensions != expected_dimensions:
            raise ValueError(f"{site_id}: tape dimensions changed")
        required_units = {
            "surface_litter_flux": "kg C m-2 s-1",
            "mapped_transported_carbon_input": "kg C m-3 s-1",
            "transported_carbon_input": "kg C m-3 s-1",
            "direct_carbon_input": "kg C m-3 s-1",
            "root_exudation": "kg C m-2 s-1",
        }
        for name, units in required_units.items():
            if name not in dataset.variables or getattr(dataset.variables[name], "units", None) != units:
                raise ValueError(f"{site_id}: {name} units changed")
        require_zero(dataset, "direct_carbon_input")
        require_zero(dataset, "root_exudation")
        time = canonical(dataset.variables["time"], ("time",))
        bounds = canonical(dataset.variables["time_bounds"], ("bounds", "time"))
        thickness = canonical(dataset.variables["layer_thickness"], ("layer",))
        active = canonical(dataset.variables["active_layer"], ("layer",)).astype(bool)
        surface = canonical(dataset.variables["surface_litter_flux"], ("source", "time"))
        mapped = canonical(
            dataset.variables["mapped_transported_carbon_input"],
            ("layer", "pool", "source", "time"),
        )
        transported = canonical(
            dataset.variables["transported_carbon_input"],
            ("layer", "pool", "time"),
        )
        for name, values in (
            ("time", time),
            ("time_bounds", bounds),
            ("layer_thickness", thickness),
            ("surface_litter_flux", surface),
            ("mapped_transported_carbon_input", mapped),
            ("transported_carbon_input", transported),
        ):
            if np.ma.isMaskedArray(values) and np.any(values.mask):
                raise ValueError(f"{site_id}: {name} contains missing values")
            if not np.all(np.isfinite(values)):
                raise ValueError(f"{site_id}: {name} contains non-finite values")
        if np.any(thickness <= 0) or np.any(surface < 0) or np.any(transported < 0):
            raise ValueError(f"{site_id}: tape contains invalid negative values")
        bedrock = int(record["bedrock_layer"])
        expected_active = np.arange(LAYER_COUNT) < bedrock
        if not np.array_equal(active, expected_active):
            raise ValueError(f"{site_id}: bedrock and active-layer geometry differ")
        if np.any(mapped[~active, :, :, :] != 0) or np.any(transported[~active, :, :] != 0):
            raise ValueError(f"{site_id}: transported input enters excluded layers")
        expected_time = np.arange(1, ANNUAL_RECORDS + 1, dtype=np.float64) * interval
        if not np.array_equal(time, expected_time):
            raise ValueError(f"{site_id}: record chronology mismatch")
        expected_bounds = np.vstack((time - interval, time))
        if not np.array_equal(bounds, expected_bounds):
            raise ValueError(f"{site_id}: time bounds do not match record endpoints")
        if not np.array_equal(mapped.sum(axis=2), transported):
            raise ValueError(f"{site_id}: transported input is not the sum of mapped routes")
        integrated = np.einsum("lpst,l->st", mapped, thickness)
        epsilon = np.finfo(np.float64).eps
        tolerance = 128 * epsilon * np.maximum.reduce(
            (np.abs(integrated), np.abs(surface), np.full(surface.shape, epsilon))
        )
        if not np.all(np.isclose(integrated, surface, rtol=128 * epsilon, atol=tolerance)):
            raise ValueError(f"{site_id}: mapped input does not conserve surface litter flux")
        provenance = record["provenance"]
        checkpoint = provenance["initial_checkpoint"]
        if dataset.getncattr("initial_checkpoint_source") != checkpoint["source"]:
            raise ValueError(f"{site_id}: checkpoint source linkage changed")
        if dataset.getncattr("initial_checkpoint_sha256") != checkpoint["sha256"]:
            raise ValueError(f"{site_id}: checkpoint checksum linkage changed")
        if dataset.getncattr("calendar_alignment") != provenance["calendar_alignment"]:
            raise ValueError(f"{site_id}: calendar alignment linkage changed")
        forcing = provenance["forcing"]
        if int(dataset.getncattr("forcing_count")) != len(forcing):
            raise ValueError(f"{site_id}: forcing provenance count changed")
        for index, item in enumerate(forcing, start=1):
            if dataset.getncattr(f"forcing_{index}_source") != item["source"]:
                raise ValueError(f"{site_id}: forcing provenance source changed")
            if dataset.getncattr(f"forcing_{index}_sha256") != item["sha256"]:
                raise ValueError(f"{site_id}: forcing provenance checksum changed")
        if record["record_count"] != ANNUAL_RECORDS or record["layer_count"] != LAYER_COUNT:
            raise ValueError(f"{site_id}: manifest tape dimensions changed")
        if record["layer_geometry"] != LAYER_GEOMETRY:
            raise ValueError(f"{site_id}: manifest layer geometry changed")
        if record_count is not None:
            if not isinstance(record_count, int) or not 0 < record_count <= ANNUAL_RECORDS:
                raise ValueError("requested record prefix is outside the CASA tape")
            time = time[:record_count]
            transported = transported[:, :, :record_count]
        return time, transported


def gridcell_index(site, grid):
    nlon = int(grid.split("lsmlon=")[1].split(")")[0])
    return int(site["j"]) * nlon + int(site["i"]) + 1


def noleap_record_index(current_ymd, current_tod, start_ymd, start_tod, interval):
    current_year = current_ymd // 10000
    current_month = (current_ymd // 100) % 100
    current_day = current_ymd % 100
    start_year = start_ymd // 10000
    start_month = (start_ymd // 100) % 100
    start_day = start_ymd % 100
    days_before = (0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334)
    elapsed_days = (
        (current_year - start_year) * 365
        + days_before[current_month - 1]
        + current_day
        - days_before[start_month - 1]
        - start_day
    )
    elapsed = elapsed_days * 86400 + current_tod - start_tod
    if elapsed % interval:
        raise ValueError("clock is not aligned with the CASA tape")
    return elapsed // interval


def restart_clock_origin(path):
    with nc.Dataset(path) as dataset:
        values = []
        for name in ("timemgr_rst_curr_ymd", "timemgr_rst_curr_tod"):
            if name not in dataset.variables:
                raise ValueError(f"accepted restart lacks {name}")
            value = np.ma.asarray(dataset.variables[name][:])
            if value.size != 1 or np.ma.is_masked(value):
                raise ValueError(f"accepted restart has invalid {name}")
            values.append(int(value.item()))
    ymd, tod = values
    year, month, day = ymd // 10000, (ymd // 100) % 100, ymd % 100
    month_lengths = (31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)
    if (
        year < 1
        or not 1 <= month <= 12
        or not 1 <= day <= month_lengths[month - 1]
        or not 0 <= tod < 86400
    ):
        raise ValueError("accepted restart clock origin is invalid for 365_day")
    return ymd, tod

def verify_linked_file(table, path_key, sha_key, label):
    path = str(table.get(path_key, ""))
    digest = str(table.get(sha_key, "")).lower()
    if not os.path.isabs(path) or not SHA256.fullmatch(digest):
        raise ValueError(f"{label}: invalid linked file record")
    if not os.path.isfile(path) or sha256(path) != digest:
        raise ValueError(f"{label}: linked file is missing or changed")
    return path, digest


def validate_manifest_contract(manifest):
    expected = {
        "schema": SCHEMA,
        "schema_version": SCHEMA_VERSION,
        "issue": 85,
        "calendar": CALENDAR,
        "interval_seconds": 1800.0,
        "record_count": ANNUAL_RECORDS,
        "pool_names": list(POOL_ORDER),
        "source_names": list(SOURCE_ORDER),
        "temporal_semantics": TEMPORAL_SEMANTICS,
        "receiver_policy": RECEIVER_POLICY,
        "provenance_scope": "site",
    }
    for name, value in expected.items():
        if manifest.get(name) != value:
            raise ValueError(f"manifest {name} does not match the accepted #85 contract")
    records = manifest.get("site", [])
    if [record.get("id") for record in records] != list(SITE_ORDER):
        raise ValueError("manifest sites are absent or not in canonical order")
    tapes = [record.get("tape") for record in records]
    if len(set(tapes)) != len(SITE_ORDER) or any(
        not isinstance(path, str) or not path or os.path.isabs(path) for path in tapes
    ):
        raise ValueError("manifest tape paths must be unique relative paths")
    return records


def validate_checkpoint_bundle(record, asset):
    site_id = record["id"]
    path = asset["path"]
    with open(path, "rb") as stream:
        bundle = tomllib.load(stream)
    expected = {
        "schema": "climaland-casa-prehistorical-checkpoints",
        "schema_version": 1,
        "configuration": "CASA carbon-only",
        "status": "complete",
        "handoff_stage": "normal_spin",
        "handoff_semantics": "validated post-normal-spin state before the historical stage",
    }
    for name, value in expected.items():
        if bundle.get(name) != value:
            raise ValueError(f"{site_id}: checkpoint bundle {name} changed")
    verify_linked_file(bundle, "fixture_manifest", "fixture_manifest_sha256", "checkpoint fixture")
    validation = bundle.get("independent_fortran_validation", {})
    report_path, _ = verify_linked_file(
        validation, "path", "sha256", "independent Fortran validation report"
    )
    if validation.get("accepted") is not True:
        raise ValueError("independent Fortran validation was not accepted")
    with open(report_path, "rb") as stream:
        report = tomllib.load(stream)
    if (
        report.get("schema") != "climaland-casa-fortran-handoff-validation"
        or report.get("schema_version") != 1
        or report.get("accepted") is not True
        or report.get("cell_ids") != [SITE_IDENTITY[site][0] for site in SITE_ORDER]
        or report.get("comparison", {}).get("all_match") is not True
        or report.get("comparison", {}).get("points") != len(SITE_ORDER)
    ):
        raise ValueError("independent Fortran validation report is not accepted")
    for prefix in ("checkpoint", "fortran_boundary", "fortran_workflow_metadata", "workflow_manifest"):
        verify_linked_file(report, prefix, f"{prefix}_sha256", f"validation {prefix}")
    sites = bundle.get("site", [])
    if [item.get("id") for item in sites] != list(SITE_ORDER):
        raise ValueError("checkpoint bundle sites are absent or not in canonical order")
    linked = next(item for item in sites if item["id"] == site_id)
    identity = tuple(int(linked.get(name, -1)) for name in ("cell_id", "pft", "grid_i", "grid_j"))
    if identity != SITE_IDENTITY[site_id]:
        raise ValueError(f"{site_id}: checkpoint bundle identity changed")
    if linked.get("checkpoint_components") != ["casa_plant"] or linked.get("checkpoint_roundtrip_verified") is not True:
        raise ValueError(f"{site_id}: checkpoint roundtrip contract changed")
    checkpoint_path, checkpoint_sha = verify_linked_file(
        linked, "checkpoint", "checkpoint_sha256", f"{site_id} checkpoint"
    )
    verify_linked_file(
        linked, "source_four_point_checkpoint", "source_four_point_checkpoint_sha256",
        f"{site_id} source checkpoint",
    )
    verify_linked_file(
        linked, "workflow_manifest", "workflow_manifest_sha256",
        f"{site_id} checkpoint workflow",
    )
    initial = record.get("provenance", {}).get("initial_checkpoint", {})
    if initial.get("source") != checkpoint_path or initial.get("sha256") != checkpoint_sha:
        raise ValueError(f"{site_id}: tape checkpoint does not match the accepted bundle")


def validate_site_record(record, site):
    site_id = record["id"]
    actual = tuple(
        int(record.get(name, -1))
        for name in ("cell_id", "pft", "grid_i", "grid_j")
    )
    if actual != SITE_IDENTITY[site_id]:
        raise ValueError(f"{site_id}: CASA manifest identity mismatch")
    if actual[2:] != (int(site["i"]) + 1, int(site["j"]) + 1):
        raise ValueError(f"{site_id}: CASA and CESM grid identities differ")
    assets = record.get("forcing_assets", [])
    roles = tuple(asset.get("role") for asset in assets)
    if roles != REQUIRED_ASSET_ROLES:
        raise ValueError(f"{site_id}: forcing asset roles are incomplete or repeated")
    for asset in assets:
        digest = str(asset.get("sha256", "")).lower()
        if not SHA256.fullmatch(digest):
            raise ValueError(f"{site_id}: invalid {asset.get('role')} asset checksum")
        path = str(asset.get("path", ""))
        if not os.path.isabs(path):
            raise ValueError(f"{site_id}: forcing asset path is not absolute")
        if not os.path.isfile(path) or sha256(path) != digest:
            raise ValueError(f"{site_id}: forcing asset is missing or changed: {path}")
    for name in ("coverage_grid", "provider"):
        verify_linked_file(record, name, f"{name}_sha256", f"{site_id} {name}")
    provenance = record.get("provenance", {})
    forcing = provenance.get("forcing", [])
    expected_forcing = [
        {"source": asset["path"], "sha256": asset["sha256"]}
        for asset in assets
    ]
    if forcing != expected_forcing:
        raise ValueError(f"{site_id}: forcing assets and tape provenance differ")
    checkpoint_asset = next(asset for asset in assets if asset["role"] == "checkpoint_bundle")
    validate_checkpoint_bundle(record, checkpoint_asset)
    return [
        {"role": asset["role"], "path": asset["path"], "sha256": asset["sha256"]}
        for asset in assets
    ]


def stage(
    manifest_path,
    sites_path,
    output_path,
    provenance_path,
    restart_path=None,
    expected_restart_sha256=None,
    record_count=None,
):
    with open(manifest_path, "rb") as stream:
        manifest = tomllib.load(stream)
    with open(sites_path, encoding="utf-8") as stream:
        sites = json.load(stream)

    records = validate_manifest_contract(manifest)
    interval = float(manifest["interval_seconds"])
    if interval != 1800:
        raise ValueError("forced CESM case requires a 1800-second tape")
    if sites.get("grid") != "f19 (1.9x2.5), lsmlat=96, lsmlon=144":
        raise ValueError("site map is not the accepted f19 grid")

    directory = os.path.dirname(os.path.abspath(manifest_path))
    arrays = []
    times = None
    tape_entries = []
    for record in records:
        forcing_assets = validate_site_record(record, sites["sites"][record["id"]])
        digest = str(record.get("sha256", "")).lower()
        if not SHA256.fullmatch(digest):
            raise ValueError(f"invalid tape checksum for {record.get('id')}")
        path = os.path.join(directory, record["tape"])
        tape_time, transported = read_tape(
            path, record, manifest, digest, interval, record_count
        )
        if times is None:
            times = tape_time
        elif not np.array_equal(times, tape_time):
            raise ValueError("site tapes do not share one chronology")
        arrays.append(transported)
        tape_entries.append(
            {
                "site": record["id"],
                "path": record["tape"],
                "sha256": digest,
                "forcing_assets": forcing_assets,
            }
        )

    forcing = np.stack(arrays, axis=0)
    nsite, nlayer, npool, nrecord = forcing.shape
    gridcells = [
        gridcell_index(sites["sites"][site_id], sites["grid"])
        for site_id in SITE_ORDER
    ]
    if restart_path is None or expected_restart_sha256 is None:
        raise ValueError("accepted restart is required to anchor the CASA tape clock")
    restart_digest = sha256(restart_path)
    if restart_digest != expected_restart_sha256:
        raise ValueError("accepted year-21 restart checksum mismatch")
    tape_start_ymd, tape_start_tod = restart_clock_origin(restart_path)
    os.makedirs(os.path.dirname(os.path.abspath(output_path)), exist_ok=True)
    with open(output_path, "w", encoding="ascii", newline="\n") as stream:
        stream.write(f"{MAGIC}\n")
        stream.write(
            f"{nsite} {nlayer} {npool} {nrecord} {int(interval)} "
            f"{tape_start_ymd} {tape_start_tod}\n"
        )
        stream.write(" ".join(map(str, gridcells)) + "\n")
        stream.write(" ".join(f"{value:.17e}" for value in times) + "\n")
        for value in forcing.ravel(order="F"):
            stream.write(f"{value:.17e}\n")

    provenance = {
        "schema": "climaland-casa-forced-cesm-input-v1",
        "source_manifest": os.path.basename(manifest_path),
        "source_manifest_sha256": sha256(manifest_path),
        "runtime_input": os.path.basename(output_path),
        "runtime_input_sha256": sha256(output_path),
        "interval_seconds": interval,
        "record_count": nrecord,
        "tape_start_ymd": tape_start_ymd,
        "tape_start_tod": tape_start_tod,
        "layer_count": nlayer,
        "pool_count": npool,
        "site_gridcell": dict(zip(SITE_ORDER, gridcells)),
        "harvest_enabled": False,
        "native_nitrogen_policy": (
            "retained to produce recorded Fortran FPI under the carbon-only forcing boundary"
        ),
        "tapes": tape_entries,
    }
    provenance["restart"] = os.path.basename(restart_path)
    provenance["restart_sha256"] = restart_digest
    with open(provenance_path, "w", encoding="ascii", newline="\n") as stream:
        json.dump(provenance, stream, indent=2, sort_keys=True)
        stream.write("\n")
    return provenance


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", required=True)
    parser.add_argument("--sites", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--provenance", required=True)
    parser.add_argument("--restart")
    parser.add_argument("--restart-sha256")
    parser.add_argument("--records", type=int)
    args = parser.parse_args()
    if (args.restart is None) != (args.restart_sha256 is None):
        parser.error("--restart and --restart-sha256 must be provided together")
    provenance = stage(
        args.manifest,
        args.sites,
        args.output,
        args.provenance,
        args.restart,
        args.restart_sha256,
        args.records,
    )
    print(json.dumps(provenance, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
