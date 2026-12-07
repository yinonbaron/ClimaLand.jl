using Test

include("classic_stage_d1_phase_p_balance.jl")

function d1_phase_p_balance_moss_parameters(parameters)
    stage_c = parameters.stage_c
    moss_stage_c = CLASSIC.CLASSICStageCParameters(
        stage_c.stage_b,
        stage_c.peat_base_soil_rate,
        stage_c.moss_litter_rate,
        stage_c.moss_soil_rate,
        stage_c.moss_humification,
        stage_c.moss_mortality,
        stage_c.minimum_decomposition_temperature,
        stage_c.static_peat_depth,
        Int32[1],
        Int32[1],
    )
    return CLASSIC.CLASSICStageD1Parameters(
        moss_stage_c,
        parameters.scalar,
        parameters.pft,
        parameters.moss,
        parameters.classification,
    )
end

function d1_phase_p_rebuild_grid!(inputs)
    return CLASSIC._aggregate_stage_d1_phase_p_grid_soil!(
        inputs.grid,
        d1_environmental_state(eltype(inputs.grid.bare_fraction)),
        inputs.forcing,
        inputs.parameters,
    )
end

@testset "CLASSIC Stage D1 Phase P2b weighting boundaries" begin
    for FT in (Float32, Float64)
        inputs = d1_phase_p_balance_inputs(FT)
        cache = CLASSIC._stage_d1_phase_p_balance_cache(FT)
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
        cover = inputs.forcing.stage_c.stage_b.fcancmx
        for index in 1:19
            expected = zero(FT)
            for pft in 1:CLASSIC.N_PFTS
                expected = expected + FT(index) * cover[1, pft]
            end
            @test getfield(cache, index)[1] === expected
        end
        for index in 20:31
            expected = zero(FT)
            for pft in 1:CLASSIC.N_PFTS
                expected = expected + FT(index) * cover[1, pft]
            end
            expected = expected + FT(index) * inputs.grid.bare_fraction[1]
            @test getfield(cache, index)[1] === expected
        end

        fill!(cover, zero(FT))
        d1_phase_p_rebuild_grid!(inputs)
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
        @test all(index -> iszero(getfield(cache, index)[1]), 1:19)
        @test all(index -> getfield(cache, index)[1] === FT(index), 20:31)

        cover[1, 4] = one(FT)
        d1_phase_p_rebuild_grid!(inputs)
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
        @test all(index -> getfield(cache, index)[1] === FT(index), 1:31)
    end
end

@testset "CLASSIC Stage D1 Phase P2b exact order and signed cover" begin
    FT = Float64
    inputs = d1_phase_p_balance_inputs(FT)
    cover = inputs.forcing.stage_c.stage_b.fcancmx
    fill!(cover, zero(FT))
    cover[1, 1:3] .= one(FT)
    d1_phase_p_rebuild_grid!(inputs)
    fill!(inputs.plant.green_leaf, zero(FT))
    inputs.plant.green_leaf[1, 1:3] .= (FT(1e16), FT(-1e16), one(FT))
    fill!(inputs.audit.pft_and_bare.volatilization, zero(FT))
    inputs.audit.pft_and_bare.volatilization[1, 1:3] .=
        (FT(1e16), FT(-1e16), one(FT))
    cache = CLASSIC._stage_d1_phase_p_balance_cache(FT)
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
    @test cache.green_leaf[1] === one(FT)
    @test cache.volatilization[1] === one(FT)
    @test cache.green_leaf[1] !== zero(FT)
    @test inputs.grid.bare_fraction[1] === FT(-2)
end

@testset "CLASSIC Stage D1 Phase P2b fail-closed guards" begin
    FT = Float64
    inputs = d1_phase_p_balance_inputs(FT)
    cache = CLASSIC._stage_d1_phase_p_balance_cache(FT)
    @test !cache.balance_ready
    for index in 1:31
        fill!(getfield(cache, index), FT(index + 100))
    end
    destinations_before = map(
        index -> map(bitstring, getfield(cache, index)),
        1:31,
    )
    input_before = map(
        _d1_phase_p_grid_bits,
        (
            inputs.grid,
            inputs.uptake,
            inputs.post_allocation,
            inputs.plant,
            inputs.audit,
            inputs.forcing,
        ),
    )
    inputs.audit.pft_and_bare.volatilization[1, 1] = FT(NaN)
    @test_throws ArgumentError d1_phase_p_balance_hot_path!(cache, inputs)
    @test !cache.balance_ready
    @test destinations_before ==
          map(index -> map(bitstring, getfield(cache, index)), 1:31)
    @test input_before[1:4] == map(
        _d1_phase_p_grid_bits,
        (inputs.grid, inputs.uptake, inputs.post_allocation, inputs.plant),
    )
    @test input_before[6] == _d1_phase_p_grid_bits(inputs.forcing)

    inputs = d1_phase_p_balance_inputs(FT)
    cache = CLASSIC._stage_d1_phase_p_balance_cache(FT)
    for index in 1:31
        fill!(getfield(cache, index), FT(index + 100))
    end
    cover = inputs.forcing.stage_c.stage_b.fcancmx
    fill!(cover, zero(FT))
    cover[1, 1:2] .= FT(0.75)
    d1_phase_p_rebuild_grid!(inputs)
    fill!(inputs.audit.pft_and_bare.volatilization, floatmax(FT))
    destinations_before = map(
        index -> map(bitstring, getfield(cache, index)),
        1:31,
    )
    @test_throws ArgumentError d1_phase_p_balance_hot_path!(cache, inputs)
    @test !cache.balance_ready
    @test destinations_before ==
          map(index -> map(bitstring, getfield(cache, index)), 1:31)

    inputs = d1_phase_p_balance_inputs(FT)
    cache = CLASSIC._stage_d1_phase_p_balance_cache(FT)
    moss_parameters = d1_phase_p_balance_moss_parameters(inputs.parameters)
    @test_throws ArgumentError CLASSIC._aggregate_stage_d1_phase_p_balance!(
        cache,
        inputs.grid,
        inputs.uptake,
        inputs.post_allocation,
        inputs.plant,
        inputs.audit,
        inputs.forcing,
        moss_parameters,
    )
    @test !cache.balance_ready
end
