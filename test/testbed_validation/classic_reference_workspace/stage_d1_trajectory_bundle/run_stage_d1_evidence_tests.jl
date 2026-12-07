using Test

include("run_stage_d1_acceptance.jl")
if !isdefined(Main, :d1_test_authorities)
    include("stage_d1_evidence_test_helpers.jl")
end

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

@testset "D1 acceptance runner binds preflight and postflight authorities" begin
    authorities = d1_test_authorities()
    tolerances = (; authority = authorities)
    @test isnothing(validate_acceptance_bindings(authorities, tolerances))
    changed = copy(authorities)
    changed["git_status_sha256"] = repeat("f", 64)
    @test_throws ArgumentError validate_acceptance_bindings(changed, tolerances)
    before = (;
        manifest_sha = repeat("1", 64),
        schema_sha = repeat("2", 64),
        publication_sha = repeat("3", 64),
        bundle_tree_sha = repeat("4", 64),
        evidence_seal_sha = repeat("5", 64),
        oracle_kind = "fresh_local_fortran",
        published_output_parity_claimed = false,
        site = "DE-Hai",
        year = 2000,
        event_count = 366,
    )
    @test isnothing(validate_acceptance_postflight(
        before,
        before,
        authorities,
        authorities,
    ))
    changed_after = merge(before, (; bundle_tree_sha = repeat("6", 64)))
    @test_throws ArgumentError validate_acceptance_postflight(
        before,
        changed_after,
        authorities,
        authorities,
    )
    @test_throws ArgumentError validate_acceptance_postflight(
        before,
        before,
        authorities,
        changed,
    )
end

@testset "D1 acceptance runner preserves the fail-closed call order" begin
    source = read(joinpath(@__DIR__, "run_stage_d1_acceptance.jl"), String)
    body = first(split(
        last(split(source, "function run_stage_d1_acceptance"; limit = 2)),
        "function acceptance_main";
        limit = 2,
    ))
    calls = (
        "before = validate_measurement_inputs",
        "authorities = Authority.measurement_authorities",
        "tolerances = Tolerance.load_stage_d1_tolerance_contract",
        "validate_acceptance_bindings",
        "report = Replay.stage_d1_free_replay",
        "evaluation = Tolerance.evaluate_stage_d1_replay",
        "after = validate_measurement_inputs",
        "post_authorities = Authority.measurement_authorities",
        "validate_acceptance_postflight",
        "written = FinalReceipt.write_stage_d1_acceptance_receipt",
        "FinalReceipt.verify_stage_d1_acceptance_receipt",
    )
    positions = map(call -> findfirst(call, body), calls)
    @test all(!isnothing, positions)
    @test issorted(first.(positions))
    @test occursin("pipeline_manifest_path", body)
    @test occursin("classic_manifest_path", body)
    @test occursin("authorities,\n        before,", body)
    @test occursin("return written", body)
end
