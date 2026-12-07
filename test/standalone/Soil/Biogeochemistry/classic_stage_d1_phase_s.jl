using Test

include("classic_stage_d1_environmental_test_helpers.jl")

function d1_phase_s_fixture(::Type{FT}) where {FT}
    parameters = d1_environmental_parameters(FT)
    forcing = d1_environmental_forcing(FT)
    audit = d1_environmental_audit(FT, zero(FT))
    phase_o = CLASSIC._stage_d1_phase_o_cache(FT)
    phase_o.finalization_ready = true
    baseline_plant = CLASSIC.CLASSICPlantNitrogenState(
        ntuple(_ -> zeros(FT, 1, CLASSIC.N_PFTS), 10)...,
        zeros(FT, 1),
    )
    baseline = CLASSIC.CLASSICStageD1NitrogenInitializationCheckpoint(
        CLASSIC.CLASSICSoilNitrogenState(
            ntuple(_ -> zeros(FT, 1, CLASSIC.N_CATEGORIES), 4)...,
            zeros(FT, 1),
            zeros(FT, 1),
        ),
        baseline_plant,
    )
    return (; parameters, forcing, audit, phase_o, baseline)
end

@testset "CLASSIC Stage D1 Phase S owns frozen budget outputs" begin
    @test isdefined(CLASSIC, :CLASSICStageD1PhaseSCache)
    @test isdefined(CLASSIC, :_stage_d1_phase_s_cache)
    isdefined(CLASSIC, :CLASSICStageD1PhaseSCache) || return
    isdefined(CLASSIC, :_stage_d1_phase_s_cache) || return

    for FT in (Float32, Float64)
        cache = CLASSIC._stage_d1_phase_s_cache(FT)
        @test fieldnames(typeof(cache)) == (
            :ammonium_residual,
            :nitrate_residual,
            :plant_residual,
            :organic_residual,
            :coupled_residual,
            :candidates,
            :balance_ready,
        )
        @test size(cache.ammonium_residual) == (1, CLASSIC.N_CATEGORIES)
        @test size(cache.nitrate_residual) == (1, CLASSIC.N_CATEGORIES)
        @test size(cache.plant_residual) == (1, CLASSIC.N_PFTS)
        @test size(cache.organic_residual) == (1, CLASSIC.N_CATEGORIES)
        @test size(cache.coupled_residual) == (1,)
        @test length(cache.candidates) == 52
        @test all(iszero, cache.ammonium_residual)
        @test all(iszero, cache.nitrate_residual)
        @test all(iszero, cache.plant_residual)
        @test all(iszero, cache.organic_residual)
        @test all(iszero, cache.coupled_residual)
        @test all(iszero, cache.candidates)
        @test !cache.balance_ready
    end
end

@testset "CLASSIC Stage D1 Phase S publishes frozen residual formulas" begin
    @test isdefined(CLASSIC, :_prepare_stage_d1_phase_s_budgets!)
    isdefined(CLASSIC, :_prepare_stage_d1_phase_s_budgets!) || return
    for FT in (Float32, Float64)
        inputs = d1_phase_s_fixture(FT)
        cache = CLASSIC._stage_d1_phase_s_cache(FT)
        result = @inferred CLASSIC._prepare_stage_d1_phase_s_budgets!(
            cache,
            inputs.phase_o,
            inputs.baseline,
            inputs.audit,
            inputs.forcing,
            inputs.parameters,
        )
        @test result === nothing
        @test !cache.balance_ready
        @test all(iszero, cache.candidates)
        @test all(iszero, inputs.audit.budgets.ammonium_nitrogen_residual)
        @test all(iszero, inputs.audit.budgets.nitrate_nitrogen_residual)
        @test all(iszero, inputs.audit.budgets.plant_nitrogen_residual)
        @test all(iszero, inputs.audit.budgets.organic_nitrogen_residual)
        @test all(iszero, inputs.audit.budgets.coupled_nitrogen_residual)
    end
end

@testset "CLASSIC Stage D1 Phase S preserves frozen expression order" begin
    FT = Float64
    inputs = d1_phase_s_fixture(FT)
    pft = inputs.audit.pft_and_bare
    plant = inputs.audit.plant
    soil = inputs.phase_o.soil
    current_plant = inputs.phase_o.plant
    baseline_soil = inputs.baseline.soil_nitrogen
    baseline_plant = inputs.baseline.plant_nitrogen
    category = 1

    baseline_soil.ammonium[1, category] = 101.0
    pft.applied_fertilizer[1, category] = 2.0
    pft.ammonium_deposition[1, category] = 3.0
    pft.volatilization[1, category] = 5.0
    pft.nitrification[1, category] = 7.0
    pft.nitrification_no[1, category] = 11.0
    pft.nitrification_n2o[1, category] = 13.0
    pft.litter_mineralization[1, category] = 17.0
    pft.humus_mineralization[1, category] = 19.0
    pft.ammonium_immobilization[1, category] = 23.0
    plant.potential_ammonium_uptake[1, category] = 29.0
    plant.actual_ammonium_uptake[1, category] = 31.0
    soil.ammonium[1, category] = 37.0
    expected_ammonium = 101.0 + 2.0 + 3.0 - 5.0 - 7.0 - 11.0 - 13.0 +
                        17.0 + 19.0 - 23.0
    expected_ammonium -= 29.0 + 31.0

    baseline_soil.nitrate[1, category] = 103.0
    pft.nitrate_deposition[1, category] = 41.0
    pft.denitrification[1, category] = 43.0
    pft.leaching[1, category] = 47.0
    pft.nitrate_immobilization[1, category] = 53.0
    plant.potential_nitrate_uptake[1, category] = 59.0
    plant.actual_nitrate_uptake[1, category] = 61.0
    soil.nitrate[1, category] = 67.0
    expected_nitrate = 103.0 + 41.0 + 7.0 - 43.0 - 47.0 - 53.0
    expected_nitrate -= 59.0 + 61.0

    baseline_plant.green_leaf[1, category] = 71.0
    baseline_plant.brown_leaf[1, category] = 73.0
    baseline_plant.stem[1, category] = 79.0
    baseline_plant.root[1, category] = 83.0
    current_plant.green_leaf[1, category] = 89.0
    current_plant.brown_leaf[1, category] = 97.0
    current_plant.stem[1, category] = 107.0
    current_plant.root[1, category] = 109.0
    plant.natural_bnf[1, category] = 113.0
    plant.anthropogenic_bnf[1, category] = 127.0
    plant.leaf_nitrogen_litterfall[1, category] = 131.0
    plant.stem_nitrogen_litterfall[1, category] = 137.0
    plant.root_nitrogen_litterfall[1, category] = 139.0
    post_plant = 89.0 + 97.0 + 107.0 + 109.0
    pre_plant = 71.0 + 73.0 + 79.0 + 83.0
    expected_plant = pre_plant + (29.0 + 31.0 + 59.0 + 61.0) + 113.0 +
                     127.0 - 131.0 - 137.0 - 139.0

    baseline_soil.organic_litter[1, category] = 149.0
    baseline_soil.organic_soil[1, category] = 151.0
    soil.organic_litter[1, category] = 157.0
    soil.organic_soil[1, category] = 163.0
    pft.free_living_bnf[1, category] = 167.0
    expected_organic = 149.0 + 151.0 + 167.0 - 17.0 - 19.0 + 23.0 + 53.0
    expected_organic += 131.0 + 137.0 + 139.0

    cache = CLASSIC._stage_d1_phase_s_cache(FT)
    CLASSIC._prepare_stage_d1_phase_s_budgets!(
        cache,
        inputs.phase_o,
        inputs.baseline,
        inputs.audit,
        inputs.forcing,
        inputs.parameters,
    )
    @test cache.candidates[category] ===
          abs(37.0 - expected_ammonium)
    @test cache.candidates[CLASSIC.N_CATEGORIES + category] ===
          abs(67.0 - expected_nitrate)
    @test cache.candidates[2 * CLASSIC.N_CATEGORIES + category] ===
          abs(post_plant - expected_plant)
    @test cache.candidates[2 * CLASSIC.N_CATEGORIES + CLASSIC.N_PFTS + category] ===
          abs((157.0 + 163.0) - expected_organic)
end
