include("stage_d1_acceptance_receipt_verification_tests.jl")

function rejects_acceptance_mutation(directory, index, table, fixture)
    path = write_mutated_receipt(
        joinpath(directory, "hardening-$index.toml"),
        table,
    )
    return try
        D1FinalReceiptV3.verify_stage_d1_acceptance_receipt(
            path,
            fixture.tolerance,
            fixture.authorities,
            fixture.identity,
        )
        false
    catch error
        error isa ArgumentError
    end
end

@testset "D1 acceptance verifier rejects every bound semantic class" begin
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
        original = TOML.parsefile(output)
        @test original["failure_count"] == 0
        mutations = Dict{String, Any}[]

        reordered = deepcopy(original)
        reordered["field"][1], reordered["field"][2] =
            reordered["field"][2], reordered["field"][1]
        push!(mutations, reordered)

        wrong_relative = deepcopy(original)
        wrong_relative["field"][1]["relative_reference"] = 0.25
        push!(mutations, wrong_relative)

        wrong_ulp_witness = deepcopy(original)
        wrong_ulp_witness["field"][1]["ulp_actual"] = 0.5
        push!(mutations, wrong_ulp_witness)

        wrong_ulp_value = deepcopy(original)
        wrong_ulp_value["field"][1]["maximum_ulp_error"] = "0"
        push!(mutations, wrong_ulp_value)

        wrong_event = deepcopy(original)
        wrong_event["field"][1]["absolute_event"] = 367
        push!(mutations, wrong_event)

        wrong_index = deepcopy(original)
        wrong_index["field"][1]["absolute_linear_index"] = 2
        push!(mutations, wrong_index)

        nonfinite = deepcopy(original)
        nonfinite["field"][1]["absolute_actual"] = Inf
        push!(mutations, nonfinite)

        for (key, value) in (
            ("oracle_kind", "published_output"),
            ("site", "CA-Mer"),
            ("year", 2001),
            ("event_count", 365),
            ("all_outputs_finite", false),
            ("failure_count", 1),
            ("tolerance_contract_sha256", repeat("8", 64)),
            ("measurement_receipt_sha256", repeat("9", 64)),
            ("trajectory_schema_sha256", repeat("a", 64)),
        )
            mutation = deepcopy(original)
            mutation[key] = value
            push!(mutations, mutation)
        end

        for key in (
            "manifest_sha256",
            "trajectory_schema_sha256",
            "publication_receipt_sha256",
            "bundle_tree_sha256",
            "evidence_seal_sha256",
        )
            mutation = deepcopy(original)
            mutation["evidence"][key] = repeat("f", 64)
            push!(mutations, mutation)
        end

        for key in keys(original["authority"])
            mutation = deepcopy(original)
            value = mutation["authority"][key]
            value isa AbstractString || continue
            mutation["authority"][key] = repeat("f", 64)
            push!(mutations, mutation)
        end

        @test all(
            rejects_acceptance_mutation(directory, index, table, fixture) for
            (index, table) in enumerate(mutations)
        )

        before = read(output)
        @test_throws ArgumentError D1FinalReceiptV3.write_stage_d1_acceptance_receipt(
            output,
            fixture.report,
            fixture.evaluation,
            fixture.tolerance,
            fixture.authorities,
            fixture.identity,
        )
        @test read(output) == before

        partial = joinpath(directory, "partial.toml")
        open(partial, "w") do io
            write(io, "status =")
        end
        @test_throws ArgumentError D1FinalReceiptV3.verify_stage_d1_acceptance_receipt(
            partial,
            fixture.tolerance,
            fixture.authorities,
            fixture.identity,
        )
    end
end
