#!/usr/bin/env python3
"""Focused structural tests for the issue-89 annual input validator."""

import copy
import hashlib
import importlib.util
import json
import os
import tempfile
import unittest

import netCDF4 as nc
import numpy as np


HERE = os.path.dirname(os.path.abspath(__file__))
SPEC = importlib.util.spec_from_file_location(
    "casa_hybrid_annual_validate_inputs", os.path.join(HERE, "validate_inputs.py")
)
validator = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(validator)


def digest_bytes(value):
    return hashlib.sha256(value).hexdigest()


class AnnualInputValidatorTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = self.temporary.name
        self.bundle = os.path.join(self.root, "annual")
        self.tape_root = os.path.join(self.root, "tapes")
        os.makedirs(os.path.join(self.bundle, "columns"))
        os.makedirs(self.tape_root)
        self.original_days = validator.DAYS
        self.original_records = validator.RECORDS
        validator.DAYS = 1
        validator.RECORDS = validator.RECORDS_PER_DAY
        self.clm_restart_sha = digest_bytes(b"accepted year-21 CLM restart")
        self.casa_checkpoint_sha = digest_bytes(b"pre-historical CASA checkpoint")
        self.gate_report = os.path.join(self.root, "gate.json")
        self._write_json(self.gate_report, {"accepted": True})
        self.litter_manifest = self._write_litter_bundle()
        self.annual_manifest = self._write_annual_bundle()

    def tearDown(self):
        validator.DAYS = self.original_days
        validator.RECORDS = self.original_records
        self.temporary.cleanup()

    @staticmethod
    def _write_json(path, value):
        with open(path, "w", encoding="ascii", newline="\n") as stream:
            json.dump(value, stream, indent=2, sort_keys=True)
            stream.write("\n")

    def _write_litter_tape(self, site, checkpoint_source=None, checkpoint_sha=None):
        checkpoint_source = checkpoint_source or "CASA spinup archive/checkpoint.h5"
        checkpoint_sha = checkpoint_sha or self.casa_checkpoint_sha
        path = os.path.join(self.tape_root, f"{site}.nc")
        with nc.Dataset(path, "w") as dataset:
            dataset.site_id = site
            dataset.initial_checkpoint_source = checkpoint_source
            dataset.initial_checkpoint_sha256 = checkpoint_sha
            dataset.pool_names = ",".join(validator.TAPE_POOL_ORDER)
            dataset.createDimension("time", validator.RECORDS)
            dataset.createDimension("layer", 20)
            dataset.createDimension("pool", 7)
            dataset.createVariable("time", "f8", ("time",))[:] = (
                np.arange(1, validator.RECORDS + 1) * validator.INTERVAL
            )
            dataset.createVariable(
                "transported_carbon_input", "f8", ("time", "pool", "layer")
            )[:] = 1e-10
            dataset.createVariable(
                "direct_carbon_input", "f8", ("time", "pool", "layer")
            )[:] = 0
        return path

    def _write_site_scoped_litter_bundle(self):
        provenance_by_site = {}
        manifest = os.path.join(self.tape_root, "casa_litter_tape_manifest.toml")
        paths = []
        for site in validator.SITES:
            checkpoint = {
                "source": f"checkpoints/{site}.hdf5",
                "sha256": digest_bytes(f"checkpoint-{site}".encode("ascii")),
            }
            forcing = [
                {
                    "source": f"forcing/{site}-{year}.nc",
                    "sha256": digest_bytes(
                        f"forcing-{site}-{year}".encode("ascii")
                    ),
                }
                for year in (2000, 2001)
            ]
            provenance_by_site[site] = {
                "initial_checkpoint": checkpoint,
                "forcing": forcing,
                "calendar_alignment": "no-leap record endpoints",
            }
            paths.append(
                (
                    site,
                    self._write_litter_tape(
                        site, checkpoint["source"], checkpoint["sha256"]
                    ),
                )
            )

        with open(manifest, "w", encoding="ascii", newline="\n") as stream:
            stream.write(f'schema = "{validator.TAPE_SCHEMA}"\n')
            stream.write('calendar = "365_day"\n')
            stream.write(f"interval_seconds = {float(validator.INTERVAL)}\n")
            stream.write('provenance_scope = "site"\n')
            for site, path in paths:
                provenance = provenance_by_site[site]
                stream.write("\n[[site]]\n")
                stream.write(f'id = "{site}"\n')
                stream.write(f'tape = "{os.path.basename(path)}"\n')
                stream.write(f'sha256 = "{validator.sha256(path)}"\n')
                stream.write(f"record_count = {validator.RECORDS}\n")
                stream.write("layer_count = 20\n")
                stream.write(
                    f'provenance.calendar_alignment = "{provenance["calendar_alignment"]}"\n'
                )
                stream.write(
                    f'provenance.initial_checkpoint.source = "{provenance["initial_checkpoint"]["source"]}"\n'
                )
                stream.write(
                    f'provenance.initial_checkpoint.sha256 = "{provenance["initial_checkpoint"]["sha256"]}"\n'
                )
                for forcing in provenance["forcing"]:
                    stream.write("[[site.provenance.forcing]]\n")
                    stream.write(f'source = "{forcing["source"]}"\n')
                    stream.write(f'sha256 = "{forcing["sha256"]}"\n')
        return manifest, provenance_by_site

    def _write_litter_bundle(self):
        paths = [(site, self._write_litter_tape(site)) for site in validator.SITES]
        manifest = os.path.join(self.tape_root, "casa_litter_tape_manifest.toml")
        with open(manifest, "w", encoding="ascii", newline="\n") as stream:
            stream.write(f'schema = "{validator.TAPE_SCHEMA}"\n')
            stream.write('calendar = "365_day"\n')
            stream.write(f"interval_seconds = {float(validator.INTERVAL)}\n")
            stream.write("\n[provenance]\n")
            stream.write('calendar_alignment = "no-leap record endpoints"\n')
            stream.write("\n[provenance.initial_checkpoint]\n")
            stream.write('source = "CASA spinup archive/checkpoint.h5"\n')
            stream.write(f'sha256 = "{self.casa_checkpoint_sha}"\n')
            stream.write("\n[[provenance.forcing]]\n")
            stream.write('source = "pinned CASA forcing archive"\n')
            stream.write(f'sha256 = "{digest_bytes(b"CASA forcing")}"\n')
            for site, path in paths:
                stream.write("\n[[site]]\n")
                stream.write(f'id = "{site}"\n')
                stream.write(f'tape = "{os.path.basename(path)}"\n')
                stream.write(f'sha256 = "{validator.sha256(path)}"\n')
                stream.write(f"record_count = {validator.RECORDS}\n")
                stream.write("layer_count = 20\n")
        return manifest

    def _write_history(self, site, site_index):
        filename = f"clm5bgcref_{site}.h1.000.nc"
        path = os.path.join(self.bundle, "columns", filename)
        with nc.Dataset(path, "w") as dataset:
            for name, length in validator.HISTORY_DIMENSIONS.items():
                dataset.createDimension(name, length)
            for name, dimensions in validator.HISTORY_VARIABLES.items():
                dtype = "i4" if name in (
                    "mcdate",
                    "mcsec",
                    "nstep",
                    "cols1d_ixy",
                    "cols1d_jxy",
                    "cols1d_itype_lunit",
                ) else "f8"
                dataset.createVariable(name, dtype, dimensions)
            time = dataset.variables["time"]
            time.units = "days since 0021-01-01 00:00:00"
            time.calendar = "noleap"
            left, right, dates, seconds = validator.expected_clock(
                0, time.units, time.calendar
            )
            time[:] = right
            dataset.variables["time_bounds"][:] = np.column_stack((left, right))
            dataset.variables["mcdate"][:] = dates
            dataset.variables["mcsec"][:] = seconds
            dataset.variables["nstep"][:] = np.arange(
                1, validator.RECORDS_PER_DAY + 1
            )
            dataset.variables["cols1d_ixy"][:] = site_index + 1
            dataset.variables["cols1d_jxy"][:] = site_index + 11
            dataset.variables["cols1d_itype_lunit"][:] = 1
            dataset.variables["cols1d_wtgcell"][:] = 1
            for name in validator.HISTORY_VARIABLES:
                if name in (
                    "time",
                    "time_bounds",
                    "mcdate",
                    "mcsec",
                    "nstep",
                    "cols1d_ixy",
                    "cols1d_jxy",
                    "cols1d_itype_lunit",
                    "cols1d_wtgcell",
                ):
                    continue
                dataset.variables[name][:] = (
                    0 if name.endswith("C_EXT_DIRECT_vr") else 1
                )
        return path

    def _write_annual_bundle(self):
        forcing_path = os.path.join(self.bundle, "forcing_provenance.json")
        reference_path = os.path.join(self.bundle, "reference_run.json")
        self.reference_path = reference_path
        self._write_json(forcing_path, {"source": "pinned annual forcing"})
        self._write_json(
            reference_path,
            {
                "source": "CASA-forced CESM case",
                "execution_lineage": {
                    "schema": "climaland-casa-forced-cesm-run-lineage-v1",
                    "case": "synthetic",
                    "attempts": [
                        {"job_id": "first", "outcome": "failed", "source_mod_sha256": "1" * 64, "forcing_sha256": "2" * 64},
                        {"job_id": "continuation", "outcome": "success", "source_mod_sha256": "3" * 64, "forcing_sha256": "4" * 64},
                    ],
                    "history_segments": [
                        {"job_id": "first", "first_record": 1, "last_record": validator.RECORDS // 2},
                        {"job_id": "continuation", "first_record": validator.RECORDS // 2 + 1, "last_record": validator.RECORDS},
                    ],
                    "endpoint_restart_sha256": "5" * 64,
                },
            },
        )
        history_files = []
        for site_index, site in enumerate(validator.SITES):
            path = self._write_history(site, site_index)
            history_files.append(
                {
                    "site": site,
                    "day_index": 0,
                    "path": os.path.relpath(path, self.bundle),
                    "sha256": validator.sha256(path),
                    "record_count": validator.RECORDS_PER_DAY,
                    "layer_count": 20,
                    "column_count": 1,
                }
            )
        manifest = {
            "schema": validator.ANNUAL_SCHEMA,
            "calendar": "365_day",
            "interval_seconds": validator.INTERVAL,
            "day_count": validator.DAYS,
            "record_count": validator.RECORDS,
            "records_per_day": validator.RECORDS_PER_DAY,
            "site_order": list(validator.SITES),
            "accepted_ten_day_gate_report_sha256": validator.sha256(
                self.gate_report
            ),
            "accepted_restart_sha256": self.clm_restart_sha,
            "casa_initial_checkpoint_sha256": self.casa_checkpoint_sha,
            "litter_manifest_sha256": validator.sha256(self.litter_manifest),
            "forcing_provenance_source": os.path.basename(forcing_path),
            "forcing_provenance_sha256": validator.sha256(forcing_path),
            "reference_run_provenance": {
                "source": os.path.basename(reference_path),
                "sha256": validator.sha256(reference_path),
            },
            "independent_casa_source": "validated pre-historical CASA checkpoint",
            "history_files": history_files,
        }
        path = os.path.join(self.bundle, "annual_manifest.json")
        self._write_json(path, manifest)
        return manifest

    def test_history_contract_requires_native_atmospheric_forcing(self):
        column_fields = ("RAIN", "SNOW", "TBOT", "QBOT", "FLDS", "PBOT")
        for name in column_fields:
            self.assertEqual(validator.HISTORY_VARIABLES[name], ("time", "column"))
        for name in ("WIND", "FSDS"):
            self.assertEqual(
                validator.HISTORY_VARIABLES[name], ("time", "lat", "lon")
            )

    def test_distinct_casa_and_clm_checkpoints_are_accepted(self):
        casa_provenance = validator.validate_tapes(self.litter_manifest)
        checkpoint = casa_provenance["site"][validator.SITES[0]][
            "initial_checkpoint"
        ]
        self.assertEqual(checkpoint["sha256"], self.casa_checkpoint_sha)
        self.assertNotEqual(checkpoint["sha256"], self.clm_restart_sha)
        _, annual, _, _ = validator.validate_annual_manifest(
            self.bundle,
            self.gate_report,
            self.clm_restart_sha,
            casa_provenance,
            self.litter_manifest,
        )
        validator.validate_history_bundle(self.bundle, annual)
        self.assertEqual(
            checkpoint["source"], "CASA spinup archive/checkpoint.h5"
        )
        receipt = validator.provenance_receipt_values(casa_provenance)
        self.assertEqual(receipt["casa_initial_checkpoint_sha256"], checkpoint["sha256"])

        collapsed = copy.deepcopy(annual)
        collapsed["casa_initial_checkpoint_sha256"] = self.clm_restart_sha
        self._write_json(
            os.path.join(self.bundle, "annual_manifest.json"), collapsed
        )
        with self.assertRaisesRegex(ValueError, "independent"):
            collapsed_provenance = copy.deepcopy(casa_provenance)
            for site in validator.SITES:
                collapsed_provenance["site"][site]["initial_checkpoint"][
                    "sha256"
                ] = self.clm_restart_sha
            validator.validate_annual_manifest(
                self.bundle,
                self.gate_report,
                self.clm_restart_sha,
                collapsed_provenance,
                self.litter_manifest,
            )

    def test_incomplete_run_lineage_is_rejected_after_rehash(self):
        reference = validator.load_json(self.reference_path)
        reference["execution_lineage"]["history_segments"][-1]["last_record"] -= 1
        self._write_json(self.reference_path, reference)
        annual = copy.deepcopy(self.annual_manifest)
        annual["reference_run_provenance"]["sha256"] = validator.sha256(
            self.reference_path
        )
        self._write_json(os.path.join(self.bundle, "annual_manifest.json"), annual)
        casa = validator.validate_tapes(self.litter_manifest)
        with self.assertRaisesRegex(ValueError, "lineage.*cover"):
            validator.validate_annual_manifest(
                self.bundle,
                self.gate_report,
                self.clm_restart_sha,
                casa,
                self.litter_manifest,
            )

    def test_structural_history_tampering_is_rejected_after_rehash(self):
        entry = self.annual_manifest["history_files"][0]
        path = os.path.join(self.bundle, entry["path"])
        with nc.Dataset(path, "a") as dataset:
            dataset.renameVariable("PCT_SAND_vr", "PCT_SAND_TAMPERED_vr")
        entry["sha256"] = validator.sha256(path)
        with self.assertRaisesRegex(ValueError, "missing PCT_SAND_vr"):
            validator.validate_history_bundle(self.bundle, self.annual_manifest)

    def test_site_scoped_provenance_is_preserved_without_singular_hash(self):
        manifest, expected = self._write_site_scoped_litter_bundle()
        provenance = validator.validate_tapes(manifest)
        self.assertEqual(provenance["scope"], "site")
        self.assertEqual(provenance["site"], expected)
        self.assertEqual(
            len(
                {
                    record["initial_checkpoint"]["sha256"]
                    for record in provenance["site"].values()
                }
            ),
            len(validator.SITES),
        )

        annual = copy.deepcopy(self.annual_manifest)
        annual.pop("casa_initial_checkpoint_sha256")
        annual["litter_manifest_sha256"] = validator.sha256(manifest)
        annual["casa_site_provenance"] = [
            {"site": site, **expected[site]} for site in validator.SITES
        ]
        self._write_json(os.path.join(self.bundle, "annual_manifest.json"), annual)
        _, validated, _, _ = validator.validate_annual_manifest(
            self.bundle,
            self.gate_report,
            self.clm_restart_sha,
            provenance,
            manifest,
        )
        self.assertEqual(validated["casa_site_provenance"], annual["casa_site_provenance"])
        receipt = validator.provenance_receipt_values(provenance)
        self.assertNotIn("casa_initial_checkpoint_sha256", receipt)

    def test_site_scoped_tapes_reject_a_collapsed_annual_checkpoint(self):
        manifest, expected = self._write_site_scoped_litter_bundle()
        provenance = validator.validate_tapes(manifest)
        annual = copy.deepcopy(self.annual_manifest)
        annual["litter_manifest_sha256"] = validator.sha256(manifest)
        annual["casa_initial_checkpoint_sha256"] = expected[validator.SITES[0]][
            "initial_checkpoint"
        ]["sha256"]
        self._write_json(os.path.join(self.bundle, "annual_manifest.json"), annual)
        with self.assertRaisesRegex(ValueError, "site-scoped"):
            validator.validate_annual_manifest(
                self.bundle,
                self.gate_report,
                self.clm_restart_sha,
                provenance,
                manifest,
            )


if __name__ == "__main__":
    unittest.main()
