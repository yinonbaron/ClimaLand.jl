using Test

include("classic_stage_d1_environmental_test_helpers.jl")

function d1_zero_state(::Type{FT}) where {FT}
    return CLASSIC.CLASSICStageD1State(
        CLASSIC._empty_stage_c_state(FT),
        CLASSIC.CLASSICSoilNitrogenState(
            ntuple(_ -> zeros(FT, 1, CLASSIC.N_CATEGORIES), 4)...,
            zeros(FT, 1),
            zeros(FT, 1),
        ),
    )
end

function d1_zero_parameters(::Type{FT}) where {FT}
    parameters = d1_environmental_parameters(FT; spinfast = Int32(2))
    scalar_values = ntuple(Val(27)) do index
        if index == 18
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

@testset "CLASSIC Stage D1 advances one zero-process day in source order" begin
    for FT in (Float32, Float64)
        state = d1_zero_state(FT)
        parameters = d1_zero_parameters(FT)
        forcing = d1_environmental_forcing(FT)

        transition = @inferred CLASSIC.advance_stage_d1(
            state,
            parameters,
            forcing,
        )

        @test transition isa CLASSIC.CLASSICStageD1Transition{FT}
        @test transition.state !== state
        for field in fieldnames(CLASSIC.CLASSICSoilNitrogenState{FT})
            @test all(iszero, getfield(transition.state.soil_nitrogen, field))
            @test all(iszero, getfield(state.soil_nitrogen, field))
        end
        for field in fieldnames(CLASSIC.CLASSICPlantNitrogenState{FT})
            @test all(iszero, getfield(transition.plant_result.nitrogen, field))
            @test all(iszero, getfield(forcing.plant_nitrogen, field))
        end
        @test all(
            iszero,
            transition.audit.budgets.ammonium_nitrogen_residual,
        )
        @test all(
            iszero,
            transition.audit.budgets.nitrate_nitrogen_residual,
        )
        @test all(iszero, transition.audit.budgets.plant_nitrogen_residual)
        @test all(
            iszero,
            transition.audit.budgets.organic_nitrogen_residual,
        )
        @test all(iszero, transition.audit.budgets.coupled_nitrogen_residual)
    end
end
