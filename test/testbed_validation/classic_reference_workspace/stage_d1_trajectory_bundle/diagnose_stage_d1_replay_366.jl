import TOML

include(joinpath(@__DIR__, "..", "trajectory_bundle", "trajectory_bundle.jl"))
include("stage_d1_replay_adapter.jl")

const Adapter = Main.ClassicStageD1ReplayAdapter
const Bundle = Main.ClassicTrajectoryBundle
const ROOT =
    "/gpfs01/work/yinonmb/classic-v2-reference/replaceable/runs/issue-111-stage-d1-de-hai-trajectory-v1"
const SCHEMA_PATH = joinpath(@__DIR__, "schema.toml")

function maximum_error_record(actual, expected, event)
    size(actual) == size(expected) || error("comparison shape mismatch")
    all(isfinite, actual) || error("nonfinite replay output at event $event")
    all(isfinite, expected) || error("nonfinite oracle output at event $event")
    errors = abs.(actual .- expected)
    location = argmax(errors)
    return Dict(
        "event" => event,
        "linear_index" => LinearIndices(errors)[location],
        "absolute_error" => errors[location],
        "actual" => actual[location],
        "reference" => expected[location],
    )
end

function update_maximum!(maximums, name, actual, expected, event)
    record = maximum_error_record(actual, expected, event)
    current = get(maximums, name, nothing)
    if isnothing(current) ||
       record["absolute_error"] > current["absolute_error"]
        maximums[name] = record
    end
    return nothing
end

function diagnose_stage_d1_replay_366()
    schema = Bundle.load_bundle_schema(SCHEMA_PATH)
    fields = schema["field"]
    initial_replay = Adapter.open_streaming_replay(ROOT, SCHEMA_PATH)
    adapter = Adapter.stage_d1_replay_transition(initial_replay)
    state_maximums = Dict{String, Any}()
    checkpoint_maximums = Dict{String, Any}()
    audit_maximums = Dict{String, Any}()
    delta_addition_exact = true
    first_nonzero_event = 0

    for event in 1:366
        step = Adapter.streaming_step(ROOT, fields, event)
        step.index == event || error("non-monotonic D1 event index")
        step.time_end - step.time_start == Day(1) ||
            error("non-daily D1 event interval")
        before = Dict(
            name => copy(values) for
            (name, values) in Adapter.recurrent_state(adapter.state)
        )
        delta = step.drivers["forcing.intercall_nlitr_nitrogen_delta"]
        size(delta) == (1, 13) || error("invalid intercall delta shape")
        all(isfinite, delta) || error("nonfinite intercall delta")
        event == 1 && !all(iszero, delta) &&
            error("first intercall delta is not exact zero")
        expected_after_addition = before["nlitr_nitrogen"] .+ delta
        result = adapter(
            before,
            initial_replay.static_data,
            step.drivers,
            step.time_start,
            step.time_end,
        )
        after_b = result.checkpoints[
            "intermediate.after_nitrogen_initialization_nlitr_nitrogen"
        ]
        delta_addition_exact &= reinterpret(UInt8, vec(after_b)) ==
                                reinterpret(UInt8, vec(expected_after_addition))

        event_nonzero = false
        for (name, expected) in step.reference_state
            if haskey(result.state, name)
                update_maximum!(
                    state_maximums,
                    name,
                    result.state[name],
                    expected,
                    event,
                )
                event_nonzero |= state_maximums[name]["absolute_error"] != 0.0
            elseif haskey(result.checkpoints, name)
                update_maximum!(
                    checkpoint_maximums,
                    name,
                    result.checkpoints[name],
                    expected,
                    event,
                )
                event_nonzero |=
                    checkpoint_maximums[name]["absolute_error"] != 0.0
            else
                error("unmapped D1 reference field $name")
            end
        end
        for (name, expected) in step.audit_diagnostics
            haskey(result.audits, name) || error("unmapped D1 audit field $name")
            update_maximum!(
                audit_maximums,
                name,
                result.audits[name],
                expected,
                event,
            )
            event_nonzero |= audit_maximums[name]["absolute_error"] != 0.0
        end
        first_nonzero_event == 0 && event_nonzero &&
            (first_nonzero_event = event)
        event % 50 == 0 && begin
            println("D1 diagnostic progress $event/366")
            flush(stdout)
        end
    end

    report = Dict(
        "event_count" => 366,
        "first_nonzero_event" => first_nonzero_event,
        "all_outputs_finite" => true,
        "chronology_monotonic" => true,
        "delta_first_event_exact_zero" => true,
        "delta_applied_once_before_phase_b_exact" => delta_addition_exact,
        "state" => state_maximums,
        "checkpoint" => checkpoint_maximums,
        "audit" => audit_maximums,
    )
    TOML.print(stdout, report; sorted = true)
    return nothing
end

diagnose_stage_d1_replay_366()
