module ClassicStageCTrajectoryGenerator

import SHA
import TOML

const ClassicTrajectoryBundle = Main.ClassicTrajectoryBundle
include(
    joinpath(@__DIR__, "..", "trajectory_bundle", "trajectory_generator.jl"),
)
const BaseGenerator = ClassicTrajectoryGenerator

export generate_stage_c_trajectory_bundle

file_sha256(path) = bytes2hex(open(SHA.sha256, path))

function load_snapshot_schema(path)
    schema = TOML.parsefile(path)
    get(schema, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unsupported Stage C snapshot schema"))
    get(schema, "contract_version", nothing) == "stage_c_v1" ||
        throw(ArgumentError("snapshot schema is not stage_c_v1"))
    length(get(schema, "field", Any[])) == 101 ||
        throw(ArgumentError("snapshot schema is not the 101-field contract"))
    return schema
end

function validate_event(event_root, snapshot_schema)
    expected =
        Dict(field["name"] => field for field in snapshot_schema["field"])
    entries = readdir(event_root)
    payload_names =
        Set(name[1:(end - 4)] for name in entries if endswith(name, ".bin"))
    shape_names =
        Set(name[1:(end - 6)] for name in entries if endswith(name, ".shape"))
    payload_names == Set(keys(expected)) ||
        throw(ArgumentError("raw Stage C event payload inventory differs"))
    shape_names == payload_names ||
        throw(ArgumentError("raw Stage C event shape inventory differs"))
    length(entries) == 2 * length(expected) ||
        throw(ArgumentError("raw Stage C event has unexpected entries"))
    return Dict(
        name => BaseGenerator.raw_field(event_root, field) for
        (name, field) in expected
    )
end

function recurrent_initial_state(fields)
    read(name) = BaseGenerator.read_raw(fields[name])
    return (
        read("pre.litrmass"),
        read("pre.soilcmas"),
        read("initial.moss_litter"),
        read("initial.upland_moss_soil_carbon"),
        read("initial.moss_biomass"),
        read("initial.peat_soil_carbon"),
        read("initial.peat_depth"),
        read("initial.soil_depth"),
    )
end

function recurrent_final_state(fields)
    read(name) = BaseGenerator.read_raw(fields[name])
    return (
        read("post.litrmass"),
        read("post.soilcmas"),
        read("intermediate.after_pool_update_moss_litter"),
        read("intermediate.after_pool_update_upland_moss_soil_carbon"),
        read("intermediate.after_moss_update_biomass"),
        read("intermediate.after_pool_update_peat_soil_carbon") .+
        read("audit.static_peat_reset_correction"),
        read("post.peat_depth"),
        read("post.soil_depth"),
    )
end

function write_little_endian(path, values)
    open(path, "w") do io
        for value in values
            if value isa Float64
                write(io, htol(reinterpret(UInt64, value)))
            elseif value isa Int32
                write(io, htol(reinterpret(UInt32, value)))
            else
                throw(ArgumentError("unsupported derived Stage C dtype"))
            end
        end
    end
end

function write_record(root, target_field, raw_fields, suffix, dimensions)
    name = target_field["name"]
    raw = get(raw_fields, name, nothing)
    derived =
        isnothing(raw) ? BaseGenerator.derived_field(name, raw_fields) : nothing
    isnothing(raw) &&
        isnothing(derived) &&
        throw(
            ArgumentError(
                "Stage C trajectory field $name has no source or derivation",
            ),
        )
    relative = joinpath("payloads", suffix, replace(name, "." => "_") * ".bin")
    path = joinpath(root, relative)
    mkpath(dirname(path))
    isnothing(raw) ? write_little_endian(path, derived) : cp(raw.payload, path)
    shape = [dimensions[dimension] for dimension in target_field["dimensions"]]
    return Dict(
        "name" => name,
        "section" => target_field["section"],
        "role" => target_field["role"],
        "units" => target_field["units"],
        "dtype" => target_field["dtype"],
        "dimensions" => target_field["dimensions"],
        "shape" => shape,
        "sampling" => target_field["sampling"],
        "application_phase" => target_field["application_phase"],
        "path" => relative,
        "bytes" => filesize(path),
        "sha256" => file_sha256(path),
    )
end

function copy_evidence!(temporary, capture_root, capture, paths)
    evidence_root = joinpath(temporary, "evidence")
    mkpath(evidence_root)
    copied = Dict{String, String}()
    for (label, source) in paths
        destination = joinpath(evidence_root, label * splitext(source)[2])
        cp(source, destination)
        copied[label] = relpath(destination, temporary)
    end
    return copied
end

"""
    generate_stage_c_trajectory_bundle(output_root, capture_root,
                                       trajectory_schema_path,
                                       snapshot_schema_path,
                                       time_index_path,
                                       capture_receipt_path)

Seal one Stage C raw capture into the 105-field portable bundle contract,
including exact carbon, peat-depth, and soil-depth recurrence and the four
derived audits. The outer CLASS driver supplies a fixed `initial.delzw` at
each transition; `post.delzw` remains a per-step Stage C reference result.
"""
function generate_stage_c_trajectory_bundle(
    output_root,
    capture_root,
    trajectory_schema_path,
    snapshot_schema_path,
    time_index_path,
    capture_receipt_path,
)
    ispath(output_root) &&
        throw(ArgumentError("Stage C trajectory bundle already exists"))
    trajectory_schema =
        ClassicTrajectoryBundle.load_bundle_schema(trajectory_schema_path)
    length(trajectory_schema["field"]) == 105 ||
        throw(ArgumentError("trajectory schema is not the 105-field contract"))
    snapshot_schema = load_snapshot_schema(snapshot_schema_path)
    receipt, capture = BaseGenerator.capture_provenance(
        capture_root,
        capture_receipt_path,
        snapshot_schema_path,
        time_index_path,
    )
    get(receipt, "contract_version", "stage_c_v1") == "stage_c_v1" ||
        throw(ArgumentError("capture receipt is not stage_c_v1"))
    site = get(receipt, "site", nothing)
    site isa AbstractString && occursin(BaseGenerator.SAFE_SITE, site) ||
        throw(ArgumentError("capture receipt has an invalid site"))
    event_count = get(receipt, "event_count", nothing)
    event_count isa Integer && event_count > 0 ||
        throw(ArgumentError("capture receipt has invalid event_count"))
    time_index, events = BaseGenerator.validate_time_index(
        capture_root,
        time_index_path,
        event_count,
        site,
    )
    BaseGenerator.validate_completion_ledger(
        capture_root,
        capture,
        time_index,
        events,
    )
    if get(receipt, "status", nothing) == "complete"
        get(time_index, "complete_seasonal_cycle", false) === true ||
            throw(ArgumentError("complete Stage C evidence lacks a season"))
        length(events) >= 365 || throw(
            ArgumentError("complete Stage C evidence is shorter than a year"),
        )
    end

    event_fields = Dict{String, Any}[]
    event_hashes = String[]
    previous_final = nothing
    first_static = nothing
    first_delzw = nothing
    for event in events
        root = joinpath(capture_root, event["path"])
        fields = validate_event(root, snapshot_schema)
        current_initial = recurrent_initial_state(fields)
        !isnothing(previous_final) &&
            current_initial != previous_final &&
            throw(ArgumentError("Stage C recurrent state is discontinuous"))
        previous_final = recurrent_final_state(fields)
        current_delzw = BaseGenerator.read_raw(fields["initial.delzw"])
        if isnothing(first_delzw)
            first_delzw = current_delzw
        elseif current_delzw != first_delzw
            throw(
                ArgumentError(
                    "outer CLASS initial.delzw changes within capture",
                ),
            )
        end
        static_names = sort!(
            filter(name -> startswith(name, "static."), collect(keys(fields))),
        )
        static_values =
            map(name -> BaseGenerator.read_raw(fields[name]), static_names)
        if isnothing(first_static)
            first_static = static_values
        elseif static_values != first_static
            throw(ArgumentError("Stage C parameters change within capture"))
        end
        push!(event_fields, fields)
        push!(event_hashes, BaseGenerator.raw_event_sha256(fields))
    end

    parent = dirname(abspath(output_root))
    mkpath(parent)
    temporary = mktempdir(parent; prefix = ".classic-stage-c-trajectory-")
    try
        fixed_expected = filter(
            field -> field["section"] in ("static_data", "initial_state"),
            trajectory_schema["field"],
        )
        fixed_records = [
            write_record(
                temporary,
                field,
                first(event_fields),
                "fixed",
                trajectory_schema["dimensions"],
            ) for field in fixed_expected
        ]
        step_expected = filter(
            field -> field["section"] in
            ("drivers", "reference_state", "audit_diagnostics"),
            trajectory_schema["field"],
        )
        steps = Dict{String, Any}[]
        for (position, event) in enumerate(events)
            records = [
                write_record(
                    temporary,
                    field,
                    event_fields[position],
                    "step_$(lpad(position, 8, '0'))",
                    trajectory_schema["dimensions"],
                ) for field in step_expected
            ]
            push!(
                steps,
                Dict(
                    "index" => position,
                    "time_start" => event["time_start"],
                    "time_end" => event["time_end"],
                    "duration_days" => event["duration_days"],
                    "raw_event_sha256" => event_hashes[position],
                    "field" => records,
                ),
            )
        end

        sealed_index_path =
            joinpath(temporary, "evidence", "sealed_event_index.toml")
        mkpath(dirname(sealed_index_path))
        write_toml = (path, table) -> open(path, "w") do io
            TOML.print(io, table; sorted = true)
        end
        write_toml(
            sealed_index_path,
            Dict(
                "schema_version" => 1,
                "contract_version" => "stage_c_v1",
                "site" => site,
                "event" => [
                    Dict(
                        "index" => position,
                        "path" => events[position]["path"],
                        "time_start" => events[position]["time_start"],
                        "time_end" => events[position]["time_end"],
                        "raw_event_sha256" => event_hashes[position],
                    ) for position in eachindex(events)
                ],
            ),
        )
        evidence_paths = (
            "capture_receipt" => capture_receipt_path,
            "snapshot_index" => time_index_path,
            "completion_ledger" =>
                joinpath(capture_root, capture["completion_ledger_path"]),
            "execution_receipt" =>
                joinpath(capture_root, capture["execution_receipt_path"]),
            "nonperturbation_receipt" => joinpath(
                capture_root,
                capture["nonperturbation_receipt_path"],
            ),
            "netcdf_time_receipt" =>
                joinpath(capture_root, capture["netcdf_time_receipt_path"]),
        )
        copied =
            copy_evidence!(temporary, capture_root, capture, evidence_paths)
        status = get(receipt, "status", "incomplete")
        evidence = Dict(
            "status" => status,
            "source" => "issue_108_stage_c_call_snapshots",
            "snapshot_count" => event_count,
            "contiguous" => true,
            "complete_seasonal_cycle" =>
                get(time_index, "complete_seasonal_cycle", false),
            "replay_result" => "not_run",
            "recurrent_state_replacement" => false,
            "permeable_layer_thickness_source" => "outer_class_fixed_boundary",
            "nonperturbation_result" =>
                status == "complete" ? "pass" : status,
            "instrumentation_receipt_path" => copied["capture_receipt"],
            "instrumentation_receipt_sha256" =>
                file_sha256(capture_receipt_path),
            "nonperturbation_receipt_path" =>
                copied["nonperturbation_receipt"],
            "nonperturbation_receipt_sha256" => file_sha256(
                joinpath(capture_root, capture["nonperturbation_receipt_path"]),
            ),
            "snapshot_index_path" => copied["snapshot_index"],
            "snapshot_index_sha256" => file_sha256(time_index_path),
            "sealed_event_index_path" =>
                relpath(sealed_index_path, temporary),
            "sealed_event_index_sha256" => file_sha256(sealed_index_path),
            "completion_ledger_path" => copied["completion_ledger"],
            "completion_ledger_sha256" => file_sha256(
                joinpath(capture_root, capture["completion_ledger_path"]),
            ),
            "execution_receipt_path" => copied["execution_receipt"],
            "execution_receipt_sha256" => file_sha256(
                joinpath(capture_root, capture["execution_receipt_path"]),
            ),
            "netcdf_time_receipt_path" => copied["netcdf_time_receipt"],
            "netcdf_time_receipt_sha256" => file_sha256(
                joinpath(capture_root, capture["netcdf_time_receipt_path"]),
            ),
        )
        provenance = Dict(
            key => capture[key] for key in (
                "source_archive_sha256",
                "source_tree_sha256",
                "source_commit",
                "executable_sha256",
                "parameter_namelist_sha256",
                "job_options_sha256",
                "initial_condition_sha256",
                "instrumentation_patch_sha256",
                "snapshot_schema_sha256",
                "time_index_sha256",
                "completion_ledger_sha256",
            )
        )
        provenance["schema_sha256"] = file_sha256(trajectory_schema_path)
        provenance["capture_receipt_sha256"] = file_sha256(capture_receipt_path)
        manifest = Dict(
            "schema_version" => 1,
            "contract_version" => "stage_c_v1",
            "storage_order" => trajectory_schema["storage_order"],
            "endianness" => trajectory_schema["endianness"],
            "trajectory" => Dict(
                "site" => site,
                "calendar" => time_index["calendar"],
                "time_standard" => time_index["time_standard"],
                "timestamp_format" => "ISO-8601",
                "evidence_status" => status,
            ),
            "provenance" => provenance,
            "dimensions" => trajectory_schema["dimensions"],
            "evidence" => evidence,
            "field" => fixed_records,
            "step" => steps,
        )
        write_toml(joinpath(temporary, "manifest.toml"), manifest)
        report = ClassicTrajectoryBundle.validate_bundle(
            temporary,
            trajectory_schema_path,
        )
        report.ok || throw(
            ArgumentError(
                "generated Stage C bundle is invalid: $(join(report.issues, "; "))",
            ),
        )
        mv(temporary, output_root)
    catch
        ispath(temporary) && rm(temporary; recursive = true)
        rethrow()
    end
    return output_root
end

end
