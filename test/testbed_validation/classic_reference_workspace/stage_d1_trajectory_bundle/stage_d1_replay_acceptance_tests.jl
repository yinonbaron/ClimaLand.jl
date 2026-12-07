using Test
using Dates
import TOML

include("stage_d1_replay_acceptance.jl")
include("stage_d1_evidence_test_helpers.jl")

const D1Acceptance = Main.ClassicStageD1ReplayAcceptance

function receipt_zero_summary()
    return (;
        maximum_absolute_error = 0.0,
        absolute_event = 1,
        absolute_linear_index = 1,
        absolute_actual = 0.0,
        absolute_reference = 0.0,
        maximum_relative_error = 0.0,
        relative_event = 1,
        relative_linear_index = 1,
        relative_actual = 0.0,
        relative_reference = 0.0,
        maximum_ulp_error = UInt64(0),
        ulp_event = 1,
        ulp_linear_index = 1,
        ulp_actual = 0.0,
        ulp_reference = 0.0,
        all_finite = true,
        all_bits_exact = true,
    )
end

@testset "Stage D1 replay measurement records absolute relative and ULP maxima" begin
    summary = D1Acceptance.field_error_summary(
        [1.0, 0.0, -0.0],
        [prevfloat(1.0), 0.0, 0.0],
        7,
    )
    @test summary.maximum_absolute_error == 1.0 - prevfloat(1.0)
    @test summary.absolute_event == 7
    @test summary.absolute_linear_index == 1
    @test summary.maximum_relative_error == 1.0 - prevfloat(1.0)
    @test summary.maximum_ulp_error == UInt64(1)
    @test summary.all_finite
    @test !summary.all_bits_exact

    signed_zero = D1Acceptance.field_error_summary([-0.0], [0.0], 1)
    @test signed_zero.maximum_absolute_error == 0.0
    @test signed_zero.maximum_ulp_error == UInt64(1)
    @test !signed_zero.all_bits_exact
    positive_zero = D1Acceptance.field_error_summary([0.0], [0.0], 1)
    @test positive_zero.maximum_ulp_error == UInt64(0)
    @test positive_zero.all_bits_exact

    @test_throws ArgumentError D1Acceptance.field_error_summary(
        [NaN],
        [0.0],
        1,
    )
    @test_throws ArgumentError D1Acceptance.field_error_summary(
        zeros(2),
        zeros(3),
        1,
    )
end

@testset "Stage D1 tolerance records preserve measured exact fields" begin
    maxima = Dict(
        "exact" => (;
            maximum_absolute_error = 0.0,
            maximum_ulp_error = UInt64(0),
            all_bits_exact = true,
        ),
        "rounded" => (;
            maximum_absolute_error = eps(1.0),
            maximum_ulp_error = UInt64(1),
            all_bits_exact = false,
        ),
    )
    records = D1Acceptance.tolerance_records("audit", maxima, 10.0)
    by_name = Dict(record["name"] => record for record in records)
    @test by_name["exact"]["absolute_tolerance"] == 0.0
    @test by_name["rounded"]["absolute_tolerance"] == 10eps(1.0)
    @test all(record["safety_factor"] == 10.0 for record in records)
    @test_throws ArgumentError D1Acceptance.tolerance_records(
        "audit",
        maxima,
        1.0,
    )
    signed_zero = Dict(
        "not_exact" => (;
            maximum_absolute_error = 0.0,
            maximum_ulp_error = UInt64(1),
            all_bits_exact = false,
        ),
    )
    @test_throws ArgumentError D1Acceptance.tolerance_records(
        "audit",
        signed_zero,
        10.0,
    )
end

@testset "Stage D1 measurement receipt is measurement-only and fail-closed" begin
    mktempdir() do directory
        output = joinpath(directory, "measurement.toml")
        report = (;
            event_count = 2,
            initialization_count = 1,
            recurrent_state_replacements = 0,
            all_outputs_finite = true,
            chronology_monotonic = true,
            first_delta_exact_zero = true,
            delta_applied_once_before_phase_b_exact = true,
            first_event_state_exact = true,
            first_event_checkpoint_exact = true,
            first_event_audit_exact = true,
            state_maxima = Dict("post.x" => receipt_zero_summary()),
            checkpoint_maxima = Dict("intermediate.x" => receipt_zero_summary()),
            audit_maxima = Dict("audit.x" => receipt_zero_summary()),
            max_state_error = 0.0,
            max_checkpoint_error = 0.0,
            max_audit_error = 0.0,
            steps = [
                (;
                    index,
                    time_start = DateTime(2000, 1, index),
                    time_end = DateTime(2000, 1, index + 1),
                    state_error = 0.0,
                    checkpoint_error = 0.0,
                    audit_error = 0.0,
                    state_errors = Dict("post.x" => 0.0),
                    checkpoint_errors = Dict("intermediate.x" => 0.0),
                    audit_errors = Dict("audit.x" => 0.0),
                    state_summaries = Dict("post.x" => receipt_zero_summary()),
                    checkpoint_summaries =
                        Dict("intermediate.x" => receipt_zero_summary()),
                    audit_summaries = Dict("audit.x" => receipt_zero_summary()),
                ) for index in 1:2
            ],
        )
        authorities = d1_test_authorities()
        D1Acceptance.write_measurement_receipt(
            output,
            report,
            authorities;
            site = "DE-Hai",
            year = 2000,
        )
        receipt = TOML.parsefile(output)
        @test receipt["status"] == "measurement_complete"
        @test receipt["measurement_only"]
        @test receipt["accepted"] == false
        @test receipt["event_count"] == 2
        @test receipt["step"][1]["state_details"]["post.x"][
            "absolute_linear_index"
        ] == 1
        invalid_output = joinpath(directory, "invalid.toml")
        inventory = Set(readdir(directory))
        @test_throws Exception D1Acceptance.atomic_write_toml(
            invalid_output,
            Dict("invalid" => Ref(1)),
        )
        @test Set(readdir(directory)) == inventory
        @test_throws ArgumentError D1Acceptance.write_measurement_receipt(
            output,
            report,
            authorities;
            site = "DE-Hai",
            year = 2000,
        )
    end
end
