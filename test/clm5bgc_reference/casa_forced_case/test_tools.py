#!/usr/bin/env python3
"""Bounded synthetic tests for the CASA-forced CESM case tools."""

import hashlib
import json
import os
import tempfile
import unittest

import netCDF4 as nc
import numpy as np

from reduce_output import CLM_POOLS, DRIVER_FIELDS, reduce_and_validate, validate_bundle
from patch_cesm_sources import patch_sources
from stage_forcing import POOL_ORDER, SITE_ORDER, sha256, stage


NRECORD = 96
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
        self._write_sites()
        self.expected, records = self._write_tapes()
        self._write_manifest(records)
        self._write_history()
        self._write_restart()

    def tearDown(self):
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

    def _write_tapes(self):
        expected = {}
        records = []
        for site_index, site in enumerate(SITE_ORDER, start=1):
            path = os.path.join(self.root, f"{site}.nc")
            values = np.zeros((NLAYER, len(POOL_ORDER), NRECORD))
            values[:, :, :] = site_index * 1e-10
            expected[site] = values
            with nc.Dataset(path, "w") as dataset:
                dataset.createDimension("layer", NLAYER)
                dataset.createDimension("pool", len(POOL_ORDER))
                dataset.createDimension("time", NRECORD)
                dataset.schema = "climaland-casa-clm5bgc-litter-tape"
                dataset.site_id = site
                dataset.interval_seconds = 1800.0
                dataset.pool_names = ",".join(POOL_ORDER)
                dataset.createVariable("time", "f8", ("time",))[:] = (
                    np.arange(1, NRECORD + 1) * 1800.0
                )
                dataset.createVariable("active_layer", "i1", ("layer",))[:] = 1
                dataset.createVariable(
                    "transported_carbon_input", "f8", ("layer", "pool", "time")
                )[:] = values
                dataset.createVariable(
                    "direct_carbon_input", "f8", ("layer", "pool", "time")
                )[:] = 0
                dataset.createVariable("root_exudation", "f8", ("time",))[:] = 0
            records.append((site, os.path.basename(path), sha256(path)))
        return expected, records

    def _write_manifest(self, records):
        with open(self.manifest_path, "w", encoding="ascii") as stream:
            stream.write("interval_seconds = 1800.0\n")
            locations = ((70, 111), (56, 2), (48, 121), (83, 41))
            cell_ids = (10630, 152, 11568, 3923)
            pfts = (12, 10, 2, 7)
            for index, (site, path, digest) in enumerate(records):
                stream.write("\n[[site]]\n")
                stream.write(f'id = "{site}"\n')
                stream.write(f'tape = "{path}"\n')
                stream.write(f'sha256 = "{digest}"\n')
                stream.write(f"cell_id = {cell_ids[index]}\n")
                stream.write(f"pft = {pfts[index]}\n")
                stream.write(f"grid_i = {locations[index][1]}\n")
                stream.write(f"grid_j = {locations[index][0]}\n")
                for role in (
                    "meteorology",
                    "soil",
                    "casa_c_parameters",
                    "phenology",
                    "fixture_manifest",
                    "checkpoint_bundle",
                ):
                    asset = os.path.join(self.root, f"{site}_{role}.dat")
                    with open(asset, "wb") as output:
                        output.write(f"{site}:{role}".encode("ascii"))
                    stream.write("[[site.forcing_assets]]\n")
                    stream.write(f'role = "{role}"\n')
                    stream.write(f'path = "{asset}"\n')
                    stream.write(f'sha256 = "{sha256(asset)}"\n')

    def _write_restart(self):
        locations = ((69, 110), (55, 1), (47, 120), (82, 40))
        with nc.Dataset(self.restart_path, "w") as dataset:
            dataset.createDimension("column", len(locations))
            dataset.createDimension("levgrnd", 25)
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
                ("time", NRECORD),
                ("bounds", 2),
                ("levsoi", NLAYER),
                ("levgrnd", 25),
                ("levdcmp", 25),
                ("column", 4),
            ):
                dataset.createDimension(name, length)
            time = dataset.createVariable("time", "f8", ("time",))
            time.units = "days since 0021-01-01 00:00:00"
            time[:] = np.arange(1, NRECORD + 1) / 48.0
            dataset.createVariable("time_bounds", "f8", ("time", "bounds"))[:] = 0
            dataset.createVariable("mcdate", "i4", ("time",))[:] = 210101
            dataset.createVariable("mcsec", "i4", ("time",))[:] = (
                np.arange(1, NRECORD + 1) * 1800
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
                    transported[:, :, site_index] = (
                        self.expected[site][:, pool_index, :].T * 1000.0
                    )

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
        self.assertEqual(provenance["record_count"], NRECORD)
        self.assertEqual(
            list(provenance["site_gridcell"].values()),
            [10047, 7922, 6889, 11849],
        )
        with open(self.runtime_path, encoding="ascii") as stream:
            self.assertEqual(stream.readline().strip(), "CLIMALAND_CASA_LITTER_V1")
            self.assertEqual(stream.readline().strip(), "4 20 7 96 1800")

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
        instance = """  use SoilBiogeochemExternalInputMod  , only : SoilBiogeochemExternalInputInit
       call SoilBiogeochemExternalInputInit(bounds)
"""
        for name, contents in (
            ("CNCStateUpdate1Mod.F90", state_update),
            ("CNDriverMod.F90", driver),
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
        self.assertIn("force_casa_litter_in=.true.", patched_driver)
        self.assertIn("casa_litter_save_post_transport", patched_driver)
        self.assertIn("casa_litter_restore_post_transport", patched_driver)
        self.assertIn("casa_litter_replace_transported", patched_state)
        self.assertIn(".not. casa_litter_forced_column(c)", patched_state)


if __name__ == "__main__":
    unittest.main()
