import copy
import hashlib
import importlib.util
import json
import pathlib
import tempfile
import unittest

import netCDF4
import numpy as np


HERE = pathlib.Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location(
    "stage_native_forcing", HERE / "stage_native_forcing.py"
)
STAGER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(STAGER)


def annual_manifest():
    entries = []
    for site in STAGER.SITES:
        for day in range(STAGER.DAYS):
            entries.append(
                {
                    "site": site,
                    "day_index": day,
                    "path": f"columns/clm5bgcref_{site}.h1.{day:03d}.nc",
                    "sha256": "a" * 64,
                    "record_count": STAGER.RECORDS_PER_DAY,
                    "layer_count": STAGER.LAYERS,
                    "column_count": 1,
                }
            )
    return {
        "schema": STAGER.ANNUAL_SCHEMA,
        "calendar": "365_day",
        "interval_seconds": STAGER.INTERVAL_SECONDS,
        "day_count": STAGER.DAYS,
        "record_count": STAGER.DAYS * STAGER.RECORDS_PER_DAY,
        "records_per_day": STAGER.RECORDS_PER_DAY,
        "site_order": list(STAGER.SITES),
        "history_files": entries,
    }


class ReducedHistoryContractTests(unittest.TestCase):
    def test_natural_column_requires_only_reduced_landunit_identity(self):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "reduced.nc"
            with netCDF4.Dataset(path, "w") as dataset:
                dataset.createDimension("column", 1)
                landunit = dataset.createVariable(
                    "cols1d_itype_lunit", "i4", ("column",)
                )
                landunit[:] = [1]
            with netCDF4.Dataset(path) as dataset:
                self.assertEqual(STAGER.natural_column(dataset), 0)


class SurfaceMetadataTests(unittest.TestCase):
    def write_surface(self, path, latitude=40.5, longitude=275.0):
        with netCDF4.Dataset(path, "w") as dataset:
            dataset.createDimension("nlevsoi", 10)
            dataset.createDimension("lsmlat", 1)
            dataset.createDimension("lsmlon", 1)
            sand = dataset.createVariable(
                "PCT_SAND", "f8", ("nlevsoi", "lsmlat", "lsmlon")
            )
            lat = dataset.createVariable("LATIXY", "f8", ("lsmlat", "lsmlon"))
            lon = dataset.createVariable("LONGXY", "f8", ("lsmlat", "lsmlon"))
            sand[:, 0, 0] = np.arange(10, 20)
            lat[0, 0] = latitude
            lon[0, 0] = longitude

    def canonical_sites(self):
        return {"sites": {site: {"i": 0, "j": 0} for site in STAGER.SITES}}

    def test_derives_geolocation_from_pinned_surface_dataset(self):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "surface.nc"
            self.write_surface(path)
            sand, locations = STAGER.read_site_surface(path, self.canonical_sites())
            for site in STAGER.SITES:
                self.assertEqual(sand[site].shape, (STAGER.LAYERS,))
                self.assertEqual(locations[site]["latitude_degrees_north"], 40.5)
                self.assertEqual(locations[site]["longitude_degrees_east"], 275.0)

    def test_rejects_invalid_surface_geolocation(self):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "surface.nc"
            self.write_surface(path, latitude=91)
            with self.assertRaisesRegex(ValueError, "geolocation is invalid"):
                STAGER.read_site_surface(path, self.canonical_sites())


    def test_site_forcing_pins_surface_coordinates(self):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "site.nc"
            scalars = {
                name: np.ones(1)
                for name in ("RAIN", "SNOW", "TBOT", "WIND", "QBOT", "PBOT", "FSDS", "FLDS")
            }
            layers = {
                name: np.ones((1, STAGER.LAYERS))
                for name in ("fpi", "anoxia", "sand_fraction_percent")
            }
            initial = {
                "pools": np.ones((len(STAGER.CLM_POOLS), STAGER.LAYERS)),
                "temperature": np.full(STAGER.LAYERS, 278.0),
                "liquid_water_kg_m2": np.ones(STAGER.LAYERS),
                "ice_water_kg_m2": np.zeros(STAGER.LAYERS),
                "current_year_maximum_active_layer_depth_m": 0.5,
                "previous_year_maximum_active_layer_depth_m": 0.4,
            }
            original_days = STAGER.DAYS
            original_records = STAGER.RECORDS_PER_DAY
            try:
                STAGER.DAYS = 1
                STAGER.RECORDS_PER_DAY = 1
                STAGER.write_site(
                    str(path),
                    STAGER.SITES[0],
                    scalars,
                    layers,
                    initial,
                    {
                        "latitude_degrees_north": 40.5,
                        "longitude_degrees_east": 275.0,
                    },
                )
            finally:
                STAGER.DAYS = original_days
                STAGER.RECORDS_PER_DAY = original_records
            with netCDF4.Dataset(path) as dataset:
                self.assertEqual(dataset.latitude_degrees_north, 40.5)
                self.assertEqual(dataset.longitude_degrees_east, 275.0)


class PrecipitationSignContractTests(unittest.TestCase):
    POLICY = {
        "schema": "climaland-casa-clm5bgc-precipitation-sign-v1",
        "conversion_location": "stage_native_forcing.write_site",
        "conversion_count": 1,
        "source_variables": ["RAIN", "SNOW"],
        "source_units": "mm s-1",
        "source_sign_convention": "nonnegative_downward",
        "native_variables": [
            "liquid_precipitation_m_s",
            "snow_precipitation_m_s",
        ],
        "native_units": "m s-1",
        "native_sign_convention": "negative_downward_into_soil",
        "formula": "native=-source*1e-3",
        "zero_normalization": "positive_zero",
    }

    def inputs(self):
        scalars = {
            "RAIN": np.asarray([0.0, 2.0, 4.0]),
            "SNOW": np.asarray([3.0, 0.0, 1.0]),
            "TBOT": np.asarray([270.0, 271.0, 272.0]),
            "WIND": np.asarray([1.0, 2.0, 3.0]),
            "QBOT": np.asarray([0.001, 0.002, 0.003]),
            "PBOT": np.asarray([90000.0, 90001.0, 90002.0]),
            "FSDS": np.asarray([10.0, 20.0, 30.0]),
            "FLDS": np.asarray([100.0, 200.0, 300.0]),
        }
        layers = {
            name: np.ones((3, STAGER.LAYERS))
            for name in ("fpi", "anoxia", "sand_fraction_percent")
        }
        initial = {
            "pools": np.ones((len(STAGER.CLM_POOLS), STAGER.LAYERS)),
            "temperature": np.full(STAGER.LAYERS, 278.0),
            "liquid_water_kg_m2": np.ones(STAGER.LAYERS),
            "ice_water_kg_m2": np.zeros(STAGER.LAYERS),
            "current_year_maximum_active_layer_depth_m": 0.5,
            "previous_year_maximum_active_layer_depth_m": 0.4,
        }
        return scalars, layers, initial

    def write(self, path, scalars):
        _, layers, initial = self.inputs()
        original_days = STAGER.DAYS
        original_records = STAGER.RECORDS_PER_DAY
        try:
            STAGER.DAYS = 1
            STAGER.RECORDS_PER_DAY = 3
            return STAGER.write_site(
                str(path),
                STAGER.SITES[0],
                scalars,
                layers,
                initial,
                {
                    "latitude_degrees_north": 40.5,
                    "longitude_degrees_east": 275.0,
                },
            )
        finally:
            STAGER.DAYS = original_days
            STAGER.RECORDS_PER_DAY = original_records

    def test_v2_staging_converts_rain_and_snow_once_with_receipt(self):
        self.assertEqual(STAGER.SCHEMA, "climaland-casa-clm5bgc-native-forcing-cycle-v2")
        self.assertEqual(STAGER.SITE_SCHEMA, "climaland-casa-clm5bgc-native-site-forcing-v2")
        self.assertEqual(STAGER.PRECIPITATION_SIGN_POLICY, self.POLICY)
        scalars, _, _ = self.inputs()
        original = {name: values.copy() for name, values in scalars.items()}
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "site.nc"
            receipt = self.write(path, scalars)
            for name in scalars:
                np.testing.assert_array_equal(scalars[name], original[name])
            with netCDF4.Dataset(path) as dataset:
                self.assertEqual(dataset.schema, STAGER.SITE_SCHEMA)
                policy = json.loads(dataset.precipitation_sign_policy)
                self.assertEqual(policy, self.POLICY)
                for source, target in (
                    ("RAIN", "liquid_precipitation_m_s"),
                    ("SNOW", "snow_precipitation_m_s"),
                ):
                    variable = dataset.variables[target]
                    expected = np.where(original[source] == 0, 0.0, -original[source] * 1e-3)
                    np.testing.assert_array_equal(variable[:], expected)
                    self.assertFalse(np.any(np.signbit(variable[:][expected == 0])))
                    self.assertEqual(variable.units, "m s-1")
                    self.assertEqual(variable.source_variable, source)
                    self.assertEqual(variable.source_units, "mm s-1")
                    self.assertEqual(variable.source_sign_convention, "nonnegative_downward")
                    self.assertEqual(variable.native_sign_convention, "negative_downward_into_soil")
                    self.assertEqual(variable.conversion_formula, "native=-source*1e-3")
                    self.assertEqual(variable.zero_normalization, "positive_zero")
                for source, target in (
                    ("TBOT", "air_temperature_K"),
                    ("WIND", "wind_speed_m_s"),
                    ("QBOT", "specific_humidity"),
                    ("PBOT", "surface_pressure_Pa"),
                    ("FSDS", "shortwave_down_W_m2"),
                    ("FLDS", "longwave_down_W_m2"),
                ):
                    np.testing.assert_array_equal(dataset.variables[target][:], original[source])
            self.assertEqual(receipt["policy"], self.POLICY)
            for source in ("RAIN", "SNOW"):
                record = receipt["variable"][source]
                native = np.where(original[source] == 0, 0.0, -original[source] * 1e-3)
                self.assertEqual(record["raw_canonical_sha256"], hashlib.sha256(np.ascontiguousarray(original[source], dtype="<f8").tobytes()).hexdigest())
                self.assertEqual(record["native_canonical_sha256"], hashlib.sha256(np.ascontiguousarray(native, dtype="<f8").tobytes()).hexdigest())
                self.assertEqual(record["raw_min"], float(np.min(original[source])))
                self.assertEqual(record["raw_max"], float(np.max(original[source])))
                self.assertEqual(record["native_min"], float(np.min(native)))
                self.assertEqual(record["native_max"], float(np.max(native)))
                self.assertEqual(record["maximum_relation_error"], 0.0)

    def test_rejects_negative_or_nonfinite_source_precipitation(self):
        for source, value in (("RAIN", -1.0), ("SNOW", -1.0), ("RAIN", np.nan), ("SNOW", np.inf)):
            scalars, _, _ = self.inputs()
            scalars[source][1] = value
            with tempfile.TemporaryDirectory() as directory:
                with self.assertRaisesRegex(ValueError, source):
                    self.write(pathlib.Path(directory) / "site.nc", scalars)

    def test_manifest_cross_links_all_site_conversion_receipts(self):
        receipts = {
            site: {
                "policy": copy.deepcopy(self.POLICY),
                "variable": {
                    name: {
                        "raw_canonical_sha256": (site[0] + name[0]).encode().hex().ljust(64, "0")[:64],
                        "native_canonical_sha256": (name[0] + site[0]).encode().hex().ljust(64, "0")[:64],
                        "raw_min": 0.0,
                        "raw_max": 1.0,
                        "native_min": -1e-3,
                        "native_max": 0.0,
                        "maximum_relation_error": 0.0,
                    }
                    for name in ("RAIN", "SNOW")
                },
            }
            for site in STAGER.SITES
        }
        receipt = STAGER.precipitation_manifest_receipt(receipts)
        self.assertEqual(receipt["policy"], self.POLICY)
        self.assertEqual([record["site"] for record in receipt["site"]], list(STAGER.SITES))
        for record in receipt["site"]:
            self.assertEqual(record["conversion"], receipts[record["site"]])
        mutated = copy.deepcopy(receipts)
        mutated[STAGER.SITES[0]]["policy"]["conversion_count"] = 2
        with self.assertRaisesRegex(ValueError, "policy"):
            STAGER.precipitation_manifest_receipt(mutated)

        source_history = {
            site: [{"path": f"{site}.nc", "sha256": "c" * 64}]
            for site in STAGER.SITES
        }
        original = copy.deepcopy(source_history)
        evidence = STAGER.forcing_source_evidence(source_history, receipts)
        self.assertEqual(source_history, original)
        self.assertEqual(evidence["source_history"], original)
        self.assertEqual(
            evidence["precipitation_sign_conversion"],
            STAGER.precipitation_manifest_receipt(receipts),
        )

    def test_complete_forcing_directory_publishes_atomically(self):
        with tempfile.TemporaryDirectory() as directory:
            staging = pathlib.Path(directory) / "forcing.tmp"
            output = pathlib.Path(directory) / "forcing"
            staging.mkdir()
            provider = pathlib.Path(directory) / "provider.jl"
            provider.write_text("module Provider\nend\n", encoding="utf-8")
            records = []
            for site in STAGER.SITES:
                path = staging / f"{site}.nc"
                path.write_bytes(site.encode())
                records.append(
                    {"site": site, "path": path.name, "sha256": STAGER.sha256(path)}
                )
            STAGER.write_json(
                str(staging / "native_forcing_cycle_manifest.json"),
                {
                    "schema": STAGER.SCHEMA,
                    "site_order": list(STAGER.SITES),
                    "site_forcing": records,
                    "site_provider": {
                        "path": str(provider),
                        "sha256": STAGER.sha256(provider),
                    },
                },
            )
            published = STAGER.publish_forcing_output(staging, output)
            self.assertEqual(
                published, str(output / "native_forcing_cycle_manifest.json")
            )
            self.assertFalse(staging.exists())
            self.assertTrue(output.is_dir())
            with self.assertRaisesRegex(ValueError, "paths"):
                STAGER.publish_forcing_output(staging, output)


class AnnualSourceContractTests(unittest.TestCase):
    def validate(self, manifest):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "annual_manifest.json"
            path.write_text(json.dumps(manifest), encoding="ascii")
            return STAGER.validate_annual_source(directory)

    def test_accepts_canonical_annual_manifest(self):
        _, records = self.validate(annual_manifest())
        self.assertEqual(len(records), len(STAGER.SITES) * STAGER.DAYS)
        self.assertTrue(records[(STAGER.SITES[0], 0)]["path"].endswith(".000.nc"))

    def test_rejects_duplicate_coverage(self):
        manifest = annual_manifest()
        manifest["history_files"][-1] = copy.deepcopy(manifest["history_files"][0])
        with self.assertRaisesRegex(ValueError, "duplicate coverage"):
            self.validate(manifest)

    def test_rejects_path_outside_bundle(self):
        manifest = annual_manifest()
        manifest["history_files"][0]["path"] = "../escaped.nc"
        with self.assertRaisesRegex(ValueError, "escapes its bundle"):
            self.validate(manifest)


if __name__ == "__main__":
    unittest.main()
