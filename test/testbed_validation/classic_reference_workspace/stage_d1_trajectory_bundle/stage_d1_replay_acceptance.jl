module ClassicStageD1ReplayAcceptance

import Dates
import TOML

export field_error_summary,
    tolerance_records,
    write_measurement_receipt

const SHA256_PATTERN = r"^[0-9a-f]{64}$"
const GIT_COMMIT_PATTERN = r"^[0-9a-f]{40}$"
const HASH_AUTHORITY_KEYS = Set((
    "bundle_manifest_sha256",
    "evidence_seal_sha256",
    "trajectory_schema_sha256",
    "publication_receipt_sha256",
    "pipeline_manifest_sha256",
    "pipeline_tree_sha256",
    "classic_model_manifest_sha256",
    "classic_model_tree_sha256",
    "project_toml_sha256",
    "manifest_toml_sha256",
    "git_dirty_diff_sha256",
    "git_status_sha256",
    "julia_executable_sha256",
))
const STRING_AUTHORITY_KEYS = Set(("git_commit", "julia_executable", "julia_version"))
const INTEGER_AUTHORITY_KEYS =
    Set(("pipeline_file_count", "classic_model_file_count"))
const REQUIRED_AUTHORITY_KEYS =
    union(HASH_AUTHORITY_KEYS, STRING_AUTHORITY_KEYS, INTEGER_AUTHORITY_KEYS)

function ordered_float_word(value::Float64)
    word = reinterpret(UInt64, value)
    sign = UInt64(1) << 63
    return word & sign == 0 ? word | sign : ~word
end

function ulp_error(actual::Float64, expected::Float64)
    actual_word = ordered_float_word(actual)
    expected_word = ordered_float_word(expected)
    return actual_word >= expected_word ?
           actual_word - expected_word : expected_word - actual_word
end

function field_error_summary(actual, expected, event)
    size(actual) == size(expected) ||
        throw(ArgumentError("D1 replay comparison shapes differ"))
    event isa Integer && event > 0 ||
        throw(ArgumentError("D1 replay event index is invalid"))
    all(isfinite, actual) && all(isfinite, expected) ||
        throw(ArgumentError("D1 replay comparison contains nonfinite values"))
    isempty(actual) && throw(ArgumentError("D1 replay comparison is empty"))

    absolute = abs.(actual .- expected)
    relative = similar(absolute, Float64)
    ulps = similar(absolute, UInt64)
    for index in eachindex(actual, expected, relative, ulps)
        actual_value = Float64(actual[index])
        expected_value = Float64(expected[index])
        scale = max(abs(actual_value), abs(expected_value))
        relative[index] = scale == 0.0 ? 0.0 : absolute[index] / scale
        ulps[index] = ulp_error(actual_value, expected_value)
    end
    absolute_index = argmax(absolute)
    relative_index = argmax(relative)
    ulp_index = argmax(ulps)
    return (;
        maximum_absolute_error = Float64(absolute[absolute_index]),
        absolute_event = Int(event),
        absolute_linear_index = LinearIndices(absolute)[absolute_index],
        absolute_actual = Float64(actual[absolute_index]),
        absolute_reference = Float64(expected[absolute_index]),
        maximum_relative_error = relative[relative_index],
        relative_event = Int(event),
        relative_linear_index = LinearIndices(relative)[relative_index],
        relative_actual = Float64(actual[relative_index]),
        relative_reference = Float64(expected[relative_index]),
        maximum_ulp_error = ulps[ulp_index],
        ulp_event = Int(event),
        ulp_linear_index = LinearIndices(ulps)[ulp_index],
        ulp_actual = Float64(actual[ulp_index]),
        ulp_reference = Float64(expected[ulp_index]),
        all_finite = true,
        all_bits_exact = reinterpret(UInt8, vec(actual)) ==
                         reinterpret(UInt8, vec(expected)),
    )
end

function tolerance_records(family, maxima, safety_factor)
    family isa AbstractString && !isempty(family) ||
        throw(ArgumentError("D1 tolerance family is invalid"))
    safety_factor isa Real && isfinite(safety_factor) && safety_factor > 1 ||
        throw(ArgumentError("D1 tolerance safety factor must exceed one"))
    return [
        begin
            observed = summary.maximum_absolute_error
            observed isa Real && isfinite(observed) && observed >= 0 ||
                throw(ArgumentError("D1 measured field error is invalid"))
            if iszero(observed) &&
               !(summary.all_bits_exact && iszero(summary.maximum_ulp_error))
                throw(ArgumentError("D1 measured exact field differs in bits"))
            end
            Dict(
                "family" => String(family),
                "name" => String(name),
                "observed_maximum_absolute_error" => Float64(observed),
                "safety_factor" => Float64(safety_factor),
                "absolute_tolerance" => Float64(observed * safety_factor),
            )
        end for (name, summary) in sort!(collect(maxima); by = first)
    ]
end

function summary_dictionary(summary)
    return Dict(
        String(name) => value isa UInt64 ? string(value) : value for
        (name, value) in pairs(summary)
    )
end

function maximum_records(maxima)
    return [
        merge(
            Dict("name" => String(name)),
            summary_dictionary(summary),
        ) for (name, summary) in sort!(collect(maxima); by = first)
    ]
end

function detail_dictionary(summaries)
    return Dict(
        String(name) => summary_dictionary(summary) for
        (name, summary) in summaries
    )
end

function validated_authorities(authorities)
    Set(keys(authorities)) == REQUIRED_AUTHORITY_KEYS ||
        throw(ArgumentError("D1 measurement authority inventory differs"))
    all(
        key -> authorities[key] isa AbstractString &&
               occursin(SHA256_PATTERN, authorities[key]),
        HASH_AUTHORITY_KEYS,
    ) || throw(ArgumentError("D1 measurement authority hash is invalid"))
    authorities["git_commit"] isa AbstractString &&
        occursin(GIT_COMMIT_PATTERN, authorities["git_commit"]) ||
        throw(ArgumentError("D1 measurement git commit is invalid"))
    all(
        key -> authorities[key] isa AbstractString && !isempty(authorities[key]),
        setdiff(STRING_AUTHORITY_KEYS, Set(("git_commit",))),
    ) || throw(ArgumentError("D1 measurement authority string is invalid"))
    authorities["pipeline_file_count"] isa Integer &&
        authorities["pipeline_file_count"] == 16 &&
        authorities["classic_model_file_count"] isa Integer &&
        authorities["classic_model_file_count"] == 34 ||
        throw(ArgumentError("D1 measurement source inventory is invalid"))
    return Dict(String(key) => value for (key, value) in authorities)
end

function atomic_write_toml(path, table)
    ispath(path) && throw(ArgumentError("D1 evidence output already exists"))
    mkpath(dirname(path))
    temporary, io = mktemp(dirname(path))
    try
        TOML.print(io, table; sorted = true)
        flush(io)
        ccall(:fsync, Cint, (Cint,), Base.fd(io)) == 0 ||
            throw(ArgumentError("D1 evidence fsync failed"))
        close(io)
        TOML.parsefile(temporary) == table ||
            throw(ArgumentError("D1 evidence post-write validation failed"))
        ispath(path) &&
            throw(ArgumentError("D1 evidence output appeared during write"))
        mv(temporary, path)
    catch
        isopen(io) && close(io)
        ispath(temporary) && rm(temporary)
        rethrow()
    end
    return path
end

function write_measurement_receipt(
    path,
    report,
    authorities;
    site,
    year,
)
    ispath(path) &&
        throw(ArgumentError("D1 measurement receipt already exists"))
    site isa AbstractString && !isempty(site) ||
        throw(ArgumentError("D1 measurement site is invalid"))
    year isa Integer || throw(ArgumentError("D1 measurement year is invalid"))
    report.event_count isa Integer && report.event_count > 0 ||
        throw(ArgumentError("D1 measurement event count is invalid"))
    report.initialization_count == 1 ||
        throw(ArgumentError("D1 measurement initialized more than once"))
    report.recurrent_state_replacements == 0 ||
        throw(ArgumentError("D1 measurement replaced recurrent state"))
    lifecycle = (
        report.all_outputs_finite,
        report.chronology_monotonic,
        report.first_delta_exact_zero,
        report.delta_applied_once_before_phase_b_exact,
        report.first_event_state_exact,
        report.first_event_checkpoint_exact,
        report.first_event_audit_exact,
    )
    all(value -> value isa Bool, lifecycle) ||
        throw(ArgumentError("D1 measurement lifecycle result is invalid"))
    all(lifecycle) ||
        throw(ArgumentError("D1 measurement lifecycle check failed"))
    length(report.steps) == report.event_count ||
        throw(ArgumentError("D1 measurement step inventory differs"))
    getproperty.(report.steps, :index) == collect(1:report.event_count) ||
        throw(ArgumentError("D1 measurement step chronology differs"))
    all(
        step -> step.time_end - step.time_start == Dates.Day(1),
        report.steps,
    ) || throw(ArgumentError("D1 measurement step intervals differ"))
    table = Dict(
        "schema_version" => 1,
        "contract_version" => "stage_d1_v1",
        "site" => String(site),
        "year" => Int(year),
        "status" => "measurement_complete",
        "measurement_only" => true,
        "accepted" => false,
        "event_count" => Int(report.event_count),
        "initialization_count" => Int(report.initialization_count),
        "recurrent_state_replacements" =>
            Int(report.recurrent_state_replacements),
        "all_outputs_finite" => report.all_outputs_finite,
        "chronology_monotonic" => report.chronology_monotonic,
        "first_delta_exact_zero" => report.first_delta_exact_zero,
        "delta_applied_once_before_phase_b_exact" =>
            report.delta_applied_once_before_phase_b_exact,
        "first_event_state_exact" => report.first_event_state_exact,
        "first_event_checkpoint_exact" => report.first_event_checkpoint_exact,
        "first_event_audit_exact" => report.first_event_audit_exact,
        "authority" => validated_authorities(authorities),
        "state" => maximum_records(report.state_maxima),
        "checkpoint" => maximum_records(report.checkpoint_maxima),
        "audit" => maximum_records(report.audit_maxima),
        "max_state_error" => report.max_state_error,
        "max_checkpoint_error" => report.max_checkpoint_error,
        "max_audit_error" => report.max_audit_error,
        "step" => [
            Dict(
                "index" => step.index,
                "time_start" => string(step.time_start),
                "time_end" => string(step.time_end),
                "state_error" => step.state_error,
                "checkpoint_error" => step.checkpoint_error,
                "audit_error" => step.audit_error,
                "state_errors" => step.state_errors,
                "checkpoint_errors" => step.checkpoint_errors,
                "audit_errors" => step.audit_errors,
                "state_details" => detail_dictionary(step.state_summaries),
                "checkpoint_details" =>
                    detail_dictionary(step.checkpoint_summaries),
                "audit_details" => detail_dictionary(step.audit_summaries),
            ) for step in report.steps
        ],
    )
    return atomic_write_toml(path, table)
end

end
