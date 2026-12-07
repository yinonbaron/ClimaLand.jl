using Test
import TOML

if !isdefined(Main, :ClassicStageD1ReplayAcceptance)
    include("stage_d1_replay_acceptance.jl")
end
if !isdefined(Main, :ClassicStageD1ToleranceContract)
    include("stage_d1_tolerance_contract.jl")
end
if !isdefined(Main, :ClassicStageD1AcceptanceReceipt)
    include("stage_d1_acceptance_receipt.jl")
end
if !isdefined(Main, :d1_test_authorities)
    include("stage_d1_evidence_test_helpers.jl")
end

const D1FinalReceipt = Main.ClassicStageD1AcceptanceReceipt
const D1ReceiptContract = Main.ClassicStageD1ToleranceContract
const D1ReceiptSchema = joinpath(@__DIR__, "schema.toml")

function receipt_summary(; error = 0.0, ulp = UInt64(0), exact = true)
    return (;
        maximum_absolute_error = error,
        absolute_event = 1,
        absolute_linear_index = 1,
        absolute_actual = error,
        absolute_reference = 0.0,
        maximum_relative_error = iszero(error) ? 0.0 : 1.0,
        relative_event = 1,
        relative_linear_index = 1,
        relative_actual = error,
        relative_reference = 0.0,
        maximum_ulp_error = ulp,
        ulp_event = 1,
        ulp_linear_index = 1,
        ulp_actual = iszero(error) && ulp == UInt64(1) ? -0.0 : error,
        ulp_reference = 0.0,
        all_finite = true,
        all_bits_exact = exact,
    )
end

function acceptance_receipt_fixture()
    schema = TOML.parsefile(D1ReceiptSchema)
    fields = D1ReceiptContract.field_inventories(schema)
    ordered_state = sort!(collect(fields.state))
    rounded = first(ordered_state)
    exact = ordered_state[2]
    state = Dict(name => 0.0 for name in fields.state)
    checkpoint = Dict(name => 0.0 for name in fields.checkpoint)
    audit = Dict(name => 0.0 for name in fields.audit)
    state[rounded] = 0.5
    state_maxima = Dict(name => receipt_summary() for name in fields.state)
    state_maxima[rounded] = receipt_summary(
        error = 0.25,
        ulp = reinterpret(UInt64, 0.25),
        exact = false,
    )
    report = (;
        event_count = 366,
        initialization_count = 1,
        recurrent_state_replacements = 0,
        all_outputs_finite = true,
        chronology_monotonic = true,
        first_delta_exact_zero = true,
        delta_applied_once_before_phase_b_exact = true,
        first_event_state_exact = true,
        first_event_checkpoint_exact = true,
        first_event_audit_exact = true,
        state_maxima,
        checkpoint_maxima =
            Dict(name => receipt_summary() for name in fields.checkpoint),
        audit_maxima = Dict(name => receipt_summary() for name in fields.audit),
        max_state_error = 0.25,
        max_checkpoint_error = 0.0,
        max_audit_error = 0.0,
    )
    authorities = d1_test_authorities()
    counts = Dict(
        name => 1 for name in union(
            fields.state,
            fields.checkpoint,
            fields.audit,
        )
    )
    tolerance = (;
        state,
        checkpoint,
        audit,
        sha256 = repeat("1", 64),
        measurement_receipt_sha256 = repeat("2", 64),
        schema_sha256 = repeat("3", 64),
        authority = authorities,
        field_element_counts = counts,
    )
    identity = (;
        manifest_sha = repeat("4", 64),
        schema_sha = tolerance.schema_sha256,
        publication_sha = repeat("5", 64),
        bundle_tree_sha = repeat("6", 64),
        evidence_seal_sha = repeat("7", 64),
        oracle_kind = "fresh_local_fortran",
        published_output_parity_claimed = false,
        site = "DE-Hai",
        year = 2000,
        event_count = 366,
    )
    evaluation = (;
        ok = true,
        lifecycle_ok = true,
        failure_localization = Dict{String, Any}[],
        tolerance_contract_sha256 = tolerance.sha256,
    )
    return (;
        fields,
        rounded,
        exact,
        report,
        authorities,
        tolerance,
        identity,
        evaluation,
    )
end

function write_receipt_fixture(path, fixture)
    return D1FinalReceipt.write_stage_d1_acceptance_receipt(
        path,
        fixture.report,
        fixture.evaluation,
        fixture.tolerance,
        fixture.authorities,
        fixture.identity,
    )
end

function write_receipt_mutation(path, table)
    open(path, "w") do io
        TOML.print(io, table; sorted = true)
    end
    return path
end

function receipt_rejected(path, fixture)
    return try
        D1FinalReceipt.verify_stage_d1_acceptance_receipt(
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

@testset "D1 acceptance receipt freezes 165 field decisions and scope" begin
    mktempdir() do directory
        fixture = acceptance_receipt_fixture()
        output = write_receipt_fixture(
            joinpath(directory, "acceptance.toml"),
            fixture,
        )
        receipt = TOML.parsefile(output)
        records = receipt["field"]
        @test length(records) == 165
        record_keys = unique((record["family"], record["name"]) for record in records)
        @test length(record_keys) == 165
        @test count(record -> record["family"] == "state", records) == 22
        @test count(record -> record["family"] == "checkpoint", records) == 49
        @test count(record -> record["family"] == "audit", records) == 94
        @test all(record["passed"] for record in records)
        @test receipt["failure_count"] == 0

        rounded = only(record for record in records if record["name"] == fixture.rounded)
        @test rounded["observed_maximum_absolute_error"] == 0.25
        @test rounded["absolute_tolerance"] == 0.5
        @test !rounded["exact_bits_required"]
        exact = only(record for record in records if record["name"] == fixture.exact)
        @test exact["exact_bits_required"]
        @test exact["all_bits_exact"]
        @test exact["maximum_ulp_error"] == "0"

        @test receipt["oracle_kind"] == "fresh_local_fortran"
        @test receipt["published_output_parity_claimed"] == false
        @test receipt["site"] == "DE-Hai"
        @test receipt["year"] == 2000
        @test receipt["event_count"] == 366
        @test receipt["scope_caveat"] ==
              "DE-Hai/2000 fresh-local oracle parity is not published-output parity"
        @test receipt["evidence"] == Dict(
            "manifest_sha256" => fixture.identity.manifest_sha,
            "trajectory_schema_sha256" => fixture.identity.schema_sha,
            "publication_receipt_sha256" => fixture.identity.publication_sha,
            "bundle_tree_sha256" => fixture.identity.bundle_tree_sha,
            "evidence_seal_sha256" => fixture.identity.evidence_seal_sha,
        )
        @test receipt["authority"] == fixture.authorities
        @test !haskey(receipt, "acceptance_receipt_sha256")
        @test !haskey(receipt, "acceptance_implementation_sha256")

        state_maxima = copy(fixture.report.state_maxima)
        state_maxima[fixture.exact] =
            receipt_summary(ulp = UInt64(1), exact = false)
        signed_zero = merge(fixture.report, (; state_maxima))
        @test_throws ArgumentError D1FinalReceipt.write_stage_d1_acceptance_receipt(
            joinpath(directory, "signed-zero.toml"),
            signed_zero,
            fixture.evaluation,
            fixture.tolerance,
            fixture.authorities,
            fixture.identity,
        )
    end
end

@testset "D1 acceptance receipt semantic verifier rejects mutations" begin
    mktempdir() do directory
        fixture = acceptance_receipt_fixture()
        output = write_receipt_fixture(
            joinpath(directory, "acceptance.toml"),
            fixture,
        )
        @test D1FinalReceipt.verify_stage_d1_acceptance_receipt(
            output,
            fixture.tolerance,
            fixture.authorities,
            fixture.identity,
        ) == TOML.parsefile(output)
        original = TOML.parsefile(output)
        mutations = Pair{String, Dict{String, Any}}[]

        missing = deepcopy(original)
        pop!(missing["field"])
        push!(mutations, "missing field" => missing)
        duplicate = deepcopy(original)
        push!(duplicate["field"], deepcopy(first(duplicate["field"])))
        push!(mutations, "extra duplicate" => duplicate)
        reordered = deepcopy(original)
        reordered["field"][1], reordered["field"][2] =
            reordered["field"][2], reordered["field"][1]
        push!(mutations, "field order" => reordered)

        for (label, key, value) in (
            ("family", "family", "checkpoint"),
            ("observed", "observed_maximum_absolute_error", 1.0),
            ("tolerance", "absolute_tolerance", 1.0),
            ("pass", "passed", false),
            ("absolute witness", "absolute_actual", 1.0),
            ("relative witness", "relative_reference", 0.25),
            ("ULP witness", "ulp_actual", 0.5),
            ("ULP value", "maximum_ulp_error", "0"),
            ("event bound", "absolute_event", 367),
            ("index bound", "absolute_linear_index", 2),
            ("nonfinite", "absolute_actual", Inf),
        )
            mutation = deepcopy(original)
            mutation["field"][1][key] = value
            push!(mutations, label => mutation)
        end
        wrong_exact = deepcopy(original)
        exact_index = findfirst(
            record -> record["exact_bits_required"],
            wrong_exact["field"],
        )
        wrong_exact["field"][exact_index]["exact_bits_required"] = false
        push!(mutations, "exact-bit requirement" => wrong_exact)

        for (key, value) in (
            ("schema_version", 2),
            ("contract_version", "stage_d1_v2"),
            ("kind", "forged"),
            ("status", "rejected"),
            ("measurement_only", true),
            ("accepted", false),
            ("initialization_count", 2),
            ("recurrent_state_replacements", 1),
            ("chronology_monotonic", false),
            ("first_delta_exact_zero", false),
            ("delta_applied_once_before_phase_b_exact", false),
            ("first_event_state_exact", false),
            ("first_event_checkpoint_exact", false),
            ("first_event_audit_exact", false),
            ("max_state_error", 1.0),
            ("max_checkpoint_error", 1.0),
            ("max_audit_error", 1.0),
            ("oracle_kind", "published_output"),
            ("published_output_parity_claimed", true),
            ("scope_caveat", "published parity"),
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
            push!(mutations, key => mutation)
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
            push!(mutations, "evidence $key" => mutation)
        end
        for key in keys(original["authority"])
            mutation = deepcopy(original)
            value = mutation["authority"][key]
            value isa AbstractString || continue
            replacement = value == repeat("f", 64) ? repeat("e", 64) : repeat("f", 64)
            mutation["authority"][key] = replacement
            push!(mutations, "authority $key" => mutation)
        end
        for (key, value) in (
            ("pipeline_file_count", 17),
            ("classic_model_file_count", 35),
        )
            mutation = deepcopy(original)
            mutation["authority"][key] = value
            push!(mutations, "authority $key" => mutation)
        end

        for (index, (label, mutation)) in enumerate(mutations)
            @testset "$label" begin
                path = write_receipt_mutation(
                    joinpath(directory, "mutation-$index.toml"),
                    mutation,
                )
                @test receipt_rejected(path, fixture)
            end
        end

        before = read(output)
        @test_throws ArgumentError write_receipt_fixture(output, fixture)
        @test read(output) == before
        @test_throws ArgumentError D1FinalReceipt.verify_stage_d1_acceptance_receipt(
            joinpath(directory, "missing.toml"),
            fixture.tolerance,
            fixture.authorities,
            fixture.identity,
        )
        symlink(output, joinpath(directory, "linked.toml"))
        @test receipt_rejected(joinpath(directory, "linked.toml"), fixture)
        partial = joinpath(directory, "partial.toml")
        open(partial, "w") do io
            write(io, "status =")
        end
        @test receipt_rejected(partial, fixture)
    end
end
