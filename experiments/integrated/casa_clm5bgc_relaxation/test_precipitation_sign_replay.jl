using Test

include("run_precipitation_sign_replay.jl")

@testset "corrected precipitation replay fail-closed evidence" begin
    exception = try
        error("injected corrected replay post-loop failure")
    catch error
        error
    end
    phase_record = Dict("completed_step_count" => TARGET_STEPS[end])
    invariant = Dict("checked_state_count" => TARGET_STEPS[end] + 1)
    failure = rejected_failure(
        "post_loop_validation",
        TARGET_STEPS[end],
        FINAL_TIME,
        TARGET_STEPS[end],
        phase_record,
        invariant,
        exception,
    )
    @test failure["stage"] == "post_loop_validation"
    @test failure["last_accepted_step"] == TARGET_STEPS[end]
    @test failure["attempted_step"] == TARGET_STEPS[end]
    @test failure["last_accepted_time_seconds"] == FINAL_TIME
    @test failure["attempted_time_seconds"] == FINAL_TIME
    @test failure["observer_call_count"] == TARGET_STEPS[end]
    @test failure["exception_type"] == "ErrorException"
    @test failure["exception_message"] ==
          "injected corrected replay post-loop failure"
    @test failure["phase_counters"] === phase_record
    @test failure["state_invariants"] === invariant
end

@testset "phase counter snapshots preserve mixed numeric types" begin
    record = Dict{String, Any}(
        "completed_step_count" => 12945,
        "layer_solve_count" => 258900,
        "phase_active_count" => 83097,
        "bound_active_count" => 0,
        "variational_inequality_bound_count" => 0,
        "upper_bound_variational_inequality_count" => 0,
        "lower_bound_variational_inequality_count" => 0,
        "representability_limited_count" => 1833,
        "maximum_absolute_water_equivalent_error" => 5.551115123125783e-17,
        "maximum_water_equivalent_tolerance" => 3.552713678800501e-15,
        "maximum_water_equivalent_error_to_tolerance_ratio" => 0.015625,
        "maximum_absolute_internal_energy_error_J_m3" => 0.0,
    )
    snapshot = phase_counters(record)
    @test snapshot isa Dict{String, Any}
    @test snapshot["completed_step_count"] === 12945
    @test snapshot["layer_solve_count"] === 258900
    @test snapshot["maximum_absolute_water_equivalent_error"] ===
          5.551115123125783e-17
    @test snapshot["maximum_water_equivalent_tolerance"] ===
          3.552713678800501e-15
    @test snapshot["maximum_water_equivalent_error_to_tolerance_ratio"] ===
          0.015625
    @test snapshot["maximum_absolute_internal_energy_error_J_m3"] === 0.0
    before = copy(snapshot)
    after = copy(snapshot)
    before["failure"] = nothing
    after["failure"] = nothing
    after["completed_step_count"] += 1
    after["layer_solve_count"] += 20
    after["phase_active_count"] += 1
    delta = counter_delta(before, after)
    expected_keys = Set((
        "completed_step_count",
        "layer_solve_count",
        "phase_active_count",
        "bound_active_count",
        "variational_inequality_bound_count",
        "upper_bound_variational_inequality_count",
        "lower_bound_variational_inequality_count",
        "representability_limited_count",
        "failure_before",
        "failure_after",
    ))
    @test delta isa Dict{String, Any}
    @test Set(keys(delta)) == expected_keys
    @test delta["completed_step_count"] === 1
    @test delta["layer_solve_count"] === 20
    @test delta["phase_active_count"] === 1
    @test delta["bound_active_count"] === 0
    @test delta["failure_before"] === nothing
    @test delta["failure_after"] === nothing
end
