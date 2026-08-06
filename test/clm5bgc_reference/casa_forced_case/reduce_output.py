#!/usr/bin/env python3
"""Extract and validate the four-site reduced output from the CASA-forced case."""

import argparse
import hashlib
import json
import os
import re
import shutil
import sys
import tomllib

import netCDF4 as nc
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPTS = os.path.join(os.path.dirname(HERE), "scripts")
sys.path.insert(0, SCRIPTS)

import extract_bgc_columns as extraction  # noqa: E402
from stage_forcing import POOL_ORDER, SITE_ORDER, canonical, sha256  # noqa: E402


CLM_POOLS = ("LITR1", "LITR2", "LITR3", "CWD", "SOIL1", "SOIL2", "SOIL3")
OUTPUT_SCHEMA = "climaland-casa-forced-cesm-output-v1"
TEMPORAL_SEMANTICS = "CLM timestep means ending at each CASA record endpoint"
COLUMN_POLICY = "one natural-vegetation soil column per accepted f19 site"
SEMANTICS_EVIDENCE = "README.md section 3 and scripts/verify_tape_semantics.py"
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
IDENTITY_FIELDS = (
    "time",
    "time_bounds",
    "mcdate",
    "mcsec",
    "cols1d_ixy",
    "cols1d_jxy",
    "cols1d_lat",
    "cols1d_lon",
    "cols1d_itype_col",
    "cols1d_itype_lunit",
    "cols1d_active",
    "cols1d_wtgcell",
)


def selected_fields():
    fields = set(IDENTITY_FIELDS + DRIVER_FIELDS)
    for pool in CLM_POOLS:
        fields.add(f"{pool}C_vr")
        fields.add(f"{pool}C_EXT_TRANSP_vr")
        fields.add(f"{pool}C_EXT_DIRECT_vr")
    return fields


def require_history_contract(dataset, site, metadata, expected, interval):
    missing = selected_fields() - set(dataset.variables)
    if missing:
        raise ValueError(f"{site}: missing fields: {', '.join(sorted(missing))}")
    if len(dataset.dimensions["column"]) != 1:
        raise ValueError(f"{site}: reduced file does not contain one column")
    if int(dataset.variables["cols1d_itype_lunit"][0]) != 1:
        raise ValueError(f"{site}: selected column is not natural vegetation")
    if int(dataset.variables["cols1d_ixy"][0]) != metadata["i"] + 1:
        raise ValueError(f"{site}: longitude identity mismatch")
    if int(dataset.variables["cols1d_jxy"][0]) != metadata["j"] + 1:
        raise ValueError(f"{site}: latitude identity mismatch")

    time = np.asarray(dataset.variables["time"][:], dtype=np.float64)
    if len(time) != expected.shape[2]:
        raise ValueError(f"{site}: record count does not match CASA tape")
    if not np.allclose(np.diff(time) * 86400, interval, rtol=0, atol=1e-8):
        raise ValueError(f"{site}: history chronology is not 1800-second contiguous")

    for index, pool in enumerate(CLM_POOLS):
        transported = canonical(
            dataset.variables[f"{pool}C_EXT_TRANSP_vr"],
            ("time", "levsoi", "column"),
        )[:, :, 0].T
        direct = canonical(
            dataset.variables[f"{pool}C_EXT_DIRECT_vr"],
            ("time", "levsoi", "column"),
        )[:, :, 0].T
        target = expected[:, index, :] * 1000.0
        if transported.shape != target.shape:
            raise ValueError(f"{site}: transported dimensions differ from CASA tape")
        tolerance = 32 * np.finfo(np.float64).eps * np.maximum(np.abs(target), 1e-300)
        if not np.all(np.abs(transported - target) <= tolerance):
            raise ValueError(f"{site}: transported input differs from CASA tape")
        if not np.all(direct == 0):
            raise ValueError(f"{site}: direct carbon input is not zero")

    for name in DRIVER_FIELDS:
        values = np.asarray(dataset.variables[name][:])
        if np.ma.isMaskedArray(values) and np.any(values.mask):
            raise ValueError(f"{site}: {name} contains missing values")
        if not np.all(np.isfinite(values)):
            raise ValueError(f"{site}: {name} contains nonfinite values")


def read_expected_tapes(manifest_path):
    with open(manifest_path, "rb") as stream:
        manifest = tomllib.load(stream)
    records = manifest["site"]
    if [record["id"] for record in records] != list(SITE_ORDER):
        raise ValueError("CASA manifest site order is invalid")
    directory = os.path.dirname(os.path.abspath(manifest_path))
    result = {}
    for record in records:
        path = os.path.join(directory, record["tape"])
        if sha256(path) != record["sha256"]:
            raise ValueError(f"CASA tape checksum mismatch: {path}")
        with nc.Dataset(path) as dataset:
            result[record["id"]] = canonical(
                dataset.variables["transported_carbon_input"],
                ("layer", "pool", "time"),
            )
    return manifest, result


def reduce_and_validate(history, manifest_path, sites_path, provenance_path, output_dir):
    with open(sites_path, encoding="utf-8") as stream:
        sites = json.load(stream)["sites"]
    with open(provenance_path, encoding="utf-8") as stream:
        forcing_provenance = json.load(stream)
    manifest, expected = read_expected_tapes(manifest_path)
    interval = float(manifest["interval_seconds"])
    os.makedirs(output_dir, exist_ok=True)

    input_dir = os.path.join(output_dir, "input")
    os.makedirs(input_dir, exist_ok=True)
    bundled_manifest = os.path.join(input_dir, os.path.basename(manifest_path))
    shutil.copyfile(manifest_path, bundled_manifest)
    source_directory = os.path.dirname(os.path.abspath(manifest_path))
    for record in manifest["site"]:
        source = os.path.join(source_directory, record["tape"])
        destination = os.path.join(input_dir, record["tape"])
        os.makedirs(os.path.dirname(destination), exist_ok=True)
        shutil.copyfile(source, destination)
    bundled_provenance = os.path.join(
        output_dir, "casa_litter_forcing_provenance.json"
    )
    shutil.copyfile(provenance_path, bundled_provenance)

    products = []
    for site in SITE_ORDER:
        metadata = sites[site]
        filename = f"clm5bgc_casa_forced_{site}.nc"
        path = os.path.join(output_dir, filename)
        extraction.extract(
            history,
            path,
            metadata["j"],
            metadata["i"],
            f"CASA-forced natural column for {site}",
            natural_column_only=True,
            selected=selected_fields(),
        )
        with nc.Dataset(path, "a") as dataset:
            dataset.setncattr("casa_tape_sha256", next(
                item["sha256"] for item in forcing_provenance["tapes"]
                if item["site"] == site
            ))
            dataset.setncattr("forcing_provenance_sha256", sha256(provenance_path))
            require_history_contract(dataset, site, metadata, expected[site], interval)
        products.append(
            {
                "site": site,
                "path": filename,
                "sha256": sha256(path),
                "record_count": expected[site].shape[2],
                "layer_count": expected[site].shape[0],
                "column_count": 1,
            }
        )

    output_manifest = {
        "schema": OUTPUT_SCHEMA,
        "source_history": os.path.basename(history),
        "source_history_sha256": sha256(history),
        "casa_manifest": os.path.relpath(bundled_manifest, output_dir),
        "casa_manifest_sha256": sha256(bundled_manifest),
        "forcing_provenance": os.path.basename(bundled_provenance),
        "forcing_provenance_sha256": sha256(bundled_provenance),
        "restart_sha256": forcing_provenance["restart_sha256"],
        "interval_seconds": interval,
        "temporal_semantics": TEMPORAL_SEMANTICS,
        "column_policy": COLUMN_POLICY,
        "history_semantics_evidence": SEMANTICS_EVIDENCE,
        "products": products,
    }
    output_path = os.path.join(output_dir, "casa_forced_output_manifest.json")
    with open(output_path, "w", encoding="ascii", newline="\n") as stream:
        json.dump(output_manifest, stream, indent=2, sort_keys=True)
        stream.write("\n")
    return output_path


def validate_bundle(manifest_path):
    with open(manifest_path, encoding="utf-8") as stream:
        manifest = json.load(stream)
    if manifest.get("schema") != OUTPUT_SCHEMA:
        raise ValueError("unexpected forced-output schema")
    if manifest.get("interval_seconds") != 1800:
        raise ValueError("forced-output interval is not 1800 seconds")
    if manifest.get("temporal_semantics") != TEMPORAL_SEMANTICS:
        raise ValueError("unexpected forced-output temporal semantics")
    if manifest.get("column_policy") != COLUMN_POLICY:
        raise ValueError("unexpected forced-output column policy")
    if manifest.get("history_semantics_evidence") != SEMANTICS_EVIDENCE:
        raise ValueError("unexpected history semantics evidence")
    for name in (
        "source_history_sha256",
        "casa_manifest_sha256",
        "forcing_provenance_sha256",
        "restart_sha256",
    ):
        if not SHA256_PATTERN.fullmatch(str(manifest.get(name, ""))):
            raise ValueError(f"invalid {name}")
    products = manifest.get("products", [])
    if [item.get("site") for item in products] != list(SITE_ORDER):
        raise ValueError("forced-output sites are absent or not in canonical order")
    directory = os.path.dirname(os.path.abspath(manifest_path))
    casa_manifest_path = os.path.join(directory, manifest["casa_manifest"])
    if sha256(casa_manifest_path) != manifest["casa_manifest_sha256"]:
        raise ValueError("bundled CASA manifest checksum mismatch")
    forcing_provenance_path = os.path.join(
        directory, manifest["forcing_provenance"]
    )
    if sha256(forcing_provenance_path) != manifest["forcing_provenance_sha256"]:
        raise ValueError("forcing provenance checksum mismatch")
    with open(forcing_provenance_path, encoding="utf-8") as stream:
        forcing_provenance = json.load(stream)
    if forcing_provenance.get("restart_sha256") != manifest["restart_sha256"]:
        raise ValueError("restart checksum differs from forcing provenance")
    _, expected = read_expected_tapes(casa_manifest_path)
    with open(os.path.join(HERE, "sites.json"), encoding="utf-8") as stream:
        sites = json.load(stream)["sites"]
    for item in products:
        if not SHA256_PATTERN.fullmatch(str(item.get("sha256", ""))):
            raise ValueError("invalid forced-output product checksum")
        if (
            item.get("record_count") != 96
            or item.get("layer_count") != 20
            or item.get("column_count") != 1
        ):
            raise ValueError("forced-output product dimensions are not 96 x 20 x 1")
        path = os.path.join(directory, item["path"])
        if sha256(path) != item["sha256"]:
            raise ValueError(f"forced-output checksum mismatch: {path}")
        with nc.Dataset(path) as dataset:
            if len(dataset.dimensions["time"]) != item["record_count"]:
                raise ValueError(f"forced-output record count mismatch: {path}")
            if len(dataset.dimensions["levsoi"]) != item["layer_count"]:
                raise ValueError(f"forced-output layer count mismatch: {path}")
            if len(dataset.dimensions["column"]) != item["column_count"]:
                raise ValueError(f"forced-output column count mismatch: {path}")
            require_history_contract(
                dataset,
                item["site"],
                sites[item["site"]],
                expected[item["site"]],
                1800.0,
            )
    return manifest


def main():
    parser = argparse.ArgumentParser()
    subparsers = parser.add_subparsers(dest="command", required=True)
    reduce_parser = subparsers.add_parser("reduce")
    reduce_parser.add_argument("--history", required=True)
    reduce_parser.add_argument("--casa-manifest", required=True)
    reduce_parser.add_argument("--sites", default=os.path.join(HERE, "sites.json"))
    reduce_parser.add_argument("--forcing-provenance", required=True)
    reduce_parser.add_argument("--output-dir", required=True)
    validate_parser = subparsers.add_parser("validate")
    validate_parser.add_argument("manifest")
    args = parser.parse_args()

    if args.command == "reduce":
        path = reduce_and_validate(
            args.history,
            args.casa_manifest,
            args.sites,
            args.forcing_provenance,
            args.output_dir,
        )
        print(path)
    else:
        validate_bundle(args.manifest)
        print("CASA-forced CESM output bundle is valid")


if __name__ == "__main__":
    main()
