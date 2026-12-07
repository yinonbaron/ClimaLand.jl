using Test

include("classic_stage_d1_phase_o_alias_guard.jl")

@testset "CLASSIC Stage D1 Phase O publishes finalization readiness" begin
    FT = Float64
    state = d1_environmental_state(FT)
    audit = d1_environmental_audit(FT, FT(47))
    plant = CLASSIC.CLASSICPlantNitrogenState(
        ntuple(_ -> ones(FT, 1, CLASSIC.N_PFTS), 10)...,
        zeros(FT, 1),
    )
    parameters = d1_environmental_parameters(FT)
    cache = CLASSIC._stage_d1_phase_o_cache(FT)
    @test hasproperty(cache, :finalization_ready)
    hasproperty(cache, :finalization_ready) || return
    @test !cache.finalization_ready
    result = CLASSIC._finalize_stage_d1_phase_o!(
        cache,
        state,
        audit,
        plant,
        parameters,
    )
    @test result === cache.plant
    @test cache.finalization_ready

    @test_throws ArgumentError CLASSIC._finalize_stage_d1_phase_o!(
        cache,
        state,
        audit,
        result,
        parameters,
    )
    @test !cache.finalization_ready
end
