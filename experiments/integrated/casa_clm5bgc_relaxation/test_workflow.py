#!/usr/bin/env python3
"""Executable synthetic tests for the issue #93 relaxation workflow."""

import json
import os
import sys
import tempfile
import unittest

from workflow import (
    ACTIVE_LAYER_POLICY,
    CLAIMS,
    CONFIG_SCHEMA,
    HDF5_SIGNATURE,
    MODEL_POLICY,
    REPORT_SCHEMA,
    RESTART_SCHEMA,
    SCIENTIFIC_POLICY,
    SITES,
    YEAR_SECONDS,
    load_json,
    run_workflow,
    sha256,
    validate_output,
    validate_diagnostics,
    write_json,
)
from synthetic_year_runner import synthetic_diagnostics


class RelaxationWorkflowTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = self.temporary.name
        self.evidence = os.path.join(self.root, "annual_evidence")
        os.makedirs(self.evidence)
        self.annual_report = self._write_annual_evidence()
        self.initial_restart = self._write_initial_restart()
        self.forcing = os.path.join(self.root, "forcing_cycle_manifest.json")
        write_json(
            self.forcing,
            {
                "schema": "synthetic-native-forcing-cycle-v1",
                "calendar": "365_day",
                "source": "test-only deterministic forcing",
            },
        )
        self.config = self._write_config(maximum_years=12, threshold=2e-10)
        self.runner = [
            sys.executable,
            os.path.join(os.path.dirname(__file__), "synthetic_year_runner.py"),
        ]

    def tearDown(self):
        self.temporary.cleanup()

    def _write_annual_evidence(self):
        artifacts = {}
        for name in (
            "annual_manifest.json",
            "casa_litter_tape_manifest.toml",
            "casa_clm5bgc_ten_day_acceptance_report.json",
            "validated_annual_input_receipt.toml",
            "forcing_provenance.json",
            "reference_run_provenance.json",
        ):
            path = os.path.join(self.evidence, name)
            with open(path, "w", encoding="ascii", newline="\n") as stream:
                stream.write(f"synthetic issue #89 artifact: {name}\n")
            artifacts[name] = sha256(path)
        report_path = os.path.join(
            self.evidence, "casa_clm5bgc_hybrid_annual_report.toml"
        )
        with open(report_path, "w", encoding="ascii", newline="\n") as stream:
            stream.write('schema = "climaland-casa-clm5bgc-hybrid-annual-v1"\n')
            stream.write("accepted = true\n")
            stream.write("issue = 89\n")
            stream.write("site_order = [")
            stream.write(", ".join(json.dumps(site) for site in SITES))
            stream.write("]\n")
            pairs = (
                ("annual_manifest", "annual_manifest.json"),
                ("litter_manifest", "casa_litter_tape_manifest.toml"),
                ("ten_day_gate_report", "casa_clm5bgc_ten_day_acceptance_report.json"),
                ("input_receipt", "validated_annual_input_receipt.toml"),
                ("forcing_provenance_source", "forcing_provenance.json"),
                ("reference_run_provenance_source", "reference_run_provenance.json"),
            )
            for key, name in pairs:
                stream.write(f'{key} = "{name}"\n')
                stream.write(f'{key.replace("_source", "")}_sha256 = "{artifacts[name]}"\n')
            for site in SITES:
                stream.write("\n[[site]]\n")
                stream.write(f'site = "{site}"\n')
                stream.write("accepted = true\n")
        return report_path

    def _write_initial_restart(self):
        directory = os.path.join(self.root, "initial_restart")
        os.makedirs(directory)
        entries = []
        for site in SITES:
            name = f"{site}.hdf5"
            path = os.path.join(directory, name)
            with open(path, "wb") as stream:
                stream.write(HDF5_SIGNATURE)
                stream.write(f"synthetic initial state {site}\n".encode("ascii"))
            entries.append({"site": site, "path": name, "sha256": sha256(path)})
        bundle = os.path.join(directory, "restart_bundle.json")
        write_json(
            bundle,
            {
                "schema": RESTART_SCHEMA,
                "site_order": list(SITES),
                "time_seconds": 0,
                "representation": "standard ClimaLand HDF5 prognostic FieldVector per site",
                "contains_active_layer_memory": True,
                "site_restart": entries,
            },
        )
        return bundle

    def _write_config(self, maximum_years, threshold):
        path = os.path.join(self.root, f"config-{maximum_years}-{threshold}.json")
        write_json(
            path,
            {
                "schema": CONFIG_SCHEMA,
                "issue": 93,
                "calendar": "365_day",
                "initial_time_seconds": 0,
                "site_order": list(SITES),
                "annual_hybrid_evidence": {
                    "path": os.path.relpath(self.annual_report, self.root),
                    "sha256": sha256(self.annual_report),
                },
                "initial_restart_bundle": {
                    "path": os.path.relpath(self.initial_restart, self.root),
                    "sha256": sha256(self.initial_restart),
                },
                "forcing_cycle_manifest": {
                    "path": os.path.relpath(self.forcing, self.root),
                    "sha256": sha256(self.forcing),
                },
                "relaxation_policy": {
                    "initial_years": 10,
                    "maximum_years": maximum_years,
                    "consecutive_converged_years": 2,
                    "stock_relative_drift_threshold": threshold,
                    "flux_relative_drift_threshold": threshold,
                    "relative_scale_floor": 1e-12,
                },
                "quality_criteria": {
                    "minimum_pool_tolerance_kgC_m3": -5e-11,
                    "daily_budget_absolute_tolerance_kgC_m2": 1e-10,
                    "annual_budget_absolute_tolerance_kgC_m2": 1e-9,
                },
                "model_policy": MODEL_POLICY,
                "active_layer_policy": ACTIVE_LAYER_POLICY,
                "scientific_policy": SCIENTIFIC_POLICY,
            },
        )
        return path

    def test_initial_decade_continues_and_production_is_separate(self):
        output = os.path.join(self.root, "accepted")
        report = run_workflow(self.config, output, self.runner)
        self.assertTrue(report["accepted"])
        self.assertEqual(report["schema"], REPORT_SCHEMA)
        self.assertEqual(report["convergence_year"], 12)
        self.assertEqual(len(report["relaxation_years"]), 12)
        self.assertTrue(report["production_year"]["excluded_from_convergence"])
        self.assertEqual(report["claims"], CLAIMS)
        accepted_restart = os.path.join(
            output, report["accepted_relaxation_restart"]
        )
        self.assertEqual(sha256(accepted_restart), report["accepted_relaxation_restart_sha256"])
        production_manifest = load_json(
            os.path.join(output, report["production_year"]["year_manifest"])
        )
        self.assertEqual(
            production_manifest["input_restart_bundle_sha256"],
            report["accepted_relaxation_restart_sha256"],
        )
        self.assertEqual(production_manifest["start_time_seconds"], 12 * YEAR_SECONDS)
        self.assertEqual(validate_output(self.config, output), report)

    def test_nonconvergence_fails_without_production(self):
        config = self._write_config(maximum_years=10, threshold=1e-30)
        output = os.path.join(self.root, "not_converged")
        with self.assertRaisesRegex(ValueError, "maximum relaxation years"):
            run_workflow(config, output, self.runner)
        report = load_json(os.path.join(output, "relaxation_workflow_report.json"))
        self.assertFalse(report["accepted"])
        self.assertEqual(len(report["relaxation_years"]), 10)
        self.assertIsNone(report["production_year"])
        self.assertFalse(os.path.exists(os.path.join(output, "production")))

    def test_restart_tampering_fails_closed(self):
        output = os.path.join(self.root, "tampered")
        report = run_workflow(self.config, output, self.runner)
        bundle_path = os.path.join(output, report["accepted_relaxation_restart"])
        bundle = load_json(bundle_path)
        restart = os.path.join(os.path.dirname(bundle_path), bundle["site_restart"][0]["path"])
        with open(restart, "ab") as stream:
            stream.write(b"changed")
        with self.assertRaisesRegex(ValueError, "checksum mismatch"):
            validate_output(self.config, output)

    def test_depth_diagnostic_contract_fails_closed(self):
        diagnostic = synthetic_diagnostics(
            SITES[0], "production", 1, absolute_year=13
        )
        diagnostic_path = os.path.join(self.root, "diagnostic.json")
        del diagnostic["daily"]["decomposition_environment"]["fpi"]
        write_json(diagnostic_path, diagnostic)
        with self.assertRaisesRegex(ValueError, "fields changed"):
            validate_diagnostics(
                diagnostic_path,
                SITES[0],
                "production",
                1,
                load_json(self.config),
            )

        diagnostic = synthetic_diagnostics(
            SITES[0], "production", 1, absolute_year=13
        )
        diagnostic["daily"]["mapped_litter_input_kgC_m3"][
            "c_litter_metabolic"
        ][0][-1] = 1.0
        write_json(diagnostic_path, diagnostic)
        with self.assertRaisesRegex(ValueError, "nonzero below bedrock"):
            validate_diagnostics(
                diagnostic_path,
                SITES[0],
                "production",
                1,
                load_json(self.config),
            )

        diagnostic = synthetic_diagnostics(
            SITES[0], "production", 1, absolute_year=13
        )
        diagnostic["daily"]["surface_litter_input_kgC_m2"][
            "c_litter_metabolic"
        ][0] *= 2
        write_json(diagnostic_path, diagnostic)
        with self.assertRaisesRegex(ValueError, "does not close"):
            validate_diagnostics(
                diagnostic_path,
                SITES[0],
                "production",
                1,
                load_json(self.config),
            )

    def test_runner_source_state_is_pinned_and_tamper_evident(self):
        output = os.path.join(self.root, "source-state")
        report = run_workflow(self.config, output, self.runner)
        year_path = os.path.join(
            output, report["relaxation_years"][0]["year_manifest"]
        )
        year_manifest = load_json(year_path)
        year_directory = os.path.dirname(year_path)
        provenance = load_json(
            os.path.join(year_directory, year_manifest["runner_provenance"]["path"])
        )
        source_state = provenance["source_state"]
        self.assertEqual(
            provenance["schema"],
            "climaland-casa-clm5bgc-native-runner-provenance-v2",
        )
        self.assertIsInstance(source_state["dirty"], bool)
        self.assertEqual(
            source_state["untracked_scientific_sources"],
            sorted(
                source_state["untracked_scientific_sources"],
                key=lambda record: record["path"],
            ),
        )
        diff_path = os.path.join(
            year_directory, source_state["tracked_diff"]["path"]
        )
        with open(diff_path, "ab") as stream:
            stream.write(b"tampered\n")
        with self.assertRaisesRegex(
            ValueError, "tracked source diff checksum mismatch"
        ):
            validate_output(self.config, output)


if __name__ == "__main__":
    unittest.main()
