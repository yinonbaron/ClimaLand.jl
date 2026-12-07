module ClassicStageD1ToleranceContract

import SHA
import TOML

export evaluate_stage_d1_replay, load_stage_d1_tolerance_contract

const SHA256_PATTERN = r"^[0-9a-f]{64}$"
const REQUIRED_SAFETY_FACTOR = 10.0

sha256sum(path) = bytes2hex(open(SHA.sha256, path))
valid_sha256(value) =
    value isa AbstractString && occursin(SHA256_PATTERN, value)

function required_regular_file(path, label)
    isfile(path) || throw(ArgumentError("missing $label: $path"))
    islink(path) && throw(ArgumentError("$label must not be a symlink"))
    filesize(path) > 0 || throw(ArgumentError("$label must not be empty"))
    return abspath(path)
end

function canonical_evidence_root(root)
    root isa AbstractString && isabspath(root) ||
        throw(ArgumentError("D1 tolerance evidence root must be absolute"))
    isdir(root) && !islink(root) ||
        throw(ArgumentError("D1 tolerance evidence root is invalid"))
    return realpath(root)
end

function resolve_evidence(root, identifier)
    identifier isa AbstractString && !isempty(identifier) ||
        throw(ArgumentError("D1 measurement evidence identifier is missing"))
    isabspath(identifier) &&
        throw(ArgumentError("D1 measurement evidence identifier is absolute"))
    normpath(identifier) == identifier && identifier != "." ||
        throw(ArgumentError("D1 measurement evidence identifier is not canonical"))
    path = required_regular_file(
        joinpath(root, identifier),
        "D1 measurement receipt",
    )
    canonical = realpath(path)
    relative = relpath(canonical, root)
    (relative == ".." || startswith(relative, ".." * Base.Filesystem.path_separator)) &&
        throw(ArgumentError("D1 measurement receipt escapes evidence root"))
    return canonical
end

function field_inventories(schema)
    reference = [
        field["name"] for field in schema["field"] if
        field["section"] == "reference_state"
    ]
    state = Set(filter(name -> startswith(name, "post."), reference))
    checkpoint = Set(filter(name -> startswith(name, "intermediate."), reference))
    audit = Set(
        field["name"] for field in schema["field"] if
        field["section"] == "audit_diagnostics"
    )
    length(state) == 22 ||
        throw(ArgumentError("D1 state inventory must contain 22 fields"))
    length(checkpoint) == 49 ||
        throw(ArgumentError("D1 checkpoint inventory must contain 49 fields"))
    length(audit) == 94 ||
        throw(ArgumentError("D1 audit inventory must contain 94 fields"))
    return (; state, checkpoint, audit)
end

function receipt_family(receipt, key, expected)
    records = get(receipt, key, nothing)
    records isa AbstractVector ||
        throw(ArgumentError("D1 measurement receipt lacks $key"))
    names = get.(records, "name", nothing)
    length(names) == length(unique(names)) && Set(names) == expected ||
        throw(ArgumentError("D1 measurement $key inventory differs"))
    maxima = Dict{String, Float64}()
    for record in records
        name = record["name"]
        absolute = get(record, "maximum_absolute_error", nothing)
        relative = get(record, "maximum_relative_error", nothing)
        ulp = tryparse(UInt64, string(get(record, "maximum_ulp_error", "")))
        absolute isa Real && isfinite(absolute) && absolute >= 0 ||
            throw(ArgumentError("D1 measurement $name absolute error is invalid"))
        relative isa Real && isfinite(relative) && relative >= 0 ||
            throw(ArgumentError("D1 measurement $name relative error is invalid"))
        isnothing(ulp) &&
            throw(ArgumentError("D1 measurement $name ULP error is invalid"))
        get(record, "all_finite", nothing) === true ||
            throw(ArgumentError("D1 measurement $name is nonfinite"))
        for suffix in ("absolute", "relative", "ulp")
            event = get(record, "$(suffix)_event", nothing)
            index = get(record, "$(suffix)_linear_index", nothing)
            event isa Integer && 1 <= event <= 366 ||
                throw(ArgumentError("D1 measurement $name event is invalid"))
            index isa Integer && index > 0 ||
                throw(ArgumentError("D1 measurement $name index is invalid"))
        end
        maxima[String(name)] = Float64(absolute)
    end
    return maxima
end

function validate_measurement_receipt(path, expected_sha, measurement, fields)
    valid_sha256(expected_sha) ||
        throw(ArgumentError("D1 measurement receipt SHA-256 is invalid"))
    sha256sum(path) == expected_sha ||
        throw(ArgumentError("D1 measurement receipt SHA-256 differs"))
    receipt = TOML.parsefile(path)
    get(receipt, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unsupported D1 measurement receipt"))
    get(receipt, "contract_version", nothing) == "stage_d1_v1" ||
        throw(ArgumentError("D1 measurement contract differs"))
    get(receipt, "status", nothing) == "measurement_complete" ||
        throw(ArgumentError("D1 measurement receipt is not complete"))
    get(receipt, "measurement_only", nothing) === true ||
        throw(ArgumentError("D1 measurement receipt is not measurement-only"))
    get(receipt, "accepted", nothing) === false ||
        throw(ArgumentError("D1 measurement receipt claims acceptance"))
    get(receipt, "site", nothing) == "DE-Hai" ||
        throw(ArgumentError("D1 measurement site differs"))
    get(receipt, "year", nothing) == 2000 ||
        throw(ArgumentError("D1 measurement year differs"))
    get(receipt, "event_count", nothing) == 366 ||
        throw(ArgumentError("D1 measurement event count differs"))
    get(receipt, "initialization_count", nothing) == 1 ||
        throw(ArgumentError("D1 measurement initialization count differs"))
    get(receipt, "recurrent_state_replacements", nothing) == 0 ||
        throw(ArgumentError("D1 measurement replaced recurrent state"))
    for key in (
        "all_outputs_finite",
        "chronology_monotonic",
        "first_delta_exact_zero",
        "delta_applied_once_before_phase_b_exact",
        "first_event_state_exact",
        "first_event_checkpoint_exact",
        "first_event_audit_exact",
    )
        get(receipt, key, nothing) === true ||
            throw(ArgumentError("D1 measurement lifecycle $key failed"))
    end
    authority = get(receipt, "authority", nothing)
    authority isa AbstractDict ||
        throw(ArgumentError("D1 measurement authority is missing"))
    contract_authority = get(measurement, "authority", nothing)
    contract_authority isa AbstractDict ||
        throw(ArgumentError("D1 tolerance authority is missing"))
    contract_authority == authority ||
        throw(ArgumentError("D1 tolerance authority inventory differs"))
    state = receipt_family(receipt, "state", fields.state)
    checkpoint = receipt_family(receipt, "checkpoint", fields.checkpoint)
    audit = receipt_family(receipt, "audit", fields.audit)
    steps = get(receipt, "step", nothing)
    steps isa AbstractVector && length(steps) == 366 ||
        throw(ArgumentError("D1 measurement step inventory differs"))
    getindex.(steps, "index") == collect(1:366) ||
        throw(ArgumentError("D1 measurement step chronology differs"))
    for (family, names, maxima) in (
        ("state", fields.state, state),
        ("checkpoint", fields.checkpoint, checkpoint),
        ("audit", fields.audit, audit),
    )
        key = "$(family)_errors"
        maximum_key = "$(family)_error"
        for step in steps
            errors = get(step, key, nothing)
            errors isa AbstractDict && Set(keys(errors)) == names ||
                throw(
                    ArgumentError("D1 measurement step $family inventory differs"),
                )
            all(
                value -> value isa Real && isfinite(value) && value >= 0,
                values(errors),
            ) || throw(
                ArgumentError("D1 measurement step $family error is invalid"),
            )
            maximum(values(errors); init = 0.0) ==
            get(step, maximum_key, nothing) || throw(
                ArgumentError("D1 measurement step $family maximum differs"),
            )
        end
        for name in names
            maximum(
                step -> step[key][name],
                steps;
                init = 0.0,
            ) == maxima[name] || throw(
                ArgumentError("D1 measurement $name maximum differs"),
            )
        end
        maximum(values(maxima); init = 0.0) ==
        get(receipt, "max_$(family)_error", nothing) || throw(
            ArgumentError("D1 measurement aggregate $family maximum differs"),
        )
    end
    return (; state, checkpoint, audit)
end

function load_stage_d1_tolerance_contract(
    path,
    schema_path;
    evidence_root,
)
    path = required_regular_file(path, "D1 tolerance contract")
    schema_path = required_regular_file(schema_path, "D1 trajectory schema")
    root = canonical_evidence_root(evidence_root)
    schema_sha = sha256sum(schema_path)
    schema = TOML.parsefile(schema_path)
    fields = field_inventories(schema)
    contract = TOML.parsefile(path)
    get(contract, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unsupported D1 tolerance contract"))
    get(contract, "oracle_contract", nothing) == "stage_d1_v1" ||
        throw(ArgumentError("D1 tolerance oracle contract differs"))
    get(contract, "trajectory_schema_sha256", nothing) == schema_sha ||
        throw(ArgumentError("D1 tolerance schema hash differs"))
    isempty(get(contract, "rationale", "")) &&
        throw(ArgumentError("D1 tolerance rationale is missing"))
    measurements = get(contract, "measurement_receipt", nothing)
    measurements isa AbstractVector && length(measurements) == 1 ||
        throw(ArgumentError("D1 measurement receipt inventory differs"))
    measurement = only(measurements)
    get(measurement, "site", nothing) == "DE-Hai" ||
        throw(ArgumentError("D1 tolerance measurement site differs"))
    get(measurement, "year", nothing) == 2000 ||
        throw(ArgumentError("D1 tolerance measurement year differs"))
    get(measurement, "event_count", nothing) == 366 ||
        throw(ArgumentError("D1 tolerance measurement event count differs"))
    receipt = validate_measurement_receipt(
        resolve_evidence(root, get(measurement, "evidence_id", "")),
        get(measurement, "sha256", ""),
        measurement,
        fields,
    )
    records = get(contract, "field", nothing)
    records isa AbstractVector ||
        throw(ArgumentError("D1 tolerance fields are missing"))
    names = getindex.(records, "name")
    length(names) == 165 && length(unique(names)) == 165 ||
        throw(ArgumentError("D1 tolerance field inventory differs"))
    expected_names = union(fields.state, fields.checkpoint, fields.audit)
    Set(names) == expected_names ||
        throw(ArgumentError("D1 tolerance field names differ"))
    grouped = (;
        state = Dict{String, Float64}(),
        checkpoint = Dict{String, Float64}(),
        audit = Dict{String, Float64}(),
    )
    for record in records
        name = record["name"]
        family = record["family"]
        expected_family = name in fields.state ? "state" :
                          name in fields.checkpoint ? "checkpoint" : "audit"
        family == expected_family ||
            throw(ArgumentError("D1 tolerance $name family differs"))
        observed = get(record, "observed_maximum_absolute_error", nothing)
        safety = get(record, "safety_factor", nothing)
        tolerance = get(record, "absolute_tolerance", nothing)
        observed isa Real && isfinite(observed) && observed >= 0 ||
            throw(ArgumentError("D1 tolerance $name observation is invalid"))
        safety == REQUIRED_SAFETY_FACTOR ||
            throw(ArgumentError("D1 tolerance $name safety factor differs"))
        tolerance isa Real && isfinite(tolerance) && tolerance >= 0 ||
            throw(ArgumentError("D1 tolerance $name ceiling is invalid"))
        observed == getproperty(receipt, Symbol(family))[name] ||
            throw(ArgumentError("D1 tolerance $name observation differs"))
        tolerance == observed * safety ||
            throw(ArgumentError("D1 tolerance $name ceiling is not derived"))
        getproperty(grouped, Symbol(family))[name] = Float64(tolerance)
    end
    return (;
        state = grouped.state,
        checkpoint = grouped.checkpoint,
        audit = grouped.audit,
        sha256 = sha256sum(path),
        schema_sha256 = schema_sha,
        rationale = contract["rationale"],
        measurement_receipt_sha256 = measurement["sha256"],
        authority = Dict(
            String(key) => value for (key, value) in measurement["authority"]
        ),
    )
end

function validate_report_family(report, tolerances, maxima_name, step_name, label)
    maxima = getproperty(report, maxima_name)
    Set(keys(maxima)) == Set(keys(tolerances)) ||
        throw(ArgumentError("D1 replay $label inventory differs"))
    for (name, threshold) in tolerances
        maximum(
            step -> getproperty(step, step_name)[name],
            report.steps;
            init = 0.0,
        ) == maxima[name].maximum_absolute_error ||
            throw(ArgumentError("D1 replay $label maximum differs"))
        isfinite(threshold) && threshold >= 0 ||
            throw(ArgumentError("D1 replay $label tolerance is invalid"))
    end
    return nothing
end

function family_failures(report, tolerances, errors_name, family)
    failures = Dict{String, Any}[]
    for (name, threshold) in tolerances
        index = findfirst(
            step -> getproperty(step, errors_name)[name] > threshold,
            report.steps,
        )
        isnothing(index) && continue
        step = report.steps[index]
        push!(
            failures,
            Dict(
                "family" => family,
                "field" => name,
                "event" => step.index,
                "time_start" => string(step.time_start),
                "time_end" => string(step.time_end),
                "error" => getproperty(step, errors_name)[name],
                "tolerance" => threshold,
            ),
        )
    end
    return failures
end

function evaluate_stage_d1_replay(report, tolerances)
    isempty(report.steps) && throw(ArgumentError("D1 replay has no events"))
    validate_report_family(
        report,
        tolerances.state,
        :state_maxima,
        :state_errors,
        "state",
    )
    validate_report_family(
        report,
        tolerances.checkpoint,
        :checkpoint_maxima,
        :checkpoint_errors,
        "checkpoint",
    )
    validate_report_family(
        report,
        tolerances.audit,
        :audit_maxima,
        :audit_errors,
        "audit",
    )
    failures = vcat(
        family_failures(report, tolerances.state, :state_errors, "state"),
        family_failures(
            report,
            tolerances.checkpoint,
            :checkpoint_errors,
            "checkpoint",
        ),
        family_failures(report, tolerances.audit, :audit_errors, "audit"),
    )
    lifecycle_ok =
        report.event_count == 366 &&
        report.initialization_count == 1 &&
        report.recurrent_state_replacements == 0 &&
        report.all_outputs_finite &&
        report.chronology_monotonic &&
        report.first_delta_exact_zero &&
        report.delta_applied_once_before_phase_b_exact &&
        report.first_event_state_exact &&
        report.first_event_checkpoint_exact &&
        report.first_event_audit_exact
    return (;
        ok = lifecycle_ok && isempty(failures),
        lifecycle_ok,
        failure_localization = failures,
        tolerance_contract_sha256 = tolerances.sha256,
    )
end

end
