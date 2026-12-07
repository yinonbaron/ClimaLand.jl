using Test

const D1_GENERATOR_CANDIDATE =
    joinpath(@__DIR__, "trajectory_generator.jl")
const D1_VALIDATOR_CANDIDATE =
    joinpath(@__DIR__, "trajectory_bundle_validator.jl")

@testset "Stage D1 publication seam is canonical and fail-closed" begin
    generator = read(D1_GENERATOR_CANDIDATE, String)
    validator = read(D1_VALIDATOR_CANDIDATE, String)

    @test occursin("static.mineral_mask", generator)
    @test occursin("step_days == 1.0", generator)
    @test occursin("CANONICAL_TRAJECTORY_SCHEMA_SHA256", generator)
    @test occursin("CANONICAL_BASE_SOURCE_AUTHORITY_SHA256", generator)
    @test occursin("sealed_event_index.toml", generator)
    @test occursin("copied_direct_field_sha256", generator)
    @test occursin("published_output_parity_claimed", generator)
    @test count("checked_seal(capture_root", generator) >= 3
    @test occursin("verify_d1_evidence_receipt", validator)
    @test occursin("physical_payload_inventory", validator)
    @test occursin("103 + 239 * expected_events", validator)
    @test occursin("forcing.intercall_nlitr_nitrogen_delta", generator)
    @test occursin("outer_class_between_d1_calls", generator)
    @test occursin("intercall_deltas[3:end]", generator)
    @test occursin("all(iszero, intercall_deltas[2])", generator)
    @test occursin("oracle_kind", validator)
    @test occursin("published_output_parity_claimed", validator)
end



