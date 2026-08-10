module StageCCaptureEvidence

using Dates
import NCDatasets
import SHA
import TOML

include(joinpath(@__DIR__, "..", "de_hai", "compare_de_hai_output.jl"))
using .DEHaiOutputComparison: compare_de_hai_directories

export finalize_capture_evidence!, validate_raw_capture

const SHA256_PATTERN = r"^[0-9a-f]{64}$"
const SOURCE_COMMIT_PATTERN = r"^[0-9a-f]{40}$"
const EXACT_CRITERIA = "exact values, coordinates, masks, dimensions, types, and units"

file_sha256(path) = bytes2hex(open(SHA.sha256, path))

function valid_sha256(value)
    return value isa AbstractString && occursin(SHA256_PATTERN, value)
end

function required_file(path, label)
    isfile(path) || throw(ArgumentError("missing $label: $path"))
    islink(path) && throw(ArgumentError("$label must not be a symlink"))
    return realpath(path)
end

function write_toml(path, table)
    ispath(path) && throw(ArgumentError("refusing to overwrite $path"))
    mkpath(dirname(path))
    open(path, "w") do io
        TOML.print(io, table; sorted = true)
    end
    return path
end

function validate_event(directory, fields, index)
    isdir(directory) ||
        throw(ArgumentError("Stage C event $index directory is missing"))
    entries = readdir(directory)
    expected_entries = Set(
        suffix * extension for suffix in keys(fields) for
        extension in (".bin", ".shape")
    )
    Set(entries) == expected_entries ||
        throw(ArgumentError("Stage C event $index field inventory differs"))
    all(
        isfile(joinpath(directory, name)) && !islink(joinpath(directory, name))
        for name in entries
    ) || throw(ArgumentError("Stage C event $index contains unsafe payloads"))
    for (name, field) in fields
        shape =
            parse.(
                Int,
                split(
                    strip(read(joinpath(directory, name * ".shape"), String)),
                ),
            )
        shape == field["shape"] ||
            throw(ArgumentError("Stage C event $index $name shape differs"))
        bytes_per_value =
            field["dtype"] == "int32" ? 4 : field["dtype"] == "float64" ? 8 : 0
        bytes_per_value > 0 ||
            throw(ArgumentError("unsupported Stage C dtype for $name"))
        filesize(joinpath(directory, name * ".bin")) ==
        prod(shape) * bytes_per_value || throw(
            ArgumentError("Stage C event $index $name byte count differs"),
        )
    end
    return nothing
end

"""
    validate_raw_capture(raw_root, schema_path, event_count)

Validate the append-only daily ledger and the exact 101-field payload, shape,
dtype, and byte inventory for every Stage C event.
"""
function validate_raw_capture(raw_root, schema_path, event_count)
    event_count isa Integer && event_count > 0 ||
        throw(ArgumentError("event_count must be positive"))
    schema = TOML.parsefile(required_file(schema_path, "Stage C schema"))
    get(schema, "contract_version", nothing) == "stage_c_v1" ||
        throw(ArgumentError("snapshot schema is not stage_c_v1"))
    schema_fields = get(schema, "field", Any[])
    length(schema_fields) == 101 ||
        throw(ArgumentError("snapshot schema is not the 101-field contract"))
    fields = Dict(field["name"] => field for field in schema_fields)
    length(fields) == 101 ||
        throw(ArgumentError("snapshot schema field names are not unique"))
    daily = joinpath(raw_root, "daily")
    ledger_path = required_file(
        joinpath(daily, "event_ledger.raw"),
        "Stage C event ledger",
    )
    lines = filter(!isempty, strip.(readlines(ledger_path)))
    length(lines) == event_count + 2 ||
        throw(ArgumentError("Stage C ledger length differs"))
    first(lines) ==
    "schema_version=1 capture_mode=all_daily max_events=$event_count" ||
        throw(ArgumentError("Stage C ledger header differs"))
    last(lines) ==
    "capture_complete events=$event_count max_events=$event_count" ||
        throw(ArgumentError("Stage C ledger footer differs"))
    for index in 1:event_count
        columns = split(lines[index + 1])
        length(columns) == 3 ||
            throw(ArgumentError("Stage C ledger row $index is malformed"))
        parse(Int, columns[1]) == index ||
            throw(ArgumentError("Stage C ledger ordinals are not contiguous"))
        parse(Int, columns[2])
        relative = "daily/event_$(lpad(index, 8, '0')).raw"
        columns[3] == relative ||
            throw(ArgumentError("Stage C ledger path $index differs"))
        validate_event(joinpath(raw_root, relative), fields, index)
    end
    return (; ledger_path, event_count, field_count = length(fields))
end

function netcdf_files(root)
    return sort!([
        relpath(joinpath(directory, name), root) for
        (directory, _, names) in walkdir(root) for
        name in names if endswith(lowercase(name), ".nc")
    ])
end

function write_manifest(path, root)
    files = netcdf_files(root)
    open(path, "w") do io
        for relative in files
            println(io, file_sha256(joinpath(root, relative)), "  ", relative)
        end
    end
    return files
end

function compare_outputs!(
    site,
    oracle_netcdf_root,
    candidate_netcdf_root,
    evidence_root,
    oracle_receipt_path,
)
    oracle_manifest = joinpath(evidence_root, "oracle_outputs.sha256")
    candidate_manifest = joinpath(evidence_root, "candidate_outputs.sha256")
    oracle_files = write_manifest(oracle_manifest, oracle_netcdf_root)
    candidate_files = write_manifest(candidate_manifest, candidate_netcdf_root)
    length(oracle_files) == 57 ||
        throw(ArgumentError("$site oracle inventory is not 57 NetCDF files"))
    candidate_files == oracle_files ||
        throw(ArgumentError("$site instrumented NetCDF inventory differs"))
    report =
        compare_de_hai_directories(oracle_netcdf_root, candidate_netcdf_root)
    report.ok ||
        throw(ArgumentError("$site non-perturbation comparison failed"))
    daily = filter(
        comparison -> endswith(comparison.filename, "_daily.nc"),
        report.file_comparisons,
    )
    record_counts =
        unique(comparison.overlap.record_count for comparison in daily)
    length(record_counts) == 1 ||
        throw(ArgumentError("$site daily output record counts differ"))
    receipt_path = joinpath(evidence_root, "nonperturbation_receipt.toml")
    write_toml(
        receipt_path,
        Dict(
            "schema_version" => 1,
            "site" => site,
            "status" => "pass",
            "result" => "pass",
            "reference_kind" => "fresh_local_fortran",
            "candidate_kind" => "instrumented_stage_c_v1",
            "synthetic_data_used" => false,
            "criteria" => EXACT_CRITERIA,
            "compared_files" => 57,
            "failed_files" => 0,
            "record_count_per_daily_file" => only(record_counts),
            "oracle_output_manifest_sha256" => file_sha256(oracle_manifest),
            "candidate_output_manifest_sha256" =>
                file_sha256(candidate_manifest),
            "oracle_receipt_sha256" => file_sha256(oracle_receipt_path),
        ),
    )
    return receipt_path
end

function time_evidence!(
    site,
    raw_root,
    candidate_netcdf_root,
    oracle_netcdf_root,
    event_count,
    ledger_path,
    evidence_root,
)
    candidate_path = required_file(
        joinpath(candidate_netcdf_root, "tsl_daily.nc"),
        "candidate daily time source",
    )
    oracle_path = required_file(
        joinpath(oracle_netcdf_root, "tsl_daily.nc"),
        "oracle daily time source",
    )
    candidate_times, calendar, units =
        NCDatasets.NCDataset(candidate_path) do ds
            time = ds["time"]
            (
                collect(DateTime.(time[:])),
                String(time.attrib["calendar"]),
                String(time.attrib["units"]),
            )
        end
    oracle_times, oracle_calendar, oracle_units =
        NCDatasets.NCDataset(oracle_path) do ds
            time = ds["time"]
            (
                collect(DateTime.(time[:])),
                String(time.attrib["calendar"]),
                String(time.attrib["units"]),
            )
        end
    candidate_times == oracle_times ||
        throw(ArgumentError("$site candidate and oracle times differ"))
    (calendar, units) == (oracle_calendar, oracle_units) ||
        throw(ArgumentError("$site candidate and oracle time metadata differ"))
    calendar == "standard" ||
        throw(ArgumentError("$site source calendar is not standard"))
    captured = candidate_times[1:event_count]
    capture_year = year(first(captured))
    event_count == daysinyear(capture_year) ||
        throw(ArgumentError("$site capture is not one calendar year"))
    first(captured) == DateTime(capture_year, 1, 1) ||
        throw(ArgumentError("$site capture does not start January 1"))
    last(captured) + Day(1) == DateTime(capture_year + 1, 1, 1) ||
        throw(ArgumentError("$site capture does not end at next January 1"))
    all(
        captured[index] - captured[index - 1] == Day(1) for
        index in 2:event_count
    ) || throw(ArgumentError("$site capture chronology is not contiguous"))
    lines = filter(!isempty, strip.(readlines(ledger_path)))
    rows = lines[2:(end - 1)]
    receipt_path = joinpath(evidence_root, "netcdf_daily_time_receipt.toml")
    write_toml(
        receipt_path,
        Dict(
            "schema_version" => 1,
            "status" => "pass",
            "site" => site,
            "netcdf_file" => basename(candidate_path),
            "netcdf_file_sha256" => file_sha256(candidate_path),
            "oracle_netcdf_file_sha256" => file_sha256(oracle_path),
            "coordinate_count" => length(candidate_times),
            "captured_event_count" => event_count,
            "capture_year" => capture_year,
            "captured_first_start" => string(first(captured)),
            "captured_last_start" => string(last(captured)),
            "captured_next_year_start" => string(last(captured) + Day(1)),
            "source_calendar" => calendar,
            "normalized_calendar" => "proleptic_gregorian",
            "time_units" => units,
            "gap_free_daily" => true,
        ),
    )
    index_path = joinpath(raw_root, "daily_time_index.toml")
    write_toml(
        index_path,
        Dict(
            "schema_version" => 1,
            "site" => site,
            "source" => "netcdf_daily_time",
            "source_calendar" => calendar,
            "normalized_calendar" => "proleptic_gregorian",
            "calendar" => "proleptic_gregorian",
            "time_standard" => "UTC",
            "complete_seasonal_cycle" => true,
            "completion_ledger_sha256" => file_sha256(ledger_path),
            "netcdf_time_receipt_sha256" => file_sha256(receipt_path),
            "event" => [
                begin
                    columns = split(rows[index])
                    Dict(
                        "index" => index,
                        "iday" => parse(Int, columns[2]),
                        "path" => columns[3],
                        "time_start" => string(captured[index]),
                        "time_end" => string(captured[index] + Day(1)),
                        "duration_days" => 1.0,
                    )
                end for index in 1:event_count
            ],
        ),
    )
    return (; index_path, receipt_path, capture_year)
end

function parse_run_end_year(path)
    text = join(
        (first(split(line, '!'; limit = 2)) for line in eachline(path)),
        "\n",
    )
    matches = collect(eachmatch(r"(?im)\brunEndYear\s*=\s*(\d+)", text))
    length(matches) == 1 ||
        throw(ArgumentError("job options must assign runEndYear once"))
    return parse(Int, only(matches).captures[1])
end

function validate_run_log(path, run_end_year)
    lines = filter(!isempty, strip.(readlines(required_file(path, "run log"))))
    isempty(lines) && throw(ArgumentError("run log is empty"))
    pattern = Regex(
        "done:\\s*met year\\s*=\\s*$run_end_year\\s+runyr\\s*=\\s*$run_end_year",
        "i",
    )
    occursin(pattern, last(lines)) ||
        throw(ArgumentError("run log lacks its final completion marker"))
    return nothing
end

"""
    finalize_capture_evidence!(site, raw_root, candidate_netcdf_root,
                               oracle_netcdf_root; kwargs...)

Validate and seal one fresh Stage C all-daily capture without changing raw
payloads or model output.
"""
function finalize_capture_evidence!(
    site,
    raw_root,
    candidate_netcdf_root,
    oracle_netcdf_root;
    event_count,
    schema_path,
    source_archive_sha256,
    source_tree_sha256,
    source_commit,
    patch_path,
    executable_path,
    parameters_path,
    job_options_path,
    initialization_path,
    oracle_receipt_path,
    run_log_path,
    build_log_path,
)
    all(valid_sha256, (source_archive_sha256, source_tree_sha256)) ||
        throw(ArgumentError("source hashes are invalid"))
    source_commit isa AbstractString &&
        occursin(SOURCE_COMMIT_PATTERN, source_commit) ||
        throw(ArgumentError("source commit is invalid"))
    for (path, label) in (
        (patch_path, "instrumentation patch"),
        (executable_path, "instrumented executable"),
        (parameters_path, "parameter namelist"),
        (job_options_path, "job options"),
        (initialization_path, "initialization"),
        (oracle_receipt_path, "oracle receipt"),
        (build_log_path, "build log"),
    )
        required_file(path, label)
    end
    validate_run_log(run_log_path, parse_run_end_year(job_options_path))
    raw = validate_raw_capture(raw_root, schema_path, event_count)
    evidence_root = joinpath(raw_root, "trajectory_evidence_v1")
    ispath(evidence_root) &&
        throw(ArgumentError("Stage C trajectory evidence already exists"))
    mkpath(evidence_root)
    comparison_path = compare_outputs!(
        site,
        oracle_netcdf_root,
        candidate_netcdf_root,
        evidence_root,
        oracle_receipt_path,
    )
    time = time_evidence!(
        site,
        raw_root,
        candidate_netcdf_root,
        oracle_netcdf_root,
        event_count,
        raw.ledger_path,
        evidence_root,
    )
    execution_path = joinpath(evidence_root, "execution_receipt.toml")
    write_toml(
        execution_path,
        Dict(
            "schema_version" => 1,
            "contract_version" => "stage_c_v1",
            "status" => "pass",
            "site" => site,
            "event_count" => event_count,
            "source_commit" => source_commit,
            "instrumentation_patch_sha256" => file_sha256(patch_path),
            "instrumented_executable_sha256" => file_sha256(executable_path),
            "snapshot_schema_sha256" => file_sha256(schema_path),
            "parameter_namelist_sha256" => file_sha256(parameters_path),
            "job_options_sha256" => file_sha256(job_options_path),
            "initial_condition_sha256" => file_sha256(initialization_path),
            "oracle_receipt_sha256" => file_sha256(oracle_receipt_path),
            "run_log_sha256" => file_sha256(run_log_path),
            "build_log_sha256" => file_sha256(build_log_path),
            "completion_ledger_sha256" => file_sha256(raw.ledger_path),
        ),
    )
    capture_path = joinpath(raw_root, "capture_receipt.toml")
    provenance = Dict(
        "source_archive_sha256" => source_archive_sha256,
        "source_tree_sha256" => source_tree_sha256,
        "source_commit" => source_commit,
        "executable_sha256" => file_sha256(executable_path),
        "parameter_namelist_sha256" => file_sha256(parameters_path),
        "job_options_sha256" => file_sha256(job_options_path),
        "initial_condition_sha256" => file_sha256(initialization_path),
        "instrumentation_patch_sha256" => file_sha256(patch_path),
        "snapshot_schema_sha256" => file_sha256(schema_path),
        "time_index_sha256" => file_sha256(time.index_path),
        "completion_ledger_path" => relpath(raw.ledger_path, raw_root),
        "completion_ledger_sha256" => file_sha256(raw.ledger_path),
        "execution_receipt_path" => relpath(execution_path, raw_root),
        "execution_receipt_sha256" => file_sha256(execution_path),
        "nonperturbation_receipt_path" =>
            relpath(comparison_path, raw_root),
        "nonperturbation_receipt_sha256" => file_sha256(comparison_path),
        "netcdf_time_receipt_path" => relpath(time.receipt_path, raw_root),
        "netcdf_time_receipt_sha256" => file_sha256(time.receipt_path),
    )
    write_toml(
        capture_path,
        Dict(
            "schema_version" => 1,
            "contract_version" => "stage_c_v1",
            "status" => "complete",
            "site" => site,
            "capture_mode" => "all_daily",
            "event_count" => event_count,
            "capture_year" => time.capture_year,
            "complete_seasonal_cycle" => true,
            "reference_kind" => "fresh_local_fortran",
            "oracle_contract" => "stage_c_v1",
            "synthetic_data_used" => false,
            "oracle_receipt_sha256" => file_sha256(oracle_receipt_path),
            "provenance" => provenance,
        ),
    )
    return (;
        capture_path,
        execution_path,
        comparison_path,
        time_index_path = time.index_path,
        netcdf_time_receipt_path = time.receipt_path,
    )
end

end
