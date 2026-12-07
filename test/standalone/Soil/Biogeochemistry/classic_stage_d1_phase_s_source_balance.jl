using Test

include("classic_stage_d1_environmental_test_helpers.jl")

function d1_phase_s_source_inputs(::Type{FT}; spinfast = Int32(1)) where {FT}
    parameters = d1_environmental_parameters(FT; spinfast)
    forcing = d1_environmental_forcing(FT)
    audit = d1_environmental_audit(FT, zero(FT))
    phase_o = CLASSIC._stage_d1_phase_o_cache(FT)
    phase_o.finalization_ready = true
    baseline = CLASSIC.CLASSICStageD1NitrogenInitializationCheckpoint(
        CLASSIC.CLASSICSoilNitrogenState(
            ntuple(_ -> zeros(FT, 1, CLASSIC.N_CATEGORIES), 4)...,
            zeros(FT, 1),
            zeros(FT, 1),
        ),
        CLASSIC.CLASSICPlantNitrogenState(
            ntuple(_ -> zeros(FT, 1, CLASSIC.N_PFTS), 10)...,
            zeros(FT, 1),
        ),
    )
    grid_soil = CLASSIC._stage_d1_phase_p_grid_soil_cache(FT)
    grid_soil.grid_soil_ready = true
    grid_soil.bare_fraction[1] = one(FT)
    grid_balance = CLASSIC._stage_d1_phase_p_balance_cache(FT)
    grid_balance.balance_ready = true
    uptake = CLASSIC._stage_d1_plant_exchange_cache(FT)
    uptake.uptake_ready = true
    post_allocation = CLASSIC._stage_d1_post_allocation_cache(FT)
    post_allocation.allocation_applied_ready = true
    fertilizer = CLASSIC._stage_d1_fertilizer_balance_cache(FT)
    fertilizer.fertilizer_grid_ready = true
    cache = CLASSIC._stage_d1_phase_s_cache(FT)
    return (;
        cache,
        grid_soil,
        grid_balance,
        uptake,
        post_allocation,
        fertilizer,
        phase_o,
        baseline,
        audit,
        forcing,
        parameters,
    )
end

function d1_phase_s_source_call!(inputs)
    return CLASSIC._apply_stage_d1_phase_s!(
        inputs.cache,
        inputs.grid_soil,
        inputs.grid_balance,
        inputs.uptake,
        inputs.post_allocation,
        inputs.fertilizer,
        inputs.phase_o,
        inputs.baseline,
        inputs.audit,
        inputs.forcing,
        inputs.parameters,
    )
end

@testset "CLASSIC Stage D1 Phase S composes source balance and frozen budgets" begin
    @test isdefined(CLASSIC, :CLASSICStageD1BalanceError)
    @test isdefined(CLASSIC, :_apply_stage_d1_phase_s!)
    isdefined(CLASSIC, :CLASSICStageD1BalanceError) || return
    isdefined(CLASSIC, :_apply_stage_d1_phase_s!) || return
    for FT in (Float32, Float64)
        inputs = d1_phase_s_source_inputs(FT)
        result = @inferred d1_phase_s_source_call!(inputs)
        @test result === inputs.cache
        @test inputs.cache.balance_ready
        @test all(iszero, inputs.cache.candidates)
        @test all(iszero, inputs.audit.budgets.ammonium_nitrogen_residual)
        @test all(iszero, inputs.audit.budgets.nitrate_nitrogen_residual)
        @test all(iszero, inputs.audit.budgets.plant_nitrogen_residual)
        @test all(iszero, inputs.audit.budgets.organic_nitrogen_residual)
        @test all(iszero, inputs.audit.budgets.coupled_nitrogen_residual)
    end
end

@testset "CLASSIC Stage D1 Phase S preserves source first failure" begin
    inputs = d1_phase_s_source_inputs(Float64)
    fill!(inputs.audit.budgets.ammonium_nitrogen_residual, 71.0)
    fill!(inputs.audit.budgets.nitrate_nitrogen_residual, 73.0)
    fill!(inputs.audit.budgets.plant_nitrogen_residual, 79.0)
    fill!(inputs.audit.budgets.organic_nitrogen_residual, 83.0)
    fill!(inputs.audit.budgets.coupled_nitrogen_residual, 89.0)
    inputs.phase_o.soil.ammonium[1, 2] = 1.0
    inputs.phase_o.soil.nitrate[1, 1] = 1.0
    error = try
        d1_phase_s_source_call!(inputs)
        nothing
    catch exception
        exception
    end
    @test error isa CLASSIC.CLASSICStageD1BalanceError
    if error isa CLASSIC.CLASSICStageD1BalanceError
        @test error.code == Int32(-1)
        @test error.index == Int32(2)
    end
    @test !inputs.cache.balance_ready
    @test all(==(71.0), inputs.audit.budgets.ammonium_nitrogen_residual)
    @test all(==(73.0), inputs.audit.budgets.nitrate_nitrogen_residual)
    @test all(==(79.0), inputs.audit.budgets.plant_nitrogen_residual)
    @test all(==(83.0), inputs.audit.budgets.organic_nitrogen_residual)
    @test all(==(89.0), inputs.audit.budgets.coupled_nitrogen_residual)
end

@testset "CLASSIC Stage D1 Phase S skips source check outside normal spin" begin
    inputs = d1_phase_s_source_inputs(Float64; spinfast = Int32(2))
    inputs.phase_o.soil.ammonium[1, 1] = 1.0
    result = d1_phase_s_source_call!(inputs)
    @test result === inputs.cache
    @test inputs.cache.balance_ready
    @test inputs.cache.ammonium_residual[1, 1] === 1.0
end
