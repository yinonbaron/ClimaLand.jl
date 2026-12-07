include("stage_d1_acceptance_receipt_tests.jl")

function verifier_fixture()
    fixture = final_fixture_v3()
    counts = Dict(
        name => 1 for name in union(
            fixture.fields.state,
            fixture.fields.checkpoint,
            fixture.fields.audit,
        )
    )
    tolerance = merge(fixture.tolerance, (; field_element_counts = counts))
    return merge(fixture, (; tolerance))
end

function write_mutated_receipt(path, table)
    open(path, "w") do io
        TOML.print(io, table; sorted = true)
    end
    return path
end

@testset "D1 acceptance receipt is independently semantically verified" begin
    mktempdir() do directory
        fixture = verifier_fixture()
        output = joinpath(directory, "acceptance.toml")
        D1FinalReceiptV3.write_stage_d1_acceptance_receipt(
            output,
            fixture.report,
            fixture.evaluation,
            fixture.tolerance,
            fixture.authorities,
            fixture.identity,
        )
        verified = D1FinalReceiptV3.verify_stage_d1_acceptance_receipt(
            output,
            fixture.tolerance,
            fixture.authorities,
            fixture.identity,
        )
        @test verified == TOML.parsefile(output)

        original = TOML.parsefile(output)
        mutations = Dict{String, Any}[]

        missing = deepcopy(original)
        pop!(missing["field"])
        push!(mutations, missing)

        duplicate = deepcopy(original)
        push!(duplicate["field"], deepcopy(first(duplicate["field"])))
        push!(mutations, duplicate)

        wrong_family = deepcopy(original)
        wrong_family["field"][1]["family"] = "checkpoint"
        push!(mutations, wrong_family)

        wrong_observed = deepcopy(original)
        wrong_observed["field"][1]["observed_maximum_absolute_error"] = 1.0
        push!(mutations, wrong_observed)

        wrong_tolerance = deepcopy(original)
        wrong_tolerance["field"][1]["absolute_tolerance"] = 1.0
        push!(mutations, wrong_tolerance)

        wrong_pass = deepcopy(original)
        wrong_pass["field"][1]["passed"] = false
        push!(mutations, wrong_pass)

        wrong_exact = deepcopy(original)
        exact_index = findfirst(
            record -> record["exact_bits_required"],
            wrong_exact["field"],
        )
        wrong_exact["field"][exact_index]["exact_bits_required"] = false
        push!(mutations, wrong_exact)

        wrong_witness = deepcopy(original)
        wrong_witness["field"][1]["absolute_actual"] = 1.0
        push!(mutations, wrong_witness)

        wrong_global = deepcopy(original)
        wrong_global["max_state_error"] = 1.0
        push!(mutations, wrong_global)

        wrong_evidence = deepcopy(original)
        wrong_evidence["evidence"]["bundle_tree_sha256"] = repeat("f", 64)
        push!(mutations, wrong_evidence)

        wrong_scope = deepcopy(original)
        wrong_scope["published_output_parity_claimed"] = true
        push!(mutations, wrong_scope)

        wrong_caveat = deepcopy(original)
        wrong_caveat["scope_caveat"] = "published parity"
        push!(mutations, wrong_caveat)

        wrong_authority = deepcopy(original)
        wrong_authority["authority"]["git_status_sha256"] = repeat("f", 64)
        push!(mutations, wrong_authority)

        for (index, mutation) in enumerate(mutations)
            mutated = write_mutated_receipt(
                joinpath(directory, "mutation-$index.toml"),
                mutation,
            )
            @test_throws ArgumentError D1FinalReceiptV3.verify_stage_d1_acceptance_receipt(
                mutated,
                fixture.tolerance,
                fixture.authorities,
                fixture.identity,
            )
        end

        @test_throws ArgumentError D1FinalReceiptV3.verify_stage_d1_acceptance_receipt(
            joinpath(directory, "missing.toml"),
            fixture.tolerance,
            fixture.authorities,
            fixture.identity,
        )
        symlink(output, joinpath(directory, "linked.toml"))
        @test_throws ArgumentError D1FinalReceiptV3.verify_stage_d1_acceptance_receipt(
            joinpath(directory, "linked.toml"),
            fixture.tolerance,
            fixture.authorities,
            fixture.identity,
        )
    end
end
