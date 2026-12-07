using Test

include("classic_stage_d1_phase_k3.jl")
include("classic_stage_d1_phase_p_grid_soil.jl")

function d1_phase_p_balance_inputs(::Type{FT}) where {FT}
    cover = zeros(FT, 1, CLASSIC.N_PFTS)
    cover[1, 1] = FT(0.2)
    cover[1, 2] = FT(0.3)
    forcing = d1_environmental_forcing(FT; canopy_fraction = cover)
    parameters = d1_environmental_parameters(FT)
    state = d1_environmental_state(FT)
    grid = CLASSIC._stage_d1_phase_p_grid_soil_cache(FT)
    CLASSIC._aggregate_stage_d1_phase_p_grid_soil!(grid, state, forcing, parameters)
    uptake = CLASSIC._stage_d1_plant_exchange_cache(FT)
    uptake.uptake_ready = true
    post_allocation = CLASSIC._stage_d1_post_allocation_cache(FT)
    post_allocation.allocation_applied_ready = true
    plant = CLASSIC.CLASSICPlantNitrogenState(
        ntuple(index -> fill(FT(index), 1, CLASSIC.N_PFTS), 10)...,
        zeros(FT, 1),
    )
    audit = d1_environmental_audit(FT, zero(FT))
    pft_only = (
        uptake.total_ammonium_uptake,
        uptake.total_nitrate_uptake,
        post_allocation.leaf_net_change,
        post_allocation.stem_net_change,
        post_allocation.root_net_change,
        audit.plant.leaf_nitrogen_litterfall,
        audit.plant.stem_nitrogen_litterfall,
        audit.plant.root_nitrogen_litterfall,
        audit.plant.grass_green_to_brown_leaf_nitrogen,
    )
    for (index, values) in enumerate(pft_only)
        fill!(values, FT(index + 10))
    end
    category_values = (
        audit.pft_and_bare.volatilization,
        audit.pft_and_bare.nitrification,
        audit.pft_and_bare.nitrification_no,
        audit.pft_and_bare.nitrification_n2o,
        audit.pft_and_bare.denitrification,
        audit.pft_and_bare.leaching,
        audit.pft_and_bare.humification,
        audit.pft_and_bare.litter_mineralization,
        audit.pft_and_bare.humus_mineralization,
        audit.pft_and_bare.ammonium_immobilization,
        audit.pft_and_bare.nitrate_immobilization,
        audit.pft_and_bare.free_living_bnf,
    )
    for (index, values) in enumerate(category_values)
        fill!(values, FT(index + 19))
    end
    return (; grid, uptake, post_allocation, plant, audit, forcing, parameters)
end

function d1_phase_p_balance_hot_path!(cache, inputs)
    CLASSIC._aggregate_stage_d1_phase_p_balance!(
        cache,
        inputs.grid,
        inputs.uptake,
        inputs.post_allocation,
        inputs.plant,
        inputs.audit,
        inputs.forcing,
        inputs.parameters,
    )
    return nothing
end

@testset "CLASSIC Stage D1 Phase P2b balance aggregation" begin
    FT = Float64
    @test isdefined(CLASSIC, :CLASSICStageD1PhasePBalanceCache)
    @test isdefined(CLASSIC, :_stage_d1_phase_p_balance_cache)
    @test isdefined(CLASSIC, :_aggregate_stage_d1_phase_p_balance!)
    isdefined(CLASSIC, :CLASSICStageD1PhasePBalanceCache) || return
    isdefined(CLASSIC, :_stage_d1_phase_p_balance_cache) || return
    isdefined(CLASSIC, :_aggregate_stage_d1_phase_p_balance!) || return
    inputs = d1_phase_p_balance_inputs(FT)
    input_bits = map(
        value -> value isa AbstractArray ? map(bitstring, value) : nothing,
        (
            inputs.plant.green_leaf,
            inputs.audit.pft_and_bare.volatilization,
            inputs.forcing.stage_c.stage_b.fcancmx,
        ),
    )
    cache = CLASSIC._stage_d1_phase_p_balance_cache(FT)
    result = @inferred CLASSIC._aggregate_stage_d1_phase_p_balance!(
        cache,
        inputs.grid,
        inputs.uptake,
        inputs.post_allocation,
        inputs.plant,
        inputs.audit,
        inputs.forcing,
        inputs.parameters,
    )
    @test result === cache
    @test cache.balance_ready
    for index in 1:31
        expected = index <= 19 ? FT(index) * FT(0.5) : FT(index)
        @test getfield(cache, index)[1] === expected
    end
    @test input_bits == map(
        value -> map(bitstring, value),
        (
            inputs.plant.green_leaf,
            inputs.audit.pft_and_bare.volatilization,
            inputs.forcing.stage_c.stage_b.fcancmx,
        ),
    )
end

@testset "CLASSIC Stage D1 Phase P2b readiness and performance" begin
    for FT in (Float32, Float64)
        inputs = d1_phase_p_balance_inputs(FT)
        cache = CLASSIC._stage_d1_phase_p_balance_cache(FT)
        d1_phase_p_balance_hot_path!(cache, inputs)
        @test @allocated(d1_phase_p_balance_hot_path!(cache, inputs)) == 0
        inputs.grid.grid_soil_ready = false
        @test_throws ArgumentError d1_phase_p_balance_hot_path!(cache, inputs)
        @test !cache.balance_ready
        inputs.grid.grid_soil_ready = true
        inputs.uptake.uptake_ready = false
        @test_throws ArgumentError d1_phase_p_balance_hot_path!(cache, inputs)
        @test !cache.balance_ready
        inputs.uptake.uptake_ready = true
        inputs.post_allocation.allocation_applied_ready = false
        @test_throws ArgumentError d1_phase_p_balance_hot_path!(cache, inputs)
        @test !cache.balance_ready
    end

    inputs = d1_phase_p_balance_inputs(Float64)
    cache = CLASSIC._stage_d1_phase_p_balance_cache(Float64)
    inputs.forcing.stage_c.stage_b.fcancmx[1, 1] = 0.25
    @test_throws ArgumentError d1_phase_p_balance_hot_path!(
        cache,
        inputs,
    )
    @test !cache.balance_ready
end
