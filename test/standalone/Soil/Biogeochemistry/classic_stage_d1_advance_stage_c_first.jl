using Test

include("classic_stage_d1_environmental_test_helpers.jl")

function d1_stage_c_first_parameters(::Type{FT}) where {FT}
    parameters = d1_environmental_parameters(FT; spinfast = Int32(2))
    scalar_values = ntuple(Val(27)) do index
        if index == 5
            FT(NaN)
        elseif index == 18
            FT(0.5)
        else
            getfield(parameters.scalar, index + 2)
        end
    end
    scalar = CLASSIC.CLASSICStageD1ScalarParameters(
        parameters.scalar.fertilizer_start_day,
        parameters.scalar.fertilizer_end_day,
        scalar_values...,
    )
    return CLASSIC.CLASSICStageD1Parameters(
        parameters.stage_c,
        scalar,
        parameters.pft,
        parameters.moss,
        parameters.classification,
    )
end

function d1_stage_c_first_state(::Type{FT}) where {FT}
    soil = CLASSIC.CLASSICSoilNitrogenState(
        ntuple(_ -> zeros(FT, 1, CLASSIC.N_CATEGORIES), 4)...,
        zeros(FT, 1),
        zeros(FT, 1),
    )
    soil.organic_litter[1, 1] = FT(2)
    return CLASSIC.CLASSICStageD1State(CLASSIC._empty_stage_c_state(FT), soil)
end

@testset "CLASSIC Stage D1 Phase A consumes the same call's Stage C state" begin
    for FT in (Float32, Float64)
        parameters = d1_stage_c_first_parameters(FT)
        forcing = d1_environmental_forcing(FT)
        forcing.stage_c.stage_b.competition.litter[1, 1, 1] = FT(0.01)
        state = d1_stage_c_first_state(FT)
        state_before = copy(state.soil_nitrogen.organic_litter)
        expected_stage_c = CLASSIC.advance_stage_c(
            state.stage_c,
            parameters.stage_c,
            forcing.stage_c,
        )
        expected_carbon = zero(FT)
        for layer in 1:CLASSIC.N_SOIL_LAYERS
            expected_carbon +=
                expected_stage_c.state.shared_pools.litrmass[1, 1, layer]
        end
        expected_ratio = expected_carbon * FT(1000) / FT(2)
        @test expected_ratio != parameters.scalar.initial_carbon_to_nitrogen_ratio

        cache = CLASSIC._stage_d1_cache(FT)
        error = try
            CLASSIC._advance_stage_d1_cached!(
                cache,
                state,
                parameters,
                forcing,
            )
            nothing
        catch caught
            caught
        end
        @test error isa ArgumentError
        @test occursin("BNF parameters", sprint(showerror, error))

        candidate = cache.transitions[2]
        @test candidate.audit.pft_and_bare.litter_carbon_to_nitrogen_ratio[1, 1] ===
              expected_ratio
        @test candidate.state.stage_c.shared_pools.litrmass ==
              expected_stage_c.state.shared_pools.litrmass
        @test candidate.audit.stage_c.shared.humtrsvg ==
              expected_stage_c.audit.shared.humtrsvg
        @test candidate.phases.stage_c.shared.after_pool_update.litrmass ==
              expected_stage_c.phases.shared.after_pool_update.litrmass
        @test candidate.phases.after_nitrogen_initialization.soil_nitrogen.organic_litter[1, 1] ===
              FT(2)
        @test candidate.state.soil_nitrogen.organic_litter[1, 1] === FT(2)
        @test state.soil_nitrogen.organic_litter == state_before
        @test !cache.ready
        @test cache.active_slot == Int32(1)
    end
end
