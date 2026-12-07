using Test

include("classic_stage_d1_environmental_test_helpers.jl")

_d1_phase_o_alias_bits(value::AbstractArray{<:AbstractFloat}) =
    map(bitstring, value)
_d1_phase_o_alias_bits(value::AbstractArray) = copy(value)
_d1_phase_o_alias_bits(value::Number) = value
_d1_phase_o_alias_bits(value) =
    map(field -> _d1_phase_o_alias_bits(getproperty(value, field)), propertynames(value))

@testset "CLASSIC Stage D1 Phase O rejects cache-owned input" begin
    FT = Float64
    state = d1_environmental_state(FT)
    audit = d1_environmental_audit(FT, FT(47))
    plant = CLASSIC.CLASSICPlantNitrogenState(
        ntuple(_ -> ones(FT, 1, CLASSIC.N_PFTS), 10)...,
        ones(FT, 1),
    )
    parameters = d1_environmental_parameters(FT)
    cache = CLASSIC._stage_d1_phase_o_cache(FT)
    result = CLASSIC._finalize_stage_d1_phase_o!(
        cache,
        state,
        audit,
        plant,
        parameters,
    )
    state_before = _d1_phase_o_alias_bits(state)
    audit_before = _d1_phase_o_alias_bits(audit)
    result_before = _d1_phase_o_alias_bits(result)

    @test_throws ArgumentError CLASSIC._finalize_stage_d1_phase_o!(
        cache,
        state,
        audit,
        result,
        parameters,
    )
    @test _d1_phase_o_alias_bits(state) == state_before
    @test _d1_phase_o_alias_bits(audit) == audit_before
    @test _d1_phase_o_alias_bits(result) == result_before
end
