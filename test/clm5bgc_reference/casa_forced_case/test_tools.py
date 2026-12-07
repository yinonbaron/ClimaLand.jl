#!/usr/bin/env python3
"""Bounded synthetic tests for the CASA-forced CESM case tools."""

import hashlib
import json
import os
import subprocess
import tempfile
import unittest
from types import SimpleNamespace
from unittest import mock

import netCDF4 as nc
import stage_forcing as staging
import numpy as np

from reduce_output import CLM_POOLS, DRIVER_FIELDS, reduce_and_validate, validate_bundle
from package_forced_reference import (
    DRIVING_FIELDS,
    copy_casa_bundle,
    daily_histories,
    load_sites,
    package_ten_day,
    selected_fields,
)
from patch_cesm_sources import patch_sources
from stage_forcing import POOL_ORDER, SITE_ORDER, noleap_record_index, sha256, stage


HISTORY_RECORDS = 96
TAPE_RECORDS = 480
NLAYER = 20


class ForcedCaseToolsTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = self.temporary.name
        self.sites_path = os.path.join(self.root, "sites.json")
        self.manifest_path = os.path.join(self.root, "casa_manifest.toml")
        self.history_path = os.path.join(self.root, "history.nc")
        self.runtime_path = os.path.join(self.root, "casa_litter_forcing.dat")
        self.provenance_path = os.path.join(self.root, "forcing.json")
        self.restart_path = os.path.join(self.root, "restart.nc")
        self.records_patch = mock.patch.object(staging, "ANNUAL_RECORDS", TAPE_RECORDS)
        self.records_patch.start()
        self._write_sites()
        self._write_scientific_assets()
        self.expected, records = self._write_tapes()
        self._write_manifest(records)
        self._write_history()
        self._write_restart()

    def tearDown(self):
        self.records_patch.stop()
        self.temporary.cleanup()

    def _write_sites(self):
        sites = {
            "grid": "f19 (1.9x2.5), lsmlat=96, lsmlon=144",
            "sites": {
                "temperate_freezethaw": {"j": 69, "i": 110},
                "semiarid_drydown": {"j": 55, "i": 1},
                "wet_tropical": {"j": 47, "i": 120},
                "boreal_permafrost": {"j": 82, "i": 40},
            },
        }
        with open(self.sites_path, "w", encoding="ascii") as stream:
            json.dump(sites, stream)

    def _write_scientific_assets(self):
        def write(name, contents):
            path = os.path.join(self.root, name)
            with open(path, "wb") as stream:
                stream.write(contents.encode("ascii"))
            return path

        self.coverage_grid = write("coverage.csv", "cell_id\n10630\n152\n11568\n3923\n")
        self.provider = write("provider.jl", "synthetic provider\n")
        fixture = write("fixture.toml", "schema = \"synthetic-fixture\"\n")
        role_paths = {
            "meteorology": write("meteorology.nc", "meteorology\n"),
            "soil": write("soil.csv", "soil\n"),
            "casa_c_parameters": write("parameters.csv", "parameters\n"),
            "phenology": write("phenology.txt", "phenology\n"),
            "fixture_manifest": fixture,
        }
        validation_links = {}
        for name in ("checkpoint", "fortran_boundary", "fortran_workflow_metadata", "workflow_manifest"):
            path = write(f"validation_{name}.dat", f"{name}\n")
            validation_links[name] = (path, sha256(path))
        report_path = os.path.join(self.root, "independent_fortran_validation.toml")
        report_lines = [
            "schema = \"climaland-casa-fortran-handoff-validation\"",
            "schema_version = 1",
            "accepted = true",
            "cell_ids = [10630, 152, 11568, 3923]",
        ]
        for name, (path, digest) in validation_links.items():
            report_lines.extend((f"{name} = {json.dumps(path)}", f"{name}_sha256 = {json.dumps(digest)}"))
        report_lines.extend(("[comparison]", "all_match = true", "points = 4"))
        with open(report_path, "w", encoding="ascii", newline="\n") as stream:
            stream.write("\n".join(report_lines) + "\n")
        common_source = write("source_checkpoint.hdf5", "source checkpoint\n")
        workflow = write("workflow.toml", "schema = \"synthetic-workflow\"\n")
        locations = ((10630, 12, 111, 70), (152, 10, 2, 56), (11568, 2, 121, 48), (3923, 7, 41, 83))
        self.checkpoints = {}
        bundle_lines = [
            "schema = \"climaland-casa-prehistorical-checkpoints\"",
            "schema_version = 1",
            "configuration = \"CASA carbon-only\"",
            "status = \"complete\"",
            "handoff_stage = \"normal_spin\"",
            "handoff_semantics = \"validated post-normal-spin state before the historical stage\"",
            f"fixture_manifest = {json.dumps(fixture)}",
            f"fixture_manifest_sha256 = {json.dumps(sha256(fixture))}",
            "[independent_fortran_validation]",
            "accepted = true",
            f"path = {json.dumps(report_path)}",
            f"sha256 = {json.dumps(sha256(report_path))}",
        ]
        for site, identity in zip(SITE_ORDER, locations):
            checkpoint = write(f"{site}.hdf5", f"{site} checkpoint\n")
            self.checkpoints[site] = (checkpoint, sha256(checkpoint))
            bundle_lines.extend((
                "[[site]]",
                f"id = {json.dumps(site)}",
                f"cell_id = {identity[0]}",
                f"pft = {identity[1]}",
                f"grid_i = {identity[2]}",
                f"grid_j = {identity[3]}",
                f"checkpoint = {json.dumps(checkpoint)}",
                f"checkpoint_sha256 = {json.dumps(sha256(checkpoint))}",
                "checkpoint_components = [\"casa_plant\"]",
                "checkpoint_roundtrip_verified = true",
                f"source_four_point_checkpoint = {json.dumps(common_source)}",
                f"source_four_point_checkpoint_sha256 = {json.dumps(sha256(common_source))}",
                f"workflow_manifest = {json.dumps(workflow)}",
                f"workflow_manifest_sha256 = {json.dumps(sha256(workflow))}",
            ))
        bundle_path = os.path.join(self.root, "checkpoint_bundle.toml")
        with open(bundle_path, "w", encoding="ascii", newline="\n") as stream:
            stream.write("\n".join(bundle_lines) + "\n")
        role_paths["checkpoint_bundle"] = bundle_path
        self.forcing_assets = [
            {"role": role, "path": role_paths[role], "sha256": sha256(role_paths[role])}
            for role in staging.REQUIRED_ASSET_ROLES
        ]

    def _write_tapes(self):
        expected = {}
        records = []
        bedrock_layers = (20, 20, 20, 9)
        for site_index, (site, bedrock) in enumerate(zip(SITE_ORDER, bedrock_layers), start=1):
            path = os.path.join(self.root, f"{site}.nc")
            value = site_index * 1e-10
            active = np.arange(NLAYER) < bedrock
            values = np.zeros((NLAYER, len(POOL_ORDER)))
            values[active, :] = value
            expected[site] = values
            checkpoint, checkpoint_sha = self.checkpoints[site]
            with nc.Dataset(path, "w") as dataset:
                dataset.createDimension("layer", NLAYER)
                dataset.createDimension("pool", len(POOL_ORDER))
                dataset.createDimension("source", len(staging.SOURCE_ORDER))
                dataset.createDimension("time", TAPE_RECORDS)
                dataset.createDimension("bounds", 2)
                dataset.schema = staging.SCHEMA
                dataset.schema_version = staging.SCHEMA_VERSION
                dataset.site_id = site
                dataset.calendar = staging.CALENDAR
                dataset.interval_seconds = 1800.0
                dataset.layer_geometry = staging.LAYER_GEOMETRY
                dataset.bedrock_layer = bedrock
                dataset.temporal_semantics = staging.TEMPORAL_SEMANTICS
                dataset.receiver_policy = staging.RECEIVER_POLICY
                dataset.source_names = ",".join(staging.SOURCE_ORDER)
                dataset.pool_names = ",".join(POOL_ORDER)
                dataset.initial_checkpoint_source = checkpoint
                dataset.initial_checkpoint_sha256 = checkpoint_sha
                dataset.calendar_alignment = "synthetic no-leap alignment"
                dataset.forcing_count = len(self.forcing_assets)
                for index, asset in enumerate(self.forcing_assets, start=1):
                    dataset.setncattr(f"forcing_{index}_source", asset["path"])
                    dataset.setncattr(f"forcing_{index}_sha256", asset["sha256"])
                time = np.arange(1, TAPE_RECORDS + 1, dtype=np.float64) * 1800.0
                time_var = dataset.createVariable("time", "f8", ("time",))
                time_var.units = "seconds since 0001-01-01 00:00:00"
                time_var[:] = time
                bounds_var = dataset.createVariable("time_bounds", "f8", ("time", "bounds"))
                bounds_var.units = time_var.units
                bounds_var[:] = np.column_stack((time - 1800.0, time))
                dataset.createVariable("layer_thickness", "f8", ("layer",))[:] = 1.0
                dataset.createVariable("active_layer", "i1", ("layer",))[:] = active
                surface = dataset.createVariable("surface_litter_flux", "f8", ("time", "source"), zlib=True)
                surface.units = "kg C m-2 s-1"
                surface[:] = bedrock * len(POOL_ORDER) * value / len(staging.SOURCE_ORDER)
                mapped = dataset.createVariable(
                    "mapped_transported_carbon_input", "f8",
                    ("time", "source", "pool", "layer"), zlib=True,
                )
                mapped.units = "kg C m-3 s-1"
                mapped[:] = 0
                mapped[:, :, :, :bedrock] = value / len(staging.SOURCE_ORDER)
                transported = dataset.createVariable(
                    "transported_carbon_input", "f8", ("time", "pool", "layer"), zlib=True
                )
                transported.units = "kg C m-3 s-1"
                transported[:] = 0
                transported[:, :, :bedrock] = value
                direct = dataset.createVariable(
                    "direct_carbon_input", "f8", ("time", "pool", "layer"), zlib=True
                )
                direct.units = "kg C m-3 s-1"
                direct[:] = 0
                exudation = dataset.createVariable("root_exudation", "f8", ("time",), zlib=True)
                exudation.units = "kg C m-2 s-1"
                exudation[:] = 0
            records.append((site, os.path.basename(path), sha256(path), bedrock))
        return expected, records

    def _write_manifest(self, records):
        with open(self.manifest_path, "w", encoding="ascii", newline="\n") as stream:
            stream.write(f"schema = {json.dumps(staging.SCHEMA)}\n")
            stream.write(f"schema_version = {staging.SCHEMA_VERSION}\n")
            stream.write("issue = 85\n")
            stream.write(f"calendar = {json.dumps(staging.CALENDAR)}\n")
            stream.write("interval_seconds = 1800.0\n")
            stream.write(f"record_count = {TAPE_RECORDS}\n")
            stream.write(f"pool_names = {json.dumps(list(POOL_ORDER))}\n")
            stream.write(f"source_names = {json.dumps(list(staging.SOURCE_ORDER))}\n")
            stream.write(f"temporal_semantics = {json.dumps(staging.TEMPORAL_SEMANTICS)}\n")
            stream.write(f"receiver_policy = {json.dumps(staging.RECEIVER_POLICY)}\n")
            stream.write("provenance_scope = \"site\"\n")
            locations = ((70, 111), (56, 2), (48, 121), (83, 41))
            cell_ids = (10630, 152, 11568, 3923)
            pfts = (12, 10, 2, 7)
            for index, (site, path, digest, bedrock) in enumerate(records):
                checkpoint, checkpoint_sha = self.checkpoints[site]
                stream.write("\n[[site]]\n")
                stream.write(f"id = {json.dumps(site)}\n")
                stream.write(f"tape = {json.dumps(path)}\n")
                stream.write(f"sha256 = {json.dumps(digest)}\n")
                stream.write(f"cell_id = {cell_ids[index]}\n")
                stream.write(f"pft = {pfts[index]}\n")
                stream.write(f"grid_i = {locations[index][1]}\n")
                stream.write(f"grid_j = {locations[index][0]}\n")
                stream.write(f"record_count = {TAPE_RECORDS}\n")
                stream.write(f"layer_count = {NLAYER}\n")
                stream.write(f"bedrock_layer = {bedrock}\n")
                stream.write(f"layer_geometry = {json.dumps(staging.LAYER_GEOMETRY)}\n")
                stream.write(f"coverage_grid = {json.dumps(self.coverage_grid)}\n")
                stream.write(f"coverage_grid_sha256 = {json.dumps(sha256(self.coverage_grid))}\n")
                stream.write(f"provider = {json.dumps(self.provider)}\n")
                stream.write(f"provider_sha256 = {json.dumps(sha256(self.provider))}\n")
                for asset in self.forcing_assets:
                    stream.write("[[site.forcing_assets]]\n")
                    stream.write("role = {}\n".format(json.dumps(asset["role"])))
                    stream.write("path = {}\n".format(json.dumps(asset["path"])))
                    stream.write("sha256 = {}\n".format(json.dumps(asset["sha256"])))
                stream.write("[site.provenance]\n")
                stream.write("calendar_alignment = \"synthetic no-leap alignment\"\n")
                for asset in self.forcing_assets:
                    stream.write("[[site.provenance.forcing]]\n")
                    stream.write("source = {}\n".format(json.dumps(asset["path"])))
                    stream.write("sha256 = {}\n".format(json.dumps(asset["sha256"])))
                stream.write("[site.provenance.initial_checkpoint]\n")
                stream.write(f"source = {json.dumps(checkpoint)}\n")
                stream.write(f"sha256 = {json.dumps(checkpoint_sha)}\n")

    def _write_restart(self):
        locations = ((69, 110), (55, 1), (47, 120), (82, 40))
        with nc.Dataset(self.restart_path, "w") as dataset:
            dataset.createDimension("column", len(locations))
            dataset.createDimension("levgrnd", 25)
            dataset.createVariable("timemgr_rst_curr_ymd", "i4")[:] = 210101
            dataset.createVariable("timemgr_rst_curr_tod", "i4")[:] = 0
            dataset.createVariable("cols1d_ixy", "i4", ("column",))[:] = [
                i + 1 for _, i in locations
            ]
            dataset.createVariable("cols1d_jxy", "i4", ("column",))[:] = [
                j + 1 for j, _ in locations
            ]
            dataset.createVariable("cols1d_ityplun", "i4", ("column",))[:] = 1
            dataset.createVariable("cols1d_ityp", "i4", ("column",))[:] = 1
            dataset.createVariable("cols1d_active", "i4", ("column",))[:] = 1
            for pool_index, pool in enumerate(CLM_POOLS, start=1):
                values = dataset.createVariable(
                    f"{pool.lower()}c_vr", "f8", ("column", "levgrnd")
                )
                for site_index in range(len(locations)):
                    values[site_index, :] = (
                        pool_index * 100 + site_index * 10 + np.arange(25)
                    )

    def _write_history(self):
        locations = ((69, 110), (55, 1), (47, 120), (82, 40))
        with nc.Dataset(self.history_path, "w") as dataset:
            for name, length in (
                ("time", HISTORY_RECORDS),
                ("bounds", 2),
                ("levsoi", NLAYER),
                ("levgrnd", 25),
                ("levdcmp", 25),
                ("column", 4),
            ):
                dataset.createDimension(name, length)
            time = dataset.createVariable("time", "f8", ("time",))
            time.units = "days since 0001-01-01 00:00:00"
            endpoints = 7300.0 + np.arange(1, HISTORY_RECORDS + 1) / 48.0
            time[:] = endpoints
            dataset.createVariable("time_bounds", "f8", ("time", "bounds"))[:] = np.column_stack(
                (endpoints - 1.0 / 48.0, endpoints)
            )
            dataset.createVariable("mcdate", "i4", ("time",))[:] = 210101
            dataset.createVariable("mcsec", "i4", ("time",))[:] = (
                np.arange(1, HISTORY_RECORDS + 1) * 1800
            ) % 86400
            dataset.createVariable("cols1d_ixy", "i4", ("column",))[:] = [
                i + 1 for _, i in locations
            ]
            dataset.createVariable("cols1d_jxy", "i4", ("column",))[:] = [
                j + 1 for j, _ in locations
            ]
            dataset.createVariable("cols1d_lat", "f8", ("column",))[:] = 1
            dataset.createVariable("cols1d_lon", "f8", ("column",))[:] = 1
            dataset.createVariable("cols1d_itype_col", "i4", ("column",))[:] = 1
            dataset.createVariable("cols1d_itype_lunit", "i4", ("column",))[:] = 1
            dataset.createVariable("cols1d_active", "i4", ("column",))[:] = 1
            dataset.createVariable("cols1d_wtgcell", "f8", ("column",))[:] = 1

            for pool_index, pool in enumerate(CLM_POOLS):
                dataset.createVariable(
                    f"{pool}C_vr", "f8", ("time", "levsoi", "column")
                )[:] = 1
                transported = dataset.createVariable(
                    f"{pool}C_EXT_TRANSP_vr",
                    "f8",
                    ("time", "levsoi", "column"),
                )
                direct = dataset.createVariable(
                    f"{pool}C_EXT_DIRECT_vr",
                    "f8",
                    ("time", "levsoi", "column"),
                )
                direct[:] = 0
                for site_index, site in enumerate(SITE_ORDER):
                    transported[:, :, site_index : site_index + 1] = np.broadcast_to(
                        self.expected[site][:, pool_index][None, :] * 1000.0,
                        (HISTORY_RECORDS, NLAYER),
                    )[:, :, None]

            for name in DRIVER_FIELDS:
                vertical = "levgrnd" if name in ("TSOI", "SOILPSI") else (
                    "levdcmp" if name in ("FPI_vr", "SOM_DIFFUS_COEF") else "levsoi"
                )
                dataset.createVariable(
                    name, "f8", ("time", vertical, "column")
                )[:] = 1

    def test_staging_and_reduced_bundle_contract(self):
        restart_digest = sha256(self.restart_path)
        provenance = stage(
            self.manifest_path,
            self.sites_path,
            self.runtime_path,
            self.provenance_path,
            self.restart_path,
            restart_digest,
        )
        self.assertEqual(provenance["record_count"], TAPE_RECORDS)
        self.assertEqual(
            list(provenance["site_gridcell"].values()),
            [10047, 7922, 6889, 11849],
        )
        with open(self.runtime_path, encoding="ascii") as stream:
            self.assertEqual(stream.readline().strip(), "CLIMALAND_CASA_LITTER_V1")
            self.assertEqual(
                stream.readline().strip(), "4 20 7 480 1800 210101 0"
            )
            self.assertEqual(provenance["tape_start_ymd"], 210101)
            self.assertEqual(provenance["tape_start_tod"], 0)

        output_dir = os.path.join(self.root, "bundle")
        output_manifest = reduce_and_validate(
            self.history_path,
            self.manifest_path,
            self.sites_path,
            self.provenance_path,
            self.restart_path,
            output_dir,
        )
        validated = validate_bundle(output_manifest)
        self.assertEqual(validated["restart_sha256"], restart_digest)
        self.assertEqual(len(validated["products"]), 4)
        for site_index, product in enumerate(validated["products"]):
            self.assertEqual(product["record_count"], HISTORY_RECORDS)
            self.assertIn("initial_state", product)
            initial_path = os.path.join(output_dir, product["initial_state"])
            with nc.Dataset(initial_path) as initial:
                self.assertEqual(
                    initial.schema,
                    "climaland-casa-clm5bgc-initial-state-v1",
                )
                self.assertEqual(initial.site_id, product["site"])
                self.assertEqual(initial.restart_sha256, restart_digest)
                self.assertEqual(
                    initial["carbon_pool"].shape,
                    (len(CLM_POOLS), NLAYER),
                )
                self.assertEqual(
                    initial["carbon_pool"][0, 0],
                    100 + site_index * 10,
                )

    def test_staging_rejects_missing_role_preserving_assets(self):
        with open(self.manifest_path, encoding="ascii") as stream:
            contents = stream.read()
        contents = contents.replace(
            'role = "phenology"',
            'role = "meteorology"',
            1,
        )
        with open(self.manifest_path, "w", encoding="ascii") as stream:
            stream.write(contents)
        with self.assertRaisesRegex(ValueError, "forcing asset roles"):
            stage(
                self.manifest_path,
                self.sites_path,
                self.runtime_path,
                self.provenance_path,
            )


    def test_staging_rejects_changed_manifest_contract(self):
        with open(self.manifest_path, encoding="ascii") as stream:
            contents = stream.read()
        contents = contents.replace(
            f"schema = {json.dumps(staging.SCHEMA)}",
            "schema = \"rewritten-schema\"",
            1,
        )
        with open(self.manifest_path, "w", encoding="ascii", newline="\n") as stream:
            stream.write(contents)
        with self.assertRaisesRegex(ValueError, "manifest schema"):
            stage(self.manifest_path, self.sites_path, self.runtime_path, self.provenance_path)

    def test_staging_rejects_rewritten_mapped_route(self):
        tape = os.path.join(self.root, f"{SITE_ORDER[0]}.nc")
        old_digest = sha256(tape)
        with nc.Dataset(tape, "r+") as dataset:
            dataset["transported_carbon_input"][0, 0, 0] += 1e-12
        new_digest = sha256(tape)
        with open(self.manifest_path, encoding="ascii") as stream:
            contents = stream.read()
        with open(self.manifest_path, "w", encoding="ascii", newline="\n") as stream:
            stream.write(contents.replace(old_digest, new_digest, 1))
        with self.assertRaisesRegex(ValueError, "sum of mapped routes"):
            stage(self.manifest_path, self.sites_path, self.runtime_path, self.provenance_path)

    def test_staging_rehashes_independent_validation_report(self):
        report = os.path.join(self.root, "independent_fortran_validation.toml")
        with open(report, "a", encoding="ascii") as stream:
            stream.write("# rewritten\n")
        with self.assertRaisesRegex(ValueError, "linked file is missing or changed"):
            stage(self.manifest_path, self.sites_path, self.runtime_path, self.provenance_path)

    def test_reduction_rejects_noncontiguous_absolute_time_bounds(self):
        restart_digest = sha256(self.restart_path)
        stage(
            self.manifest_path,
            self.sites_path,
            self.runtime_path,
            self.provenance_path,
            self.restart_path,
            restart_digest,
        )
        with nc.Dataset(self.history_path, "r+") as dataset:
            dataset["time_bounds"][10, 0] += 1.0 / 96.0
        with self.assertRaisesRegex(ValueError, "initial 1800-second prefix"):
            reduce_and_validate(
                self.history_path,
                self.manifest_path,
                self.sites_path,
                self.provenance_path,
                self.restart_path,
                os.path.join(self.root, "bad-clock-bundle"),
            )

    def test_long_window_reduction_includes_native_forcing(self):
        self.assertTrue(set(DRIVING_FIELDS).issubset(selected_fields()))

    def test_casa_bundle_preserves_full_tape_when_prefix_is_required(self):
        output = os.path.join(self.root, "prefix-bundle")
        copied_manifest, _ = copy_casa_bundle(
            self.manifest_path,
            output,
            HISTORY_RECORDS,
        )
        self.assertTrue(os.path.isfile(copied_manifest))
        copied_tape = os.path.join(
            output,
            "input",
            f"{SITE_ORDER[0]}.nc",
        )
        with nc.Dataset(copied_tape) as dataset:
            self.assertEqual(len(dataset.dimensions["time"]), TAPE_RECORDS)

    def test_daily_history_discovery_requires_one_file_per_day(self):
        rundir = os.path.join(self.root, "daily")
        os.makedirs(rundir)
        case = "forced"
        for day in range(10):
            path = os.path.join(rundir, f"{case}.clm2.h0.{day:03d}.nc")
            with nc.Dataset(path, "w") as dataset:
                dataset.createDimension("time", 48)
        self.assertEqual(len(daily_histories(rundir, case, 10)), 10)
        os.remove(os.path.join(rundir, f"{case}.clm2.h0.009.nc"))
        with self.assertRaisesRegex(ValueError, "expected 10 daily h0 files"):
            daily_histories(rundir, case, 10)

    def test_ten_day_source_manifest_is_canonical(self):
        restart_digest = sha256(self.restart_path)
        stage(
            self.manifest_path,
            self.sites_path,
            self.runtime_path,
            self.provenance_path,
            self.restart_path,
            restart_digest,
        )
        entries = [
            {
                "site": site,
                "day_index": day,
                "path": f"columns/{site}.day{day + 1:02d}.nc",
                "sha256": "0" * 64,
                "record_count": 48,
                "layer_count": 20,
                "column_count": 1,
            }
            for site in SITE_ORDER
            for day in range(10)
        ]
        args = SimpleNamespace(
            output=os.path.join(self.root, "ten-day-source"),
            casa_manifest=self.manifest_path,
            forcing_provenance=self.provenance_path,
            restart=self.restart_path,
        )
        with mock.patch(
            "package_forced_reference.reduce_histories", return_value=entries
        ):
            path = package_ten_day(
                args,
                [self.history_path] * 10,
                load_sites(self.sites_path),
                restart_digest,
            )
        with open(path, encoding="utf-8") as stream:
            manifest = json.load(stream)
        self.assertEqual(
            manifest["schema"],
            "climaland-casa-clm5bgc-ten-day-fortran-source-v1",
        )
        self.assertEqual(len(manifest["files"]), 40)
        self.assertEqual(
            [(entry["site"], entry["day"]) for entry in manifest["files"]],
            [(site, day) for site in SITE_ORDER for day in range(1, 11)],
        )
        self.assertTrue(
            all("day_index" not in entry for entry in manifest["files"])
        )

    def test_case_uses_the_minimal_forced_reference_tape(self):
        reference = os.path.dirname(os.path.dirname(__file__))
        with open(os.path.join(reference, "scripts", "hist_fields.sh"), encoding="ascii") as stream:
            fields = stream.read()
        with open(os.path.join(os.path.dirname(__file__), "create_case.sh"), encoding="ascii") as stream:
            launcher = stream.read()
        self.assertIn("FIELDS_CASA_FORCED=", fields)
        self.assertIn("hist_fincl1 = ", launcher)
        self.assertIn("hist_avgflag_pertape = 'A'", launcher)
        self.assertIn("do_harvest = .false.", launcher)
        self.assertIn("CASA-forced case requires do_harvest=.false.", launcher)
        self.assertNotIn(
            "hist_fincl1 = $FIELDS_INSTRUMENTED_TSTEP", launcher
        )

    def test_case_duration_is_bounded_to_one_no_leap_year(self):
        script = os.path.join(os.path.dirname(__file__), "create_case.sh")
        for days in ("0", "366", "not-an-integer"):
            completed = subprocess.run(
                ["bash", script, "--days", days, "--manifest", "absent"],
                text=True,
                capture_output=True,
            )
            self.assertEqual(completed.returncode, 2)
            self.assertIn("--days must be an integer in 1:365", completed.stderr)

    def test_runtime_staging_uses_only_the_requested_prefix(self):
        restart_digest = sha256(self.restart_path)
        provenance = stage(
            self.manifest_path,
            self.sites_path,
            self.runtime_path,
            self.provenance_path,
            self.restart_path,
            restart_digest,
            record_count=HISTORY_RECORDS,
        )
        self.assertEqual(provenance["record_count"], HISTORY_RECORDS)
        with open(self.runtime_path, encoding="ascii") as stream:
            stream.readline()
            self.assertEqual(
                stream.readline().strip(), "4 20 7 96 1800 210101 0"
            )

    def test_runtime_clock_origin_survives_restart_reference_changes(self):
        self.assertEqual(noleap_record_index(211231, 0, 210101, 0, 1800), 17472)
        self.assertEqual(noleap_record_index(211231, 1800, 210101, 0, 1800), 17473)
        self.assertEqual(noleap_record_index(220101, 0, 210101, 0, 1800), 17520)

    def test_bad_restart_digest_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "restart checksum mismatch"):
            stage(
                self.manifest_path,
                self.sites_path,
                self.runtime_path,
                self.provenance_path,
                self.restart_path,
                "0" * 64,
            )

    def test_case_local_source_hooks_are_applied_once(self):
        source_mods = os.path.join(self.root, "SourceMods", "src.clm")
        os.makedirs(source_mods)
        state_update = """  use SoilBiogeochemExternalInputMod     , only : ext_transp_c_col, ext_direct_c_col
             c = filter_soilc_with_inactive(fc)
             cs_soil%decomp_cpools_vr_col(c,j,i_met_lit) = value
             end if
          end do
       end do

       do g = bounds%begg, bounds%endg
       soilbiogeochem_carbonflux_inst, dribble_crophrv_xsmrpool_2atm, &
       instrument_c12_in)
    logical                              , intent(in)    :: dribble_crophrv_xsmrpool_2atm
    ! .true. only on the c12 call, so the input diagnostic is not fed isotope fluxes
    logical, intent(in), optional :: instrument_c12_in
    !
    ! !LOCAL VARIABLES:
    logical  :: instrument_c12
      instrument_c12 = .false.
      if (present(instrument_c12_in)) instrument_c12 = instrument_c12_in

      ! Below is the input into the soil biogeochemistry model
      endif

      ! Transported-path input diagnostic.
"""
        driver = """  use SoilHydrologyType               , only : soilhydrology_type
         soilbiogeochem_carbonflux_inst, dribble_crophrv_xsmrpool_2atm, &
         instrument_c12_in=.true.)
         soilbiogeochem_nitrogenstate_inst, soilbiogeochem_nitrogenflux_inst)

    call t_stopf('SoilBiogeochemLittVertTransp')
    end if
    call t_stopf('CNUpdate3')
"""
        mortality = """  use SoilBiogeochemCarbonStatetype  , only : soilbiogeochem_carbonstate_type
         p = filter_soilp(fp)

         ! patch-level carbon fluxes from gap-phase mortality
         p = filter_soilp(fp)

         ! patch-level carbon fluxes from harvest mortality
"""
        fire = """  use SoilBiogeochemCarbonStateType , only : soilbiogeochem_carbonstate_type
         p = filter_soilp(fp)

         ! displayed pools
"""
        balance = """       soilbiogeochem_carbonflux_inst, cnveg_carbonflux_inst, cnveg_carbonstate_inst)
    !
    ! !DESCRIPTION:
    ! !LOCAL VARIABLES:
    integer  :: c,err_index    ! indices
         ! calculate total column-level inputs
         col_cinputs = gpp(c)
         col_coutputs = er(c) + col_fire_closs(c) + col_hrv_xsmrpool_to_atm(c) + &
              col_xsmrpool_to_atm(c)
"""
        instance = """  use SoilBiogeochemExternalInputMod  , only : SoilBiogeochemExternalInputInit
       call SoilBiogeochemExternalInputInit(bounds)
"""
        for name, contents in (
            ("CNCStateUpdate1Mod.F90", state_update),
            ("CNCStateUpdate2Mod.F90", mortality),
            ("CNCStateUpdate3Mod.F90", fire),
            ("CNDriverMod.F90", driver),
            ("CNBalanceCheckMod.F90", balance),
            ("clm_instMod.F90", instance),
        ):
            with open(os.path.join(source_mods, name), "w", encoding="utf-8") as stream:
                stream.write(contents)

        patch_sources(source_mods)
        with open(
            os.path.join(source_mods, "CNCStateUpdate1Mod.F90"), encoding="utf-8"
        ) as stream:
            patched_state = stream.read()
        with open(
            os.path.join(source_mods, "CNDriverMod.F90"), encoding="utf-8"
        ) as stream:
            patched_driver = stream.read()
        with open(
            os.path.join(source_mods, "CNBalanceCheckMod.F90"), encoding="utf-8"
        ) as stream:
            patched_balance = stream.read()
        self.assertIn("force_casa_litter_in=.true.", patched_driver)
        with open(
            os.path.join(source_mods, "CNCStateUpdate2Mod.F90"), encoding="utf-8"
        ) as stream:
            patched_mortality = stream.read()
        with open(
            os.path.join(source_mods, "CNCStateUpdate3Mod.F90"), encoding="utf-8"
        ) as stream:
            patched_fire = stream.read()
        self.assertIn("casa_litter_save_post_transport", patched_driver)
        self.assertEqual(
            patched_balance.count("col_cinputs = col_cinputs + casa_litter_column_input(c)"),
            1,
        )
        self.assertIn("casa_litter_restore_turnover_donors", patched_driver)
        self.assertIn(
            "casa_litter_restore_turnover_donors(num_soilp, filter_soilp,",
            patched_driver,
        )
        forcing_source = os.path.join(
            os.path.dirname(__file__), "CASALitterForcingMod.F90"
        )
        self.assertEqual(
            patched_mortality.count("if (casa_litter_forced_column(c)) cycle"), 2
        )
        self.assertEqual(
            patched_fire.count("if (casa_litter_forced_column(c)) cycle"), 1
        )
        self.assertIn("col_coutputs = er(c)", patched_balance)
        with open(forcing_source, encoding="utf-8") as stream:
            forcing_module = stream.read()
        self.assertIn("forcing_start_ymd", forcing_module)
        self.assertIn("(year - start_year) * 365", forcing_module)
        self.assertIn("carbon_flux%leafc_to_litter_patch(p) * dt", forcing_module)
        self.assertIn("do fp = 1, num_soilp", forcing_module)
        self.assertIn("p = filter_soilp(fp)", forcing_module)
        self.assertNotIn("do p = bounds%begp, bounds%endp", forcing_module)
        self.assertIn("ext_transp_c_col(c,j,pool) * dzsoi_decomp(j)", forcing_module)
        self.assertIn("casa_litter_restore_post_transport", patched_driver)
        self.assertIn("casa_litter_replace_transported", patched_state)
        self.assertIn(".not. casa_litter_forced_column(c)", patched_state)


if __name__ == "__main__":
    unittest.main()
