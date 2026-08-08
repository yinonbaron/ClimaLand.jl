#!/usr/bin/env python3
"""Focused end-to-end tests for the issue-88 real driver stager."""

import json
import os
import tempfile
import unittest

import netCDF4 as nc
import numpy as np

from stage_ten_day_driver import (
    DAYS,
    INTERVAL,
    RECORDS,
    RECORDS_PER_DAY,
    SITES,
    SOURCE_SCHEMA,
    sha256,
    stage_bundle,
)
from ten_day_gate import validate_driver_manifest
import test_gate


class TenDayDriverStagerTest(unittest.TestCase):
    def setUp(self):
        self.fixture = test_gate.TenDayGateTest(methodName="test_chronology_gap_fails_closed")
        self.fixture.setUp()
        self.source = self.fixture.root
        self.output = tempfile.TemporaryDirectory()
        self.casa_manifest = self._write_tapes()
        self.source_manifest = self._write_source_manifest()

    def tearDown(self):
        self.output.cleanup()
        self.fixture.tearDown()

    @staticmethod
    def _write_json(path, value):
        with open(path, "w", encoding="ascii", newline="\n") as stream:
            json.dump(value, stream, indent=2, sort_keys=True)
            stream.write("\n")

    def _write_tapes(self):
        paths = []
        for site in SITES:
            path = os.path.join(self.source, f"{site}.tape.nc")
            with nc.Dataset(path, "w") as dataset:
                dataset.createDimension("layer", 20)
                dataset.createDimension("pool", 7)
                dataset.createDimension("time", RECORDS)
                dataset.createVariable(
                    "transported_carbon_input",
                    "f8",
                    ("layer", "pool", "time"),
                )[:] = 1e-10
            paths.append((site, path))
        manifest = os.path.join(self.source, "casa_litter_tape_manifest.toml")
        with open(manifest, "w", encoding="ascii", newline="\n") as stream:
            stream.write('schema = "climaland-casa-clm5bgc-litter-tape"\n')
            for site, path in paths:
                stream.write("\n[[site]]\n")
                stream.write(f'id = "{site}"\n')
                stream.write(f'tape = "{os.path.basename(path)}"\n')
                stream.write(f'sha256 = "{sha256(path)}"\n')
        return manifest

    def _write_source_manifest(self):
        restart_sha = "a" * 64
        forcing = os.path.join(self.source, "forcing_provenance.json")
        with open(self.casa_manifest, "rb") as stream:
            import tomllib

            casa = tomllib.load(stream)
        self._write_json(
            forcing,
            {
                "source_manifest_sha256": sha256(self.casa_manifest),
                "restart_sha256": restart_sha,
                "tapes": [
                    {
                        "site": record["id"],
                        "path": record["tape"],
                        "sha256": record["sha256"],
                    }
                    for record in casa["site"]
                ],
            },
        )
        files = []
        for site in SITES:
            for day in range(1, DAYS + 1):
                relative = os.path.join("driver", f"{site}.day{day:02d}.nc")
                path = os.path.join(self.source, relative)
                files.append(
                    {
                        "site": site,
                        "day": day,
                        "path": relative,
                        "sha256": sha256(path),
                    }
                )
        manifest = {
            "schema": SOURCE_SCHEMA,
            "interval_seconds": INTERVAL,
            "day_count": DAYS,
            "record_count": RECORDS,
            "records_per_day": RECORDS_PER_DAY,
            "site_order": list(SITES),
            "restart_source": "accepted/year21.clm2.r.nc",
            "restart_sha256": restart_sha,
            "forcing_provenance": {
                "path": os.path.basename(forcing),
                "sha256": sha256(forcing),
            },
            "casa_manifest": {
                "path": os.path.basename(self.casa_manifest),
                "sha256": sha256(self.casa_manifest),
            },
            "files": files,
        }
        path = os.path.join(self.source, "ten_day_fortran_source_manifest.json")
        self._write_json(path, manifest)
        return path

    def test_stages_canonical_driver_and_validates_it(self):
        path = stage_bundle(self.source_manifest, self.output.name)
        self.assertTrue(os.path.isfile(path))
        _, manifest = validate_driver_manifest(self.output.name)
        self.assertEqual(len(manifest["files"]), len(SITES) * DAYS)
        self.assertEqual(manifest["casa_manifest_sha256"], sha256(self.casa_manifest))

    def test_rejects_fortran_transport_that_differs_from_tape(self):
        path = os.path.join(self.source, "driver", f"{SITES[0]}.day01.nc")
        with nc.Dataset(path, "a") as dataset:
            dataset.variables["LITR1C_EXT_TRANSP_vr"][0, 0, 0] *= 2
        with open(self.source_manifest, encoding="utf-8") as stream:
            manifest = json.load(stream)
        manifest["files"][0]["sha256"] = sha256(path)
        self._write_json(self.source_manifest, manifest)
        with self.assertRaisesRegex(ValueError, "differs from the CASA tape"):
            stage_bundle(self.source_manifest, self.output.name)


if __name__ == "__main__":
    unittest.main()
