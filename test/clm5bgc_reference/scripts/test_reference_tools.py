#!/usr/bin/env python
"""Synthetic tests for the CLM5BGC reference extraction and validation tools."""

import os
import tempfile
import unittest

import netCDF4 as nc
import numpy as np

import compare_singlepoint_global as compare
import extract_bgc_columns as extraction
import validate_bgc_bundle as validation


class RecordingVariable:
    dimensions = ("time", "levsoi", "column")

    def __getitem__(self, key):
        self.key = key
        return np.empty((2, 2, 1))


class ReferenceToolTests(unittest.TestCase):
    def setUp(self):
        self.tempdir = tempfile.TemporaryDirectory()
        self.source = os.path.join(self.tempdir.name, "source.nc")
        self._write_source()

    def tearDown(self):
        self.tempdir.cleanup()

    def _write_source(self):
        with nc.Dataset(self.source, "w") as ds:
            for name, length in (
                ("time", 2), ("levsoi", 20), ("column", 3),
                ("gridcell", 2), ("landunit", 2), ("pft", 2),
                ("lat", 2), ("lon", 2),
            ):
                ds.createDimension(name, length)
            for dim, prefix, ix, jy in (
                ("gridcell", "grid1d_", [1, 2], [1, 1]),
                ("landunit", "land1d_", [1, 2], [1, 1]),
                ("column", "cols1d_", [1, 2, 2], [1, 1, 1]),
                ("pft", "pfts1d_", [1, 2], [1, 1]),
            ):
                ds.createVariable(prefix + "ixy", "i4", (dim,))[:] = ix
                ds.createVariable(prefix + "jxy", "i4", (dim,))[:] = jy
            ds.createVariable("cols1d_itype_lunit", "i4", ("column",))[:] = [1, 2, 1]
            ds.createVariable("cols1d_wtgcell", "f8", ("column",))[:] = [1, 0.25, 0.75]
            ds.createVariable("lat", "f8", ("lat",))[:] = [-1, 1]
            ds.createVariable("lon", "f8", ("lon",))[:] = [10, 20]
            pool = ds.createVariable("POOL", "f8", ("time", "levsoi", "column"))
            pool[:] = np.arange(2 * 20 * 3).reshape(2, 20, 3)
            wind = ds.createVariable("WIND", "f8", ("time", "lat", "lon"))
            wind[:] = np.arange(8).reshape(2, 2, 2)
            self._write_budget_fields(ds)

    @staticmethod
    def _write_budget_fields(ds):
        shape = (2, 20, 3)
        fields = {f"{pool}C_vr" for pool in validation.POOLS}
        fields.update(
            f"{pool}C_EXT_{path}_vr"
            for pool in validation.POOLS for path in ("TRANSP", "DIRECT")
        )
        fields.update(validation.TRANSPORT.values())
        for _, _, respiration, transfer in validation.CASCADE:
            fields.add(transfer)
            if respiration is not None:
                fields.add(respiration)
        for name in fields:
            ds.createVariable(name, "f8", ("time", "levsoi", "column"))[:] = np.zeros(shape)

        for name in ("SMINN_EXT_INPUT_vr", "NDEP_PROF", "NFIXATION_PROF"):
            ds.createVariable(name, "f8", ("time", "levsoi", "column"))[:] = 0.05
        for name, value in (("NDEP_TO_SMINN", 2), ("FERT_TO_SMINN", 1),
                            ("FFIX_TO_SMINN", 4)):
            ds.createVariable(name, "f8", ("time", "column"))[:] = value
        # Expected profile integral is 7, so overwrite the instrumented profile.
        ds.variables["SMINN_EXT_INPUT_vr"][:] = 0.35

    def test_subset_builds_index_before_read(self):
        variable = RecordingVariable()
        extraction.subset(
            variable,
            {"column": np.array([False, True, False])},
            time_slice=slice(0, 2),
        )
        self.assertEqual(variable.key[0], slice(0, 2))
        np.testing.assert_array_equal(variable.key[2], [1])

    def test_extract_slices_subgrids_and_rectilinear_forcing(self):
        out = os.path.join(self.tempdir.name, "site.nc")
        extraction.extract(self.source, out, 0, 1, "synthetic site")
        with nc.Dataset(out) as ds:
            self.assertEqual(len(ds.dimensions["column"]), 2)
            self.assertEqual(len(ds.dimensions["lat"]), 1)
            self.assertEqual(len(ds.dimensions["lon"]), 1)
            np.testing.assert_array_equal(ds.variables["WIND"][:], [[[1]], [[5]]])
            np.testing.assert_array_equal(
                ds.variables["POOL"][:, :, 0],
                np.arange(2 * 20 * 3).reshape(2, 20, 3)[:, :, 1],
            )

    def test_natural_column_selection_uses_actual_clm_identity_name(self):
        out = os.path.join(self.tempdir.name, "natural.nc")
        extraction.extract(
            self.source,
            out,
            0,
            1,
            "synthetic natural column",
            natural_column_only=True,
        )
        with nc.Dataset(out) as ds:
            self.assertEqual(len(ds.dimensions["column"]), 1)
            self.assertEqual(int(ds.variables["cols1d_itype_lunit"][0]), 1)
            np.testing.assert_array_equal(
                ds.variables["POOL"][:, :, 0],
                np.arange(2 * 20 * 3).reshape(2, 20, 3)[:, :, 2],
            )

    def test_comparison_selects_natural_column_and_lat_lon(self):
        indices = compare.site_indices([self.source], 0, 1)
        self.assertEqual(indices["column"], 2)
        data = np.arange(8).reshape(2, 2, 2)
        np.testing.assert_array_equal(
            compare.select_cell(data, ("time", "lat", "lon"), indices),
            [1, 5],
        )

    def test_comparison_reports_each_vertical_layer(self):
        a = np.arange(12).reshape(2, 3, 2)
        b = a.copy()
        b[:, 1, :] += 2
        layers = compare.compare_layers(a, b, ("time", "levsoi", "column"))
        self.assertEqual(len(layers), 3)
        self.assertEqual(layers[0], (0.0, 0.0))
        self.assertGreater(layers[1][0], 0)
        self.assertEqual(layers[2], (0.0, 0.0))

    def test_carbon_closure_detects_a_missing_input(self):
        good = validation.carbon_mass_closure([self.source], 1800)
        self.assertTrue(all(result[0] == 0 for result in good.values()))
        with nc.Dataset(self.source, "a") as ds:
            ds.variables["LITR1C_EXT_DIRECT_vr"][1, 0, 0] = 1
        bad = validation.carbon_mass_closure([self.source], 1800)
        self.assertGreater(bad["LITR1"][0], 0)

    def test_mineral_input_reconciliation(self):
        error = validation.mineral_input_relative_error([self.source], np.ones(20))
        self.assertLess(error, 1e-15)


if __name__ == "__main__":
    unittest.main()
