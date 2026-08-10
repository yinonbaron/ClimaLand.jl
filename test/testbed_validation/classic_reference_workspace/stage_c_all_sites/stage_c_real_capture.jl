module ClassicStageCRealSiteCapture

using Dates
import SHA
import TOML

const WORKSPACE_ROOT = normpath(joinpath(@__DIR__, ".."))
const SNAPSHOT_ROOT = joinpath(WORKSPACE_ROOT, "stage_c_snapshots")
const TRAJECTORY_ROOT = joinpath(WORKSPACE_ROOT, "stage_c_trajectory_bundle")
const BASE_TRAJECTORY_ROOT = joinpath(WORKSPACE_ROOT, "trajectory_bundle")

for (name, path) in (
    :StageCCaptureEvidence => joinpath(SNAPSHOT_ROOT, "capture_evidence.jl"),
    :ClassicTrajectoryBundle =>
        joinpath(BASE_TRAJECTORY_ROOT, "trajectory_bundle.jl"),
    :ClassicStageCTrajectoryGenerator =>
        joinpath(TRAJECTORY_ROOT, "trajectory_generator.jl"),
    :ClassicStageCCallbackAdapter =>
        joinpath(TRAJECTORY_ROOT, "stage_c_callback_adapter.jl"),
    :ClassicStageCFreeReplay =>
        joinpath(TRAJECTORY_ROOT, "stage_c_free_replay.jl"),
    :ClassicStageCToleranceContract =>
        joinpath(TRAJECTORY_ROOT, "stage_c_tolerance_contract.jl"),
)
    isdefined(Main, name) || Base.include(Main, path)
end

const CaptureEvidence = Main.StageCCaptureEvidence
const TrajectoryBundle = Main.ClassicTrajectoryBundle
const TrajectoryGenerator = Main.ClassicStageCTrajectoryGenerator
const CallbackAdapter = Main.ClassicStageCCallbackAdapter
const FreeReplay = Main.ClassicStageCFreeReplay
const ToleranceContract = Main.ClassicStageCToleranceContract

export capture_real_stage_c_site!,
    project_stage_c_capture_receipt, validate_stage_c_capture_receipt

const SHA256_PATTERN = r"^[0-9a-f]{64}$"

file_sha256(path) = bytes2hex(open(SHA.sha256, path))
valid_sha256(value) =
    value isa AbstractString && occursin(SHA256_PATTERN, value)

function validate_stage_c_capture_receipt(path, site, schema_sha256)
    isfile(path) && !islink(path) ||
        throw(ArgumentError("Stage C capture receipt is missing or unsafe"))
    receipt = TOML.parsefile(path)
    get(receipt, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unsupported Stage C capture receipt"))
    get(receipt, "contract_version", nothing) == "stage_c_v1" ||
        throw(ArgumentError("capture receipt is not Stage C v1"))
    get(receipt, "site", nothing) == site ||
        throw(ArgumentError("Stage C capture receipt site differs"))
    get(receipt, "status", nothing) == "complete" ||
        throw(ArgumentError("Stage C capture is not complete"))
    get(receipt, "reference_kind", nothing) == "fresh_local_fortran" ||
        throw(ArgumentError("Stage C capture is not fresh local Fortran"))
    get(receipt, "oracle_contract", nothing) == "stage_c_v1" ||
        throw(ArgumentError("Stage C oracle contract differs"))
    get(receipt, "synthetic_data_used", nothing) === false ||
        throw(ArgumentError("Stage C capture used synthetic data"))
    get(receipt, "trajectory_schema_sha256", nothing) == schema_sha256 ||
        throw(ArgumentError("Stage C trajectory schema SHA-256 differs"))
    get(receipt, "complete_seasonal_cycle", nothing) === true ||
        throw(ArgumentError("Stage C capture lacks a complete season"))
    get(receipt, "nonperturbation_result", nothing) == "pass" ||
        throw(ArgumentError("Stage C non-perturbation gate failed"))
    get(receipt, "stage_c_status", nothing) == "applicable" ||
        throw(ArgumentError("Stage C applicability status differs"))
    get(receipt, "replay_claimed", nothing) === true ||
        throw(ArgumentError("Stage C capture lacks a replay claim"))
    get(receipt, "replay_status", nothing) == "pass" ||
        throw(ArgumentError("Stage C replay did not pass"))
    all(
        get(receipt, key, nothing) === true for key in
        ("state_ok", "checkpoint_ok", "flux_ok", "budget_ok", "lifecycle_ok")
    ) || throw(ArgumentError("Stage C scientific acceptance gate failed"))
    valid_sha256(get(receipt, "tolerance_contract_sha256", nothing)) ||
        throw(ArgumentError("Stage C tolerance contract SHA-256 is invalid"))
    provenance = get(receipt, "provenance", nothing)
    provenance isa AbstractDict ||
        throw(ArgumentError("Stage C capture provenance is missing"))
    for key in ("replay_receipt_sha256", "bundle_manifest_sha256")
        valid_sha256(get(provenance, key, nothing)) ||
            throw(ArgumentError("Stage C provenance $key is invalid"))
    end
    step_count = get(receipt, "step_count", nothing)
    capture_year = get(receipt, "capture_year", nothing)
    step_count isa Integer && capture_year isa Integer ||
        throw(ArgumentError("Stage C chronology counts are invalid"))
    step_count == daysinyear(capture_year) ||
        throw(ArgumentError("Stage C capture length differs from its year"))
    get(receipt, "capture_event_count", nothing) == step_count ||
        throw(ArgumentError("Stage C capture event count differs"))
    get(receipt, "capture_source_calendar", nothing) == "standard" ||
        throw(ArgumentError("Stage C source calendar differs"))
    first_time = DateTime(get(receipt, "capture_first_time", ""))
    last_time = DateTime(get(receipt, "capture_last_time", ""))
    next_year = DateTime(get(receipt, "capture_next_year_start", ""))
    first_time == DateTime(capture_year, 1, 1) ||
        throw(ArgumentError("Stage C capture does not start January 1"))
    last_time + Day(1) == next_year == DateTime(capture_year + 1, 1, 1) ||
        throw(ArgumentError("Stage C capture does not reach next January 1"))
    return receipt
end

function project_stage_c_capture_receipt(receipt)
    keys = (
        "contract_version",
        "reference_kind",
        "oracle_contract",
        "synthetic_data_used",
        "complete_seasonal_cycle",
        "step_count",
        "capture_year",
        "capture_event_count",
        "capture_source_calendar",
        "capture_first_time",
        "capture_last_time",
        "capture_next_year_start",
        "nonperturbation_result",
        "stage_c_status",
        "replay_claimed",
        "replay_status",
        "tolerance_contract_sha256",
        "state_ok",
        "checkpoint_ok",
        "flux_ok",
        "budget_ok",
        "lifecycle_ok",
        "provenance",
    )
    return Dict(key => receipt[key] for key in keys)
end

function write_toml(path, table)
    ispath(path) && throw(ArgumentError("refusing to overwrite $path"))
    mkpath(dirname(path))
    open(path, "w") do io
        TOML.print(io, table; sorted = true)
    end
    return path
end

activity_values(value::AbstractArray) = Float64.(vec(collect(value)))
activity_values(value) = Float64[Float64(value)]

function write_stage_c_activity!(path, site, replay)
    values = Dict{String, Vector{Float64}}()
    for collection in (replay.static_data, replay.initial_state)
        for (name, value) in collection
            values[name] = activity_values(value)
        end
    end
    for step in replay.steps
        for collection in
            (step.drivers, step.reference_state, step.audit_diagnostics)
            for (name, value) in collection
                append!(get!(values, name, Float64[]), activity_values(value))
            end
        end
    end
    length(values) == 105 ||
        throw(ArgumentError("Stage C activity inventory is not 105 fields"))
    records = map(sort!(collect(keys(values)))) do name
        observed = values[name]
        all(isfinite, observed) ||
            throw(ArgumentError("$name contains non-finite values"))
        nonzero_count = count(!iszero, observed)
        maximum_absolute_value = maximum(abs, observed; init = 0.0)
        active = nonzero_count > 0
        Dict(
            "name" => name,
            "present" => true,
            "active" => active,
            "nonzero_count" => nonzero_count,
            "maximum_absolute_value" => maximum_absolute_value,
            "reason" => active ? "observed_nonzero" : "observed_zero",
        )
    end
    write_toml(
        path,
        Dict(
            "schema_version" => 1,
            "site" => site,
            "field_count" => 105,
            "activity_definition" => "observed_nonzero",
            "field" => records,
        ),
    )
    return (;
        names = [record["name"] for record in records],
        inactive = [record["name"] for record in records if !record["active"]],
    )
end

function validate_capture_root(root)
    expected = Set((
        "manifest.toml",
        "capture_receipt.toml",
        "field_activity.toml",
        "evidence",
        "payloads",
    ))
    isdir(root) || throw(ArgumentError("Stage C capture root is missing"))
    Set(readdir(root)) == expected ||
        throw(ArgumentError("Stage C capture root inventory differs"))
    all(
        isfile(joinpath(root, name)) && !islink(joinpath(root, name)) for
        name in ("manifest.toml", "capture_receipt.toml", "field_activity.toml")
    ) || throw(ArgumentError("Stage C capture control files are unsafe"))
    all(
        isdir(joinpath(root, name)) && !islink(joinpath(root, name)) for
        name in ("evidence", "payloads")
    ) || throw(ArgumentError("Stage C capture directories are unsafe"))
    return true
end

function seal_stage_c_replay!(capture_root, site, config)
    manifest_path = joinpath(capture_root, "manifest.toml")
    manifest_sha256 = file_sha256(manifest_path)
    replay = TrajectoryBundle.open_replay(
        capture_root,
        config.trajectory_schema_path,
    )
    tolerances = ToleranceContract.load_stage_c_tolerance_contract(
        config.tolerance_contract_path,
        config.trajectory_schema_path;
        evidence_root = config.tolerance_evidence_root,
    )
    transition = CallbackAdapter.stage_c_callback_transition(replay)
    report = FreeReplay.stage_c_free_replay(replay, transition)
    evaluation = ToleranceContract.evaluate_stage_c_replay(report, tolerances)
    replay_path = joinpath(capture_root, "evidence", "replay_receipt.toml")
    FreeReplay.write_stage_c_replay_receipt(
        replay_path,
        report,
        manifest_sha256,
        file_sha256(config.trajectory_schema_path);
        site,
        evaluation,
        tolerances,
    )
    evaluation.ok ||
        throw(ArgumentError("Stage C seasonal replay failed for $site"))
    return (;
        replay,
        report,
        evaluation,
        tolerances,
        replay_path,
        manifest_sha256,
    )
end

function write_packed_capture_receipt!(
    site,
    capture_root,
    execution,
    replay,
    activity,
    config,
)
    provenance = Dict(
        "source_archive_sha256" => config.source_archive_sha256,
        "source_tree_sha256" => config.source_tree_sha256,
        "source_commit" => config.source_commit,
        "instrumented_executable_sha256" =>
            file_sha256(config.executable_path),
        "instrumentation_patch_sha256" =>
            file_sha256(config.instrumentation_patch_path),
        "snapshot_schema_sha256" =>
            file_sha256(config.snapshot_schema_path),
        "parameter_namelist_sha256" =>
            file_sha256(config.parameter_namelist_path),
        "site_job_options_sha256" =>
            file_sha256(execution.job_options_path),
        "site_initial_condition_sha256" =>
            file_sha256(execution.initial_condition_path),
        "execution_receipt_sha256" =>
            file_sha256(execution.execution_receipt_path),
        "nonperturbation_receipt_sha256" =>
            file_sha256(execution.nonperturbation_receipt_path),
        "bundle_manifest_sha256" => replay.manifest_sha256,
        "replay_receipt_sha256" => file_sha256(replay.replay_path),
    )
    receipt = Dict(
        "schema_version" => 1,
        "contract_version" => "stage_c_v1",
        "site" => site,
        "status" => "complete",
        "reference_kind" => "fresh_local_fortran",
        "oracle_contract" => "stage_c_v1",
        "synthetic_data_used" => false,
        "capture_year" => execution.capture_year,
        "capture_event_count" => execution.event_count,
        "capture_source_calendar" => execution.capture_source_calendar,
        "capture_first_time" => string(execution.capture_first_time),
        "capture_last_time" => string(execution.capture_last_time),
        "capture_next_year_start" =>
            string(execution.capture_next_year_start),
        "complete_seasonal_cycle" => true,
        "step_count" => execution.event_count,
        "trajectory_schema_sha256" =>
            file_sha256(config.trajectory_schema_path),
        "nonperturbation_result" => "pass",
        "stage_c_status" => "applicable",
        "replay_claimed" => true,
        "replay_status" => "pass",
        "tolerance_contract_sha256" => replay.tolerances.sha256,
        "state_ok" => replay.evaluation.state_ok,
        "checkpoint_ok" => replay.evaluation.checkpoint_ok,
        "flux_ok" => replay.evaluation.flux_ok,
        "budget_ok" => replay.evaluation.budget_ok,
        "lifecycle_ok" => replay.evaluation.lifecycle_ok,
        "missing_fields" => String[],
        "inactive_fields" => activity.inactive,
        "provenance" => provenance,
    )
    return write_toml(joinpath(capture_root, "capture_receipt.toml"), receipt)
end

function capture_real_stage_c_site!(site, workspace, required_fields, config)
    if hasproperty(config, :site_runner)
        result = config.site_runner(site, workspace, required_fields, config)
        validate_capture_root(joinpath(workspace, "capture"))
        return result
    end
    for property in (
        :execute_site!,
        :execution_config,
        :execution_contract,
        :trajectory_schema_path,
        :snapshot_schema_path,
        :tolerance_contract_path,
        :tolerance_evidence_root,
        :source_archive_sha256,
        :source_tree_sha256,
        :source_commit,
        :instrumentation_patch_path,
        :executable_path,
        :parameter_namelist_path,
        :build_log_path,
    )
        hasproperty(config, property) ||
            throw(ArgumentError("Stage C real capture lacks $property"))
    end
    execution = config.execute_site!(
        site,
        workspace,
        config.execution_config;
        contract = config.execution_contract,
    )
    finalized = CaptureEvidence.finalize_capture_evidence!(
        site,
        execution.raw_root,
        execution.netcdf_root,
        execution.oracle_netcdf_root;
        event_count = execution.event_count,
        schema_path = config.snapshot_schema_path,
        source_archive_sha256 = config.source_archive_sha256,
        source_tree_sha256 = config.source_tree_sha256,
        source_commit = config.source_commit,
        patch_path = config.instrumentation_patch_path,
        executable_path = config.executable_path,
        parameters_path = config.parameter_namelist_path,
        job_options_path = execution.job_options_path,
        initialization_path = execution.initial_condition_path,
        oracle_receipt_path = execution.oracle_receipt_path,
        run_log_path = execution.run_log_path,
        build_log_path = config.build_log_path,
    )
    capture_root = joinpath(workspace, "capture")
    TrajectoryGenerator.generate_stage_c_trajectory_bundle(
        capture_root,
        execution.raw_root,
        config.trajectory_schema_path,
        config.snapshot_schema_path,
        finalized.time_index_path,
        finalized.capture_path,
    )
    replay = seal_stage_c_replay!(capture_root, site, config)
    activity = write_stage_c_activity!(
        joinpath(capture_root, "field_activity.toml"),
        site,
        replay.replay,
    )
    Set(required_fields) == Set(activity.names) ||
        throw(ArgumentError("Stage C extraction field inventory differs"))
    write_packed_capture_receipt!(
        site,
        capture_root,
        execution,
        replay,
        activity,
        config,
    )
    validate_capture_root(capture_root)
    return (; execution, replay = replay.report)
end

end
