using Test
using Dates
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
