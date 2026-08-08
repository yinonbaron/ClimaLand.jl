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
    values = np.asarray(variable[:], dtype=np.float64)
    return np.transpose(values, [actual.index(name) for name in dimensions])


def require_zero(dataset, name):
    values = np.asarray(dataset.variables[name][:])
    if np.ma.isMaskedArray(values) and np.any(values.mask):
        raise ValueError(f"{name} contains missing values")
    if not np.all(values == 0):
        raise ValueError(f"{name} must be identically zero")


def read_tape(path, site_id, expected_sha, interval):
    if sha256(path) != expected_sha:
        raise ValueError(f"checksum mismatch for {path}")
    with nc.Dataset(path) as dataset:
        if dataset.getncattr("schema") != SCHEMA:
            raise ValueError(f"unexpected schema in {path}")
        if dataset.getncattr("site_id") != site_id:
            raise ValueError(f"site identity mismatch in {path}")
        if float(dataset.getncattr("interval_seconds")) != interval:
            raise ValueError(f"interval mismatch in {path}")
        if dataset.getncattr("pool_names").split(",") != list(POOL_ORDER):
            raise ValueError(f"pool order mismatch in {path}")
        require_zero(dataset, "direct_carbon_input")
        require_zero(dataset, "root_exudation")
        time = canonical(dataset.variables["time"], ("time",))
        transported = canonical(
            dataset.variables["transported_carbon_input"],
            ("layer", "pool", "time"),
        )
        active = canonical(dataset.variables["active_layer"], ("layer",)).astype(bool)
        if transported.shape[1] != len(POOL_ORDER):
            raise ValueError(f"pool count mismatch in {path}")
        if not np.all(np.isfinite(transported)) or np.any(transported < 0):
            raise ValueError(f"transported input is invalid in {path}")
        if np.any(transported[~active, :, :] != 0):
            raise ValueError(f"transported input enters excluded layers in {path}")
        expected_time = np.arange(1, len(time) + 1, dtype=np.float64) * interval
        if not np.array_equal(time, expected_time):
            raise ValueError(f"record chronology mismatch in {path}")
        return time, transported


def gridcell_index(site, grid):
    nlon = int(grid.split("lsmlon=")[1].split(")")[0])
    return int(site["j"]) * nlon + int(site["i"]) + 1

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
    if sorted(roles) != sorted(REQUIRED_ASSET_ROLES):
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
):
    with open(manifest_path, "rb") as stream:
        manifest = tomllib.load(stream)
    with open(sites_path, encoding="utf-8") as stream:
        sites = json.load(stream)

    records = manifest.get("site", [])
    if [record.get("id") for record in records] != list(SITE_ORDER):
        raise ValueError("manifest sites are absent or not in canonical order")
    interval = float(manifest.get("interval_seconds", 0))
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
            path, record["id"], digest, interval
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
    os.makedirs(os.path.dirname(os.path.abspath(output_path)), exist_ok=True)
    with open(output_path, "w", encoding="ascii", newline="\n") as stream:
        stream.write(f"{MAGIC}\n")
        stream.write(f"{nsite} {nlayer} {npool} {nrecord} {int(interval)}\n")
        stream.write(" ".join(map(str, gridcells)) + "\n")
        stream.write(" ".join(f"{value:.17e}" for value in times) + "\n")
        for value in forcing.ravel(order="F"):
            stream.write(f"{value:.17e}\n")

    restart_digest = None
    if restart_path is not None:
        restart_digest = sha256(restart_path)
        if restart_digest != expected_restart_sha256:
            raise ValueError("accepted year-21 restart checksum mismatch")

    provenance = {
        "schema": "climaland-casa-forced-cesm-input-v1",
        "source_manifest": os.path.basename(manifest_path),
        "source_manifest_sha256": sha256(manifest_path),
        "runtime_input": os.path.basename(output_path),
        "runtime_input_sha256": sha256(output_path),
        "interval_seconds": interval,
        "record_count": nrecord,
        "layer_count": nlayer,
        "pool_count": npool,
        "site_gridcell": dict(zip(SITE_ORDER, gridcells)),
        "tapes": tape_entries,
    }
    if restart_digest is not None:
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
    )
    print(json.dumps(provenance, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
