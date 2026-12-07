module ClassicStageD1AcceptanceReceipt

import SHA
import TOML

if !isdefined(Main, :ClassicStageD1ReplayAcceptance)
    Base.include(Main, joinpath(@__DIR__, "stage_d1_replay_acceptance.jl"))
end

const Receipt = Main.ClassicStageD1ReplayAcceptance

export verify_stage_d1_acceptance_receipt,
    write_stage_d1_acceptance_receipt

sha256sum(path) = bytes2hex(open(SHA.sha256, path))

function valid_sha256(value)
    return value isa AbstractString && occursin(r"^[0-9a-f]{64}$", value)
end

record_value(record::AbstractDict, key) = get(record, key, nothing)
record_value(record, key) =
    hasproperty(record, Symbol(key)) ? getproperty(record, Symbol(key)) : nothing

function checked_float(record, key, label; nonnegative = false)
    value = record_value(record, key)
    value isa Real && isfinite(value) ||
        throw(ArgumentError("D1 acceptance $label $key is invalid"))
    checked = Float64(value)
    nonnegative && checked < 0 &&
        throw(ArgumentError("D1 acceptance $label $key is negative"))
    return checked
end

function checked_integer(record, key, label; positive = false)
    value = record_value(record, key)
    value isa Integer ||
        throw(ArgumentError("D1 acceptance $label $key is invalid"))
    checked = Int(value)
    positive && checked <= 0 &&
        throw(ArgumentError("D1 acceptance $label $key is invalid"))
    return checked
end

function checked_ulp(record, label)
    value = record_value(record, "maximum_ulp_error")
    checked = value isa Integer ? try
        UInt64(value)
    catch
        nothing
    end : tryparse(UInt64, string(value))
    isnothing(checked) &&
        throw(ArgumentError("D1 acceptance $label maximum ULP error is invalid"))
    return checked
end

function checked_summary(record, label)
    record_value(record, "all_finite") === true ||
        throw(ArgumentError("D1 acceptance $label is not finite"))
    exact = record_value(record, "all_bits_exact")
    exact isa Bool ||
        throw(ArgumentError("D1 acceptance $label exact-bit flag is invalid"))
    absolute = checked_float(
        record,
        "maximum_absolute_error",
        label;
        nonnegative = true,
    )
    relative = checked_float(
        record,
        "maximum_relative_error",
        label;
        nonnegative = true,
    )
    ulp = checked_ulp(record, label)
    witnesses = Dict{String, NamedTuple}()
    for kind in ("absolute", "relative", "ulp")
        witnesses[kind] = (;
            event = checked_integer(record, "$(kind)_event", label; positive = true),
            linear_index = checked_integer(
                record,
                "$(kind)_linear_index",
                label;
                positive = true,
            ),
            actual = checked_float(record, "$(kind)_actual", label),
            reference = checked_float(record, "$(kind)_reference", label),
        )
    end
    exact == iszero(ulp) ||
        throw(ArgumentError("D1 acceptance $label exact-bit flag differs"))
    return (; absolute, relative, ulp, exact, witnesses)
end

function family_records(family, maxima, thresholds, expected_count)
    maxima isa AbstractDict && thresholds isa AbstractDict ||
        throw(ArgumentError("D1 acceptance $family inventory is missing"))
    Set(keys(maxima)) == Set(keys(thresholds)) && length(maxima) == expected_count ||
        throw(ArgumentError("D1 acceptance $family inventory differs"))
    return [
        begin
            label = "$family $name"
            summary = checked_summary(maxima[name], label)
            threshold = thresholds[name]
            threshold isa Real && isfinite(threshold) && threshold >= 0 ||
                throw(ArgumentError("D1 acceptance $label tolerance is invalid"))
            tolerance = Float64(threshold)
            exact_bits_required = iszero(tolerance)
            passed = summary.absolute <= tolerance &&
                     (!exact_bits_required || (summary.exact && iszero(summary.ulp)))
            passed || throw(ArgumentError("D1 acceptance $label did not pass"))
            absolute = summary.witnesses["absolute"]
            relative = summary.witnesses["relative"]
            ulp = summary.witnesses["ulp"]
            Dict(
                "family" => family,
                "name" => String(name),
                "observed_maximum_absolute_error" => summary.absolute,
                "absolute_event" => absolute.event,
                "absolute_linear_index" => absolute.linear_index,
                "absolute_actual" => absolute.actual,
                "absolute_reference" => absolute.reference,
                "observed_maximum_relative_error" => summary.relative,
                "relative_event" => relative.event,
                "relative_linear_index" => relative.linear_index,
                "relative_actual" => relative.actual,
                "relative_reference" => relative.reference,
                "maximum_ulp_error" => string(summary.ulp),
                "ulp_event" => ulp.event,
                "ulp_linear_index" => ulp.linear_index,
                "ulp_actual" => ulp.actual,
                "ulp_reference" => ulp.reference,
                "absolute_tolerance" => tolerance,
                "exact_bits_required" => exact_bits_required,
                "all_bits_exact" => summary.exact,
                "passed" => passed,
            )
        end for name in sort!(String.(collect(keys(maxima))))
    ]
end

function acceptance_field_records(report, tolerance)
    records = vcat(
        family_records("state", report.state_maxima, tolerance.state, 22),
        family_records(
            "checkpoint",
            report.checkpoint_maxima,
            tolerance.checkpoint,
            49,
        ),
        family_records("audit", report.audit_maxima, tolerance.audit, 94),
    )
    length(records) == 165 &&
    length(unique((record["family"], record["name"]) for record in records)) == 165 ||
        throw(ArgumentError("D1 acceptance field inventory differs"))
    return records
end

function checked_evidence_identity(identity, report, tolerance)
    identity.oracle_kind == "fresh_local_fortran" ||
        throw(ArgumentError("D1 acceptance oracle kind differs"))
    identity.published_output_parity_claimed === false ||
        throw(ArgumentError("D1 acceptance parity claim differs"))
    identity.site == "DE-Hai" && identity.year == 2000 ||
        throw(ArgumentError("D1 acceptance site/year scope differs"))
    identity.event_count == 366 && identity.event_count == report.event_count ||
        throw(ArgumentError("D1 acceptance event scope differs"))
    hashes = (
        identity.manifest_sha,
        identity.schema_sha,
        identity.publication_sha,
        identity.bundle_tree_sha,
        identity.evidence_seal_sha,
    )
    all(valid_sha256, hashes) ||
        throw(ArgumentError("D1 acceptance evidence identity is invalid"))
    identity.schema_sha == tolerance.schema_sha256 ||
        throw(ArgumentError("D1 acceptance schema identity differs"))
    return Dict(
        "manifest_sha256" => identity.manifest_sha,
        "trajectory_schema_sha256" => identity.schema_sha,
        "publication_receipt_sha256" => identity.publication_sha,
        "bundle_tree_sha256" => identity.bundle_tree_sha,
        "evidence_seal_sha256" => identity.evidence_seal_sha,
    )
end

const FIELD_RECORD_KEYS = Set((
    "family",
    "name",
    "observed_maximum_absolute_error",
    "absolute_event",
    "absolute_linear_index",
    "absolute_actual",
    "absolute_reference",
    "observed_maximum_relative_error",
    "relative_event",
    "relative_linear_index",
    "relative_actual",
    "relative_reference",
    "maximum_ulp_error",
    "ulp_event",
    "ulp_linear_index",
    "ulp_actual",
    "ulp_reference",
    "absolute_tolerance",
    "exact_bits_required",
    "all_bits_exact",
    "passed",
))

const ACCEPTANCE_RECEIPT_KEYS = Set((
    "schema_version",
    "contract_version",
    "kind",
    "oracle_kind",
    "published_output_parity_claimed",
    "scope_caveat",
    "site",
    "year",
    "status",
    "measurement_only",
    "accepted",
    "failure_count",
    "event_count",
    "initialization_count",
    "recurrent_state_replacements",
    "all_outputs_finite",
    "chronology_monotonic",
    "first_delta_exact_zero",
    "delta_applied_once_before_phase_b_exact",
    "first_event_state_exact",
    "first_event_checkpoint_exact",
    "first_event_audit_exact",
    "max_state_error",
    "max_checkpoint_error",
    "max_audit_error",
    "tolerance_contract_sha256",
    "measurement_receipt_sha256",
    "trajectory_schema_sha256",
    "authority",
    "field",
    "evidence",
))

function acceptance_thresholds(tolerance)
    return Dict(
        (family, String(name)) => Float64(threshold) for
        (family, thresholds) in (
            ("state", tolerance.state),
            ("checkpoint", tolerance.checkpoint),
            ("audit", tolerance.audit),
        ) for (name, threshold) in thresholds
    )
end

function validate_field_record(record, threshold, element_count)
    record isa AbstractDict && Set(keys(record)) == FIELD_RECORD_KEYS ||
        throw(ArgumentError("D1 acceptance field record differs"))
    family = record["family"]
    name = record["name"]
    label = "$family $name"
    observed = checked_float(
        record,
        "observed_maximum_absolute_error",
        label;
        nonnegative = true,
    )
    relative = checked_float(
        record,
        "observed_maximum_relative_error",
        label;
        nonnegative = true,
    )
    ulp = checked_ulp(record, label)
    recorded_threshold = checked_float(
        record,
        "absolute_tolerance",
        label;
        nonnegative = true,
    )
    recorded_threshold == threshold ||
        throw(ArgumentError("D1 acceptance $label tolerance differs"))
    for kind in ("absolute", "relative", "ulp")
        event = checked_integer(record, "$(kind)_event", label; positive = true)
        index = checked_integer(
            record,
            "$(kind)_linear_index",
            label;
            positive = true,
        )
        event <= 366 ||
            throw(ArgumentError("D1 acceptance $label event differs"))
        index <= element_count ||
            throw(ArgumentError("D1 acceptance $label index differs"))
    end
    absolute_actual = checked_float(record, "absolute_actual", label)
    absolute_reference = checked_float(record, "absolute_reference", label)
    abs(absolute_actual - absolute_reference) == observed ||
        throw(ArgumentError("D1 acceptance $label absolute witness differs"))
    relative_actual = checked_float(record, "relative_actual", label)
    relative_reference = checked_float(record, "relative_reference", label)
    relative_absolute = abs(relative_actual - relative_reference)
    scale = max(abs(relative_actual), abs(relative_reference))
    recomputed_relative = iszero(scale) ? 0.0 : relative_absolute / scale
    recomputed_relative == relative ||
        throw(ArgumentError("D1 acceptance $label relative witness differs"))
    ulp_actual = checked_float(record, "ulp_actual", label)
    ulp_reference = checked_float(record, "ulp_reference", label)
    Receipt.ulp_error(ulp_actual, ulp_reference) == ulp ||
        throw(ArgumentError("D1 acceptance $label ULP witness differs"))
    all_bits_exact = get(record, "all_bits_exact", nothing)
    all_bits_exact isa Bool && all_bits_exact == iszero(ulp) ||
        throw(ArgumentError("D1 acceptance $label exact-bit flag differs"))
    exact_bits_required = get(record, "exact_bits_required", nothing)
    exact_bits_required isa Bool && exact_bits_required == iszero(threshold) ||
        throw(ArgumentError("D1 acceptance $label exact requirement differs"))
    recomputed_pass = observed <= threshold &&
                      (!exact_bits_required || (all_bits_exact && iszero(ulp)))
    passed = get(record, "passed", nothing)
    passed isa Bool && passed == recomputed_pass && passed ||
        throw(ArgumentError("D1 acceptance $label pass decision differs"))
    return observed
end

function validate_acceptance_field_table(table, tolerance)
    records = get(table, "field", nothing)
    records isa AbstractVector ||
        throw(ArgumentError("D1 acceptance field records are missing"))
    length(records) == 165 ||
        throw(ArgumentError("D1 acceptance field record count differs"))
    thresholds = acceptance_thresholds(tolerance)
    length(thresholds) == 165 ||
        throw(ArgumentError("D1 acceptance tolerance inventory differs"))
    expected_order = vcat(
        [("state", name) for name in sort!(String.(collect(keys(tolerance.state))))],
        [
            ("checkpoint", name) for
            name in sort!(String.(collect(keys(tolerance.checkpoint))))
        ],
        [("audit", name) for name in sort!(String.(collect(keys(tolerance.audit))))],
    )
    [(get(record, "family", nothing), get(record, "name", nothing)) for
     record in records] == expected_order ||
        throw(ArgumentError("D1 acceptance field order differs"))
    counts = tolerance.field_element_counts
    Set(keys(counts)) == Set(last.(keys(thresholds))) ||
        throw(ArgumentError("D1 acceptance field shape inventory differs"))
    observed = Dict("state" => 0.0, "checkpoint" => 0.0, "audit" => 0.0)
    seen = Set{Tuple{String, String}}()
    for record in records
        family = get(record, "family", nothing)
        name = get(record, "name", nothing)
        family isa AbstractString && name isa AbstractString ||
            throw(ArgumentError("D1 acceptance field identity is invalid"))
        key = (String(family), String(name))
        haskey(thresholds, key) && !(key in seen) ||
            throw(ArgumentError("D1 acceptance field inventory differs"))
        push!(seen, key)
        value = validate_field_record(
            record,
            thresholds[key],
            counts[String(name)],
        )
        observed[String(family)] = max(observed[String(family)], value)
    end
    seen == Set(keys(thresholds)) ||
        throw(ArgumentError("D1 acceptance field inventory differs"))
    return observed
end

function validate_acceptance_receipt_table(
    table,
    tolerance,
    authorities,
    evidence_identity,
)
    table isa AbstractDict && Set(keys(table)) == ACCEPTANCE_RECEIPT_KEYS ||
        throw(ArgumentError("D1 acceptance receipt inventory differs"))
    static = (
        get(table, "schema_version", nothing) == 1,
        get(table, "contract_version", nothing) == "stage_d1_v1",
        get(table, "kind", nothing) == "classic_stage_d1_replay_acceptance_receipt",
        get(table, "status", nothing) == "accepted",
        get(table, "measurement_only", nothing) === false,
        get(table, "accepted", nothing) === true,
        get(table, "failure_count", nothing) == 0,
        get(table, "initialization_count", nothing) == 1,
        get(table, "recurrent_state_replacements", nothing) == 0,
    )
    all(static) || throw(ArgumentError("D1 acceptance receipt metadata differs"))
    lifecycle = (
        get(table, "all_outputs_finite", nothing),
        get(table, "chronology_monotonic", nothing),
        get(table, "first_delta_exact_zero", nothing),
        get(table, "delta_applied_once_before_phase_b_exact", nothing),
        get(table, "first_event_state_exact", nothing),
        get(table, "first_event_checkpoint_exact", nothing),
        get(table, "first_event_audit_exact", nothing),
    )
    all(value -> value === true, lifecycle) ||
        throw(ArgumentError("D1 acceptance lifecycle differs"))
    expected_evidence = checked_evidence_identity(
        evidence_identity,
        (; event_count = get(table, "event_count", nothing)),
        tolerance,
    )
    get(table, "evidence", nothing) == expected_evidence ||
        throw(ArgumentError("D1 acceptance evidence differs"))
    get(table, "oracle_kind", nothing) == evidence_identity.oracle_kind &&
    get(table, "published_output_parity_claimed", nothing) === false &&
    get(table, "scope_caveat", nothing) ==
    "DE-Hai/2000 fresh-local oracle parity is not published-output parity" &&
    get(table, "site", nothing) == evidence_identity.site &&
    get(table, "year", nothing) == evidence_identity.year ||
        throw(ArgumentError("D1 acceptance scope differs"))
    checked_authorities = Receipt.validated_authorities(authorities)
    get(table, "authority", nothing) == checked_authorities &&
    checked_authorities == tolerance.authority ||
        throw(ArgumentError("D1 acceptance authority differs"))
    get(table, "tolerance_contract_sha256", nothing) == tolerance.sha256 &&
    get(table, "measurement_receipt_sha256", nothing) ==
    tolerance.measurement_receipt_sha256 &&
    get(table, "trajectory_schema_sha256", nothing) == tolerance.schema_sha256 ||
        throw(ArgumentError("D1 acceptance contract binding differs"))
    observed = validate_acceptance_field_table(table, tolerance)
    for family in ("state", "checkpoint", "audit")
        get(table, "max_$(family)_error", nothing) == observed[family] ||
            throw(ArgumentError("D1 acceptance $family maximum differs"))
    end
    return table
end

function verify_stage_d1_acceptance_receipt(
    path,
    tolerance,
    authorities,
    evidence_identity,
)
    isfile(path) && !islink(path) && filesize(path) > 0 ||
        throw(ArgumentError("D1 acceptance receipt is missing or unsafe"))
    table = try
        TOML.parsefile(path)
    catch
        throw(ArgumentError("D1 acceptance receipt is invalid TOML"))
    end
    return validate_acceptance_receipt_table(
        table,
        tolerance,
        authorities,
        evidence_identity,
    )
end

function write_stage_d1_acceptance_receipt(
    path,
    report,
    evaluation,
    tolerance,
    authorities,
    evidence_identity,
)
    evaluation.ok === true && evaluation.lifecycle_ok === true ||
        throw(ArgumentError("D1 replay did not pass acceptance"))
    isempty(evaluation.failure_localization) ||
        throw(ArgumentError("D1 replay has field acceptance failures"))
    valid_sha256(tolerance.sha256) &&
    valid_sha256(tolerance.measurement_receipt_sha256) &&
    valid_sha256(tolerance.schema_sha256) ||
        throw(ArgumentError("D1 acceptance authority hash is invalid"))
    evaluation.tolerance_contract_sha256 == tolerance.sha256 ||
        throw(ArgumentError("D1 evaluated tolerance contract differs"))
    checked_authorities = Receipt.validated_authorities(authorities)
    checked_authorities == tolerance.authority ||
        throw(ArgumentError("D1 acceptance implementation authority differs"))
    report.event_count == 366 &&
    report.initialization_count == 1 &&
    report.recurrent_state_replacements == 0 ||
        throw(ArgumentError("D1 acceptance lifecycle count differs"))
    lifecycle = (
        report.all_outputs_finite,
        report.chronology_monotonic,
        report.first_delta_exact_zero,
        report.delta_applied_once_before_phase_b_exact,
        report.first_event_state_exact,
        report.first_event_checkpoint_exact,
        report.first_event_audit_exact,
    )
    all(value -> value === true, lifecycle) ||
        throw(ArgumentError("D1 acceptance lifecycle differs"))
    fields = acceptance_field_records(report, tolerance)
    evidence =
        checked_evidence_identity(evidence_identity, report, tolerance)
    table = Dict(
        "schema_version" => 1,
        "contract_version" => "stage_d1_v1",
        "kind" => "classic_stage_d1_replay_acceptance_receipt",
        "oracle_kind" => evidence_identity.oracle_kind,
        "published_output_parity_claimed" => false,
        "scope_caveat" =>
            "DE-Hai/2000 fresh-local oracle parity is not " *
            "published-output parity",
        "site" => evidence_identity.site,
        "year" => evidence_identity.year,
        "status" => "accepted",
        "measurement_only" => false,
        "accepted" => true,
        "failure_count" => 0,
        "event_count" => Int(report.event_count),
        "initialization_count" => Int(report.initialization_count),
        "recurrent_state_replacements" => Int(report.recurrent_state_replacements),
        "all_outputs_finite" => report.all_outputs_finite,
        "chronology_monotonic" => report.chronology_monotonic,
        "first_delta_exact_zero" => report.first_delta_exact_zero,
        "delta_applied_once_before_phase_b_exact" =>
            report.delta_applied_once_before_phase_b_exact,
        "first_event_state_exact" => report.first_event_state_exact,
        "first_event_checkpoint_exact" => report.first_event_checkpoint_exact,
        "first_event_audit_exact" => report.first_event_audit_exact,
        "max_state_error" => report.max_state_error,
        "max_checkpoint_error" => report.max_checkpoint_error,
        "max_audit_error" => report.max_audit_error,
        "tolerance_contract_sha256" => tolerance.sha256,
        "measurement_receipt_sha256" => tolerance.measurement_receipt_sha256,
        "trajectory_schema_sha256" => tolerance.schema_sha256,
        "authority" => checked_authorities,
        "field" => fields,
        "evidence" => evidence,
    )
    validate_acceptance_receipt_table(
        table,
        tolerance,
        checked_authorities,
        evidence_identity,
    )
    written = Receipt.atomic_write_toml(path, table)
    verify_stage_d1_acceptance_receipt(
        written,
        tolerance,
        checked_authorities,
        evidence_identity,
    )
    return written
end

end
