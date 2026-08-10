using Test

const HistoricalCORPSESite = TestbedHistoricalCORPSESite

function write_corpse_restart_fixture(root)
    stage_root = joinpath(root, "stages", "03-spin_continuation")
    mkpath(stage_root)
    write(
        joinpath(stage_root, "grid.csv"),
        "ijcam,lat,lon,ivt_igbp,iso,landarea,wfield,wwilt,wsat," *
        "sand,silt,clay,iglac,ilake,ilat,ilon,iforcing,istart,iend\n" *
        "10997,8.53,285.0,14,1,1.0,0.49,0.10,0.60,0.2,0.3,0.5,0,0,1,1,1,1,1\n",
    )
    write(
        joinpath(stage_root, "casa_final.csv"),
        "casapool%clabile,casapool%cplant(LEAF)," *
        "casapool%cplant(WOOD),casapool%cplant(FROOT)," *
        "casapool%clitter(CWD)\n" *
        "10,20,30,40,50\n",
    )
    corpse_columns = [
        "ijgcm",
        "litlyr_unprotect_rhiz(LABILE)",
        "litlyr_unprotect_rhiz(RECALCTRNT)",
        "litlyr_unprotect_rhiz(DEADMICRB)",
        "litlyr_protect_rhiz(LABILE)",
        "litlyr_protect_rhiz(RECALCTRNT)",
        "litlyr_protect_rhiz(DEADMICRB)",
        "litlyr_livingMicrobeC_rhiz",
        "litlyr_CO2_rhiz",
        "litlyr_originalC_rhiz",
        "litlyr_unprotect_bulk(LABILE)",
        "litlyr_unprotect_bulk(RECALCTRNT)",
        "litlyr_unprotect_bulk(DEADMICRB)",
        "litlyr_protect_bulk(LABILE)",
        "litlyr_protect_bulk(RECALCTRNT)",
        "litlyr_protect_bulk(DEADMICRB)",
        "litlyr_livingMicrobeC_bulk",
        "litlyr_CO2_bulk",
        "litlyr_originalC_bulk",
        "soil_1_unprotect_rhiz(LABILE)",
        "soil_1_unprotect_rhiz(RECALCTRNT)",
        "soil_1_unprotect_rhiz(DEADMICRB)",
        "soil_1_protect_rhiz(LABILE)",
        "soil_1_protect_rhiz(RECALCTRNT)",
        "soil_1_protect_rhiz(DEADMICRB)",
        "soil_1_livingMicrobeC_rhiz",
        "soil_1_CO2_rhiz",
        "soil_1_originalC_rhiz",
        "soil_1_unprotect_bulk(LABILE)",
        "soil_1_unprotect_bulk(RECALCTRNT)",
        "soil_1_unprotect_bulk(DEADMICRB)",
        "soil_1_protect_bulk(LABILE)",
        "soil_1_protect_bulk(RECALCTRNT)",
        "soil_1_protect_bulk(DEADMICRB)",
        "soil_1_livingMicrobeC_bulk",
        "soil_1_CO2_bulk",
        "soil_1_originalC_bulk",
    ]
    values = ["10997"; string.(1:36)]
    write(
        joinpath(stage_root, "corpse_final.csv"),
        join(corpse_columns, ',') * "\n" * join(values, ',') * "\n",
    )
    return root
end

function empty_corpse_state()
    corpse_names =
        HistoricalCORPSESite.selected_corpse().CORPSE.PROGNOSTIC_VARIABLES
    corpse = NamedTuple{corpse_names}(
        ntuple(_ -> zeros(1), length(corpse_names)),
    )
    plant = (;
        c_labile = zeros(1),
        c_leaf = zeros(1),
        c_wood = zeros(1),
        c_fine_root = zeros(1),
    )
    return (; casa_plant = plant, corpse_soil = corpse)
end

@testset "CORPSE historical site restores the complete pinned state" begin
    mktempdir() do root
        write_corpse_restart_fixture(root)
        state = empty_corpse_state()
        grid = [(; cell_id = 10997)]

        restored = HistoricalCORPSESite.restore_spin_continuation_state!(
            state,
            grid,
            root,
        )

        @test restored === state
        @test only(state.casa_plant.c_labile) == 0.010
        @test only(state.casa_plant.c_leaf) == 0.020
        @test only(state.casa_plant.c_wood) == 0.030
        @test only(state.casa_plant.c_fine_root) == 0.040
        @test only(state.corpse_soil.c_litter_cwd) == 0.050
        @test only(state.corpse_soil.litter_rhiz_unprotected_labile) == 1
        @test only(state.corpse_soil.litter_bulk_original_carbon) == 18
        @test only(state.corpse_soil.soil_rhiz_cumulative_co2) == 26
        @test only(state.corpse_soil.soil_bulk_original_carbon) == 36
        @test Set(propertynames(state.corpse_soil)) == Set(
            HistoricalCORPSESite.selected_corpse().CORPSE.PROGNOSTIC_VARIABLES,
        )
    end
end

@testset "CORPSE historical site is registered at the shared seam" begin
    @test "CORPSE" in
          TestbedHistoricalSiteComparison.available_historical_site_models()
    comparison = HistoricalCORPSESite.comparison_contract(
        Dict("state" => Dict("all_match" => true)),
        Dict("all_match" => true),
    )

    @test comparison["fresh_fortran"]["authoritative"]
    @test comparison["fresh_fortran"]["all_match"]
    @test comparison["legacy_mean"]["status"] == "informational_only"
    @test comparison["legacy_mean"]["used_as_oracle"] == false
end

@testset "CORPSE historical diagnostics use common comparison units" begin
    state_names = getproperty.(
        HistoricalCORPSESite.native_corpse().REDUCED_STATE_VARIABLES,
        :name,
    )
    flux_names = getproperty.(
        HistoricalCORPSESite.native_corpse().REDUCED_FLUX_VARIABLES,
        :name,
    )
    reduced = (;
        annual_mean = Dict(
            name => fill(1000.0, 1, 114) for name in state_names
        ),
        annual_total = Dict(
            name => fill(1000.0, 1, 114) for name in flux_names
        ),
    )

    diagnostics = HistoricalCORPSESite.annual_diagnostics(
        reduced,
        fill(1000.0, 1, 114),
    )

    @test diagnostics["plant_carbon"]["units"] == "kg C m-2"
    @test diagnostics["plant_carbon"]["values"] == fill(4.0, 114)
    @test diagnostics["gpp"]["units"] == "kg C m-2 yr-1"
    @test diagnostics["gpp"]["values"] == fill(1.0, 114)
    @test diagnostics["autotrophic_respiration"]["values"] == zeros(114)
    @test diagnostics["heterotrophic_respiration"]["values"] == fill(2.0, 114)
    @test all(
        series["units"] == "kg C m-2" for
        series in values(diagnostics["model_specific"])
    )
end
