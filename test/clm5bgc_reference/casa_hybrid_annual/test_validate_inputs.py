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

    def _write_litter_tape(self, site):
        path = os.path.join(self.tape_root, f"{site}.nc")
        with nc.Dataset(path, "w") as dataset:
            dataset.site_id = site
            dataset.initial_checkpoint_source = "CASA spinup archive/checkpoint.h5"
            dataset.initial_checkpoint_sha256 = self.casa_checkpoint_sha
            dataset.pool_names = ",".join(validator.TAPE_POOL_ORDER)
            dataset.createDimension("time", validator.RECORDS)
            dataset.createDimension("layer", 20)
            dataset.createDimension("pool", 7)
            dataset.createVariable("time", "f8", ("time",))[:] = (
                np.arange(1, validator.RECORDS + 1) * validator.INTERVAL
            )
            dataset.createVariable(
                "transported_carbon_input", "f8", ("layer", "pool", "time")
            )[:] = 1e-10
            dataset.createVariable(
                "direct_carbon_input", "f8", ("layer", "pool", "time")
            )[:] = 0
        return path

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
        self._write_json(forcing_path, {"source": "pinned annual forcing"})
        self._write_json(reference_path, {"source": "CASA-forced CESM case"})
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

    def test_distinct_casa_and_clm_checkpoints_are_accepted(self):
        casa_source, casa_sha = validator.validate_tapes(self.litter_manifest)
        self.assertEqual(casa_sha, self.casa_checkpoint_sha)
        self.assertNotEqual(casa_sha, self.clm_restart_sha)
        _, annual, _, _ = validator.validate_annual_manifest(
            self.bundle,
            self.gate_report,
            self.clm_restart_sha,
            casa_sha,
            self.litter_manifest,
        )
        validator.validate_history_bundle(self.bundle, annual)
        self.assertEqual(casa_source, "CASA spinup archive/checkpoint.h5")

        collapsed = copy.deepcopy(annual)
        collapsed["casa_initial_checkpoint_sha256"] = self.clm_restart_sha
        self._write_json(
            os.path.join(self.bundle, "annual_manifest.json"), collapsed
        )
        with self.assertRaisesRegex(ValueError, "independent"):
            validator.validate_annual_manifest(
                self.bundle,
                self.gate_report,
                self.clm_restart_sha,
                self.clm_restart_sha,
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


if __name__ == "__main__":
    unittest.main()
