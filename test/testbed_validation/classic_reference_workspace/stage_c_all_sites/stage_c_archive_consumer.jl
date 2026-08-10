module ClassicStageCArchiveConsumer

import SHA
import TOML
import Tar

const StageCCapture = Main.ClassicStageCRealSiteCapture
const Bundle = Main.ClassicTrajectoryBundle
const Adapter = Main.ClassicStageCCallbackAdapter
const Replay = Main.ClassicStageCFreeReplay
const Contract = Main.ClassicStageCToleranceContract

include("archive_inventory_validation.jl")
const ArchiveInventory = ClassicArchiveInventoryValidation
include("stage_c_inactive_stage_b_consistency.jl")
const InactiveConsistency = ClassicStageCInactiveStageBConsistency

export consume_stage_c_archive,
    consume_stage_c_campaign, validate_stage_c_archive_headers

const STAGE_C_SITE_COUNT = 59
const STAGE_C_SAFE_SITE = r"^[A-Z0-9]{2,3}-[A-Za-z0-9]{2,3}$"
const STAGE_C_SHA256 = r"^[0-9a-f]{64}$"
const STAGE_C_POLICY_PATH = normpath(
    joinpath(@__DIR__, "..", "all_sites", "site_policy_inventory.toml"),
)
const STAGE_C_POLICY_KEYS = (
    "full_name",
    "source_category",
    "source_identifier",
    "policy_status",
    "policy_reference",
    "attribution_status",
    "source_chain_status",
    "redistribution_status",
    "unresolved_reason",
)
const STAGE_C_PATHWAY_FIELDS = Dict(
    "peat" => Set((
        "audit.peat_soil_respiration",
        "audit.oxic_peat_respiration",
        "audit.anoxic_peat_respiration",
    )),
    "moss" => Set((
        "audit.moss_litter_respiration",
        "audit.moss_litterfall",
        "audit.moss_litter_respired_step",
        "audit.moss_humified_step",
    )),
    "mineral_turbation" =>
        Set(("audit.turbation_delta_litter", "audit.turbation_delta_soil")),
)
const STAGE_C_RUNTIME_SOURCES = (
    "Project.toml",
    ".buildkite/Project.toml",
    ".buildkite/Manifest.toml",
    "test/testbed_validation/classic_reference_workspace/stage_c_all_sites/run_stage_c_archive_consumer.jl",
    "test/testbed_validation/classic_reference_workspace/stage_c_all_sites/stage_c_archive_consumer.jl",
    "test/testbed_validation/classic_reference_workspace/stage_c_all_sites/archive_inventory_validation.jl",
    "test/testbed_validation/classic_reference_workspace/stage_c_all_sites/stage_c_inactive_stage_b_consistency.jl",
    "test/testbed_validation/classic_reference_workspace/stage_c_all_sites/stage_c_real_capture.jl",
    "test/testbed_validation/classic_reference_workspace/stage_c_snapshots/capture_evidence.jl",
    "test/testbed_validation/classic_reference_workspace/de_hai/compare_de_hai_output.jl",
    "test/testbed_validation/classic_reference_workspace/trajectory_bundle/trajectory_bundle.jl",
    "test/testbed_validation/classic_reference_workspace/trajectory_bundle/trajectory_generator.jl",
    "test/testbed_validation/classic_reference_workspace/trajectory_bundle/compensated_drift.jl",
    "test/testbed_validation/classic_reference_workspace/stage_c_trajectory_bundle/trajectory_generator.jl",
    "test/testbed_validation/classic_reference_workspace/stage_c_trajectory_bundle/stage_c_callback_adapter.jl",
    "test/testbed_validation/classic_reference_workspace/stage_c_trajectory_bundle/stage_c_free_replay.jl",
    "test/testbed_validation/classic_reference_workspace/stage_c_trajectory_bundle/stage_c_tolerance_contract.jl",
)

sha256_file(path) = bytes2hex(open(SHA.sha256, path))

valid_stage_c_sha(value) =
    value isa AbstractString && occursin(STAGE_C_SHA256, value)

"""
    required_stage_c_file(path, label)

Return an absolute, nonempty regular file path, rejecting symbolic links.
`consume_stage_c_campaign` uses this security helper for every external control
and packed artifact before parsing or hashing it.
"""
function required_stage_c_file(path, label)
    path isa AbstractString &&
        isfile(path) &&
        !islink(path) &&
        filesize(path) > 0 ||
        throw(ArgumentError("$label is missing or unsafe"))
    return abspath(path)
end

"""
    required_stage_c_directory(path, label)

Return the real path of a directory that is not itself a symbolic link.
`consume_stage_c_campaign` uses this security helper for repository, evidence,
and archive roots.
"""
function required_stage_c_directory(path, label)
    path isa AbstractString && isdir(path) && !islink(path) ||
        throw(ArgumentError("$label is missing or unsafe"))
    return realpath(path)
end

"""
    resolved_stage_c_path(path)

Resolve existing ancestors without requiring the final path to exist.
`stage_c_path_within` calls this helper before an output file is created.
"""
function resolved_stage_c_path(path)
    current = abspath(path)
    suffix = String[]
    while !ispath(current)
        parent = dirname(current)
        parent == current && throw(ArgumentError("cannot resolve Stage C path"))
        push!(suffix, basename(current))
        current = parent
    end
    resolved = realpath(current)
    for component in reverse(suffix)
        resolved = joinpath(resolved, component)
    end
    return normpath(resolved)
end

"""
    stage_c_path_within(path, root)

Return whether `path`, including unresolved suffixes, is beneath `root`.
`consume_stage_c_campaign` uses this security check to keep its receipt outside
the immutable producer archive root.
"""
function stage_c_path_within(path, root)
    relative = relpath(resolved_stage_c_path(path), realpath(root))
    return relative != ".." &&
           !startswith(relative, ".." * Base.Filesystem.path_separator)
end

"""
    canonical_stage_c_policy()

Load the checked 59-site policy authority; `validate_stage_c_plan_policy` is
its production caller.
"""
function canonical_stage_c_policy()
    path = required_stage_c_file(STAGE_C_POLICY_PATH, "Stage C site policy")
    policy = TOML.parsefile(path)
    get(policy, "schema_version", nothing) == 1 &&
        get(policy, "expected_site_count", nothing) == STAGE_C_SITE_COUNT ||
        throw(ArgumentError("Stage C canonical policy inventory differs"))
    sites = get(policy, "site", Any[])
    length(sites) == STAGE_C_SITE_COUNT ||
        throw(ArgumentError("Stage C canonical site inventory differs"))
    names = getindex.(sites, "name")
    length(unique(names)) == STAGE_C_SITE_COUNT ||
        throw(ArgumentError("Stage C canonical site inventory has duplicates"))
    records = Dict(site["name"] => site for site in sites)
    return (; path, sha256 = sha256_file(path), names, records)
end

"""
    validate_stage_c_plan_policy(plan, plan_sites)

Bind the producer plan to the checked policy records; `consume_stage_c_campaign`
calls this before reading package evidence.
"""
function validate_stage_c_plan_policy(plan, plan_sites)
    policy = canonical_stage_c_policy()
    get(plan, "policy_inventory_sha256", nothing) == policy.sha256 ||
        throw(ArgumentError("Stage C policy inventory SHA-256 differs"))
    names = getindex.(plan_sites, "name")
    Set(names) == Set(policy.names) ||
        throw(ArgumentError("Stage C canonical site inventory differs"))
    for site in plan_sites
        authority = policy.records[site["name"]]
        all(
            get(site, key, nothing) == authority[key] for
            key in STAGE_C_POLICY_KEYS
        ) || throw(ArgumentError("Stage C plan policy metadata differs"))
        get(site, "artifact_policy", nothing) == "external_only" ||
            throw(ArgumentError("Stage C plan artifact policy differs"))
    end
    return policy
end

"""
    validate_stage_c_field_activity(path, schema_path, site)

Validate exact measured activity against the 105-field schema;
`consume_stage_c_archive` is the production caller.
"""
function validate_stage_c_field_activity(path, schema_path, site)
    path = required_stage_c_file(path, "$site Stage C field activity")
    report = TOML.parsefile(path)
    get(report, "schema_version", nothing) == 1 &&
        get(report, "site", nothing) == site ||
        throw(ArgumentError("$site Stage C field activity identity differs"))
    schema = TOML.parsefile(schema_path)
    expected_names = Set(field["name"] for field in schema["field"])
    length(expected_names) == 105 ||
        throw(ArgumentError("Stage C activity schema is not 105 fields"))
    get(report, "field_count", nothing) == 105 ||
        throw(ArgumentError("$site Stage C field activity count differs"))
    fields = get(report, "field", Any[])
    names = [get(field, "name", nothing) for field in fields]
    length(names) == length(unique(names)) && Set(names) == expected_names ||
        throw(ArgumentError("$site Stage C field activity inventory differs"))
    active = Set{String}()
    inactive = String[]
    for record in fields
        name = record["name"]
        get(record, "present", nothing) === true ||
            throw(ArgumentError("$site Stage C field $name is absent"))
        flag = get(record, "active", nothing)
        count = get(record, "nonzero_count", nothing)
        magnitude = get(record, "maximum_absolute_value", nothing)
        flag isa Bool &&
            count isa Integer &&
            count >= 0 &&
            magnitude isa Real &&
            isfinite(magnitude) &&
            magnitude >= 0 || throw(
            ArgumentError("$site Stage C field $name activity is invalid"),
        )
        observed = count > 0 && magnitude > 0
        flag == observed && ((count == 0) == iszero(magnitude)) || throw(
            ArgumentError(
                "$site Stage C field $name activity contradicts measurements",
            ),
        )
        if observed
            push!(active, name)
        else
            push!(inactive, name)
        end
    end
    active_pathways = sort!([
        pathway for (pathway, fields) in STAGE_C_PATHWAY_FIELDS if
        !isempty(intersect(active, fields))
    ])
    return (;
        sha256 = sha256_file(path),
        active_pathways,
        inactive_fields = sort!(inactive),
    )
end

"""
    stage_c_pathway_coverage(results)

Aggregate hash-bound active-pathway coverage; `consume_stage_c_campaign` calls
this after every site passes its expected-versus-observed gate.
"""
function stage_c_pathway_coverage(results)
    required = sort!(collect(keys(STAGE_C_PATHWAY_FIELDS)))
    all_paths = Set(required)
    all(
        result ->
            length(result.active_pathways) ==
            length(unique(result.active_pathways)) &&
                all(path -> path in all_paths, result.active_pathways),
        results,
    ) || throw(ArgumentError("Stage C active pathway evidence is invalid"))
    coverage = map(required) do pathway
        selected = [
            result for result in results if pathway in result.active_pathways
        ]
        isempty(selected) && throw(
            ArgumentError("Stage C active pathway coverage lacks $pathway"),
        )
        evidence = join(
            [
                string(result.site, "=", result.activity_report_sha256)
                for result in selected
            ],
            "\n",
        )
        Dict(
            "name" => pathway,
            "site_count" => length(selected),
            "sites" => getproperty.(selected, :site),
            "coverage_sha256" => bytes2hex(SHA.sha256(evidence)),
        )
    end
    return coverage
end

"""
    stage_c_git_output(repository_root, arguments...)

Run a fail-closed Git query; `stage_c_source_manifest` uses this for commit and
ancestry verification.
"""
function stage_c_git_output(repository_root, arguments...)
    command = Cmd(vcat(["git", "-C", repository_root], collect(arguments)))
    return try
        readchomp(command)
    catch error
        throw(
            ArgumentError(
                "unable to verify Stage C Git provenance: $(sprint(showerror, error))",
            ),
        )
    end
end

"""
    stage_c_source_manifest(repository_root, producer_commit)

Hash the complete checked consumer dependency inventory;
`consume_stage_c_campaign` binds the result into its receipt.
"""
function stage_c_source_manifest(repository_root, producer_commit)
    expected_root = realpath(joinpath(@__DIR__, "..", "..", "..", ".."))
    repository_root == expected_root ||
        throw(ArgumentError("Stage C consumer repository root differs"))
    consumer_commit = stage_c_git_output(repository_root, "rev-parse", "HEAD")
    occursin(r"^[0-9a-f]{40}$", consumer_commit) ||
        throw(ArgumentError("Stage C consumer commit is invalid"))
    merge_base = stage_c_git_output(
        repository_root,
        "merge-base",
        producer_commit,
        consumer_commit,
    )
    merge_base == producer_commit ||
        throw(ArgumentError("Stage C producer commit is not an ancestor"))

    identifiers = collect(STAGE_C_RUNTIME_SOURCES)
    source_root = joinpath(repository_root, "src")
    for (root, directories, files) in walkdir(source_root)
        all(name -> !islink(joinpath(root, name)), directories) || throw(
            ArgumentError("Stage C model source contains a directory link"),
        )
        for name in files
            path = joinpath(root, name)
            islink(path) && throw(
                ArgumentError("Stage C model source contains a file link"),
            )
            push!(identifiers, relpath(path, repository_root))
        end
    end
    sort!(unique!(identifiers))
    records = map(identifiers) do identifier
        path = required_stage_c_file(
            joinpath(repository_root, identifier),
            "Stage C consumer source $identifier",
        )
        Dict(
            "id" => identifier,
            "sha256" => sha256_file(path),
            "bytes" => filesize(path),
        )
    end
    canonical = join([
        string(record["id"], "=", record["sha256"], "\n") for record in records
    ],)
    return (;
        consumer_commit,
        records,
        sha256 = bytes2hex(SHA.sha256(canonical)),
    )
end

"""
    validate_stage_c_package_inventory(archive_root, summary, sites,
                                       plan_sha256, config_sha256,
                                       producer_commit)

Validate the exact 59-package producer authority; `consume_stage_c_campaign`
uses the returned package records for sequential consumption.
"""
function validate_stage_c_package_inventory(
    archive_root,
    summary,
    sites,
    plan_sha256,
    config_sha256,
    producer_commit,
)
    path = required_stage_c_file(
        joinpath(archive_root, "campaign_package_inventory.toml"),
        "Stage C campaign package inventory",
    )
    get(summary, "package_inventory_path", nothing) == path ||
        throw(ArgumentError("Stage C package_inventory_path differs"))
    sha256 = sha256_file(path)
    get(summary, "package_inventory_sha256", nothing) == sha256 ||
        throw(ArgumentError("Stage C package_inventory_sha256 differs"))
    inventory = TOML.parsefile(path)
    get(inventory, "schema_version", nothing) == 1 &&
        get(inventory, "status", nothing) == "complete" &&
        get(inventory, "full_coverage", nothing) === true &&
        get(inventory, "site_count", nothing) == STAGE_C_SITE_COUNT ||
        throw(ArgumentError("Stage C package inventory is incomplete"))
    get(inventory, "plan_sha256", nothing) == plan_sha256 ||
        throw(ArgumentError("Stage C package inventory plan_sha256 differs"))
    get(inventory, "campaign_config_sha256", nothing) == config_sha256 || throw(
        ArgumentError(
            "Stage C package inventory campaign_config_sha256 differs",
        ),
    )
    get(inventory, "producer_repository_commit", nothing) == producer_commit ||
        throw(
            ArgumentError(
                "Stage C package inventory producer_repository_commit differs",
            ),
        )
    packages = get(inventory, "package", Any[])
    length(packages) == STAGE_C_SITE_COUNT &&
        getindex.(packages, "site") == sites ||
        throw(ArgumentError("Stage C package inventory site order differs"))
    for package in packages
        site = package["site"]
        archive = required_stage_c_file(
            joinpath(archive_root, site * ".tar"),
            "$site Stage C inventory archive",
        )
        receipt = required_stage_c_file(
            joinpath(archive_root, site * ".receipt.toml"),
            "$site Stage C inventory receipt",
        )
        get(package, "archive_sha256", nothing) == sha256_file(archive) ||
            throw(ArgumentError("$site package archive SHA-256 differs"))
        get(package, "archive_bytes", nothing) == filesize(archive) ||
            throw(ArgumentError("$site package archive bytes differ"))
        get(package, "receipt_sha256", nothing) == sha256_file(receipt) ||
            throw(ArgumentError("$site package receipt SHA-256 differs"))
        get(package, "receipt_bytes", nothing) == filesize(receipt) ||
            throw(ArgumentError("$site package receipt bytes differ"))
        classification = get(package, "evidence_classification", nothing)
        classification isa AbstractString && !isempty(classification) ||
            throw(ArgumentError("$site package classification is invalid"))
    end
    get(summary, "package_count", nothing) == STAGE_C_SITE_COUNT &&
        get(summary, "package", nothing) == packages ||
        throw(ArgumentError("Stage C summary package inventory differs"))
    return (; path, sha256, packages)
end

"""
    write_stage_c_consumer_receipt(path, receipt)

Atomically write a new TOML receipt through a sibling `.partial` path. Existing
final or partial paths are rejected, and failures remove only the newly created
partial file. `consume_stage_c_campaign` calls this after every site and
cross-stage gate has passed.
"""
function write_stage_c_consumer_receipt(path, receipt)
    ispath(path) && throw(ArgumentError("Stage C consumer receipt exists"))
    mkpath(dirname(abspath(path)))
    temporary = abspath(path) * ".partial"
    ispath(temporary) &&
        throw(ArgumentError("Stage C consumer partial receipt exists"))
    try
        open(temporary, "w") do io
            TOML.print(io, receipt; sorted = true)
        end
        mv(temporary, abspath(path))
    catch
        ispath(temporary) && rm(temporary)
        rethrow()
    end
    return receipt
end

"""
    allowed_stage_c_file(path)

Return whether a Stage C TAR file belongs to the contract-shaped control,
payload, or evidence allowlist. `validate_stage_c_archive_headers` uses this
before manifest-aware exact inventory validation.
"""
function allowed_stage_c_file(path)
    path in ("manifest.toml", "capture_receipt.toml", "field_activity.toml") &&
        return true
    occursin(r"^payloads/fixed/[^/]+[.]bin$", path) && return true
    occursin(r"^payloads/step_[0-9]{8}/[^/]+[.]bin$", path) && return true
    return path in (
        "evidence/capture_receipt.toml",
        "evidence/completion_ledger.raw",
        "evidence/execution_receipt.toml",
        "evidence/netcdf_time_receipt.toml",
        "evidence/nonperturbation_receipt.toml",
        "evidence/replay_receipt.toml",
        "evidence/sealed_event_index.toml",
        "evidence/snapshot_index.toml",
    )
end

"""
    validate_stage_c_member_inventory(root, headers, manifest)

Require the extracted Stage C archive to contain exactly its three controls,
the replay receipt, and every payload/evidence file declared by the validated
manifest. `consume_stage_c_archive` calls this after checked-schema bundle
validation and before opening replay evidence.
"""
function validate_stage_c_member_inventory(root, headers, manifest)
    expected = ArchiveInventory.expected_archive_files(
        manifest,
        ("manifest.toml", "capture_receipt.toml", "field_activity.toml"),
        "Stage C archive";
        required_files = (joinpath("evidence", "replay_receipt.toml"),),
    )
    return ArchiveInventory.validate_exact_archive_inventory(
        root,
        headers,
        expected,
        "Stage C archive",
    )
end

"""
    validate_stage_c_archive_headers(path)

Validate a Stage C TAR before extraction. The archive must be a nonempty
regular file with unique, root-relative members; only regular files and
directories from the checked payload/control allowlist are accepted. Returns
the strict `Tar.list` headers and throws `ArgumentError` on any mismatch.

# Arguments

- `path`: existing Stage C TAR path to inspect without extracting.

# Returns

The strict vector of `Tar.Header` records used by `consume_stage_c_archive`.

# Examples

```julia
headers = validate_stage_c_archive_headers("/external/CA-Mer.tar")
```

See also [`consume_stage_c_archive`](@ref) and
[`consume_stage_c_campaign`](@ref).
"""
function validate_stage_c_archive_headers(path)
    isfile(path) && !islink(path) && filesize(path) > 0 ||
        throw(ArgumentError("Stage C site archive is missing or unsafe"))
    headers = try
        Tar.list(path; strict = true)
    catch error
        throw(
            ArgumentError(
                "unreadable Stage C archive: $(sprint(showerror, error))",
            ),
        )
    end
    return ArchiveInventory.validate_archive_headers(
        headers,
        "Stage C archive";
        allowed_file = allowed_stage_c_file,
        required_files = (
            "manifest.toml",
            "capture_receipt.toml",
            "field_activity.toml",
        ),
    )
end

"""
    consume_stage_c_archive(archive, outer_receipt_path, site, schema_path,
                            tolerance_path, evidence_root)

Independently consume one packed Stage C site. This validates the outer and
embedded receipts and their projections, hashes, field activity, trajectory
bundle, replay provenance, tolerance contract, and Julia free replay. Archive
contents are extracted only into an automatically removed temporary directory.

Returns a read-only result containing chronology, scientific maxima and
roundoff evidence, archive/control hashes, and active pathway classifications.
Any unsafe path, provenance mismatch, or failed scientific gate throws
`ArgumentError`; the archive and outer receipt are never modified.

# Arguments

- `archive`: immutable packed Stage C site TAR.
- `outer_receipt_path`: immutable producer receipt binding the TAR.
- `site`: canonical site identifier expected in all embedded controls.
- `schema_path`: checked 105-field Stage C trajectory schema.
- `tolerance_path`: checked Stage C tolerance contract.
- `evidence_root`: external tolerance-measurement evidence root.

# Returns

A read-only named tuple containing replay gates and maxima, archive/control
hashes, activity pathways, and the compact 66-field shared inventory used by
`consume_stage_c_campaign`.

# Examples

```julia
result = consume_stage_c_archive(
    "/external/CA-Mer.tar",
    "/external/CA-Mer.receipt.toml",
    "CA-Mer",
    "/checked/stage-c-schema.toml",
    "/checked/stage-c-tolerances.toml",
    "/external/tolerance-evidence",
)
```

See also [`validate_stage_c_archive_headers`](@ref) and
[`consume_stage_c_campaign`](@ref).
"""
function consume_stage_c_archive(
    archive,
    outer_receipt_path,
    site,
    schema_path,
    tolerance_path,
    evidence_root,
)
    isfile(outer_receipt_path) && !islink(outer_receipt_path) ||
        throw(ArgumentError("Stage C outer receipt is missing or unsafe"))
    outer = TOML.parsefile(outer_receipt_path)
    get(outer, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unsupported Stage C outer receipt"))
    get(outer, "site", nothing) == site ||
        throw(ArgumentError("Stage C outer receipt site differs"))
    get(outer, "status", nothing) == "complete" &&
        get(outer, "contract_version", nothing) == "stage_c_v1" &&
        get(outer, "real_acceptance", nothing) === true &&
        isempty(get(outer, "acceptance_blockers", Any[])) &&
        isempty(get(outer, "missing_fields", Any[])) ||
        throw(ArgumentError("Stage C outer receipt is not accepted"))
    get(outer, "artifact_policy", nothing) == "external_only" ||
        throw(ArgumentError("Stage C outer artifact policy differs"))
    get(outer, "trajectory_schema_sha256", nothing) ==
    sha256_file(schema_path) ||
        throw(ArgumentError("Stage C outer trajectory schema differs"))
    normpath(get(outer, "archive_path", "")) == abspath(archive) ||
        throw(ArgumentError("Stage C outer archive path differs"))
    get(outer, "archive_sha256", nothing) == sha256_file(archive) ||
        throw(ArgumentError("Stage C outer archive SHA-256 differs"))
    get(outer, "archive_bytes", nothing) == filesize(archive) ||
        throw(ArgumentError("Stage C outer archive size differs"))
    headers = validate_stage_c_archive_headers(archive)
    return mktempdir() do root
        Tar.extract(archive, root)
        StageCCapture.validate_capture_root(root)
        embedded_path = joinpath(root, "capture_receipt.toml")
        embedded = StageCCapture.validate_stage_c_capture_receipt(
            embedded_path,
            site,
            sha256_file(schema_path),
        )
        get(outer, "capture_receipt_sha256", nothing) ==
        sha256_file(embedded_path) ||
            throw(ArgumentError("Stage C embedded receipt SHA-256 differs"))
        projected = StageCCapture.project_stage_c_capture_receipt(embedded)
        all(get(outer, key, nothing) == value for (key, value) in projected) ||
            throw(ArgumentError("Stage C outer capture projection differs"))
        activity_path = joinpath(root, "field_activity.toml")
        get(outer, "activity_report_sha256", nothing) ==
        sha256_file(activity_path) ||
            throw(ArgumentError("Stage C field activity SHA-256 differs"))
        activity =
            validate_stage_c_field_activity(activity_path, schema_path, site)
        sort!(copy(get(outer, "inactive_fields", Any[]))) ==
        activity.inactive_fields ||
            throw(ArgumentError("Stage C outer inactive fields differ"))
        report = Bundle.validate_bundle(root, schema_path)
        report.ok || throw(
            ArgumentError(
                "Stage C bundle validation failed: $(join(report.issues, "; "))",
            ),
        )
        validate_stage_c_member_inventory(root, headers, report.manifest)
        replay = Bundle.open_replay(root, schema_path)
        tolerances = Contract.load_stage_c_tolerance_contract(
            tolerance_path,
            schema_path;
            evidence_root,
        )
        transition = Adapter.stage_c_callback_transition(replay)
        replay_report = Replay.stage_c_free_replay(replay, transition)
        evaluation = Contract.evaluate_stage_c_replay(replay_report, tolerances)
        evaluation.ok ||
            throw(ArgumentError("Stage C strict replay failed for $site"))
        get(embedded, "tolerance_contract_sha256", nothing) ==
        tolerances.sha256 ||
            throw(ArgumentError("capture tolerance SHA-256 differs"))
        replay_receipt_path = joinpath(root, "evidence", "replay_receipt.toml")
        replay_receipt = TOML.parsefile(replay_receipt_path)
        get(replay_receipt, "status", nothing) == "pass" ||
            throw(ArgumentError("embedded Stage C replay receipt did not pass"))
        get(replay_receipt, "bundle_manifest_sha256", nothing) ==
        sha256_file(joinpath(root, "manifest.toml")) ||
            throw(ArgumentError("embedded replay manifest SHA-256 differs"))
        get(embedded["provenance"], "bundle_manifest_sha256", nothing) ==
        sha256_file(joinpath(root, "manifest.toml")) ||
            throw(ArgumentError("capture bundle manifest SHA-256 differs"))
        get(replay_receipt, "tolerance_contract_sha256", nothing) ==
        tolerances.sha256 ||
            throw(ArgumentError("embedded replay tolerance SHA-256 differs"))
        get(embedded["provenance"], "replay_receipt_sha256", nothing) ==
        sha256_file(replay_receipt_path) ||
            throw(ArgumentError("capture replay receipt SHA-256 differs"))
        return (;
            site,
            ok = true,
            step_count = replay_report.step_count,
            max_state_error = replay_report.max_state_error,
            max_checkpoint_error = replay_report.max_checkpoint_error,
            max_flux_error = replay_report.max_flux_error,
            accumulated_drift = replay_report.accumulated_drift,
            max_compensated_carbon_closure = replay_report.max_compensated_carbon_closure,
            maximum_daily_roundoff_bound = maximum(
                getproperty.(replay_report.steps, :roundoff_bound);
                init = 0.0,
            ),
            maximum_daily_roundoff_ratio = maximum(
                getproperty.(replay_report.steps, :roundoff_ratio);
                init = 0.0,
            ),
            drift_roundoff_bound = replay_report.drift_roundoff_bound,
            drift_roundoff_ratio = replay_report.drift_roundoff_ratio,
            tolerance_contract_sha256 = tolerances.sha256,
            archive_sha256 = sha256_file(archive),
            outer_receipt_sha256 = sha256_file(outer_receipt_path),
            activity_report_sha256 = activity.sha256,
            active_pathways = activity.active_pathways,
            stage_c_shared_inventory = InactiveConsistency.stage_c_shared_inventory(
                root,
                site,
                schema_path,
            ),
        )
    end
end

"""
    consume_stage_c_campaign(config_path, output_receipt;
                             consume_archive = consume_stage_c_archive)

Run the independent, fail-closed Stage C second pass over exactly 59 packed
sites. The configuration must name a Stage C v1 fail-fast producer campaign,
its external archive root, checked plan/schema/tolerance inputs, tolerance
evidence, repository root, and producer commit. The plan must exactly match the
checked 59-site policy authority. The producer summary must bind the actual
plan and campaign configuration hashes and report 59 packed, real-acceptance
sites in plan order. It must also bind a complete package inventory whose plan,
configuration, archive, and receipt hashes and byte counts are independently
verified. The archive root may contain only the summary, package inventory, and
those 59 TAR/outer-receipt pairs.

The output must not already exist and must resolve outside the producer archive
root. All sites are consumed before one receipt is written atomically; any
control, policy, path, source-manifest, pathway-coverage, provenance, replay,
or roundoff failure throws `ArgumentError` and leaves no acceptance receipt.
The optional adapter is the internal test seam and must return the same result
interface as `consume_stage_c_archive`.

The returned dictionary is also written as TOML. It binds distinct producer
and consumer commits; a manifest of the CLI, replay environment, and complete
ClimaLand `src` tree; canonical policy and campaign controls; required peat,
moss, and mineral-turbation coverage; campaign scientific maxima; and per-site
chronology, activity, roundoff, and archive evidence.

# Arguments

- `config_path`: existing Stage C producer configuration. In addition to its
  Stage C controls, it must contain `stage_b_acceptance_report_path` and the
  exact `stage_b_acceptance_report_sha256`.
- `output_receipt`: new external TOML path outside the producer archive root.

# Keyword Arguments

- `consume_archive`: archive adapter with the `consume_stage_c_archive`
  interface. The default performs the scientific audit; injected adapters are
  confined to focused tests and must return its complete result interface.

# Returns

A `Dict{String, Any}` identical to the atomically written TOML receipt. A pass
includes 59 Stage C results, exact 57-site Stage B/Stage C consistency over the
66 raw source fields and dates, and inactive lineage for CA-Mer and CA-WP1.
Every mismatch throws `ArgumentError` before the receipt exists.

# Examples

```julia
receipt = consume_stage_c_campaign(
    "/external/campaign-v4/config.toml",
    "/external/audit/stage-c-consumer.toml",
)
receipt["stage_b_consistency_exact"] == true
```

See also [`consume_stage_c_archive`](@ref),
[`validate_stage_c_archive_headers`](@ref), and
`stage_c_archive_consumer_main` in `run_stage_c_archive_consumer.jl`.
"""
function consume_stage_c_campaign(
    config_path,
    output_receipt;
    consume_archive = consume_stage_c_archive,
)
    config_path = required_stage_c_file(config_path, "Stage C campaign config")
    config = TOML.parsefile(config_path)
    get(config, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unsupported Stage C campaign config"))
    get(config, "contract_version", nothing) == "stage_c_v1" ||
        throw(ArgumentError("campaign config is not Stage C v1"))
    get(config, "stop_on_failure", nothing) === true ||
        throw(ArgumentError("Stage C campaign was not fail-fast"))
    repository_commit = get(config, "repository_commit", nothing)
    repository_commit isa AbstractString &&
        occursin(r"^[0-9a-f]{40}$", repository_commit) ||
        throw(ArgumentError("Stage C producer commit is invalid"))
    repository_root = required_stage_c_directory(
        get(config, "repository_root", nothing),
        "Stage C repository root",
    )
    source_manifest =
        stage_c_source_manifest(repository_root, repository_commit)

    plan_path = required_stage_c_file(
        get(config, "plan_path", nothing),
        "Stage C extraction plan",
    )
    schema_path = required_stage_c_file(
        get(config, "trajectory_schema_path", nothing),
        "Stage C trajectory schema",
    )
    tolerance_path = required_stage_c_file(
        get(config, "tolerance_contract_path", nothing),
        "Stage C tolerance contract",
    )
    evidence_root = required_stage_c_directory(
        get(config, "tolerance_evidence_root", nothing),
        "Stage C tolerance evidence root",
    )
    archive_root = required_stage_c_directory(
        get(config, "archive_root", nothing),
        "Stage C archive root",
    )
    stage_c_path_within(output_receipt, archive_root) && throw(
        ArgumentError("Stage C consumer receipt must be outside archive root"),
    )
    ispath(output_receipt) &&
        throw(ArgumentError("Stage C consumer receipt exists"))

    plan = TOML.parsefile(plan_path)
    get(plan, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unsupported Stage C extraction plan"))
    get(plan, "site_count", nothing) == STAGE_C_SITE_COUNT ||
        throw(ArgumentError("Stage C plan does not contain 59 sites"))
    get(plan, "real_acceptance", nothing) === true ||
        throw(ArgumentError("Stage C plan is not real acceptance"))
    get(plan, "trajectory_schema_sha256", nothing) ==
    sha256_file(schema_path) ||
        throw(ArgumentError("Stage C plan trajectory schema differs"))
    plan_sites = get(plan, "site", Any[])
    length(plan_sites) == STAGE_C_SITE_COUNT ||
        throw(ArgumentError("Stage C plan site inventory differs"))
    sites = getindex.(plan_sites, "name")
    length(unique(sites)) == STAGE_C_SITE_COUNT && all(
        site ->
            site isa AbstractString && occursin(STAGE_C_SAFE_SITE, site),
        sites,
    ) || throw(ArgumentError("Stage C plan site inventory is unsafe"))
    policy = validate_stage_c_plan_policy(plan, plan_sites)
    consistency_context =
        InactiveConsistency.load_consistency_context(config, policy)

    summary_path = required_stage_c_file(
        joinpath(archive_root, "campaign_extraction_receipt.toml"),
        "Stage C campaign extraction receipt",
    )
    summary = TOML.parsefile(summary_path)
    get(summary, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unsupported Stage C campaign receipt"))
    get(summary, "status", nothing) == "complete" &&
        get(summary, "full_coverage", nothing) === true &&
        get(summary, "site_count", nothing) == STAGE_C_SITE_COUNT &&
        get(summary, "packed_count", nothing) == STAGE_C_SITE_COUNT &&
        get(summary, "failed_count", nothing) == 0 &&
        get(summary, "real_acceptance", nothing) === true ||
        throw(ArgumentError("Stage C producer campaign is incomplete"))
    get(summary, "plan_sha256", nothing) == sha256_file(plan_path) ||
        throw(ArgumentError("Stage C producer plan_sha256 differs"))
    get(summary, "campaign_config_sha256", nothing) ==
    sha256_file(config_path) ||
        throw(ArgumentError("Stage C producer campaign_config_sha256 differs"))
    get(summary, "producer_repository_commit", nothing) == repository_commit ||
        throw(
            ArgumentError(
                "Stage C producer summary producer_repository_commit differs",
            ),
        )
    summary_sites = get(summary, "site", Any[])
    length(summary_sites) == STAGE_C_SITE_COUNT &&
        getindex.(summary_sites, "name") == sites ||
        throw(ArgumentError("Stage C campaign receipt site order differs"))
    all(
        record ->
            get(record, "status", nothing) == "packed" &&
                isempty(get(record, "issues", Any[])) &&
                isempty(get(record, "missing_fields", Any[])),
        summary_sites,
    ) || throw(ArgumentError("Stage C campaign receipt contains a failed site"))

    package_inventory = validate_stage_c_package_inventory(
        archive_root,
        summary,
        sites,
        sha256_file(plan_path),
        sha256_file(config_path),
        repository_commit,
    )

    expected_entries = Set([
        "campaign_extraction_receipt.toml",
        "campaign_package_inventory.toml",
    ])
    for site in sites
        push!(expected_entries, site * ".tar")
        push!(expected_entries, site * ".receipt.toml")
    end
    Set(readdir(archive_root)) == expected_entries ||
        throw(ArgumentError("Stage C archive root inventory differs"))

    tolerance_sha256 = sha256_file(tolerance_path)
    results = map(sites) do site
        archive = required_stage_c_file(
            joinpath(archive_root, site * ".tar"),
            "$site Stage C archive",
        )
        outer_receipt = required_stage_c_file(
            joinpath(archive_root, site * ".receipt.toml"),
            "$site Stage C outer receipt",
        )
        result = consume_archive(
            archive,
            outer_receipt,
            site,
            schema_path,
            tolerance_path,
            evidence_root,
        )
        result.site == site && result.ok === true ||
            throw(ArgumentError("Stage C strict consumer failed for $site"))
        result.step_count isa Integer && result.step_count in (365, 366) ||
            throw(
                ArgumentError(
                    "Stage C strict consumer chronology differs for $site",
                ),
            )
        result.tolerance_contract_sha256 == tolerance_sha256 || throw(
            ArgumentError(
                "Stage C strict consumer tolerance differs for $site",
            ),
        )
        values = (
            result.max_state_error,
            result.max_checkpoint_error,
            result.max_flux_error,
            result.accumulated_drift,
            result.max_compensated_carbon_closure,
            result.maximum_daily_roundoff_bound,
            result.maximum_daily_roundoff_ratio,
            result.drift_roundoff_bound,
            result.drift_roundoff_ratio,
        )
        all(value -> value isa Real && isfinite(value), values) || throw(
            ArgumentError(
                "Stage C strict consumer metrics are invalid for $site",
            ),
        )
        result.max_compensated_carbon_closure >= 0 &&
            result.maximum_daily_roundoff_bound >= 0 &&
            0 <= result.maximum_daily_roundoff_ratio <= 1 &&
            result.drift_roundoff_bound >= 0 &&
            0 <= result.drift_roundoff_ratio <= 1 &&
            result.max_compensated_carbon_closure <=
            result.maximum_daily_roundoff_bound &&
            abs(result.accumulated_drift) <= result.drift_roundoff_bound ||
            throw(
                ArgumentError(
                    "Stage C strict consumer roundoff evidence is invalid for $site",
                ),
            )
        all(
            valid_stage_c_sha,
            (
                result.archive_sha256,
                result.outer_receipt_sha256,
                result.activity_report_sha256,
            ),
        ) || throw(
            ArgumentError(
                "Stage C strict consumer hashes are invalid for $site",
            ),
        )
        hasproperty(result, :stage_c_shared_inventory) || throw(
            ArgumentError(
                "Stage C strict consumer lacks shared inventory for $site",
            ),
        )
        pathway_expectation = InactiveConsistency.validate_site_pathways(
            consistency_context,
            site,
            result.stage_c_shared_inventory,
            result.active_pathways,
        )
        consistency = if site in consistency_context.mineral_sites
            trusted_stage_b_inventory =
                consume_archive === consume_stage_c_archive ? nothing :
                hasproperty(result, :trusted_stage_b_inventory) ?
                result.trusted_stage_b_inventory : nothing
            InactiveConsistency.verify_site_consistency(
                consistency_context,
                site,
                result.stage_c_shared_inventory,
                schema_path;
                trusted_stage_b_inventory,
            )
        else
            nothing
        end
        return merge(
            result,
            (; stage_b_consistency = consistency, pathway_expectation),
        )
    end
    pathway_coverage = stage_c_pathway_coverage(results)
    stage_b_consistency = [
        result.stage_b_consistency for
        result in results if !isnothing(result.stage_b_consistency)
    ]
    length(stage_b_consistency) == 57 &&
        getproperty.(stage_b_consistency, :site) ==
        consistency_context.mineral_sites || throw(
        ArgumentError("Stage B/Stage C mineral consistency coverage differs"),
    )

    receipt = Dict{String, Any}(
        "schema_version" => 1,
        "contract_version" => "stage_c_v1",
        "status" => "pass",
        "reference_kind" => "fresh_local_fortran",
        "oracle_contract" => "stage_c_v1",
        "synthetic_data_used" => false,
        "full_coverage" => true,
        "site_count" => STAGE_C_SITE_COUNT,
        "passed_count" => length(results),
        "failed_count" => 0,
        "producer_repository_commit" => repository_commit,
        "consumer_repository_commit" => source_manifest.consumer_commit,
        "campaign_config_sha256" => sha256_file(config_path),
        "extraction_plan_sha256" => sha256_file(plan_path),
        "policy_inventory_sha256" => policy.sha256,
        "campaign_extraction_receipt_sha256" => sha256_file(summary_path),
        "campaign_package_inventory_sha256" => package_inventory.sha256,
        "trajectory_schema_sha256" => sha256_file(schema_path),
        "tolerance_contract_sha256" => tolerance_sha256,
        "consumer_source_sha256" => sha256_file(@__FILE__),
        "consumer_source_manifest_sha256" => source_manifest.sha256,
        "consumer_source" => source_manifest.records,
        "stage_b_acceptance_report_sha256" =>
            consistency_context.report_sha256,
        "stage_b_consistency_package_inventory_sha256" =>
            consistency_context.package_inventory_sha256,
        "stage_b_consistency_site_count" => length(stage_b_consistency),
        "stage_b_consistency_shared_field_count" => 66,
        "stage_b_consistency_comparison_count" =>
            sum(getproperty.(stage_b_consistency, :comparison_count)),
        "stage_b_consistency_maximum_absolute_error" => maximum(
            getproperty.(stage_b_consistency, :maximum_absolute_error),
        ),
        "stage_b_consistency_exact" =>
            all(getproperty.(stage_b_consistency, :exact)),
        "stage_b_consistency" => [
            Dict(
                "site" => result.site,
                "field_count" => result.field_count,
                "step_count" => result.step_count,
                "comparison_count" => result.comparison_count,
                "chronology_sha256" => result.chronology_sha256,
                "comparison_inventory_sha256" =>
                    result.comparison_inventory_sha256,
                "stage_b_archive_sha256" => result.stage_b_archive_sha256,
                "stage_b_receipt_sha256" => result.stage_b_receipt_sha256,
                "maximum_absolute_error" => result.maximum_absolute_error,
                "exact" => result.exact,
            ) for result in stage_b_consistency
        ],
        "stage_b_inactive_lineage" =>
            InactiveConsistency.inactive_lineage(consistency_context),
        "state_comparisons_passed" => true,
        "checkpoint_comparisons_passed" => true,
        "flux_comparisons_passed" => true,
        "budget_comparisons_passed" => true,
        "lifecycle_comparisons_passed" => true,
        "maximum_state_error" =>
            maximum(getproperty.(results, :max_state_error)),
        "maximum_checkpoint_error" =>
            maximum(getproperty.(results, :max_checkpoint_error)),
        "maximum_flux_error" =>
            maximum(getproperty.(results, :max_flux_error)),
        "maximum_absolute_accumulated_drift" =>
            maximum(abs, getproperty.(results, :accumulated_drift)),
        "maximum_compensated_carbon_closure" =>
            maximum(getproperty.(results, :max_compensated_carbon_closure)),
        "maximum_daily_roundoff_bound" =>
            maximum(getproperty.(results, :maximum_daily_roundoff_bound)),
        "maximum_daily_roundoff_ratio" =>
            maximum(getproperty.(results, :maximum_daily_roundoff_ratio)),
        "maximum_drift_roundoff_bound" =>
            maximum(getproperty.(results, :drift_roundoff_bound)),
        "maximum_drift_roundoff_ratio" =>
            maximum(getproperty.(results, :drift_roundoff_ratio)),
        "pathway" => pathway_coverage,
        "site" => [
            Dict(
                "name" => result.site,
                "status" => "pass",
                "step_count" => result.step_count,
                "max_state_error" => result.max_state_error,
                "max_checkpoint_error" => result.max_checkpoint_error,
                "max_flux_error" => result.max_flux_error,
                "accumulated_drift" => result.accumulated_drift,
                "max_compensated_carbon_closure" =>
                    result.max_compensated_carbon_closure,
                "maximum_daily_roundoff_bound" =>
                    result.maximum_daily_roundoff_bound,
                "maximum_daily_roundoff_ratio" =>
                    result.maximum_daily_roundoff_ratio,
                "drift_roundoff_bound" => result.drift_roundoff_bound,
                "drift_roundoff_ratio" => result.drift_roundoff_ratio,
                "archive_sha256" => result.archive_sha256,
                "outer_receipt_sha256" => result.outer_receipt_sha256,
                "activity_report_sha256" => result.activity_report_sha256,
                "active_pathways" => result.active_pathways,
                "pathway" => result.pathway_expectation,
            ) for result in results
        ],
    )
    return write_stage_c_consumer_receipt(output_receipt, receipt)
end

end
