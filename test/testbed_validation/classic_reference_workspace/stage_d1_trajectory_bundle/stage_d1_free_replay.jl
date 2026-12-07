module ClassicStageD1FreeReplay

using Dates

if !isdefined(Main, :ClassicStageD1ReplayAdapter)
    Base.include(Main, joinpath(@__DIR__, "stage_d1_replay_adapter.jl"))
end
if !isdefined(Main, :ClassicStageD1ReplayAcceptance)
    Base.include(Main, joinpath(@__DIR__, "stage_d1_replay_acceptance.jl"))
end

const Adapter = Main.ClassicStageD1ReplayAdapter
const Acceptance = Main.ClassicStageD1ReplayAcceptance

export stage_d1_free_replay

function update_summary!(maximums, name, observed)
    current = get(maximums, name, nothing)
    if isnothing(current)
        maximums[name] = observed
        return nothing
    end
    absolute = observed.maximum_absolute_error > current.maximum_absolute_error ?
               observed : current
    relative = observed.maximum_relative_error > current.maximum_relative_error ?
               observed : current
    ulp = observed.maximum_ulp_error > current.maximum_ulp_error ?
          observed : current
    maximums[name] = (;
        maximum_absolute_error = absolute.maximum_absolute_error,
        absolute_event = absolute.absolute_event,
        absolute_linear_index = absolute.absolute_linear_index,
        absolute_actual = absolute.absolute_actual,
        absolute_reference = absolute.absolute_reference,
        maximum_relative_error = relative.maximum_relative_error,
        relative_event = relative.relative_event,
        relative_linear_index = relative.relative_linear_index,
        relative_actual = relative.relative_actual,
        relative_reference = relative.relative_reference,
        maximum_ulp_error = ulp.maximum_ulp_error,
        ulp_event = ulp.ulp_event,
        ulp_linear_index = ulp.ulp_linear_index,
        ulp_actual = ulp.ulp_actual,
        ulp_reference = ulp.ulp_reference,
        all_finite = current.all_finite && observed.all_finite,
        all_bits_exact = current.all_bits_exact && observed.all_bits_exact,
    )
    return nothing
end

maximum_absolute(maxima) =
    maximum(
        summary.maximum_absolute_error for summary in values(maxima);
        init = 0.0,
    )

function exact_zero(values)
    zeros_of_type = zeros(eltype(values), size(values))
    return reinterpret(UInt8, vec(values)) ==
           reinterpret(UInt8, vec(zeros_of_type))
end

function field_inventories(fields)
    reference = Set(
        field["name"] for field in fields if
        field["section"] == "reference_state"
    )
    state = Set(filter(name -> startswith(name, "post."), reference))
    checkpoint =
        Set(filter(name -> startswith(name, "intermediate."), reference))
    audit = Set(
        field["name"] for field in fields if
        field["section"] == "audit_diagnostics"
    )
    length(state) == 22 ||
        throw(ArgumentError("D1 state result inventory must contain 22 fields"))
    length(checkpoint) == 49 || throw(
        ArgumentError("D1 checkpoint result inventory must contain 49 fields"),
    )
    length(audit) == 94 ||
        throw(ArgumentError("D1 audit result inventory must contain 94 fields"))
    return (; state, checkpoint, audit)
end

function stage_d1_free_replay(
    bundle_root,
    schema_path;
    expected_events = 366,
)
    expected_events > 0 ||
        throw(ArgumentError("D1 replay event count must be positive"))
    schema = Main.ClassicTrajectoryBundle.load_bundle_schema(schema_path)
    fields = schema["field"]
    inventories = field_inventories(fields)
    initial = Adapter.open_streaming_replay(
        bundle_root,
        schema_path;
        indices = 1:1,
    )
    adapter = Adapter.stage_d1_replay_transition(initial)
    state_maxima = Dict{String, Any}()
    checkpoint_maxima = Dict{String, Any}()
    audit_maxima = Dict{String, Any}()
    steps = NamedTuple[]
    delta_exact = true
    first_delta_exact_zero = false
    outputs_finite = true
    chronology_monotonic = true

    for event in 1:expected_events
        step = Adapter.streaming_step(bundle_root, fields, event)
        chronology_monotonic &=
            step.index == event && step.time_end - step.time_start == Day(1)
        chronology_monotonic ||
            throw(ArgumentError("D1 replay event chronology differs"))
        before = Dict(
            name => copy(values) for
            (name, values) in Adapter.recurrent_state(adapter.state)
        )
        delta = step.drivers["forcing.intercall_nlitr_nitrogen_delta"]
        size(delta) == (1, 13) ||
            throw(ArgumentError("D1 intercall delta shape differs"))
        all(isfinite, delta) ||
            throw(ArgumentError("D1 intercall delta is nonfinite"))
        if event == 1
            first_delta_exact_zero = exact_zero(delta)
            first_delta_exact_zero || throw(
                ArgumentError("D1 first intercall delta is not bit-exact +0"),
            )
        end
        expected_after_addition = before["nlitr_nitrogen"] .+ delta
        result = adapter(
            before,
            initial.static_data,
            step.drivers,
            step.time_start,
            step.time_end,
        )
        Set(keys(result.state)) == inventories.state ||
            throw(ArgumentError("D1 state result inventory differs"))
        Set(keys(result.checkpoints)) == inventories.checkpoint ||
            throw(ArgumentError("D1 checkpoint result inventory differs"))
        Set(keys(result.audits)) == inventories.audit ||
            throw(ArgumentError("D1 audit result inventory differs"))
        event_outputs_finite =
            all(values -> all(isfinite, values), values(result.state)) &&
            all(values -> all(isfinite, values), values(result.checkpoints)) &&
            all(values -> all(isfinite, values), values(result.audits))
        outputs_finite &= event_outputs_finite
        event_outputs_finite ||
            throw(ArgumentError("D1 replay result contains nonfinite values"))

        after_b = result.checkpoints[
            "intermediate.after_nitrogen_initialization_nlitr_nitrogen"
        ]
        delta_exact &= reinterpret(UInt8, vec(after_b)) ==
                       reinterpret(UInt8, vec(expected_after_addition))

        state_errors = Dict{String, Float64}()
        checkpoint_errors = Dict{String, Float64}()
        state_summaries = Dict{String, Any}()
        checkpoint_summaries = Dict{String, Any}()
        for (name, expected) in step.reference_state
            if haskey(result.state, name)
                summary = Acceptance.field_error_summary(
                    result.state[name],
                    expected,
                    event,
                )
                update_summary!(state_maxima, name, summary)
                state_errors[name] = summary.maximum_absolute_error
                state_summaries[name] = summary
            elseif haskey(result.checkpoints, name)
                summary = Acceptance.field_error_summary(
                    result.checkpoints[name],
                    expected,
                    event,
                )
                update_summary!(checkpoint_maxima, name, summary)
                checkpoint_errors[name] = summary.maximum_absolute_error
                checkpoint_summaries[name] = summary
            else
                throw(ArgumentError("unmapped D1 reference field $name"))
            end
        end
        audit_errors = Dict{String, Float64}()
        audit_summaries = Dict{String, Any}()
        for (name, expected) in step.audit_diagnostics
            haskey(result.audits, name) ||
                throw(ArgumentError("unmapped D1 audit field $name"))
            summary = Acceptance.field_error_summary(
                result.audits[name],
                expected,
                event,
            )
            update_summary!(audit_maxima, name, summary)
            audit_errors[name] = summary.maximum_absolute_error
            audit_summaries[name] = summary
        end
        push!(
            steps,
            (;
                index = event,
                time_start = step.time_start,
                time_end = step.time_end,
                state_error = maximum(values(state_errors); init = 0.0),
                checkpoint_error =
                    maximum(values(checkpoint_errors); init = 0.0),
                audit_error = maximum(values(audit_errors); init = 0.0),
                state_errors,
                checkpoint_errors,
                audit_errors,
                state_summaries,
                checkpoint_summaries,
                audit_summaries,
            ),
        )
        event % 50 == 0 && begin
            println("D1 measurement progress $event/$expected_events")
            flush(stdout)
        end
    end

    first_step = first(steps)
    return (;
        event_count = expected_events,
        initialization_count = 1,
        recurrent_state_replacements = 0,
        all_outputs_finite = outputs_finite,
        chronology_monotonic,
        first_delta_exact_zero,
        delta_applied_once_before_phase_b_exact = delta_exact,
        first_event_state_exact =
            all(summary.all_bits_exact for summary in values(first_step.state_summaries)),
        first_event_checkpoint_exact = all(
            summary.all_bits_exact for
            summary in values(first_step.checkpoint_summaries)
        ),
        first_event_audit_exact =
            all(summary.all_bits_exact for summary in values(first_step.audit_summaries)),
        state_maxima,
        checkpoint_maxima,
        audit_maxima,
        max_state_error = maximum_absolute(state_maxima),
        max_checkpoint_error = maximum_absolute(checkpoint_maxima),
        max_audit_error = maximum_absolute(audit_maxima),
        steps,
    )
end

end
