using Test
using Dates
import SHA
import TOML

include("derive_stage_d1_tolerances.jl")
include("stage_d1_evidence_test_helpers.jl")

const D1Contract = Main.ClassicStageD1ToleranceContract
const D1Receipt = Main.ClassicStageD1ReplayAcceptance
const D1_CONTRACT_SCHEMA = joinpath(@__DIR__, "schema.toml")

function d1_zero_summary(event = 1)
    return (;
        maximum_absolute_error = 0.0,
        absolute_event = event,
        absolute_linear_index = 1,
        absolute_actual = 0.0,
        absolute_reference = 0.0,
        maximum_relative_error = 0.0,
        relative_event = event,
        relative_linear_index = 1,
        relative_actual = 0.0,
        relative_reference = 0.0,
        maximum_ulp_error = UInt64(0),
        ulp_event = event,
        ulp_linear_index = 1,
        ulp_actual = 0.0,
        ulp_reference = 0.0,
        all_finite = true,
        all_bits_exact = true,
    )
end

function d1_synthetic_report(schema)
    fields = D1Contract.field_inventories(schema)
    maxima(names) = Dict(name => d1_zero_summary() for name in names)
    errors(names) = Dict(name => 0.0 for name in names)
    steps = [
        (;
            index,
            time_start = DateTime(2000, 1, 1) + Day(index - 1),
            time_end = DateTime(2000, 1, 1) + Day(index),
            state_error = 0.0,
            checkpoint_error = 0.0,
            audit_error = 0.0,
            state_errors = errors(fields.state),
            checkpoint_errors = errors(fields.checkpoint),
            audit_errors = errors(fields.audit),
            state_summaries = Dict(
                name => d1_zero_summary(index) for name in fields.state
            ),
            checkpoint_summaries = Dict(
                name => d1_zero_summary(index) for name in fields.checkpoint
            ),
            audit_summaries = Dict(
                name => d1_zero_summary(index) for name in fields.audit
            ),
        ) for index in 1:366
    ]
    return (;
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
        state_maxima = maxima(fields.state),
        checkpoint_maxima = maxima(fields.checkpoint),
        audit_maxima = maxima(fields.audit),
        max_state_error = 0.0,
        max_checkpoint_error = 0.0,
        max_audit_error = 0.0,
        steps,
    )
end

@testset "Stage D1 tolerance contract is measurement-bound and exact-preserving" begin
    mktempdir() do directory
        schema = TOML.parsefile(D1_CONTRACT_SCHEMA)
        report = d1_synthetic_report(schema)
        receipt = joinpath(directory, "measurement.toml")
        authorities = d1_test_authorities(
            D1Contract.sha256sum(D1_CONTRACT_SCHEMA),
        )
        D1Receipt.write_measurement_receipt(
            receipt,
            report,
            authorities;
            site = "DE-Hai",
            year = 2000,
        )
        contract_path = joinpath(directory, "tolerances.toml")
        derive_stage_d1_tolerances(
            contract_path,
            directory,
            D1_CONTRACT_SCHEMA,
            receipt,
        )
        derived = TOML.parsefile(contract_path)
        measurement = only(derived["measurement_receipt"])
        @test measurement["authority"] == authorities
        @test Set(keys(measurement["authority"])) == Set(keys(authorities))
        loaded = D1Contract.load_stage_d1_tolerance_contract(
            contract_path,
            D1_CONTRACT_SCHEMA;
            evidence_root = directory,
        )
        @test length(loaded.state) == 22
        @test length(loaded.checkpoint) == 49
        @test length(loaded.audit) == 94
        @test all(iszero, values(loaded.state))
        @test all(iszero, values(loaded.checkpoint))
        @test all(iszero, values(loaded.audit))
        evaluation = D1Contract.evaluate_stage_d1_replay(report, loaded)
        @test evaluation.ok
        @test isempty(evaluation.failure_localization)

        forged = TOML.parsefile(contract_path)
        first(forged["field"])["safety_factor"] = 9.0
        forged_path = joinpath(directory, "forged.toml")
        open(forged_path, "w") do io
            TOML.print(io, forged; sorted = true)
        end
        @test_throws ArgumentError D1Contract.load_stage_d1_tolerance_contract(
            forged_path,
            D1_CONTRACT_SCHEMA;
            evidence_root = directory,
        )
    end
end

const D1ContractV2 = Main.ClassicStageD1ToleranceContractV2
const D1ReceiptV2 = Main.ClassicStageD1ReplayAcceptance
const D1_SCHEMA_V2 = joinpath(@__DIR__, "schema.toml")

function v2_zero_summary(event = 1)
    return (;
        maximum_absolute_error = 0.0,
        absolute_event = event,
        absolute_linear_index = 1,
        absolute_actual = 0.0,
        absolute_reference = 0.0,
        maximum_relative_error = 0.0,
        relative_event = event,
        relative_linear_index = 1,
        relative_actual = 0.0,
        relative_reference = 0.0,
        maximum_ulp_error = UInt64(0),
        ulp_event = event,
        ulp_linear_index = 1,
        ulp_actual = 0.0,
        ulp_reference = 0.0,
        all_finite = true,
        all_bits_exact = true,
    )
end

function v2_report(schema)
    fields = Main.ClassicStageD1ToleranceContract.field_inventories(schema)
    errors(names) = Dict(name => 0.0 for name in names)
    maxima(names) = Dict(name => v2_zero_summary() for name in names)
    steps = [
        (;
            index,
            time_start = DateTime(2000, 1, 1) + Day(index - 1),
            time_end = DateTime(2000, 1, 1) + Day(index),
            state_error = 0.0,
            checkpoint_error = 0.0,
            audit_error = 0.0,
            state_errors = errors(fields.state),
            checkpoint_errors = errors(fields.checkpoint),
            audit_errors = errors(fields.audit),
            state_summaries = Dict(
                name => v2_zero_summary(index) for name in fields.state
            ),
            checkpoint_summaries = Dict(
                name => v2_zero_summary(index) for name in fields.checkpoint
            ),
            audit_summaries = Dict(
                name => v2_zero_summary(index) for name in fields.audit
            ),
        ) for index in 1:366
    ]
    return (;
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
        state_maxima = maxima(fields.state),
        checkpoint_maxima = maxima(fields.checkpoint),
        audit_maxima = maxima(fields.audit),
        max_state_error = 0.0,
        max_checkpoint_error = 0.0,
        max_audit_error = 0.0,
        steps,
    )
end

function v2_write_toml(path, table)
    open(path, "w") do io
        TOML.print(io, table; sorted = true)
    end
    return path
end

function v2_rebound_contract(directory, contract_path, receipt, label)
    receipt_path = v2_write_toml(
        joinpath(directory, "measurement-$label.toml"),
        receipt,
    )
    contract = TOML.parsefile(contract_path)
    measurement = only(contract["measurement_receipt"])
    measurement["evidence_id"] = basename(receipt_path)
    measurement["sha256"] = bytes2hex(open(SHA.sha256, receipt_path))
    return v2_write_toml(
        joinpath(directory, "tolerances-$label.toml"),
        contract,
    )
end

function v2_fixture(directory)
    schema = TOML.parsefile(D1_SCHEMA_V2)
    report = v2_report(schema)
    receipt_path = joinpath(directory, "measurement.toml")
    authorities = d1_test_authorities(
        bytes2hex(open(SHA.sha256, D1_SCHEMA_V2)),
    )
    D1ReceiptV2.write_measurement_receipt(
        receipt_path,
        report,
        authorities;
        site = "DE-Hai",
        year = 2000,
    )
    contract_path = joinpath(directory, "tolerances.toml")
    derive_stage_d1_tolerances(
        contract_path,
        directory,
        D1_SCHEMA_V2,
        receipt_path,
    )
    return (; schema, report, receipt_path, contract_path)
end

@testset "D1 v2 receipt diagnostics are schema-bounded and reproducible" begin
    mktempdir() do directory
        fixture = v2_fixture(directory)
        counts = D1ContractV2.field_element_counts(fixture.schema)
        @test counts["post.litrmass"] == 260
        @test counts["audit.coupled_nitrogen_budget_residual"] == 1

        receipt = TOML.parsefile(fixture.receipt_path)
        seasonal = only(
            record for record in receipt["state"] if
            record["name"] == "post.litrmass"
        )
        seasonal["absolute_linear_index"] = 261
        @test_throws ArgumentError D1ContractV2.load_stage_d1_tolerance_contract(
            v2_rebound_contract(
                directory,
                fixture.contract_path,
                receipt,
                "seasonal-index",
            ),
            D1_SCHEMA_V2;
            evidence_root = directory,
        )

        receipt = TOML.parsefile(fixture.receipt_path)
        detail = receipt["step"][1]["state_details"]["post.litrmass"]
        detail["absolute_actual"] = nextfloat(0.0)
        @test_throws ArgumentError D1ContractV2.load_stage_d1_tolerance_contract(
            v2_rebound_contract(
                directory,
                fixture.contract_path,
                receipt,
                "step-arithmetic",
            ),
            D1_SCHEMA_V2;
            evidence_root = directory,
        )

        receipt = TOML.parsefile(fixture.receipt_path)
        detail = receipt["step"][1]["state_details"]["post.litrmass"]
        detail["relative_event"] = 2
        @test_throws ArgumentError D1ContractV2.load_stage_d1_tolerance_contract(
            v2_rebound_contract(
                directory,
                fixture.contract_path,
                receipt,
                "step-event",
            ),
            D1_SCHEMA_V2;
            evidence_root = directory,
        )

        receipt = TOML.parsefile(fixture.receipt_path)
        seasonal = only(
            record for record in receipt["state"] if
            record["name"] == "post.litrmass"
        )
        seasonal["all_bits_exact"] = false
        @test_throws ArgumentError D1ContractV2.load_stage_d1_tolerance_contract(
            v2_rebound_contract(
                directory,
                fixture.contract_path,
                receipt,
                "exact-flag",
            ),
            D1_SCHEMA_V2;
            evidence_root = directory,
        )

        receipt = TOML.parsefile(fixture.receipt_path)
        receipt["step"][2]["time_start"] = "2000-01-01T12:00:00"
        @test_throws ArgumentError D1ContractV2.load_stage_d1_tolerance_contract(
            v2_rebound_contract(
                directory,
                fixture.contract_path,
                receipt,
                "chronology",
            ),
            D1_SCHEMA_V2;
            evidence_root = directory,
        )
    end
end

@testset "D1 v2 evaluation localizes the recorded numeric witness" begin
    schema = TOML.parsefile(D1_SCHEMA_V2)
    report = v2_report(schema)
    field = "post.litrmass"
    observed = nextfloat(0.0)
    summary = (;
        maximum_absolute_error = observed,
        absolute_event = 1,
        absolute_linear_index = 17,
        absolute_actual = observed,
        absolute_reference = 0.0,
        maximum_relative_error = 1.0,
        relative_event = 1,
        relative_linear_index = 17,
        relative_actual = observed,
        relative_reference = 0.0,
        maximum_ulp_error = reinterpret(UInt64, observed),
        ulp_event = 1,
        ulp_linear_index = 17,
        ulp_actual = observed,
        ulp_reference = 0.0,
        all_finite = true,
        all_bits_exact = false,
    )
    first_step = report.steps[1]
    state_errors = copy(first_step.state_errors)
    state_errors[field] = observed
    state_summaries = copy(first_step.state_summaries)
    state_summaries[field] = summary
    steps = copy(report.steps)
    steps[1] = merge(
        first_step,
        (; state_error = observed, state_errors, state_summaries),
    )
    state_maxima = copy(report.state_maxima)
    state_maxima[field] = summary
    failed_report = merge(
        report,
        (; steps, state_maxima, max_state_error = observed),
    )
    fields = Main.ClassicStageD1ToleranceContract.field_inventories(schema)
    tolerances = (;
        state = Dict(name => 0.0 for name in fields.state),
        checkpoint = Dict(name => 0.0 for name in fields.checkpoint),
        audit = Dict(name => 0.0 for name in fields.audit),
        field_element_counts = D1ContractV2.field_element_counts(schema),
        sha256 = repeat("a", 64),
    )
    evaluation = D1ContractV2.evaluate_stage_d1_replay(
        failed_report,
        tolerances,
    )
    failure = only(evaluation.failure_localization)
    @test failure["event"] == 1
    @test failure["linear_index"] == 17
    @test failure["actual"] == observed
    @test failure["reference"] == 0.0
end

@testset "D1 v2 rejects forged relative ULP and per-event witnesses" begin
    mktempdir() do directory
        fixture = v2_fixture(directory)

        receipt = TOML.parsefile(fixture.receipt_path)
        seasonal = only(
            record for record in receipt["state"] if
            record["name"] == "post.litrmass"
        )
        seasonal["maximum_relative_error"] = eps(1.0)
        @test_throws ArgumentError D1ContractV2.load_stage_d1_tolerance_contract(
            v2_rebound_contract(
                directory,
                fixture.contract_path,
                receipt,
                "relative-value",
            ),
            D1_SCHEMA_V2;
            evidence_root = directory,
        )

        receipt = TOML.parsefile(fixture.receipt_path)
        seasonal = only(
            record for record in receipt["state"] if
            record["name"] == "post.litrmass"
        )
        seasonal["maximum_ulp_error"] = "1"
        @test_throws ArgumentError D1ContractV2.load_stage_d1_tolerance_contract(
            v2_rebound_contract(
                directory,
                fixture.contract_path,
                receipt,
                "ulp-value",
            ),
            D1_SCHEMA_V2;
            evidence_root = directory,
        )

        receipt = TOML.parsefile(fixture.receipt_path)
        detail = receipt["step"][1]["state_details"]["post.litrmass"]
        detail["ulp_linear_index"] = 261
        @test_throws ArgumentError D1ContractV2.load_stage_d1_tolerance_contract(
            v2_rebound_contract(
                directory,
                fixture.contract_path,
                receipt,
                "step-index",
            ),
            D1_SCHEMA_V2;
            evidence_root = directory,
        )

        receipt = TOML.parsefile(fixture.receipt_path)
        detail = receipt["step"][1]["state_details"]["post.litrmass"]
        detail["absolute_reference"] = Inf
        @test_throws ArgumentError D1ContractV2.load_stage_d1_tolerance_contract(
            v2_rebound_contract(
                directory,
                fixture.contract_path,
                receipt,
                "nonfinite-reference",
            ),
            D1_SCHEMA_V2;
            evidence_root = directory,
        )
    end
end

@testset "D1 v2 exact-zero tolerance rejects signed-zero drift" begin
    schema = TOML.parsefile(D1_SCHEMA_V2)
    report = v2_report(schema)
    field = "post.litrmass"
    summary = (;
        maximum_absolute_error = 0.0,
        absolute_event = 2,
        absolute_linear_index = 1,
        absolute_actual = -0.0,
        absolute_reference = 0.0,
        maximum_relative_error = 0.0,
        relative_event = 2,
        relative_linear_index = 1,
        relative_actual = -0.0,
        relative_reference = 0.0,
        maximum_ulp_error = UInt64(1),
        ulp_event = 2,
        ulp_linear_index = 1,
        ulp_actual = -0.0,
        ulp_reference = 0.0,
        all_finite = true,
        all_bits_exact = false,
    )
    seasonal_summary = merge(summary, (;
        absolute_event = 1,
        absolute_actual = 0.0,
        absolute_reference = 0.0,
        relative_event = 1,
        relative_actual = 0.0,
        relative_reference = 0.0,
    ))
    steps = copy(report.steps)
    second = steps[2]
    state_summaries = copy(second.state_summaries)
    state_summaries[field] = summary
    steps[2] = merge(second, (; state_summaries))
    state_maxima = copy(report.state_maxima)
    state_maxima[field] = seasonal_summary
    drifted = merge(report, (; steps, state_maxima))
    fields = Main.ClassicStageD1ToleranceContract.field_inventories(schema)
    tolerances = (;
        state = Dict(name => 0.0 for name in fields.state),
        checkpoint = Dict(name => 0.0 for name in fields.checkpoint),
        audit = Dict(name => 0.0 for name in fields.audit),
        field_element_counts = D1ContractV2.field_element_counts(schema),
        sha256 = repeat("a", 64),
    )
    evaluation = D1ContractV2.evaluate_stage_d1_replay(
        drifted,
        tolerances,
    )
    @test !evaluation.ok
    failure = only(evaluation.failure_localization)
    @test failure["family"] == "state"
    @test failure["field"] == field
    @test failure["event"] == 2
    @test failure["linear_index"] == 1
end
