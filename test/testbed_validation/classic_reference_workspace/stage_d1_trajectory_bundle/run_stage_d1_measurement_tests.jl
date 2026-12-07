using Test

include("run_stage_d1_measurement.jl")

@testset "D1 measurement binds publication and manifest evidence seals" begin
    seal = repeat("a", 64)
    manifest = Dict(
        "provenance" => Dict("evidence_seal_sha256" => seal),
    )
    publication = Dict("evidence_seal_sha256" => seal)
    @test isnothing(
        validate_measurement_seal_concordance(manifest, publication),
    )

    changed = Dict("evidence_seal_sha256" => repeat("b", 64))
    @test_throws ArgumentError validate_measurement_seal_concordance(
        manifest,
        changed,
    )
    @test_throws ArgumentError validate_measurement_seal_concordance(
        Dict{String, Any}(),
        publication,
    )
end

@testset "D1 measurement freezes the local-oracle acceptance scope" begin
    manifest = Dict(
        "oracle_kind" => "fresh_local_fortran",
        "published_output_parity_claimed" => false,
    )
    publication = Dict(
        "site" => "DE-Hai",
        "year" => 2000,
        "event_count" => 366,
    )
    scope = validate_measurement_scope(manifest, publication)
    @test scope == (;
        oracle_kind = "fresh_local_fortran",
        published_output_parity_claimed = false,
        site = "DE-Hai",
        year = 2000,
        event_count = 366,
    )

    for changed in (
        merge(manifest, Dict("oracle_kind" => "published_output")),
        merge(manifest, Dict("published_output_parity_claimed" => true)),
    )
        @test_throws ArgumentError validate_measurement_scope(
            changed,
            publication,
        )
    end
    @test_throws ArgumentError validate_measurement_scope(
        manifest,
        merge(publication, Dict("site" => "other")),
    )
end
