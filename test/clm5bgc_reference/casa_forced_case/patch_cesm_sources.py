#!/usr/bin/env python3
"""Install narrow CASA forcing hooks into instrumented case-local CLM sources."""

import argparse
import os


def replace_once(text, old, new, label):
    count = text.count(old)
    if count != 1:
        raise ValueError(f"{label}: expected one source match, found {count}")
    return text.replace(old, new, 1)


def patch_state_update(path):
    with open(path, encoding="utf-8") as stream:
        text = stream.read()

    text = replace_once(
        text,
        "  use SoilBiogeochemExternalInputMod     , only : ext_transp_c_col, ext_direct_c_col\n",
        "  use SoilBiogeochemExternalInputMod     , only : ext_transp_c_col, ext_direct_c_col\n"
        "  use CASALitterForcingMod               , only : casa_litter_forced_column, &\n"
        "                                                    casa_litter_replace_transported\n",
        "CASA forcing imports",
    )
    text = replace_once(
        text,
        "             c = filter_soilc_with_inactive(fc)\n"
        "             cs_soil%decomp_cpools_vr_col(c,j,i_met_lit) =",
        "             c = filter_soilc_with_inactive(fc)\n"
        "             if (.not. casa_litter_forced_column(c)) then\n"
        "             cs_soil%decomp_cpools_vr_col(c,j,i_met_lit) =",
        "dynamic-land-use guard start",
    )
    marker = (
        "             end if\n"
        "          end do\n"
        "       end do\n\n"
        "       do g = bounds%begg, bounds%endg"
    )
    text = replace_once(
        text,
        marker,
        "             end if\n"
        "             end if\n"
        "          end do\n"
        "       end do\n\n"
        "       do g = bounds%begg, bounds%endg",
        "dynamic-land-use guard end",
    )
    text = replace_once(
        text,
        "       soilbiogeochem_carbonflux_inst, dribble_crophrv_xsmrpool_2atm, &\n"
        "       instrument_c12_in)\n",
        "       soilbiogeochem_carbonflux_inst, dribble_crophrv_xsmrpool_2atm, &\n"
        "       instrument_c12_in, force_casa_litter_in)\n",
        "CStateUpdate1 signature",
    )
    text = replace_once(
        text,
        "    logical                              , intent(in)    :: dribble_crophrv_xsmrpool_2atm\n"
        "    ! .true. only on the c12 call, so the input diagnostic is not fed isotope fluxes\n"
        "    logical, intent(in), optional :: instrument_c12_in\n"
        "    !\n"
        "    ! !LOCAL VARIABLES:\n"
        "    logical  :: instrument_c12\n",
        "    logical                              , intent(in)    :: dribble_crophrv_xsmrpool_2atm\n"
        "    ! .true. only on the c12 call, so the input diagnostic is not fed isotope fluxes\n"
        "    logical, intent(in), optional :: instrument_c12_in\n"
        "    logical, intent(in), optional :: force_casa_litter_in\n"
        "    !\n"
        "    ! !LOCAL VARIABLES:\n"
        "    logical  :: instrument_c12, force_casa_litter\n",
        "forcing option declaration",
    )
    text = replace_once(
        text,
        "      instrument_c12 = .false.\n"
        "      if (present(instrument_c12_in)) instrument_c12 = instrument_c12_in\n\n"
        "      ! Below is the input into the soil biogeochemistry model",
        "      instrument_c12 = .false.\n"
        "      if (present(instrument_c12_in)) instrument_c12 = instrument_c12_in\n"
        "      force_casa_litter = .false.\n"
        "      if (present(force_casa_litter_in)) force_casa_litter = force_casa_litter_in\n\n"
        "      ! Below is the input into the soil biogeochemistry model",
        "forcing option initialization",
    )
    text = replace_once(
        text,
        "      endif\n\n"
        "      ! Transported-path input diagnostic.",
        "      endif\n\n"
        "      if (force_casa_litter) then\n"
        "         call casa_litter_replace_transported(num_soilc, filter_soilc, cf_soil, dt)\n"
        "      end if\n\n"
        "      ! Transported-path input diagnostic.",
        "transported forcing call",
    )

    with open(path, "w", encoding="utf-8", newline="\n") as stream:
        stream.write(text)


def patch_mortality_donors(path):
    with open(path, encoding="utf-8") as stream:
        text = stream.read()
    text = replace_once(
        text,
        "  use SoilBiogeochemCarbonStatetype  , only : soilbiogeochem_carbonstate_type\n",
        "  use SoilBiogeochemCarbonStatetype  , only : soilbiogeochem_carbonstate_type\n"
        "  use PatchType                      , only : patch\n"
        "  use CASALitterForcingMod           , only : casa_litter_forced_column\n",
        "mortality forcing imports",
    )
    for label in ("gap-phase mortality", "harvest mortality"):
        text = replace_once(
            text,
            "         p = filter_soilp(fp)\n\n"
            f"         ! patch-level carbon fluxes from {label}\n",
            "         p = filter_soilp(fp)\n"
            "         c = patch%column(p)\n"
            "         if (casa_litter_forced_column(c)) cycle\n\n"
            f"         ! patch-level carbon fluxes from {label}\n",
            f"{label} donor suppression",
        )
    with open(path, "w", encoding="utf-8", newline="\n") as stream:
        stream.write(text)


def patch_fire_donors(path):
    with open(path, encoding="utf-8") as stream:
        text = stream.read()
    text = replace_once(
        text,
        "  use SoilBiogeochemCarbonStateType , only : soilbiogeochem_carbonstate_type\n",
        "  use SoilBiogeochemCarbonStateType , only : soilbiogeochem_carbonstate_type\n"
        "  use PatchType                     , only : patch\n"
        "  use CASALitterForcingMod          , only : casa_litter_forced_column\n",
        "fire forcing imports",
    )
    text = replace_once(
        text,
        "         p = filter_soilp(fp)\n\n"
        "         ! displayed pools\n",
        "         p = filter_soilp(fp)\n"
        "         c = patch%column(p)\n"
        "         if (casa_litter_forced_column(c)) cycle\n\n"
        "         ! displayed pools\n",
        "fire donor suppression",
    )
    with open(path, "w", encoding="utf-8", newline="\n") as stream:
        stream.write(text)


def patch_balance(path):
    with open(path, encoding="utf-8") as stream:
        text = stream.read()
    text = replace_once(
        text,
        "       soilbiogeochem_carbonflux_inst, cnveg_carbonflux_inst, cnveg_carbonstate_inst)\n"
        "    !\n"
        "    ! !DESCRIPTION:\n",
        "       soilbiogeochem_carbonflux_inst, cnveg_carbonflux_inst, cnveg_carbonstate_inst)\n"
        "    use CASALitterForcingMod, only : casa_litter_forced_column, &\n"
        "                                      casa_litter_column_input\n"
        "    !\n"
        "    ! !DESCRIPTION:\n",
        "balance forcing imports",
    )
    text = replace_once(
        text,
        "         ! calculate total column-level inputs\n"
        "         col_cinputs = gpp(c)\n",
        "         ! calculate total column-level inputs\n"
        "         col_cinputs = gpp(c)\n"
        "         if (casa_litter_forced_column(c)) then\n"
        "            col_cinputs = col_cinputs + casa_litter_column_input(c)\n"
        "         end if\n",
        "CASA external carbon budget",
    )
    text = replace_once(
        text,
        "         col_coutputs = er(c) + col_fire_closs(c) + col_hrv_xsmrpool_to_atm(c) + &\n"
        "              col_xsmrpool_to_atm(c)\n",
        "         if (casa_litter_forced_column(c)) then\n"
        "            col_coutputs = er(c)\n"
        "         else\n"
        "            col_coutputs = er(c) + col_fire_closs(c) + col_hrv_xsmrpool_to_atm(c) + &\n"
        "                 col_xsmrpool_to_atm(c)\n"
        "         end if\n",
        "suppressed native disturbance outputs",
    )
    with open(path, "w", encoding="utf-8", newline="\n") as stream:
        stream.write(text)


def patch_driver(path):
    with open(path, encoding="utf-8") as stream:
        text = stream.read()

    text = replace_once(
        text,
        "  use SoilHydrologyType               , only : soilhydrology_type\n",
        "  use SoilHydrologyType               , only : soilhydrology_type\n"
        "  use clm_time_manager                  , only : get_step_size\n"
        "  use CASALitterForcingMod            , only : casa_litter_save_post_transport, &\n"
        "                                                 casa_litter_restore_post_transport, &\n"
        "                                                 casa_litter_restore_turnover_donors\n",
        "driver forcing imports",
    )
    text = replace_once(
        text,
        "         soilbiogeochem_carbonflux_inst, dribble_crophrv_xsmrpool_2atm, &\n"
        "         instrument_c12_in=.true.)\n",
        "         soilbiogeochem_carbonflux_inst, dribble_crophrv_xsmrpool_2atm, &\n"
        "         instrument_c12_in=.true., force_casa_litter_in=.true.)\n"
        "    call casa_litter_restore_turnover_donors(num_soilp, filter_soilp, &\n"
        "         cnveg_carbonflux_inst, cnveg_carbonstate_inst, real(get_step_size(), r8))\n",
        "main carbon forcing flag",
    )
    text = replace_once(
        text,
        "         soilbiogeochem_nitrogenstate_inst, soilbiogeochem_nitrogenflux_inst)\n\n"
        "    call t_stopf('SoilBiogeochemLittVertTransp')",
        "         soilbiogeochem_nitrogenstate_inst, soilbiogeochem_nitrogenflux_inst)\n\n"
        "    call casa_litter_save_post_transport(bounds, soilbiogeochem_carbonstate_inst)\n\n"
        "    call t_stopf('SoilBiogeochemLittVertTransp')",
        "post-transport snapshot",
    )
    text = replace_once(
        text,
        "    end if\n"
        "    call t_stopf('CNUpdate3')\n",
        "    end if\n\n"
        "    call casa_litter_restore_post_transport(bounds, soilbiogeochem_carbonstate_inst)\n"
        "    call t_stopf('CNUpdate3')\n",
        "post-direct restoration",
    )

    with open(path, "w", encoding="utf-8", newline="\n") as stream:
        stream.write(text)


def patch_instance(path):
    with open(path, encoding="utf-8") as stream:
        text = stream.read()
    text = replace_once(
        text,
        "  use SoilBiogeochemExternalInputMod  , only : SoilBiogeochemExternalInputInit\n",
        "  use SoilBiogeochemExternalInputMod  , only : SoilBiogeochemExternalInputInit\n"
        "  use CASALitterForcingMod            , only : casa_litter_history_init\n",
        "instance forcing import",
    )
    text = replace_once(
        text,
        "       call SoilBiogeochemExternalInputInit(bounds)\n",
        "       call SoilBiogeochemExternalInputInit(bounds)\n"
        "       call casa_litter_history_init(bounds, soilstate_inst)\n",
        "texture history registration",
    )
    with open(path, "w", encoding="utf-8", newline="\n") as stream:
        stream.write(text)


def patch_sources(directory):
    state_update = os.path.join(directory, "CNCStateUpdate1Mod.F90")
    mortality_update = os.path.join(directory, "CNCStateUpdate2Mod.F90")
    fire_update = os.path.join(directory, "CNCStateUpdate3Mod.F90")
    balance = os.path.join(directory, "CNBalanceCheckMod.F90")
    driver = os.path.join(directory, "CNDriverMod.F90")
    instance = os.path.join(directory, "clm_instMod.F90")
    for path in (
        state_update, mortality_update, fire_update, balance, driver, instance
    ):
        if not os.path.isfile(path):
            raise FileNotFoundError(path)
    patch_state_update(state_update)
    patch_mortality_donors(mortality_update)
    patch_fire_donors(fire_update)
    patch_balance(balance)
    patch_driver(driver)
    patch_instance(instance)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("source_mods")
    args = parser.parse_args()
    patch_sources(args.source_mods)
    print(f"installed CASA forcing hooks in {args.source_mods}")


if __name__ == "__main__":
    main()
