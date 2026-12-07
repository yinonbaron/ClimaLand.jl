module ClassicStageD1MeasurementAuthority

import SHA
import TOML

export CLASSIC_MODEL_PATHS,
    PIPELINE_PATHS,
    measurement_authorities,
    verify_measurement_authority_manifest,
    write_measurement_authority_manifests

const SHA256_PATTERN = r"^[0-9a-f]{64}$"
const GIT_COMMIT_PATTERN = r"^[0-9a-f]{40}$"
const PIPELINE_MANIFEST_KIND =
    "classic_stage_d1_evidence_pipeline_source_manifest"
const CLASSIC_MODEL_MANIFEST_KIND = "classic_stage_d1_model_source_manifest"
const MANIFEST_KEYS = Set((
    "schema_version",
    "kind",
    "status",
    "repository_root_authority",
    "file_count",
    "tree_sha256",
    "file",
))
const FILE_RECORD_KEYS = Set(("relative_path", "size", "sha256"))

const REFERENCE_ROOT =
    "test/testbed_validation/classic_reference_workspace/"
const D1_PIPELINE_ROOT =
    REFERENCE_ROOT * "stage_d1_trajectory_bundle/"
const D1_SNAPSHOT_ROOT = REFERENCE_ROOT * "stage_d1_snapshots/"
const C_PIPELINE_ROOT = REFERENCE_ROOT * "stage_c_trajectory_bundle/"
const PIPELINE_PATHS = (
    C_PIPELINE_ROOT * "stage_c_callback_adapter.jl",
    D1_SNAPSHOT_ROOT * "evidence_seal.jl",
    D1_SNAPSHOT_ROOT * "raw_evidence_validator.jl",
    D1_PIPELINE_ROOT * "derive_stage_d1_tolerances.jl",
    D1_PIPELINE_ROOT * "run_stage_d1_acceptance.jl",
    D1_PIPELINE_ROOT * "run_stage_d1_measurement.jl",
    D1_PIPELINE_ROOT * "stage_d1_acceptance_receipt.jl",
    D1_PIPELINE_ROOT * "stage_d1_free_replay.jl",
    D1_PIPELINE_ROOT * "stage_d1_measurement_authority.jl",
    D1_PIPELINE_ROOT * "stage_d1_replay_acceptance.jl",
    D1_PIPELINE_ROOT * "stage_d1_replay_adapter.jl",
    D1_PIPELINE_ROOT * "stage_d1_tolerance_contract.jl",
    D1_PIPELINE_ROOT * "stage_d1_tolerance_contract_v2.jl",
    D1_PIPELINE_ROOT * "trajectory_bundle_validator.jl",
    D1_PIPELINE_ROOT * "trajectory_publication_receipt.jl",
    REFERENCE_ROOT * "trajectory_bundle/trajectory_bundle.jl",
)

const CLASSIC_MODEL_PATHS = (
    "src/standalone/Soil/Biogeochemistry/classic.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_advance.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_environment.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_forcing.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_parameters_global.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_a.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_b.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_d.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_e.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_e_balance.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_f.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_g.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_h.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_i.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_j.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_k1.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_k2.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_k3.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_l.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_m.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_n.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_o.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_p.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_p_balance.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_p_grid_soil.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_q.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_r.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_s.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_s_balance.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_phase_s_guards.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_plant_carbon.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_plant_transfer.jl",
    "src/standalone/Soil/Biogeochemistry/classic_stage_d1_results.jl",
)

sha256sum(path) = bytes2hex(open(SHA.sha256, path))
sha256bytes(value) = bytes2hex(SHA.sha256(value))
command_output(command) = read(command, String)

function required_manifest_directory(path, label)
    path isa AbstractString && isdir(path) && !islink(path) ||
        throw(ArgumentError("D1 $label directory is missing or unsafe"))
    return realpath(path)
end

function canonical_manifest_paths(expected_paths)
    paths = collect(String.(expected_paths))
    isempty(paths) && throw(ArgumentError("D1 authority inventory is empty"))
    length(unique(paths)) == length(paths) ||
        throw(ArgumentError("D1 authority inventory has duplicate paths"))
    paths == sort(paths) ||
        throw(ArgumentError("D1 authority inventory is not sorted"))
    all(paths) do path
        components = splitpath(path)
        !isempty(path) &&
            !isabspath(path) &&
            !("." in components) &&
            !(".." in components) &&
            replace(normpath(path), '\\' => '/') == path
    end || throw(ArgumentError("D1 authority inventory path is invalid"))
    return paths
end

function required_manifest_file(root, relative_path)
    resolved_root = required_manifest_directory(root, "authority root")
    path = normpath(joinpath(resolved_root, relative_path))
    isfile(path) && !islink(path) && filesize(path) > 0 ||
        throw(ArgumentError("D1 authority file is missing or unsafe: $relative_path"))
    realpath(path) == path ||
        throw(ArgumentError("D1 authority file resolves through a symbolic link"))
    relative = relpath(path, resolved_root)
    relative != ".." && !startswith(relative, ".." * Base.Filesystem.path_separator) ||
        throw(ArgumentError("D1 authority file escapes its root"))
    return path
end

function authority_records(root, expected_paths)
    paths = canonical_manifest_paths(expected_paths)
    return map(paths) do relative_path
        path = required_manifest_file(root, relative_path)
        Dict(
            "relative_path" => relative_path,
            "size" => filesize(path),
            "sha256" => sha256sum(path),
        )
    end
end

function authority_tree_sha256(records)
    inventory = IOBuffer()
    for record in records
        write(inventory, record["relative_path"])
        write(inventory, UInt8(0))
        print(inventory, record["size"])
        write(inventory, UInt8(0))
        write(inventory, record["sha256"])
        write(inventory, UInt8('\n'))
    end
    return sha256bytes(take!(inventory))
end

function authority_manifest(
    root,
    expected_paths;
    kind,
    repository_root_authority,
)
    kind isa AbstractString && !isempty(kind) ||
        throw(ArgumentError("D1 authority manifest kind is invalid"))
    repository_root_authority isa AbstractString &&
        occursin(GIT_COMMIT_PATTERN, repository_root_authority) ||
        throw(ArgumentError("D1 repository root authority is invalid"))
    records = authority_records(root, expected_paths)
    return Dict{String, Any}(
        "schema_version" => 1,
        "kind" => String(kind),
        "status" => "sealed",
        "repository_root_authority" => String(repository_root_authority),
        "file_count" => length(records),
        "tree_sha256" => authority_tree_sha256(records),
        "file" => records,
    )
end

function prepare_manifest(path, table)
    mkpath(dirname(path))
    temporary, io = mktemp(dirname(path))
    try
        TOML.print(io, table; sorted = true)
        flush(io)
        ccall(:fsync, Cint, (Cint,), Base.fd(io)) == 0 ||
            throw(ArgumentError("D1 authority manifest fsync failed"))
        close(io)
        TOML.parsefile(temporary) == table ||
            throw(ArgumentError("D1 authority manifest post-write check failed"))
    catch
        isopen(io) && close(io)
        ispath(temporary) && rm(temporary)
        rethrow()
    end
    return temporary
end

function publish_prepared_manifest(temporary, path)
    ispath(path) &&
        throw(ArgumentError("D1 authority manifest appeared during write"))
    mv(temporary, path)
    return path
end

function verified_record_paths(records)
    records isa AbstractVector ||
        throw(ArgumentError("D1 authority manifest records are missing"))
    all(record -> record isa AbstractDict, records) ||
        throw(ArgumentError("D1 authority manifest record is invalid"))
    all(record -> Set(keys(record)) == FILE_RECORD_KEYS, records) ||
        throw(ArgumentError("D1 authority manifest record fields differ"))
    for record in records
        record["relative_path"] isa AbstractString ||
            throw(ArgumentError("D1 authority manifest record path is invalid"))
        record["size"] isa Integer && record["size"] > 0 ||
            throw(ArgumentError("D1 authority manifest record size is invalid"))
        record["sha256"] isa AbstractString &&
            occursin(SHA256_PATTERN, record["sha256"]) ||
            throw(ArgumentError("D1 authority manifest record hash is invalid"))
    end
    return canonical_manifest_paths(getindex.(records, "relative_path"))
end

function verify_measurement_authority_manifest(
    path,
    root,
    expected_paths;
    kind,
    repository_root_authority,
)
    required_manifest_file(dirname(path), basename(path))
    table = TOML.parsefile(path)
    Set(keys(table)) == MANIFEST_KEYS ||
        throw(ArgumentError("D1 authority manifest fields differ"))
    get(table, "schema_version", nothing) == 1 ||
        throw(ArgumentError("D1 authority manifest schema differs"))
    get(table, "kind", nothing) == kind ||
        throw(ArgumentError("D1 authority manifest kind differs"))
    get(table, "status", nothing) == "sealed" ||
        throw(ArgumentError("D1 authority manifest status differs"))
    repository_root_authority isa AbstractString &&
        occursin(GIT_COMMIT_PATTERN, repository_root_authority) ||
        throw(ArgumentError("D1 repository root authority is invalid"))
    get(table, "repository_root_authority", nothing) ==
        repository_root_authority ||
        throw(ArgumentError("D1 repository root authority differs"))
    tree_sha256 = get(table, "tree_sha256", nothing)
    tree_sha256 isa AbstractString && occursin(SHA256_PATTERN, tree_sha256) ||
        throw(ArgumentError("D1 authority tree hash is invalid"))
    expected = canonical_manifest_paths(expected_paths)
    records = get(table, "file", nothing)
    record_paths = verified_record_paths(records)
    get(table, "file_count", nothing) == length(expected) == length(records) ||
        throw(ArgumentError("D1 authority manifest file count differs"))
    record_paths == expected ||
        throw(ArgumentError("D1 authority manifest path inventory differs"))
    records == authority_records(root, expected) ||
        throw(ArgumentError("D1 authority manifest file identity differs"))
    tree_sha256 == authority_tree_sha256(records) ||
        throw(ArgumentError("D1 authority tree hash differs"))
    return (;
        path = abspath(path),
        sha256 = sha256sum(path),
        tree_sha256,
        file_count = length(records),
    )
end

function write_measurement_authority_manifests(
    pipeline_path,
    classic_path,
    bundle_root,
    repository_root,
)
    resolved_repository_root = required_manifest_directory(
        repository_root,
        "repository root",
    )
    expected_bundle_root = joinpath(
        resolved_repository_root,
        "test",
        "testbed_validation",
        "classic_reference_workspace",
        "stage_d1_trajectory_bundle",
    )
    required_manifest_directory(bundle_root, "pipeline root") ==
        realpath(expected_bundle_root) ||
        throw(ArgumentError("D1 pipeline root differs"))
    abspath(pipeline_path) != abspath(classic_path) ||
        throw(ArgumentError("D1 authority manifest outputs must differ"))
    all(path -> !ispath(path), (pipeline_path, classic_path)) ||
        throw(ArgumentError("D1 authority manifest output already exists"))
    repository_root_authority = strip(
        command_output(`git -C $resolved_repository_root rev-parse HEAD`),
    )
    pipeline = authority_manifest(
        resolved_repository_root,
        PIPELINE_PATHS;
        kind = PIPELINE_MANIFEST_KIND,
        repository_root_authority,
    )
    classic = authority_manifest(
        resolved_repository_root,
        CLASSIC_MODEL_PATHS;
        kind = CLASSIC_MODEL_MANIFEST_KIND,
        repository_root_authority,
    )
    pipeline_temporary = nothing
    classic_temporary = nothing
    pipeline_published = false
    classic_published = false
    try
        pipeline_temporary = prepare_manifest(pipeline_path, pipeline)
        classic_temporary = prepare_manifest(classic_path, classic)
        publish_prepared_manifest(pipeline_temporary, pipeline_path)
        pipeline_temporary = nothing
        pipeline_published = true
        publish_prepared_manifest(classic_temporary, classic_path)
        classic_temporary = nothing
        classic_published = true
        verified_pipeline = verify_measurement_authority_manifest(
            pipeline_path,
            resolved_repository_root,
            PIPELINE_PATHS;
            kind = PIPELINE_MANIFEST_KIND,
            repository_root_authority,
        )
        verified_classic = verify_measurement_authority_manifest(
            classic_path,
            resolved_repository_root,
            CLASSIC_MODEL_PATHS;
            kind = CLASSIC_MODEL_MANIFEST_KIND,
            repository_root_authority,
        )
        return (;
            pipeline = verified_pipeline,
            classic_model = verified_classic,
        )
    catch
        classic_published && ispath(classic_path) && rm(classic_path)
        pipeline_published && ispath(pipeline_path) && rm(pipeline_path)
        rethrow()
    finally
        pipeline_temporary !== nothing &&
            ispath(pipeline_temporary) &&
            rm(pipeline_temporary)
        classic_temporary !== nothing &&
            ispath(classic_temporary) &&
            rm(classic_temporary)
    end
end

function measurement_authorities(
    directory,
    bundle_root,
    schema_path,
    publication_receipt_path,
    pipeline_manifest_path,
    classic_manifest_path,
)
    repository_root = normpath(joinpath(directory, "..", "..", "..", ".."))
    bundle_manifest_path = joinpath(bundle_root, "manifest.toml")
    repository_root_authority = strip(
        command_output(`git -C $repository_root rev-parse HEAD`),
    )
    pipeline = verify_measurement_authority_manifest(
        pipeline_manifest_path,
        repository_root,
        PIPELINE_PATHS;
        kind = PIPELINE_MANIFEST_KIND,
        repository_root_authority,
    )
    classic = verify_measurement_authority_manifest(
        classic_manifest_path,
        repository_root,
        CLASSIC_MODEL_PATHS;
        kind = CLASSIC_MODEL_MANIFEST_KIND,
        repository_root_authority,
    )
    project_toml = required_manifest_file(repository_root, ".buildkite/Project.toml")
    manifest_toml = required_manifest_file(repository_root, ".buildkite/Manifest.toml")
    julia_path = realpath(Base.julia_cmd().exec[1])
    git_diff = command_output(`git -C $repository_root diff --binary HEAD`)
    git_status = command_output(
        `git -C $repository_root status --porcelain=v1 --untracked-files=all`,
    )
    return Dict{String, Any}(
        "bundle_manifest_sha256" => sha256sum(bundle_manifest_path),
        "evidence_seal_sha256" => begin
            manifest = TOML.parsefile(bundle_manifest_path)
            manifest["provenance"]["evidence_seal_sha256"]
        end,
        "trajectory_schema_sha256" => sha256sum(schema_path),
        "publication_receipt_sha256" => sha256sum(publication_receipt_path),
        "pipeline_manifest_sha256" => pipeline.sha256,
        "pipeline_tree_sha256" => pipeline.tree_sha256,
        "pipeline_file_count" => pipeline.file_count,
        "classic_model_manifest_sha256" => classic.sha256,
        "classic_model_tree_sha256" => classic.tree_sha256,
        "classic_model_file_count" => classic.file_count,
        "project_toml_sha256" => sha256sum(project_toml),
        "manifest_toml_sha256" => sha256sum(manifest_toml),
        "git_commit" => repository_root_authority,
        "git_dirty_diff_sha256" => sha256bytes(git_diff),
        "git_status_sha256" => sha256bytes(git_status),
        "julia_executable" => julia_path,
        "julia_executable_sha256" => sha256sum(julia_path),
        "julia_version" => string(VERSION),
    )
end

end
