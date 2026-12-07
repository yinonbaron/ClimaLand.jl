if !isdefined(Main, :ClassicStageD1ToleranceContract)
    Base.include(Main, joinpath(@__DIR__, "stage_d1_tolerance_contract.jl"))
end

module ClassicStageD1ToleranceContractV2

using Dates
import TOML

const BaseContract = Main.ClassicStageD1ToleranceContract

export evaluate_stage_d1_replay,
    field_element_counts,
    load_stage_d1_tolerance_contract

function field_element_counts(schema)
    inventories = BaseContract.field_inventories(schema)
    expected = union(
        inventories.state,
        inventories.checkpoint,
        inventories.audit,
    )
    counts = Dict{String, Int}()
    for field in schema["field"]
        name = field["name"]
        name in expected || continue
        shape = get(field, "shape", nothing)
        shape isa AbstractVector &&
            !isempty(shape) &&
            all(value -> value isa Integer && value > 0, shape) || throw(
            ArgumentError("D1 schema $name shape is invalid"),
        )
        haskey(counts, name) &&
            throw(ArgumentError("D1 schema $name is duplicated"))
        counts[String(name)] = prod(Int.(shape); init = 1)
    end
    Set(keys(counts)) == expected ||
        throw(ArgumentError("D1 schema comparison field inventory differs"))
    return counts
end

record_value(record::AbstractDict, key) = get(record, key, nothing)
record_value(record, key) =
    hasproperty(record, Symbol(key)) ? getproperty(record, Symbol(key)) : nothing

function required_float(record, key, label)
    value = record_value(record, key)
    value isa Real && isfinite(value) ||
        throw(ArgumentError("D1 $label $key is invalid"))
    return Float64(value)
end

function required_uint(record, key, label)
    value = tryparse(UInt64, string(record_value(record, key)))
    isnothing(value) && throw(ArgumentError("D1 $label $key is invalid"))
    return value
end

function ordered_float_word(value::Float64)
    word = reinterpret(UInt64, value)
    sign = UInt64(1) << 63
    return word & sign == 0 ? word | sign : ~word
end

function ulp_error(actual::Float64, reference::Float64)
    actual_word = ordered_float_word(actual)
    reference_word = ordered_float_word(reference)
    return actual_word >= reference_word ?
           actual_word - reference_word : reference_word - actual_word
end

function relative_error(actual, reference, absolute)
    scale = max(abs(actual), abs(reference))
    return iszero(scale) ? 0.0 : absolute / scale
end

function validate_summary(
    record,
    label,
    event_count,
    element_count;
    expected_event = nothing,
)
    record_value(record, "all_finite") === true ||
        throw(ArgumentError("D1 $label is not finite"))
    exact = record_value(record, "all_bits_exact")
    exact isa Bool ||
        throw(ArgumentError("D1 $label exact-bit flag is invalid"))

    maximum_absolute =
        required_float(record, "maximum_absolute_error", label)
    maximum_relative =
        required_float(record, "maximum_relative_error", label)
    maximum_ulp = required_uint(record, "maximum_ulp_error", label)
    maximum_absolute >= 0 && maximum_relative >= 0 ||
        throw(ArgumentError("D1 $label maximum is negative"))

    witnesses = Dict{String, NamedTuple}()
    for suffix in ("absolute", "relative", "ulp")
        event = record_value(record, "$(suffix)_event")
        index = record_value(record, "$(suffix)_linear_index")
        event isa Integer && 1 <= event <= event_count ||
            throw(ArgumentError("D1 $label $suffix event is invalid"))
        isnothing(expected_event) || event == expected_event ||
            throw(ArgumentError("D1 $label $suffix event differs"))
        index isa Integer && 1 <= index <= element_count ||
            throw(ArgumentError("D1 $label $suffix index is invalid"))
        actual = required_float(record, "$(suffix)_actual", label)
        reference = required_float(record, "$(suffix)_reference", label)
        witnesses[suffix] = (; event = Int(event), index = Int(index), actual, reference)
    end

    absolute_witness = witnesses["absolute"]
    recomputed_absolute =
        abs(absolute_witness.actual - absolute_witness.reference)
    recomputed_absolute == maximum_absolute ||
        throw(ArgumentError("D1 $label absolute error differs"))
    relative_witness = witnesses["relative"]
    relative_absolute =
        abs(relative_witness.actual - relative_witness.reference)
    relative_error(
        relative_witness.actual,
        relative_witness.reference,
        relative_absolute,
    ) == maximum_relative ||
        throw(ArgumentError("D1 $label relative error differs"))
    ulp_witness = witnesses["ulp"]
    ulp_error(ulp_witness.actual, ulp_witness.reference) == maximum_ulp ||
        throw(ArgumentError("D1 $label ULP error differs"))
    exact == iszero(maximum_ulp) ||
        throw(ArgumentError("D1 $label exact-bit flag differs"))

    return (;
        maximum_absolute_error = maximum_absolute,
        absolute_event = absolute_witness.event,
        absolute_linear_index = absolute_witness.index,
        absolute_actual = absolute_witness.actual,
        absolute_reference = absolute_witness.reference,
        maximum_relative_error = maximum_relative,
        relative_event = relative_witness.event,
        relative_linear_index = relative_witness.index,
        relative_actual = relative_witness.actual,
        relative_reference = relative_witness.reference,
        maximum_ulp_error = maximum_ulp,
        ulp_event = ulp_witness.event,
        ulp_linear_index = ulp_witness.index,
        ulp_actual = ulp_witness.actual,
        ulp_reference = ulp_witness.reference,
        all_finite = true,
        all_bits_exact = exact,
    )
end

function merge_summary(current, observed)
    isnothing(current) && return observed
    absolute =
        observed.maximum_absolute_error > current.maximum_absolute_error ?
        observed : current
    relative =
        observed.maximum_relative_error > current.maximum_relative_error ?
        observed : current
    ulp = observed.maximum_ulp_error > current.maximum_ulp_error ?
          observed : current
    return (;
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
end

function exact_chronology(steps)
    length(steps) == 366 ||
        throw(ArgumentError("D1 measurement step inventory differs"))
    for (index, step) in enumerate(steps)
        record_value(step, "index") == index ||
            throw(ArgumentError("D1 measurement step index differs"))
        time_start = try
            DateTime(record_value(step, "time_start"))
        catch
            throw(ArgumentError("D1 measurement time_start is invalid"))
        end
        time_end = try
            DateTime(record_value(step, "time_end"))
        catch
            throw(ArgumentError("D1 measurement time_end is invalid"))
        end
        expected_start = DateTime(2000, 1, 1) + Day(index - 1)
        time_start == expected_start && time_end == expected_start + Day(1) ||
            throw(ArgumentError("D1 measurement chronology differs"))
    end
    return nothing
end

function record_map(records, expected, label)
    records isa AbstractVector ||
        throw(ArgumentError("D1 $label records are missing"))
    names = get.(records, "name", nothing)
    length(names) == length(unique(names)) && Set(names) == expected ||
        throw(ArgumentError("D1 $label inventory differs"))
    return Dict(String(record["name"]) => record for record in records)
end

function validate_receipt_diagnostics(receipt, fields, counts)
    steps = get(receipt, "step", nothing)
    steps isa AbstractVector ||
        throw(ArgumentError("D1 measurement steps are missing"))
    exact_chronology(steps)
    event_count = length(steps)
    for (family, names) in (
        ("state", fields.state),
        ("checkpoint", fields.checkpoint),
        ("audit", fields.audit),
    )
        seasonal_records = record_map(
            get(receipt, family, nothing),
            names,
            "measurement $family",
        )
        seasonal = Dict(
            name => validate_summary(
                seasonal_records[name],
                "measurement $name seasonal summary",
                event_count,
                counts[name],
            ) for name in names
        )
        recomputed = Dict{String, Any}(name => nothing for name in names)
        for (event, step) in enumerate(steps)
            errors = record_value(step, "$(family)_errors")
            details = record_value(step, "$(family)_details")
            errors isa AbstractDict && Set(keys(errors)) == names ||
                throw(ArgumentError("D1 measurement step $family inventory differs"))
            details isa AbstractDict && Set(keys(details)) == names ||
                throw(ArgumentError("D1 measurement step $family details differ"))
            for name in names
                summary = validate_summary(
                    details[name],
                    "measurement event $event $name summary",
                    event_count,
                    counts[name];
                    expected_event = event,
                )
                error = errors[name]
                error isa Real && isfinite(error) && error >= 0 &&
                    Float64(error) == summary.maximum_absolute_error || throw(
                    ArgumentError("D1 measurement event $event $name error differs"),
                )
                recomputed[name] = merge_summary(recomputed[name], summary)
            end
            maximum(Float64.(collect(values(errors))); init = 0.0) ==
            record_value(step, "$(family)_error") || throw(
                ArgumentError("D1 measurement step $family maximum differs"),
            )
        end
        all(seasonal[name] == recomputed[name] for name in names) ||
            throw(ArgumentError("D1 measurement seasonal $family summary differs"))
        maximum(
            summary.maximum_absolute_error for summary in values(seasonal);
            init = 0.0,
        ) == get(receipt, "max_$(family)_error", nothing) || throw(
            ArgumentError("D1 measurement aggregate $family maximum differs"),
        )
    end
    return nothing
end

function load_stage_d1_tolerance_contract(
    path,
    schema_path;
    evidence_root,
)
    loaded = BaseContract.load_stage_d1_tolerance_contract(
        path,
        schema_path;
        evidence_root,
    )
    schema = TOML.parsefile(schema_path)
    fields = BaseContract.field_inventories(schema)
    counts = field_element_counts(schema)
    contract = TOML.parsefile(path)
    measurement = only(contract["measurement_receipt"])
    root = BaseContract.canonical_evidence_root(evidence_root)
    receipt_path = BaseContract.resolve_evidence(
        root,
        measurement["evidence_id"],
    )
    receipt = TOML.parsefile(receipt_path)
    validate_receipt_diagnostics(receipt, fields, counts)
    return merge(loaded, (; field_element_counts = counts))
end

function validate_report_diagnostics(report, tolerances)
    steps = report.steps
    exact_chronology(steps)
    counts = tolerances.field_element_counts
    for (family, thresholds) in (
        ("state", tolerances.state),
        ("checkpoint", tolerances.checkpoint),
        ("audit", tolerances.audit),
    )
        names = Set(keys(thresholds))
        recomputed = Dict{String, Any}(name => nothing for name in names)
        for (event, step) in enumerate(steps)
            errors = getproperty(step, Symbol("$(family)_errors"))
            summaries = getproperty(step, Symbol("$(family)_summaries"))
            Set(keys(errors)) == names && Set(keys(summaries)) == names ||
                throw(ArgumentError("D1 replay step $family diagnostics differ"))
            for name in names
                summary = validate_summary(
                    summaries[name],
                    "replay event $event $name summary",
                    length(steps),
                    counts[name];
                    expected_event = event,
                )
                errors[name] == summary.maximum_absolute_error ||
                    throw(ArgumentError("D1 replay event $event $name error differs"))
                recomputed[name] = merge_summary(recomputed[name], summary)
            end
            maximum(values(errors); init = 0.0) ==
            getproperty(step, Symbol("$(family)_error")) || throw(
                ArgumentError("D1 replay step $family maximum differs"),
            )
        end
        maxima = getproperty(report, Symbol("$(family)_maxima"))
        Set(keys(maxima)) == names ||
            throw(ArgumentError("D1 replay $family maxima inventory differs"))
        for name in names
            validated = validate_summary(
                maxima[name],
                "replay $name seasonal summary",
                length(steps),
                counts[name],
            )
            validated == recomputed[name] ||
                throw(ArgumentError("D1 replay $name seasonal summary differs"))
        end
    end
    return nothing
end

function exact_zero_failures(report, tolerances)
    failures = Dict{String, Any}[]
    for (family, thresholds) in (
        ("state", tolerances.state),
        ("checkpoint", tolerances.checkpoint),
        ("audit", tolerances.audit),
    )
        for (field, threshold) in thresholds
            iszero(threshold) || continue
            index = findfirst(report.steps) do step
                summary = getproperty(
                    step,
                    Symbol("$(family)_summaries"),
                )[field]
                iszero(summary.maximum_absolute_error) &&
                    !(summary.all_bits_exact && iszero(summary.maximum_ulp_error))
            end
            isnothing(index) && continue
            step = report.steps[index]
            push!(failures, Dict(
                "family" => family,
                "field" => field,
                "event" => step.index,
                "time_start" => string(step.time_start),
                "time_end" => string(step.time_end),
                "error" => 0.0,
                "tolerance" => 0.0,
            ))
        end
    end
    return failures
end

function evaluate_stage_d1_replay(report, tolerances)
    validate_report_diagnostics(report, tolerances)
    evaluation = BaseContract.evaluate_stage_d1_replay(report, tolerances)
    raw_failures = vcat(
        evaluation.failure_localization,
        exact_zero_failures(report, tolerances),
    )
    failures = map(raw_failures) do failure
        family = failure["family"]
        field = failure["field"]
        event = failure["event"]
        step = only(step for step in report.steps if step.index == event)
        summary = getproperty(step, Symbol("$(family)_summaries"))[field]
        merge(
            failure,
            Dict(
                "linear_index" => summary.absolute_linear_index,
                "actual" => summary.absolute_actual,
                "reference" => summary.absolute_reference,
            ),
        )
    end
    return merge(
        evaluation,
        (; ok = evaluation.lifecycle_ok && isempty(failures), failure_localization = failures),
    )
end

end
