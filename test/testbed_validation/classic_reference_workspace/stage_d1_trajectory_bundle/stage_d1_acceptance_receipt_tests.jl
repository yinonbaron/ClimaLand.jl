using Test
import TOML

include("stage_d1_replay_acceptance.jl")
include("stage_d1_tolerance_contract.jl")
include("stage_d1_acceptance_receipt.jl")
include("stage_d1_evidence_test_helpers.jl")

const D1FinalReceiptV3 = Main.ClassicStageD1AcceptanceReceipt
const D1ReceiptContractV3 = Main.ClassicStageD1ToleranceContract
const D1ReceiptSchemaV3 = joinpath(@__DIR__, "schema.toml")

function final_summary_v3(; error = 0.0, ulp = UInt64(0), exact = true)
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

function final_fixture_v3()
    schema = TOML.parsefile(D1ReceiptSchemaV3)
    fields = D1ReceiptContractV3.field_inventories(schema)
    state = Dict(name => 0.0 for name in fields.state)
    checkpoint = Dict(name => 0.0 for name in fields.checkpoint)
    audit = Dict(name => 0.0 for name in fields.audit)
    ordered_state = sort!(collect(fields.state))
    rounded = first(ordered_state)
    exact = ordered_state[2]
    state[rounded] = 0.5
    state_maxima = Dict(name => final_summary_v3() for name in fields.state)
    state_maxima[rounded] = final_summary_v3(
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
            Dict(name => final_summary_v3() for name in fields.checkpoint),
        audit_maxima =
            Dict(name => final_summary_v3() for name in fields.audit),
        max_state_error = 0.25,
        max_checkpoint_error = 0.0,
        max_audit_error = 0.0,
    )
    authorities = d1_test_authorities()
    tolerance = (;
        state,
        checkpoint,
        audit,
        sha256 = repeat("1", 64),
        measurement_receipt_sha256 = repeat("2", 64),
        schema_sha256 = repeat("3", 64),
        authority = authorities,
        field_element_counts = Dict(
            name => 1 for name in union(
                fields.state,
                fields.checkpoint,
                fields.audit,
            )
        ),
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
    return (; fields, rounded, exact, report, authorities, tolerance, identity, evaluation)
end

@testset "D1 acceptance receipt publishes exact 165 field decisions" begin
    mktempdir() do directory
        fixture = final_fixture_v3()
        output = joinpath(directory, "acceptance.toml")
        D1FinalReceiptV3.write_stage_d1_acceptance_receipt(
            output,
            fixture.report,
            fixture.evaluation,
            fixture.tolerance,
            fixture.authorities,
            fixture.identity,
        )
        receipt = TOML.parsefile(output)
        records = receipt["field"]
        @test length(records) == 165
        @test length(unique((record["family"], record["name"]) for record in records)) == 165
        @test count(record -> record["family"] == "state", records) == 22
        @test count(record -> record["family"] == "checkpoint", records) == 49
        @test count(record -> record["family"] == "audit", records) == 94
        @test all(record["passed"] for record in records)

        rounded = only(record for record in records if record["name"] == fixture.rounded)
        @test rounded["observed_maximum_absolute_error"] == 0.25
        @test rounded["absolute_tolerance"] == 0.5
        @test !rounded["exact_bits_required"]

        exact = only(record for record in records if record["name"] == fixture.exact)
        @test exact["exact_bits_required"]
        @test exact["all_bits_exact"]
        @test exact["maximum_ulp_error"] == "0"

        state_maxima = copy(fixture.report.state_maxima)
        state_maxima[fixture.exact] =
            final_summary_v3(ulp = UInt64(1), exact = false)
        drifted = merge(fixture.report, (; state_maxima))
        @test_throws ArgumentError D1FinalReceiptV3.write_stage_d1_acceptance_receipt(
            joinpath(directory, "signed-zero.toml"),
            drifted,
            fixture.evaluation,
            fixture.tolerance,
            fixture.authorities,
            fixture.identity,
        )
    end
end
