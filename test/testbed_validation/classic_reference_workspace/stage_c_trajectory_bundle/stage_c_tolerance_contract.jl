module ClassicStageCToleranceContract

import SHA
import TOML

export evaluate_stage_c_replay, load_stage_c_tolerance_contract

const SHA256_PATTERN = r"^[0-9a-f]{64}$"
const REQUIRED_SITES =
    Dict("BR-Sa1" => 365, "CA-Mer" => 365, "CA-WP1" => 366, "GF-Guy" => 366)
const REQUIRED_CONTRACT = "stage_c_v1"
const REQUIRED_BUDGET_POLICY = "compensated_roundoff_bound"
const REQUIRED_ROUNDOFF_FORMULA = "up((2u + gamma_(4n+1)^2) * S_upper)"
const REQUIRED_STAGE_B_TOLERANCE_SHA256 = "855799de948f87ee10e95dc1a90065e844095f69cfc12868816025b70ca56018"
const REQUIRED_STAGE_B_ACCEPTANCE_SHA256 = "e2144f9e4596087c1c326f17026cdb99aec6fbf40e5e9091c9b630134ed2aec5"
const CHECKED_STAGE_B_TOLERANCE_PATH = normpath(
    joinpath(@__DIR__, "..", "process_stress_matrix", "tolerances.toml"),
)
const STAGE_B_STATE_MAPPING = Dict(
    "reference.after_pool_update_litrmass" => "intermediate.after_pool_update_litrmass",
    "reference.after_pool_update_soilcmas" => "intermediate.after_pool_update_soilcmas",
    "reference.before_turbation_litrmass" => "intermediate.before_turbation_litrmass",
    "reference.before_turbation_soilcmas" => "intermediate.before_turbation_soilcmas",
    "reference.post_litrmass" => "post.litrmass",
    "reference.post_soilcmas" => "post.soilcmas",
)
const REQUIRED_STATE_FIELDS = Set((
    "post.litrmass",
    "post.soilcmas",
    "post.moss_litter",
    "post.upland_moss_soil_carbon",
    "post.moss_biomass",
    "post.peat_soil_carbon",
    "post.peat_depth",
    "post.delzw",
    "post.soil_depth",
),)

valid_sha256(value) =
    value isa AbstractString && occursin(SHA256_PATTERN, value)

sha256_file(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

function required_regular_file(path, label)
    isfile(path) || throw(ArgumentError("missing $label: $path"))
    islink(path) && throw(ArgumentError("$label must not be a symlink"))
    filesize(path) > 0 || throw(ArgumentError("$label must not be empty"))
    return abspath(path)
end

function canonical_evidence_root(root)
    root isa AbstractString && !isempty(root) ||
        throw(ArgumentError("Stage C tolerance evidence root is required"))
    isabspath(root) ||
        throw(ArgumentError("Stage C tolerance evidence root must be absolute"))
    isdir(root) && !islink(root) || throw(
        ArgumentError(
            "Stage C tolerance evidence root must be a regular directory",
        ),
    )
    return realpath(root)
end

function resolve_evidence(root, identifier, label)
    identifier isa AbstractString && !isempty(identifier) ||
        throw(ArgumentError("$label evidence identifier is missing"))
    isabspath(identifier) &&
        throw(ArgumentError("$label evidence identifier must be relative"))
    normpath(identifier) == identifier && identifier != "." ||
        throw(ArgumentError("$label evidence identifier is not canonical"))
    candidate = required_regular_file(joinpath(root, identifier), label)
    canonical = realpath(candidate)
    relative = relpath(canonical, root)
    outside =
        relative == ".." ||
        startswith(relative, ".." * Base.Filesystem.path_separator)
    outside && throw(ArgumentError("$label escapes the evidence root"))
    return candidate
end

function schema_fields(schema)
    state = REQUIRED_STATE_FIELDS
    checkpoint = Set(
        field["name"] for
        field in schema["field"] if field["section"] == "reference_state" &&
        startswith(field["name"], "intermediate.")
    )
    flux = Set(
        field["name"] for
        field in schema["field"] if field["section"] == "audit_diagnostics"
    )
    length(state) == 9 ||
        throw(ArgumentError("Stage C state inventory must contain 9 fields"))
    length(checkpoint) == 8 || throw(
        ArgumentError("Stage C checkpoint inventory must contain 8 fields"),
    )
    length(flux) == 25 ||
        throw(ArgumentError("Stage C flux inventory must contain 25 fields"))
    return (; state, checkpoint, flux)
end

function error_map(receipt, key, expected)
    table = get(receipt, key, nothing)
    table isa AbstractDict ||
        throw(ArgumentError("measurement receipt lacks $key"))
    Set(keys(table)) == expected ||
        throw(ArgumentError("measurement receipt $key inventory differs"))
    all(
        value -> value isa Real && isfinite(value) && value >= 0,
        values(table),
    ) || throw(ArgumentError("measurement receipt $key values are invalid"))
    return Dict(String(name) => Float64(value) for (name, value) in table)
end

function validate_measurement_receipt(
    path,
    expected_sha,
    measurement,
    schema_sha,
    fields,
)
    valid_sha256(expected_sha) ||
        throw(ArgumentError("measurement receipt SHA-256 is invalid"))
    sha256_file(path) == expected_sha ||
        throw(ArgumentError("measurement receipt SHA-256 differs"))
    receipt = TOML.parsefile(path)
    site = measurement["site"]
    step_count = measurement["step_count"]
    get(receipt, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unsupported measurement receipt"))
    get(receipt, "contract_version", nothing) == REQUIRED_CONTRACT ||
        throw(ArgumentError("measurement receipt contract differs"))
    get(receipt, "site", nothing) == site ||
        throw(ArgumentError("measurement receipt site differs"))
    get(receipt, "status", nothing) == "measurement_complete" ||
        throw(ArgumentError("measurement receipt is not complete"))
    get(receipt, "measurement_only", nothing) === true ||
        throw(ArgumentError("measurement receipt is not measurement-only"))
    get(receipt, "bundle_manifest_sha256", nothing) ==
    measurement["bundle_manifest_sha256"] ||
        throw(ArgumentError("measurement bundle manifest SHA-256 differs"))
    valid_sha256(measurement["bundle_manifest_sha256"]) ||
        throw(ArgumentError("measurement bundle manifest SHA-256 is invalid"))
    get(receipt, "trajectory_schema_sha256", nothing) == schema_sha ||
        throw(ArgumentError("measurement trajectory schema SHA-256 differs"))
    get(receipt, "initialization_count", nothing) == 1 ||
        throw(ArgumentError("measurement replay was not initialized once"))
    get(receipt, "recurrent_state_replacements", nothing) == 0 ||
        throw(ArgumentError("measurement replay replaced recurrent state"))
    get(receipt, "step_count", nothing) == step_count ||
        throw(ArgumentError("measurement step count differs"))
    step_count == REQUIRED_SITES[site] ||
        throw(ArgumentError("measurement season length differs"))
    get(receipt, "budget_ok", nothing) === true ||
        throw(ArgumentError("measurement carbon budget failed"))
    get(receipt, "roundoff_bound_formula", nothing) ==
    REQUIRED_ROUNDOFF_FORMULA ||
        throw(ArgumentError("measurement roundoff formula differs"))
    roundoff_assumptions = get(receipt, "roundoff_bound_assumptions", nothing)
    roundoff_assumptions isa AbstractString && !isempty(roundoff_assumptions) ||
        throw(ArgumentError("measurement roundoff assumptions are missing"))
    steps = get(receipt, "step", nothing)
    steps isa AbstractVector && length(steps) == step_count ||
        throw(ArgumentError("measurement step inventory differs"))
    getindex.(steps, "index") == collect(1:step_count) ||
        throw(ArgumentError("measurement step indices differ"))
    all(get(step, "roundoff_ok", false) === true for step in steps) ||
        throw(ArgumentError("measurement daily roundoff gate failed"))
    for step in steps
        residual = get(step, "compensated_carbon_closure", nothing)
        bound = get(step, "roundoff_bound", nothing)
        ratio = get(step, "roundoff_ratio", nothing)
        naive = get(step, "carbon_closure", nothing)
        running_drift = get(step, "accumulated_drift", nothing)
        residual isa Real &&
            isfinite(residual) &&
            bound isa Real &&
            isfinite(bound) &&
            bound >= 0 &&
            ratio isa Real &&
            isfinite(ratio) &&
            0 <= ratio <= 1 &&
            naive isa Real &&
            isfinite(naive) &&
            running_drift isa Real &&
            isfinite(running_drift) &&
            abs(residual) <= bound || throw(
            ArgumentError("measurement daily roundoff evidence is invalid"),
        )
    end
    state = error_map(receipt, "max_state_errors", fields.state)
    checkpoint = error_map(receipt, "max_checkpoint_errors", fields.checkpoint)
    flux = error_map(receipt, "max_flux_errors", fields.flux)
    maximum(values(state); init = 0.0) ==
    get(receipt, "max_state_error", nothing) ||
        throw(ArgumentError("measurement maximum state error differs"))
    maximum(values(checkpoint); init = 0.0) ==
    get(receipt, "max_checkpoint_error", nothing) ||
        throw(ArgumentError("measurement maximum checkpoint error differs"))
    maximum(values(flux); init = 0.0) ==
    get(receipt, "max_flux_error", nothing) ||
        throw(ArgumentError("measurement maximum flux error differs"))
    maximum(
        step -> abs(step["compensated_carbon_closure"]),
        steps;
        init = 0.0,
    ) == get(receipt, "max_compensated_carbon_closure", nothing) ||
        throw(ArgumentError("measurement maximum daily closure differs"))
    drift = get(receipt, "accumulated_drift", nothing)
    bound = get(receipt, "drift_roundoff_bound", nothing)
    ratio = get(receipt, "drift_roundoff_ratio", nothing)
    drift isa Real &&
        isfinite(drift) &&
        bound isa Real &&
        isfinite(bound) &&
        bound >= 0 &&
        ratio isa Real &&
        isfinite(ratio) &&
        ratio <= 1 &&
        abs(drift) <= bound ||
        throw(ArgumentError("measurement seasonal roundoff gate failed"))
    return (;
        site,
        path,
        sha256 = expected_sha,
        bundle_manifest_sha256 = measurement["bundle_manifest_sha256"],
        step_count,
        state,
        checkpoint,
        flux,
        roundoff_assumptions,
    )
end

function measured_maxima(receipts, fields)
    return (;
        state = Dict(
            name => maximum(receipt.state[name] for receipt in receipts) for
            name in fields.state
        ),
        checkpoint = Dict(
            name => maximum(receipt.checkpoint[name] for receipt in receipts)
            for name in fields.checkpoint
        ),
        flux = Dict(
            name => maximum(receipt.flux[name] for receipt in receipts) for
            name in fields.flux
        ),
    )
end

function stage_b_tolerance_candidates(path = CHECKED_STAGE_B_TOLERANCE_PATH)
    path = required_regular_file(path, "checked Stage B tolerance contract")
    sha256_file(path) == REQUIRED_STAGE_B_TOLERANCE_SHA256 || throw(
        ArgumentError("checked Stage B tolerance contract SHA-256 differs"),
    )
    contract = TOML.parsefile(path)
    get(contract, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unsupported Stage B tolerance contract"))
    get(contract, "oracle_contract", nothing) == "stage_b_v5" ||
        throw(ArgumentError("Stage B tolerance authority differs"))
    records = get(contract, "field", nothing)
    records isa AbstractVector ||
        throw(ArgumentError("Stage B tolerance fields are missing"))
    candidates = Dict{String, NamedTuple}()
    for record in records
        family = get(record, "family", nothing)
        family in ("state", "flux") || continue
        stage_b_field = get(record, "name", nothing)
        stage_b_field isa AbstractString ||
            throw(ArgumentError("Stage B tolerance field name is invalid"))
        stage_c_field =
            family == "state" ?
            get(STAGE_B_STATE_MAPPING, stage_b_field, nothing) : stage_b_field
        stage_c_field isa AbstractString ||
            throw(ArgumentError("Stage B state tolerance mapping differs"))
        tolerance = get(record, "absolute_tolerance", nothing)
        tolerance isa Real && isfinite(tolerance) && tolerance >= 0 ||
            throw(ArgumentError("$stage_b_field Stage B tolerance is invalid"))
        haskey(candidates, stage_c_field) && throw(
            ArgumentError("Stage B tolerance mapping contains duplicates"),
        )
        candidates[stage_c_field] = (;
            stage_b_field = String(stage_b_field),
            absolute_tolerance = Float64(tolerance),
        )
    end
    length(candidates) == 21 ||
        throw(ArgumentError("Stage B inherited tolerance inventory differs"))
    return candidates
end

function selected_tolerance_source(stage_c_ceiling, stage_b_ceiling)
    return stage_b_ceiling > stage_c_ceiling ? "accepted_stage_b" :
           stage_c_ceiling > stage_b_ceiling ? "four_site_stage_c_calibration" :
           "equal_stage_b_and_stage_c"
end

function load_stage_c_tolerance_contract(
    path,
    schema_path;
    evidence_root = nothing,
    stage_b_tolerance_path = CHECKED_STAGE_B_TOLERANCE_PATH,
)
    path = required_regular_file(path, "Stage C tolerance contract")
    schema_path =
        required_regular_file(schema_path, "Stage C trajectory schema")
    evidence_root = canonical_evidence_root(evidence_root)
    schema_sha = sha256_file(schema_path)
    schema = TOML.parsefile(schema_path)
    fields = schema_fields(schema)
    contract = TOML.parsefile(path)
    get(contract, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unsupported Stage C tolerance contract"))
    get(contract, "oracle_contract", nothing) == REQUIRED_CONTRACT ||
        throw(ArgumentError("tolerances are not bound to Stage C v1"))
    get(contract, "trajectory_schema_sha256", nothing) == schema_sha ||
        throw(ArgumentError("tolerance trajectory schema SHA-256 differs"))
    get(contract, "stage_b_tolerance_contract_sha256", nothing) ==
    REQUIRED_STAGE_B_TOLERANCE_SHA256 ||
        throw(ArgumentError("Stage B tolerance contract binding differs"))
    get(contract, "stage_b_acceptance_report_sha256", nothing) ==
    REQUIRED_STAGE_B_ACCEPTANCE_SHA256 ||
        throw(ArgumentError("Stage B acceptance authority binding differs"))
    stage_b_candidates = stage_b_tolerance_candidates(stage_b_tolerance_path)
    isempty(get(contract, "rationale", "")) &&
        throw(ArgumentError("Stage C tolerance rationale is missing"))
    get(contract, "budget_policy", nothing) == REQUIRED_BUDGET_POLICY ||
        throw(ArgumentError("Stage C tolerance budget policy differs"))
    get(contract, "roundoff_bound_formula", nothing) ==
    REQUIRED_ROUNDOFF_FORMULA ||
        throw(ArgumentError("Stage C tolerance roundoff formula differs"))
    contract_assumptions = get(contract, "roundoff_bound_assumptions", nothing)
    contract_assumptions isa AbstractString && !isempty(contract_assumptions) ||
        throw(
            ArgumentError("Stage C tolerance roundoff assumptions are missing"),
        )
    measurements = get(contract, "measurement_receipt", nothing)
    measurements isa AbstractVector ||
        throw(ArgumentError("Stage C measurement receipt inventory is missing"))
    sites = get.(measurements, "site", nothing)
    Set(sites) == Set(keys(REQUIRED_SITES)) &&
        length(sites) == length(REQUIRED_SITES) ||
        throw(ArgumentError("Stage C calibration site inventory differs"))
    receipts = map(measurements) do measurement
        evidence_id = get(measurement, "evidence_id", "")
        receipt_path = resolve_evidence(
            evidence_root,
            evidence_id,
            "Stage C measurement receipt",
        )
        receipt = validate_measurement_receipt(
            receipt_path,
            get(measurement, "sha256", ""),
            measurement,
            schema_sha,
            fields,
        )
        merge(receipt, (; evidence_id))
    end
    all(
        receipt.roundoff_assumptions == contract_assumptions for
        receipt in receipts
    ) || throw(ArgumentError("Stage C tolerance roundoff assumptions differ"))
    measured = measured_maxima(receipts, fields)
    records = get(contract, "field", nothing)
    records isa AbstractVector ||
        throw(ArgumentError("Stage C tolerance fields are missing"))
    names = getindex.(records, "name")
    length(names) == length(unique(names)) ||
        throw(ArgumentError("Stage C tolerance fields contain duplicates"))
    expected_names = union(fields.state, fields.checkpoint, fields.flux)
    Set(names) == expected_names ||
        throw(ArgumentError("Stage C tolerance field inventory differs"))
    grouped = (;
        state = Dict{String, Float64}(),
        checkpoint = Dict{String, Float64}(),
        flux = Dict{String, Float64}(),
    )
    for record in records
        name = record["name"]
        family = record["family"]
        expected_family =
            name in fields.state ? "state" :
            name in fields.checkpoint ? "checkpoint" : "flux"
        family == expected_family ||
            throw(ArgumentError("$name tolerance family differs"))
        observed = get(record, "observed_maximum_absolute_error", nothing)
        safety_factor = get(record, "safety_factor", nothing)
        tolerance = get(record, "absolute_tolerance", nothing)
        observed isa Real && isfinite(observed) && observed >= 0 ||
            throw(ArgumentError("$name observed error is invalid"))
        safety_factor isa Real &&
            isfinite(safety_factor) &&
            safety_factor > 1 ||
            throw(ArgumentError("$name safety factor is invalid"))
        tolerance isa Real && isfinite(tolerance) && tolerance >= 0 ||
            throw(ArgumentError("$name tolerance is invalid"))
        observed == getproperty(measured, Symbol(family))[name] ||
            throw(ArgumentError("$name observed error differs from receipts"))
        calibration_tolerance = observed * safety_factor
        if haskey(stage_b_candidates, name)
            candidate = stage_b_candidates[name]
            get(record, "stage_b_field", nothing) == candidate.stage_b_field ||
                throw(ArgumentError("$name Stage B tolerance mapping differs"))
            get(record, "stage_c_calibration_absolute_tolerance", nothing) ==
            calibration_tolerance || throw(
                ArgumentError("$name Stage C calibration ceiling differs"),
            )
            get(record, "stage_b_absolute_tolerance", nothing) ==
            candidate.absolute_tolerance ||
                throw(ArgumentError("$name Stage B ceiling differs"))
            get(record, "selected_tolerance_source", nothing) ==
            selected_tolerance_source(
                calibration_tolerance,
                candidate.absolute_tolerance,
            ) || throw(ArgumentError("$name tolerance source differs"))
            tolerance ==
            max(calibration_tolerance, candidate.absolute_tolerance) || throw(
                ArgumentError("$name inherited tolerance ceiling differs"),
            )
        else
            any(
                haskey(record, key) for key in (
                    "stage_b_field",
                    "stage_c_calibration_absolute_tolerance",
                    "stage_b_absolute_tolerance",
                    "selected_tolerance_source",
                )
            ) && throw(
                ArgumentError("$name has unsupported Stage B inheritance"),
            )
            tolerance == calibration_tolerance || throw(
                ArgumentError("$name tolerance is not measurement-derived"),
            )
        end
        getproperty(grouped, Symbol(family))[name] = Float64(tolerance)
    end
    return (;
        state = grouped.state,
        checkpoint = grouped.checkpoint,
        flux = grouped.flux,
        measurement_receipts = receipts,
        sha256 = sha256_file(path),
        schema_sha256 = schema_sha,
        rationale = contract["rationale"],
        budget_policy = contract["budget_policy"],
    )
end

function validate_report_family(
    report,
    tolerances,
    maximum_key,
    step_key,
    label,
)
    maxima = getproperty(report, maximum_key)
    expected = Set(keys(tolerances))
    Set(keys(maxima)) == expected ||
        throw(ArgumentError("Stage C $label error inventory differs"))
    all(
        value -> value isa Real && isfinite(value) && value >= 0,
        values(maxima),
    ) || throw(ArgumentError("Stage C $label errors are invalid"))
    isempty(report.steps) && throw(ArgumentError("Stage C replay has no steps"))
    for step in report.steps
        errors = getproperty(step, step_key)
        Set(keys(errors)) == expected ||
            throw(ArgumentError("Stage C step $label inventory differs"))
        all(
            value -> value isa Real && isfinite(value) && value >= 0,
            values(errors),
        ) || throw(ArgumentError("Stage C step $label errors are invalid"))
    end
    for field in expected
        maximum(
            step -> getproperty(step, step_key)[field],
            report.steps;
            init = 0.0,
        ) == maxima[field] ||
            throw(ArgumentError("Stage C maximum $label error differs"))
    end
    return maxima
end

function family_failures(report, tolerances, step_key, family)
    failures = Dict{String, Any}[]
    for (field, threshold) in tolerances
        threshold isa Real && isfinite(threshold) && threshold >= 0 ||
            throw(ArgumentError("Stage C $family tolerance is invalid"))
        index = findfirst(
            step -> getproperty(step, step_key)[field] > threshold,
            report.steps,
        )
        if !isnothing(index)
            step = report.steps[index]
            push!(
                failures,
                Dict(
                    "family" => family,
                    "field" => field,
                    "step_index" => step.index,
                    "time_start" => string(step.time_start),
                    "time_end" => string(step.time_end),
                    "error" => getproperty(step, step_key)[field],
                    "tolerance" => threshold,
                ),
            )
        end
    end
    return failures
end

function evaluate_stage_c_replay(report, tolerances)
    state = validate_report_family(
        report,
        tolerances.state,
        :max_state_errors,
        :state_errors,
        "state",
    )
    checkpoint = validate_report_family(
        report,
        tolerances.checkpoint,
        :max_checkpoint_errors,
        :checkpoint_errors,
        "checkpoint",
    )
    flux = validate_report_family(
        report,
        tolerances.flux,
        :max_flux_errors,
        :flux_errors,
        "flux",
    )
    state_ok = all(
        state[field] <= threshold for (field, threshold) in tolerances.state
    )
    checkpoint_ok = all(
        checkpoint[field] <= threshold for
        (field, threshold) in tolerances.checkpoint
    )
    flux_ok =
        all(flux[field] <= threshold for (field, threshold) in tolerances.flux)
    report.budget_ok isa Bool ||
        throw(ArgumentError("Stage C budget result is invalid"))
    budget_ok = report.budget_ok
    lifecycle_ok =
        report.initialization_count == 1 &&
        report.recurrent_state_replacements == 0
    failures = vcat(
        family_failures(report, tolerances.state, :state_errors, "state"),
        family_failures(
            report,
            tolerances.checkpoint,
            :checkpoint_errors,
            "checkpoint",
        ),
        family_failures(report, tolerances.flux, :flux_errors, "flux"),
    )
    return (;
        ok = lifecycle_ok && state_ok && checkpoint_ok && flux_ok && budget_ok,
        state_ok,
        checkpoint_ok,
        flux_ok,
        budget_ok,
        lifecycle_ok,
        max_state_errors = state,
        max_checkpoint_errors = checkpoint,
        max_flux_errors = flux,
        failure_localization = failures,
        tolerance_contract_sha256 = tolerances.sha256,
    )
end

end
