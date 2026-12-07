using Test

include("classic_stage_d1_advance_zero_day.jl")

function d1_replay_soil_snapshot(state)
    return ntuple(
        index -> copy(getfield(state.soil_nitrogen, index)),
        Val(fieldcount(typeof(state.soil_nitrogen))),
    )
end

@testset "CLASSIC Stage D1 replay applies the outer intercall delta once" begin
    for FT in (Float32, Float64)
        parameters = d1_zero_parameters(FT)
        forcing = d1_environmental_forcing(FT)
        state = d1_zero_state(FT)
        cache = CLASSIC._stage_d1_cache(FT)

        zero_delta = zeros(FT, 1, CLASSIC.N_CATEGORIES)
        first = CLASSIC._advance_stage_d1_replay_cached!(
            cache,
            state,
            parameters,
            forcing,
            zero_delta,
        )
        @test all(iszero, first.state.soil_nitrogen.organic_litter)
        @test all(iszero, zero_delta)

        delta = zeros(FT, 1, CLASSIC.N_CATEGORIES)
        delta[1, 4] = FT(0.25)
        state_before = d1_replay_soil_snapshot(first.state)
        delta_before = copy(delta)
        second = CLASSIC._advance_stage_d1_replay_cached!(
            cache,
            first.state,
            parameters,
            forcing,
            delta,
        )
        @test second.state.soil_nitrogen.organic_litter[1, 4] === FT(0.25)
        @test second.phases.after_nitrogen_initialization.soil_nitrogen.organic_litter[1, 4] ===
              FT(0.25)
        @test delta == delta_before
        for index in eachindex(state_before)
            @test getfield(first.state.soil_nitrogen, index) == state_before[index]
        end

        third = CLASSIC._advance_stage_d1_replay_cached!(
            cache,
            second.state,
            parameters,
            forcing,
            delta,
        )
        @test third.state.soil_nitrogen.organic_litter[1, 4] === FT(0.5)
        @test delta == delta_before
    end
end

@testset "CLASSIC Stage D1 replay delta rejects malformed or aliased input" begin
    FT = Float64
    parameters = d1_zero_parameters(FT)
    forcing = d1_environmental_forcing(FT)
    state = d1_zero_state(FT)

    @test_throws ArgumentError CLASSIC._advance_stage_d1_replay_cached!(
        CLASSIC._stage_d1_cache(FT),
        state,
        parameters,
        forcing,
        zeros(FT, 1, CLASSIC.N_CATEGORIES - 1),
    )
    invalid = zeros(FT, 1, CLASSIC.N_CATEGORIES)
    invalid[1, 1] = NaN
    @test_throws ArgumentError CLASSIC._advance_stage_d1_replay_cached!(
        CLASSIC._stage_d1_cache(FT),
        state,
        parameters,
        forcing,
        invalid,
    )
    @test_throws ArgumentError CLASSIC._advance_stage_d1_replay_cached!(
        CLASSIC._stage_d1_cache(FT),
        state,
        parameters,
        forcing,
        state.soil_nitrogen.organic_litter,
    )
end
