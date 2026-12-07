#!/usr/bin/env python3
"""Synthetic acceptance and fail-closed tests for the ten-day hybrid gate."""

import copy
import json
import os
import subprocess
import tempfile
import unittest

import netCDF4 as nc
import numpy as np

from ten_day_gate import (
    CHECKPOINT_RECORD,
    CLM_POOLS,
    DAYS,
    DRIVER_FIELDS,
    DRIVER_MANIFEST,
    DRIVER_SCHEMA,
    INTERVAL,
    POOLS,
    POOL_TOLERANCES,
    RECORDS,
    RECORDS_PER_DAY,
    REPORT_FILE,
    RESULT_MANIFEST,
    RESULT_SCHEMA,
    RESPIRATION_TOLERANCE,
    SITES,
    SITE_INDICES,
    SITE_RESULT_SCHEMA,
    TOLERANCE_SOURCE,
    calculate_report,
    sha256,
    validate_gate,
    write_report,
)


class TenDayGateTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = self.temporary.name
        os.makedirs(os.path.join(self.root, "driver"))
        os.makedirs(os.path.join(self.root, "results"))
        self._write_two_day_report()
        self._write_driver_bundle()
        self._write_result_bundle()

    def tearDown(self):
        self.temporary.cleanup()

    def _write_two_day_report(self):
        path = os.path.join(self.root, "casa_clm5bgc_two_day_hybrid_report.toml")
        with open(path, "w", encoding="ascii") as stream:
            stream.write('schema = "climaland-casa-clm5bgc-hybrid-parity-v1"\n')
            stream.write("interval_seconds = 1800\n")
            stream.write("record_count = 96\n")
            stream.write("accepted = true\n")
            stream.write("violations = []\n")
            stream.write(f'tolerance_source = "{TOLERANCE_SOURCE}"\n')
            stream.write(
                "respiration_absolute_tolerance_kgC_m3_s = "
                f"{RESPIRATION_TOLERANCE:.17e}\n"
            )
            stream.write("\n[pool_absolute_tolerance_kgC_m3]\n")
            for pool, tolerance in POOL_TOLERANCES.items():
                stream.write(f"{pool} = {tolerance:.17e}\n")
            for site in SITES:
                stream.write("\n[[site]]\n")
                stream.write(f'site = "{site}"\n')
                stream.write("accepted = true\n")
                stream.write("violations = []\n")
        self.two_day_path = path

    def _write_driver_file(self, path, site, day):
        first_step = (day - 1) * RECORDS_PER_DAY + 1
        steps = np.arange(first_step, first_step + RECORDS_PER_DAY)
        times = steps.astype(np.float64) * INTERVAL
        with nc.Dataset(path, "w") as dataset:
            dataset.site_id = site
            dataset.day_index = day
            for name, length in (
                ("time", RECORDS_PER_DAY),
                ("bounds", 2),
                ("levsoi", 20),
                ("levgrnd", 25),
                ("levdcmp", 25),
                ("column", 1),
            ):
                dataset.createDimension(name, length)
            dataset.createVariable("gate_step", "i4", ("time",))[:] = steps
            dataset.createVariable("gate_time_seconds", "f8", ("time",))[:] = times
            dataset.createVariable(
                "time_bounds_seconds", "f8", ("time", "bounds")
            )[:] = np.column_stack((times - INTERVAL, times))
            j, i = SITE_INDICES[site]
            dataset.createVariable("cols1d_ixy", "i4", ("column",))[:] = i + 1
            dataset.createVariable("cols1d_jxy", "i4", ("column",))[:] = j + 1
            dataset.createVariable("cols1d_itype_lunit", "i4", ("column",))[:] = 1
            for name in DRIVER_FIELDS:
                vertical = "levgrnd" if name in ("TSOI", "SOILPSI") else (
                    "levdcmp" if name in ("FPI_vr", "SOM_DIFFUS_COEF") else "levsoi"
                )
                dataset.createVariable(
                    name, "f8", ("time", vertical, "column")
                )[:] = 1
            for pool in CLM_POOLS:
                for suffix, value in (
                    ("C_vr", 1.0),
                    ("C_EXT_TRANSP_vr", 1e-7),
                    ("C_EXT_DIRECT_vr", 0.0),
                ):
                    dataset.createVariable(
                        f"{pool}{suffix}",
                        "f8",
                        ("time", "levsoi", "column"),
                    )[:] = value

    def _write_driver_bundle(self):
        provenance_path = os.path.join(self.root, "forcing_provenance.json")
        self._write_json(
            provenance_path,
            {
                "schema": "synthetic-casa-forcing-provenance-v1",
                "source": "synthetic test fixture",
            },
        )
        files = []
        for site in SITES:
            for day in range(1, DAYS + 1):
                relative = os.path.join("driver", f"{site}.day{day:02d}.nc")
                path = os.path.join(self.root, relative)
                self._write_driver_file(path, site, day)
                files.append(
                    {
                        "site": site,
                        "day": day,
                        "path": relative,
                        "sha256": sha256(path),
                        "record_count": RECORDS_PER_DAY,
                        "layer_count": 20,
                        "column_count": 1,
                    }
                )
        source_manifest_path = os.path.join(
            self.root, "ten_day_fortran_source_manifest.json"
        )
        self._write_json(
            source_manifest_path,
            {
                "schema": "synthetic-ten-day-fortran-source-v1",
                "casa_manifest": {"sha256": "c" * 64},
            },
        )
        manifest = {
            "schema": DRIVER_SCHEMA,
            "issue": 88,
            "interval_seconds": INTERVAL,
            "day_count": DAYS,
            "record_count": RECORDS,
            "records_per_day": RECORDS_PER_DAY,
            "site_order": list(SITES),
            "restart_source": "synthetic/year21-restart.nc",
            "restart_sha256": "a" * 64,
            "forcing_provenance": os.path.basename(provenance_path),
            "forcing_provenance_sha256": sha256(provenance_path),
            "source_fortran_manifest": os.path.basename(source_manifest_path),
            "source_fortran_manifest_sha256": sha256(source_manifest_path),
            "casa_manifest_sha256": "c" * 64,
            "files": files,
        }
        self._write_json(os.path.join(self.root, DRIVER_MANIFEST), manifest)

    def _site_result(self, site):
        records = []
        for step in range(1, RECORDS + 1):
            records.append(
                {
                    "step": step,
                    "day": (step - 1) // RECORDS_PER_DAY + 1,
                    "timestep_in_day": (step - 1) % RECORDS_PER_DAY + 1,
                    "time_seconds": step * INTERVAL,
                    "pool_absolute_error_kgC_m3": {
                        pool: tolerance / 10
                        for pool, tolerance in POOL_TOLERANCES.items()
                    },
                    "respiration_absolute_error_kgC_m3_s": RESPIRATION_TOLERANCE / 10,
                    "inventory_absolute_error_kgC_m2": 1e-12,
                    "minimum_pool_kgC_m3": 0.1,
                    "budget_residual_kgC_m2_s": 1e-16,
                }
            )
        return {
            "schema": SITE_RESULT_SCHEMA,
            "site": site,
            "interval_seconds": INTERVAL,
            "record_count": RECORDS,
            "layer_thickness_m": [0.5] * 20,
            "records": records,
            "daily_handoffs": [
                {
                    "day": day,
                    "fortran_step": day * RECORDS_PER_DAY,
                    "julia_step": day * RECORDS_PER_DAY,
                    "time_seconds": day * RECORDS_PER_DAY * INTERVAL,
                }
                for day in range(1, DAYS + 1)
            ],
            "checkpoint_restart": {
                "record": CHECKPOINT_RECORD,
                "time_seconds": CHECKPOINT_RECORD * INTERVAL,
                "replayed_record_count": RECORDS - CHECKPOINT_RECORD,
                "representation": "standard ClimaLand HDF5 FieldVector; transient, not bundled",
                "exact": True,
                "maximum_state_error": 0.0,
            },
            "soil_budget_absolute_error_kgC_m2": 2.0001e-9,
            "soil_budget_raw_residual_kgC_m2": 2.0001e-9,
            "cumulative_numerical_transport_adjustment_kgC_m2": -2e-9,
            "soil_budget_reconciled_absolute_error_kgC_m2": abs(
                2.0001e-9 - 2e-9
            ),
        }

    def _write_result_bundle(self):
        entries = []
        for site in SITES:
            relative = os.path.join("results", f"{site}.json")
            path = os.path.join(self.root, relative)
            self._write_json(path, self._site_result(site))
            entries.append({"site": site, "path": relative, "sha256": sha256(path)})
        driver_path = os.path.join(self.root, DRIVER_MANIFEST)
        manifest = {
            "schema": RESULT_SCHEMA,
            "issue": 88,
            "interval_seconds": INTERVAL,
            "day_count": DAYS,
            "record_count": RECORDS,
            "records_per_day": RECORDS_PER_DAY,
            "site_order": list(SITES),
            "driver_manifest": DRIVER_MANIFEST,
            "driver_manifest_sha256": sha256(driver_path),
            "source_two_day_report": os.path.basename(self.two_day_path),
            "source_two_day_report_sha256": sha256(self.two_day_path),
            "tolerance_source": TOLERANCE_SOURCE,
            "pool_absolute_tolerance_kgC_m3": POOL_TOLERANCES,
            "respiration_absolute_tolerance_kgC_m3_s": RESPIRATION_TOLERANCE,
            "site_results": entries,
        }
        self._write_json(os.path.join(self.root, RESULT_MANIFEST), manifest)

    @staticmethod
    def _write_json(path, value):
        with open(path, "w", encoding="ascii", newline="\n") as stream:
            json.dump(value, stream, indent=2, sort_keys=True)
            stream.write("\n")

    def test_acceptance_report_is_deterministic_and_complete(self):
        path, report = write_report(self.root)
        self.assertTrue(report["accepted"])
        summary = report["site_summary"][0]
        self.assertGreater(
            summary["soil_budget_absolute_error_kgC_m2"],
            report["soil_budget_absolute_tolerance_kgC_m2"],
        )
        self.assertLess(
            summary["soil_budget_reconciled_absolute_error_kgC_m2"],
            report["soil_budget_absolute_tolerance_kgC_m2"],
        )
        self.assertEqual(len(report["worst_pool_error"]), len(SITES) * len(POOLS))
        self.assertEqual(len(report["site_summary"]), len(SITES))
        self.assertEqual(validate_gate(self.root), report)
        first_digest = sha256(path)
        write_report(self.root)
        self.assertEqual(sha256(path), first_digest)

        sentinel = os.path.join(self.root, "annual-command-ran")
        command = [
            "bash",
            os.path.join(os.path.dirname(__file__), "guard_annual_submission.sh"),
            "--gate",
            self.root,
            "--",
            "/usr/bin/touch",
            sentinel,
        ]
        subprocess.run(command, check=True, capture_output=True, text=True)
        self.assertTrue(os.path.isfile(sentinel))

    def test_envelope_failure_blocks_stale_or_regenerated_report(self):
        result_path = os.path.join(self.root, "results", f"{SITES[0]}.json")
        with open(result_path, encoding="utf-8") as stream:
            result = json.load(stream)
        result["records"][96]["pool_absolute_error_kgC_m3"][POOLS[0]] = 1.0
        self._write_json(result_path, result)
        manifest_path = os.path.join(self.root, RESULT_MANIFEST)
        with open(manifest_path, encoding="utf-8") as stream:
            manifest = json.load(stream)
        manifest["site_results"][0]["sha256"] = sha256(result_path)
        self._write_json(manifest_path, manifest)

        report = calculate_report(self.root)
        self.assertFalse(report["accepted"])
        self.assertIn("step 97", report["violations"][0])
        write_report(self.root)
        with self.assertRaisesRegex(ValueError, "did not pass"):
            validate_gate(self.root)

        sentinel = os.path.join(self.root, "blocked-annual-command")
        command = [
            "bash",
            os.path.join(os.path.dirname(__file__), "guard_annual_submission.sh"),
            "--gate",
            self.root,
            "--",
            "/usr/bin/touch",
            sentinel,
        ]
        completed = subprocess.run(command, check=False, capture_output=True, text=True)
        self.assertNotEqual(completed.returncode, 0)
        self.assertFalse(os.path.exists(sentinel))

    def test_reconciled_budget_tampering_fails_closed(self):
        result_path = os.path.join(self.root, "results", f"{SITES[0]}.json")
        with open(result_path, encoding="utf-8") as stream:
            result = json.load(stream)
        result["soil_budget_reconciled_absolute_error_kgC_m2"] = 0.0
        self._write_json(result_path, result)
        manifest_path = os.path.join(self.root, RESULT_MANIFEST)
        with open(manifest_path, encoding="utf-8") as stream:
            manifest = json.load(stream)
        manifest["site_results"][0]["sha256"] = sha256(result_path)
        self._write_json(manifest_path, manifest)
        with self.assertRaisesRegex(ValueError, "reconciled soil budget fields disagree"):
            calculate_report(self.root)

    def test_source_provenance_tampering_fails_closed(self):
        source = os.path.join(self.root, "ten_day_fortran_source_manifest.json")
        self._write_json(source, {"tampered": True})
        with self.assertRaisesRegex(ValueError, "source manifest checksum"):
            calculate_report(self.root)

    def test_rejected_two_day_report_fails_closed(self):
        with open(self.two_day_path, encoding="ascii") as stream:
            report = stream.read()
        report = report.replace("accepted = true", "accepted = false")
        report = report.replace(
            "violations = []",
            'violations = ["temperate_freezethaw pool parity failed"]',
        )
        with open(self.two_day_path, "w", encoding="ascii", newline="\n") as stream:
            stream.write(report)
        manifest_path = os.path.join(self.root, RESULT_MANIFEST)
        with open(manifest_path, encoding="utf-8") as stream:
            manifest = json.load(stream)
        manifest["source_two_day_report_sha256"] = sha256(self.two_day_path)
        self._write_json(manifest_path, manifest)

        with self.assertRaisesRegex(ValueError, "not accepted"):
            calculate_report(self.root)

    def test_rejected_two_day_site_fails_closed(self):
        with open(self.two_day_path, encoding="ascii") as stream:
            report = stream.read()
        accepted_site = (
            f'site = "{SITES[0]}"\n'
            "accepted = true\n"
            "violations = []"
        )
        rejected_site = (
            f'site = "{SITES[0]}"\n'
            "accepted = false\n"
            'violations = ["pool parity failed"]'
        )
        report = report.replace(accepted_site, rejected_site, 1)
        with open(self.two_day_path, "w", encoding="ascii", newline="\n") as stream:
            stream.write(report)
        manifest_path = os.path.join(self.root, RESULT_MANIFEST)
        with open(manifest_path, encoding="utf-8") as stream:
            manifest = json.load(stream)
        manifest["source_two_day_report_sha256"] = sha256(self.two_day_path)
        self._write_json(manifest_path, manifest)

        with self.assertRaisesRegex(ValueError, "site .* not accepted"):
            calculate_report(self.root)

    def test_chronology_gap_fails_closed(self):
        driver_path = os.path.join(
            self.root, "driver", f"{SITES[0]}.day02.nc"
        )
        with nc.Dataset(driver_path, "a") as dataset:
            dataset.variables["gate_step"][0] += 1
        manifest_path = os.path.join(self.root, DRIVER_MANIFEST)
        with open(manifest_path, encoding="utf-8") as stream:
            manifest = json.load(stream)
        manifest["files"][1]["sha256"] = sha256(driver_path)
        self._write_json(manifest_path, manifest)
        result_manifest_path = os.path.join(self.root, RESULT_MANIFEST)
        with open(result_manifest_path, encoding="utf-8") as stream:
            result_manifest = json.load(stream)
        result_manifest["driver_manifest_sha256"] = sha256(manifest_path)
        self._write_json(result_manifest_path, result_manifest)
        with self.assertRaisesRegex(ValueError, "steps are not contiguous"):
            calculate_report(self.root)


if __name__ == "__main__":
    unittest.main()
