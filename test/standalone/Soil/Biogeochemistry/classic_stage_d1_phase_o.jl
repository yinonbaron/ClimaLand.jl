using Test

include("classic_stage_d1_environmental_test_helpers.jl")

function d1_phase_o_hot_path!(cache, state, audit, plant, parameters)
    CLASSIC._finalize_stage_d1_phase_o!(
        cache,
        state,
        audit,
        plant,
        parameters,
    )
    return nothing
end

@testset "CLASSIC Stage D1 Phase O finalizes fluxes and sanitizes pools" begin
    FT = Float64
    @test isdefined(CLASSIC, :_stage_d1_phase_o_cache)
    @test isdefined(CLASSIC, :_finalize_stage_d1_phase_o!)
    isdefined(CLASSIC, :_stage_d1_phase_o_cache) || return
    isdefined(CLASSIC, :_finalize_stage_d1_phase_o!) || return

    state = d1_environmental_state(FT)
    threshold = d1_environmental_parameters(FT).stage_c.stage_b.zero
    tiny = threshold / FT(2)
    exact = threshold
    fill!(state.soil_nitrogen.ammonium, tiny)
    fill!(state.soil_nitrogen.nitrate, -tiny)
    fill!(state.soil_nitrogen.organic_litter, exact)
    fill!(state.soil_nitrogen.organic_soil, -exact)
    state.soil_nitrogen.moss_litter[1] = tiny
    state.soil_nitrogen.upland_moss_soil[1] = -tiny

    plant_values = ntuple(_ -> fill(FT(3), 1, CLASSIC.N_PFTS), 10)
    plant = CLASSIC.CLASSICPlantNitrogenState(plant_values..., FT[tiny])
    fill!(plant.green_leaf, tiny)
    fill!(plant.brown_leaf, FT(2))
    fill!(plant.stem, -tiny)
    fill!(plant.root, exact)
    plant_before = map(
        field -> copy(getproperty(plant, field)),
        propertynames(plant),
    )

    audit = d1_environmental_audit(FT, FT(91))
    fill!(audit.pft_and_bare.free_living_bnf, FT(1))
    fill!(audit.plant.natural_bnf, FT(2))
    fill!(audit.plant.anthropogenic_bnf, FT(3))
    fill!(audit.pft_and_bare.applied_fertilizer, FT(5))
    fill!(audit.pft_and_bare.ammonium_deposition, FT(7))
    fill!(audit.pft_and_bare.nitrate_deposition, FT(11))
    fill!(audit.pft_and_bare.volatilization, FT(13))
    fill!(audit.pft_and_bare.leaching, FT(17))
    fill!(audit.pft_and_bare.nitrification_no, FT(19))
    fill!(audit.pft_and_bare.nitrification_n2o, FT(23))
    fill!(audit.pft_and_bare.denitrification_no, FT(29))
    fill!(audit.pft_and_bare.denitrification_n2o, FT(31))
    fill!(audit.pft_and_bare.denitrification_n2, FT(37))
    expected_vascular_total_bnf = FT(1 + 2 + 3)
    expected_bare_total_bnf = FT(1)
    expected_vascular_net =
        expected_vascular_total_bnf + FT(5) + FT(7 + 11) - FT(13) -
        FT(17) - FT(19) - FT(23) - FT(29) - FT(31) - FT(37)
    expected_bare_net =
        expected_bare_total_bnf + FT(5) + FT(7 + 11) - FT(13) - FT(17) -
        FT(19) - FT(23) - FT(29) - FT(31) - FT(37)
    expected_biomass = tiny + FT(2) - tiny + exact

    cache = CLASSIC._stage_d1_phase_o_cache(FT)
    result = @inferred CLASSIC._finalize_stage_d1_phase_o!(
        cache,
        state,
        audit,
        plant,
        d1_environmental_parameters(FT),
    )
    @test result isa CLASSIC.CLASSICPlantNitrogenState{FT}
    @test result !== plant
    @test map(field -> getproperty(plant, field), propertynames(plant)) ==
          plant_before
    @test all(==(expected_biomass), audit.plant.vegetation_nitrogen_biomass)
    @test all(
        ==(expected_vascular_total_bnf),
        audit.pft_and_bare.total_bnf[:, 1:12],
    )
    @test audit.pft_and_bare.total_bnf[1, 13] === expected_bare_total_bnf
    @test all(
        ==(expected_vascular_net),
        audit.pft_and_bare.land_nitrogen_limitation_factor[:, 1:12],
    )
    @test audit.pft_and_bare.land_nitrogen_limitation_factor[1, 13] ===
          expected_bare_net
    @test all(value -> value === 0.0 && !signbit(value), state.soil_nitrogen.ammonium)
    @test all(value -> value === 0.0 && !signbit(value), state.soil_nitrogen.nitrate)
    @test all(==(exact), state.soil_nitrogen.organic_litter)
    @test all(==(-exact), state.soil_nitrogen.organic_soil)
    @test state.soil_nitrogen.moss_litter[1] === 0.0
    @test !signbit(state.soil_nitrogen.moss_litter[1])
    @test state.soil_nitrogen.upland_moss_soil[1] === 0.0
    @test !signbit(state.soil_nitrogen.upland_moss_soil[1])
    @test all(value -> value === 0.0 && !signbit(value), result.green_leaf)
    @test all(value -> value === 0.0 && !signbit(value), result.stem)
    @test all(==(exact), result.root)
    @test result.brown_leaf == plant.brown_leaf
    @test result.green_leaf_nonstructural == plant.green_leaf_nonstructural
    @test result.green_leaf_structural == plant.green_leaf_structural
    @test result.stem_nonstructural == plant.stem_nonstructural
    @test result.stem_structural == plant.stem_structural
    @test result.root_nonstructural == plant.root_nonstructural
    @test result.root_structural == plant.root_structural
    @test result.moss_biomass[1] === 0.0
    @test !signbit(result.moss_biomass[1])
    allocation_cache = CLASSIC._stage_d1_phase_o_cache(FT)
    allocation_parameters = d1_environmental_parameters(FT)
    d1_phase_o_hot_path!(allocation_cache, state, audit, result, allocation_parameters)
    @test @allocated(d1_phase_o_hot_path!(allocation_cache, state, audit, result, allocation_parameters)) == 0

    invalid_state = d1_environmental_state(FT)
    invalid_audit = d1_environmental_audit(FT, FT(71))
    invalid_plant = CLASSIC.CLASSICPlantNitrogenState(
        ntuple(_ -> zeros(FT, 1, CLASSIC.N_PFTS), 10)...,
        zeros(FT, 1),
    )
    invalid_audit.pft_and_bare.free_living_bnf[1, 1] = FT(NaN)
    state_before = map(
        field -> copy(getproperty(invalid_state.soil_nitrogen, field)),
        propertynames(invalid_state.soil_nitrogen),
    )
    audits_before = (
        copy(invalid_audit.plant.vegetation_nitrogen_biomass),
        copy(invalid_audit.pft_and_bare.total_bnf),
        copy(invalid_audit.pft_and_bare.land_nitrogen_limitation_factor),
    )
    @test_throws ArgumentError CLASSIC._finalize_stage_d1_phase_o!(
        CLASSIC._stage_d1_phase_o_cache(FT),
        invalid_state,
        invalid_audit,
        invalid_plant,
        d1_environmental_parameters(FT),
    )
    @test map(
        field -> getproperty(invalid_state.soil_nitrogen, field),
        propertynames(invalid_state.soil_nitrogen),
    ) == state_before
    @test (
        invalid_audit.plant.vegetation_nitrogen_biomass,
        invalid_audit.pft_and_bare.total_bnf,
        invalid_audit.pft_and_bare.land_nitrogen_limitation_factor,
    ) == audits_before
end
