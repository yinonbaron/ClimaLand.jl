using Test

include("classic_stage_d1_environmental_test_helpers.jl")

_d1_phase_o_cross_alias_snapshot(value::AbstractArray{<:AbstractFloat}) =
    map(bitstring, value)
_d1_phase_o_cross_alias_snapshot(value::AbstractArray) = copy(value)
_d1_phase_o_cross_alias_snapshot(value::Number) = value
_d1_phase_o_cross_alias_snapshot(value) = map(
    field -> _d1_phase_o_cross_alias_snapshot(getproperty(value, field)),
    propertynames(value),
)

@testset "CLASSIC Stage D1 Phase O rejects cross-field cache aliases" begin
    FT = Float64
    cache = CLASSIC._stage_d1_phase_o_cache(FT)
    plant = CLASSIC.CLASSICPlantNitrogenState(
        cache.plant.stem,
        ntuple(_ -> ones(FT, 1, CLASSIC.N_PFTS), 9)...,
        ones(FT, 1),
    )
    state = d1_environmental_state(FT)
    audit = d1_environmental_audit(FT, FT(53))
    parameters = d1_environmental_parameters(FT)
    state_before = _d1_phase_o_cross_alias_snapshot(state)
    audit_before = _d1_phase_o_cross_alias_snapshot(audit)
    plant_before = _d1_phase_o_cross_alias_snapshot(plant)

    @test_throws ArgumentError CLASSIC._finalize_stage_d1_phase_o!(
        cache,
        state,
        audit,
        plant,
        parameters,
    )
    @test _d1_phase_o_cross_alias_snapshot(state) == state_before
    @test _d1_phase_o_cross_alias_snapshot(audit) == audit_before
    @test _d1_phase_o_cross_alias_snapshot(plant) == plant_before
end
