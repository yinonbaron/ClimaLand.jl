#!/usr/bin/env julia

import SHA
import TOML

const STAGE_C_ALL_SITES_DIRECTORY = @__DIR__
const CLASSIC_WORKSPACE_DIRECTORY = dirname(STAGE_C_ALL_SITES_DIRECTORY)
const ALL_SITES_DIRECTORY = joinpath(CLASSIC_WORKSPACE_DIRECTORY, "all_sites")

if !isdefined(Main, :ClassicAllSitesExtraction)
    Base.include(Main, joinpath(ALL_SITES_DIRECTORY, "extraction.jl"))
end
if !isdefined(Main, :ClassicSiteExecution)
    Base.include(Main, joinpath(ALL_SITES_DIRECTORY, "site_execution.jl"))
end
if !isdefined(Main, :ClassicSitePolicyInventory)
    Base.include(Main, joinpath(ALL_SITES_DIRECTORY, "policy_inventory.jl"))
end
if !isdefined(Main, :ClassicStageCRealSiteCapture)
    Base.include(
        Main,
        joinpath(STAGE_C_ALL_SITES_DIRECTORY, "stage_c_real_capture.jl"),
    )
end

stage_c_campaign_sha(path) = bytes2hex(open(SHA.sha256, path))

"""
    stage_c_capture_config(path)

Read, hash, and parse the Stage C campaign configuration from one byte capture.

Called from [`stage_c_campaign_main`](@ref).
"""
function stage_c_capture_config(path)
    isfile(path) && !islink(path) ||
        throw(ArgumentError("Stage C campaign configuration is unsafe"))
    bytes = read(path)
    isempty(bytes) &&
        throw(ArgumentError("Stage C campaign configuration is empty"))
    sha256 = bytes2hex(SHA.sha256(bytes))
    return (; table = TOML.parse(String(bytes)), sha256)
end

"""
    stage_c_git_output(repository_root, arguments...)

Return stripped output from a Git command built from explicit arguments.

Called from [`stage_c_verify_producer_checkout`](@ref).
"""
function stage_c_git_output(repository_root, arguments...)
    command = Cmd(["git", "-C", String(repository_root), String.(arguments)...])
    try
        return chomp(read(command, String))
    catch error
        error isa ProcessFailedException || rethrow()
        throw(ArgumentError("Stage C producer Git inspection failed"))
    end
end

"""
    stage_c_verify_producer_checkout(config)

Verify that the configured producer commit is the exact clean checkout HEAD.

Untracked files are included in the cleanliness check. Called from
[`stage_c_campaign_main`](@ref) before any site capture begins.
"""
function stage_c_verify_producer_checkout(config)
    repository_root = stage_c_required_string(config, "repository_root")
    isdir(repository_root) && !islink(repository_root) ||
        throw(ArgumentError("Stage C repository root is unsafe"))
    actual_root =
        stage_c_git_output(repository_root, "rev-parse", "--show-toplevel")
    realpath(actual_root) == realpath(repository_root) ||
        throw(ArgumentError("Stage C repository root differs from checkout"))
    actual_commit = stage_c_git_output(repository_root, "rev-parse", "HEAD")
    configured_commit = stage_c_required_string(config, "repository_commit")
    configured_commit == actual_commit ||
        throw(ArgumentError("Stage C producer commit differs from checkout"))
    status = stage_c_git_output(
        repository_root,
        "status",
        "--porcelain=v1",
        "--untracked-files=all",
    )
    isempty(status) ||
        throw(ArgumentError("Stage C producer checkout is not clean"))
    return actual_commit
end

function stage_c_required_string(config, key)
    value = get(config, key, nothing)
    value isa AbstractString && !isempty(value) ||
        throw(ArgumentError("Stage C campaign configuration lacks $key"))
    return value
end

function stage_c_verify_tracked_policy(repository_root, policy_path)
    relative_path = relpath(realpath(policy_path), realpath(repository_root))
    separator = string(Base.Filesystem.path_separator)
    (relative_path == ".." || startswith(relative_path, ".." * separator)) &&
        throw(ArgumentError("Stage C policy inventory is not tracked"))
    try
        stage_c_git_output(
            repository_root,
            "ls-files",
            "--error-unmatch",
            "--",
            relative_path,
        )
    catch error
        error isa ArgumentError || rethrow()
        throw(ArgumentError("Stage C policy inventory is not tracked"))
    end
    return relative_path
end

function stage_c_verify_policy_binding(config)
    policy_path = stage_c_required_string(config, "policy_inventory_path")
    isfile(policy_path) && !islink(policy_path) ||
        throw(ArgumentError("Stage C policy inventory is unsafe"))
    stage_c_verify_tracked_policy(
        stage_c_required_string(config, "repository_root"),
        policy_path,
    )
    plan_path = stage_c_required_string(config, "plan_path")
    isfile(plan_path) && !islink(plan_path) ||
        throw(ArgumentError("Stage C extraction plan is unsafe"))
    policy_bytes = read(policy_path)
    isempty(policy_bytes) &&
        throw(ArgumentError("Stage C policy inventory is empty"))
    plan_bytes = read(plan_path)
    isempty(plan_bytes) &&
        throw(ArgumentError("Stage C extraction plan is empty"))
    policy_sha256 = bytes2hex(SHA.sha256(policy_bytes))
    policy = TOML.parse(String(policy_bytes))
    plan = TOML.parse(String(plan_bytes))
    get(plan, "real_acceptance", nothing) === true || throw(
        ArgumentError("Stage C extraction plan must enable real acceptance"),
    )
    plan_policy_sha256 = get(plan, "policy_inventory_sha256", nothing)
    plan_policy_sha256 == policy_sha256 || throw(
        ArgumentError(
            "Stage C policy inventory SHA-256 differs: plan=$plan_policy_sha256 policy=$policy_sha256",
        ),
    )
    report = Main.ClassicSitePolicyInventory.validate_plan_policy_binding(
        plan,
        policy,
    )
    return (; path = abspath(policy_path), sha256 = policy_sha256, report)
end

function stage_c_execution_config(config, site)
    oracle_root = stage_c_required_string(config, "oracle_root")
    oracle = Main.ClassicSiteExecution.validate_oracle(site, (; oracle_root))
    cycle = Main.ClassicSiteExecution.oracle_first_cycle(oracle)
    patch_path = stage_c_required_string(config, "instrumentation_patch_path")
    schema_path = stage_c_required_string(config, "snapshot_schema_path")
    return (;
        promoted_source_root = stage_c_required_string(
            config,
            "promoted_source_root",
        ),
        oracle_root,
        parameter_namelist_path = stage_c_required_string(
            config,
            "parameter_namelist_path",
        ),
        executable_path = stage_c_required_string(config, "executable_path"),
        container_path = stage_c_required_string(config, "container_path"),
        max_events = cycle.event_count,
        source_archive_sha256 = stage_c_required_string(
            config,
            "source_archive_sha256",
        ),
        source_tree_sha256 = stage_c_required_string(
            config,
            "source_tree_sha256",
        ),
        source_commit = stage_c_required_string(config, "source_commit"),
        instrumentation_patch_sha256 = stage_c_campaign_sha(patch_path),
        snapshot_schema_sha256 = stage_c_campaign_sha(schema_path),
    )
end

function stage_c_capture_in_child!(site, workspace, required_fields, config)
    execution_workspace = joinpath(workspace, "execution")
    ispath(execution_workspace) &&
        throw(ArgumentError("Stage C execution workspace already exists"))
    producer_config = (;
        execute_site! = Main.ClassicSiteExecution.execute_site!,
        execution_config = stage_c_execution_config(config, site),
        execution_contract = Main.ClassicSiteExecution.stage_c_execution_contract(),
        trajectory_schema_path = stage_c_required_string(
            config,
            "trajectory_schema_path",
        ),
        snapshot_schema_path = stage_c_required_string(
            config,
            "snapshot_schema_path",
        ),
        tolerance_contract_path = stage_c_required_string(
            config,
            "tolerance_contract_path",
        ),
        tolerance_evidence_root = stage_c_required_string(
            config,
            "tolerance_evidence_root",
        ),
        source_archive_sha256 = stage_c_required_string(
            config,
            "source_archive_sha256",
        ),
        source_tree_sha256 = stage_c_required_string(
            config,
            "source_tree_sha256",
        ),
        source_commit = stage_c_required_string(config, "source_commit"),
        instrumentation_patch_path = stage_c_required_string(
            config,
            "instrumentation_patch_path",
        ),
        executable_path = stage_c_required_string(config, "executable_path"),
        parameter_namelist_path = stage_c_required_string(
            config,
            "parameter_namelist_path",
        ),
        build_log_path = stage_c_required_string(config, "build_log_path"),
    )
    result = Main.ClassicStageCRealSiteCapture.capture_real_stage_c_site!(
        site,
        execution_workspace,
        required_fields,
        producer_config,
    )
    source = joinpath(execution_workspace, "capture")
    destination = joinpath(workspace, "capture")
    isdir(source) || throw(ArgumentError("Stage C callback lacks capture root"))
    ispath(destination) &&
        throw(ArgumentError("Stage C packer capture root already exists"))
    mv(source, destination)
    return result
end

function stage_c_campaign_main(args)
    length(args) == 1 ||
        error("usage: run_real_campaign.jl CAMPAIGN_CONFIGURATION.toml")
    config_path = only(args)
    captured_config = stage_c_capture_config(config_path)
    config = captured_config.table
    get(config, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unsupported Stage C campaign configuration"))
    get(config, "contract_version", nothing) == "stage_c_v1" ||
        throw(ArgumentError("campaign is not Stage C v1"))
    get(config, "stop_on_failure", nothing) === true ||
        throw(ArgumentError("Stage C campaign must stop on first failure"))
    producer_repository_commit = stage_c_verify_producer_checkout(config)
    stage_c_verify_policy_binding(config)
    result = Main.ClassicAllSitesExtraction.run_extraction_plan(
        stage_c_required_string(config, "plan_path"),
        stage_c_required_string(config, "work_root"),
        stage_c_required_string(config, "archive_root"),
        (site, workspace, required_fields) -> stage_c_capture_in_child!(
            site,
            workspace,
            required_fields,
            config,
        );
        repository_root = stage_c_required_string(config, "repository_root"),
        stop_on_failure = true,
        config_path,
        expected_config_sha256 = captured_config.sha256,
        producer_repository_commit,
        validate_site_receipt = Main.ClassicStageCRealSiteCapture.validate_stage_c_capture_receipt,
        project_site_receipt = Main.ClassicStageCRealSiteCapture.project_stage_c_capture_receipt,
    )
    println(
        "sites=$(result.site_count) packed=$(result.packed_count) failed=$(result.failed_count)",
    )
    result.failed_count == 0 || exit(1)
    return result
end

abspath(PROGRAM_FILE) == (@__FILE__) && stage_c_campaign_main(ARGS)
