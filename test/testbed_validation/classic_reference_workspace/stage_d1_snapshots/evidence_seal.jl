module StageD1EvidenceSeal

import SHA
import TOML

export record_d1_evidence_receipt, verify_d1_evidence_receipt

const RECEIPT_SCHEMA_VERSION = 1
const RECEIPT_KIND = "classic_stage_d1_raw_evidence_seal"

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

evidence_error(message) = error("invalid Stage D1 evidence seal: $message")

function file_record(path)
    isfile(path) || evidence_error("required file is missing: $path")
    islink(path) && evidence_error("required file is a symbolic link: $path")
    return Dict("path" => abspath(path), "sha256" => sha256sum(path))
end

function tree_record(root)
    isdir(root) || evidence_error("required directory is missing: $root")
    islink(root) && evidence_error("evidence root is a symbolic link: $root")
    paths = String[]
    for (directory, directories, files) in
        walkdir(root; follow_symlinks = false)
        any(name -> islink(joinpath(directory, name)), directories) &&
            evidence_error("evidence tree contains a symbolic link")
        for name in files
            path = joinpath(directory, name)
            islink(path) &&
                evidence_error("evidence tree contains a symbolic link")
            isfile(path) ||
                evidence_error("evidence tree contains a non-file entry")
            push!(paths, replace(relpath(path, root), '\\' => '/'))
        end
    end
    sort!(paths)
    digest_input = IOBuffer()
    for relative in paths
        path = joinpath(root, split(relative, '/')...)
        print(
            digest_input,
            relative,
            '\0',
            filesize(path),
            '\0',
            sha256sum(path),
            '\n',
        )
    end
    return Dict(
        "path" => abspath(root),
        "file_count" => length(paths),
        "inventory" => paths,
        "sha256" => bytes2hex(SHA.sha256(take!(digest_input))),
    )
end

function checked_instrumentation(path, expected_fields, source_commit)
    receipt = TOML.parsefile(path)
    get(receipt, "contract_version", nothing) == "stage_d1_v1" ||
        evidence_error("instrumentation contract version differs")
    get(receipt, "field_count", nothing) == expected_fields ||
        evidence_error("instrumentation field count differs")
    get(receipt, "source_commit", nothing) == source_commit ||
        evidence_error("instrumentation source commit differs")
    for key in ("driver_patch_sha256", "n_processes_patch_sha256")
        length(get(receipt, key, "")) == 64 ||
            evidence_error("instrumentation receipt lacks $key")
    end
    return receipt
end

function checked_comparison(path, expected_outputs)
    report = read(path, String)
    occursin(": FAIL", report) &&
        evidence_error("nonperturbation report failed")
    inventory = "NetCDF inventory: reference=$expected_outputs candidate=$expected_outputs modeled_reference=$expected_outputs modeled_candidate=$expected_outputs compared=$expected_outputs"
    occursin(inventory, report) ||
        evidence_error("nonperturbation inventory differs")
    pass_count =
        count(line -> occursin(": PASS variable=", line), split(report, '\n'))
    pass_count == expected_outputs || evidence_error(
        "nonperturbation report contains $pass_count passing outputs; expected $expected_outputs",
    )
    return nothing
end

function raw_validator()
    isdefined(Main, :StageD1RawEvidenceValidator) ||
        evidence_error("StageD1RawEvidenceValidator is not loaded")
    return Main.StageD1RawEvidenceValidator
end

function checked_matching_files(first_path, second_path, label)
    first = file_record(first_path)
    second = file_record(second_path)
    first["sha256"] == second["sha256"] || evidence_error(
        "$label differs between pristine and instrumented sources",
    )
    return Dict(
        "sha256" => first["sha256"],
        "pristine_path" => first["path"],
        "instrumented_path" => second["path"],
    )
end

function shared_input_record(pristine_root, instrumented_root, relative)
    return checked_matching_files(
        joinpath(pristine_root, relative),
        joinpath(instrumented_root, relative),
        "run input $relative",
    )
end

function run_record(
    root,
    executable,
    make_clean_log,
    make_log,
    expected_outputs,
)
    output = tree_record(joinpath(root, "outputFiles", "DE-Hai", "netCDF"))
    output["file_count"] == expected_outputs || evidence_error(
        "$(basename(root)) has $(output["file_count"]) outputs; expected $expected_outputs",
    )
    return Dict(
        "run_id" => basename(abspath(root)),
        "output_path" => output["path"],
        "output_file_count" => output["file_count"],
        "output_inventory" => output["inventory"],
        "output_tree_sha256" => output["sha256"],
        "executable" => file_record(executable),
        "make_clean_log" => file_record(make_clean_log),
        "make_log" => file_record(make_log),
        "run_log" => file_record(joinpath(root, "run.log")),
        "final_restart" => file_record(joinpath(root, "DE-Hai", "rsfile.nc")),
    )
end

function checked_patch(path, expected_sha256, label)
    record = file_record(path)
    record["sha256"] == expected_sha256 ||
        evidence_error("$label hash differs from instrumentation receipt")
    return record
end

function container_record(container_image_path, container_authority_path)
    if !isnothing(container_image_path)
        return Dict(
            "kind" => "image",
            "image" => file_record(container_image_path),
        )
    end
    isnothing(container_authority_path) &&
        return Dict("kind" => "not_available")
    return Dict(
        "kind" => "checked_authority",
        "authority" => file_record(container_authority_path),
    )
end

function write_receipt(destination, receipt)
    ispath(destination) && error("Stage D1 evidence receipt already exists")
    parent = dirname(abspath(destination))
    mkpath(parent)
    temporary, io = mktemp(parent)
    try
        TOML.print(io, receipt; sorted = true)
        close(io)
        mv(temporary, destination)
    catch
        isopen(io) && close(io)
        ispath(temporary) && rm(temporary)
        rethrow()
    end
    return receipt
end

"""
    record_d1_evidence_receipt(destination; kwargs...)

Validate and seal one accepted Stage D1 raw capture, its exact pristine
comparison, and the complete implementation and build authority chain.
"""
function record_d1_evidence_receipt(
    destination;
    capture_root,
    schema_path,
    instrumentation_receipt_path,
    driver_patch_path,
    n_processes_patch_path,
    correction_patch_path,
    pristine_source_path,
    instrumented_source_path,
    raw_validator_path,
    comparator_path,
    raw_validation_report_path,
    nonperturbation_report_path,
    pristine_root,
    instrumented_root,
    pristine_executable,
    instrumented_executable,
    pristine_make_clean_log_path,
    pristine_make_log_path,
    instrumented_make_clean_log_path,
    instrumented_make_log_path,
    container_image_path = nothing,
    container_authority_path = nothing,
    expected_events = 366,
    expected_fields = 332,
    expected_outputs = 91,
    source_commit,
    site = "DE-Hai",
    year = 2000,
)
    ispath(destination) && error("Stage D1 evidence receipt already exists")
    instrumentation = checked_instrumentation(
        instrumentation_receipt_path,
        expected_fields,
        source_commit,
    )
    checked_comparison(nonperturbation_report_path, expected_outputs)
    result = raw_validator().validate_d1_raw_evidence(
        capture_root,
        schema_path;
        expected_events,
        expected_fields,
    )
    capture = tree_record(capture_root)
    pristine = run_record(
        pristine_root,
        pristine_executable,
        pristine_make_clean_log_path,
        pristine_make_log_path,
        expected_outputs,
    )
    instrumented = run_record(
        instrumented_root,
        instrumented_executable,
        instrumented_make_clean_log_path,
        instrumented_make_log_path,
        expected_outputs,
    )
    pristine["output_inventory"] == instrumented["output_inventory"] ||
        evidence_error("pristine and instrumented output inventories differ")
    pristine["output_tree_sha256"] == instrumented["output_tree_sha256"] ||
        evidence_error("pristine and instrumented output trees differ")
    sources = checked_matching_files(
        pristine_source_path,
        instrumented_source_path,
        "corrected ctemStateVars source",
    )
    inputs = Dict(
        "initialization" => shared_input_record(
            pristine_root,
            instrumented_root,
            joinpath("DE-Hai", "DE-Hai_init.nc"),
        ),
        "job_options" => shared_input_record(
            pristine_root,
            instrumented_root,
            joinpath("DE-Hai", "job_options_file.txt"),
        ),
        "model_parameters" => shared_input_record(
            pristine_root,
            instrumented_root,
            "model_params.nml",
        ),
    )
    receipt = Dict{String, Any}(
        "schema_version" => RECEIPT_SCHEMA_VERSION,
        "kind" => RECEIPT_KIND,
        "status" => "sealed",
        "contract_version" => "stage_d1_v1",
        "site" => site,
        "year" => year,
        "source_commit" => source_commit,
        "oracle_kind" => "fresh_local_fortran",
        "published_output_parity_claimed" => false,
        "field_count" => result.field_count,
        "event_count" => result.event_count,
        "capture_file_count" => capture["file_count"],
        "zero_word_count" => result.zero_word_count,
        "validation" => Dict(
            "capture_path" => capture["path"],
            "capture_tree_sha256" => capture["sha256"],
            "terminal_event_sha256" => result.terminal_sha256,
            "schema" => file_record(schema_path),
            "event_ledger" => file_record(
                joinpath(capture_root, "daily", "event_ledger.raw"),
            ),
            "raw_validator" => file_record(raw_validator_path),
            "raw_validation_report" =>
                file_record(raw_validation_report_path),
            "comparator" => file_record(comparator_path),
            "nonperturbation_result" => "pass",
            "nonperturbation_compared_file_count" => expected_outputs,
            "nonperturbation_report" =>
                file_record(nonperturbation_report_path),
        ),
        "implementation" => Dict(
            "correction_patch" => file_record(correction_patch_path),
            "corrected_ctem_state_vars" => sources,
        ),
        "instrumentation" => Dict(
            "receipt" => file_record(instrumentation_receipt_path),
            "driver_patch" => checked_patch(
                driver_patch_path,
                instrumentation["driver_patch_sha256"],
                "driver patch",
            ),
            "n_processes_patch" => checked_patch(
                n_processes_patch_path,
                instrumentation["n_processes_patch_sha256"],
                "n_processes patch",
            ),
        ),
        "container" => container_record(
            container_image_path,
            container_authority_path,
        ),
        "pristine" => pristine,
        "instrumented" => instrumented,
        "input" => inputs,
    )
    return write_receipt(destination, receipt)
end

function verify_file(record, label, issues)
    path = get(record, "path", "")
    if !isfile(path) || islink(path)
        push!(issues, "$label file is missing or linked")
    elseif get(record, "sha256", nothing) != sha256sum(path)
        push!(issues, "$label hash differs")
    end
end

function verify_matching(record, label, issues)
    expected = get(record, "sha256", nothing)
    for role in ("pristine", "instrumented")
        path = get(record, "$(role)_path", "")
        if !isfile(path) || islink(path)
            push!(issues, "$label $role file is missing or linked")
        elseif sha256sum(path) != expected
            push!(issues, "$label $role hash differs")
        end
    end
end

function verify_tree(path, expected_inventory, expected_hash, label, issues)
    record = try
        tree_record(path)
    catch error
        push!(issues, "$label is invalid: $(sprint(showerror, error))")
        return
    end
    record["inventory"] == expected_inventory ||
        push!(issues, "$label inventory differs")
    record["sha256"] == expected_hash || push!(issues, "$label hash differs")
end

function verify_run(run, role, issues)
    verify_tree(
        get(run, "output_path", ""),
        get(run, "output_inventory", String[]),
        get(run, "output_tree_sha256", nothing),
        "$role output tree",
        issues,
    )
    for (key, label) in (
        ("executable", "executable"),
        ("make_clean_log", "make-clean log"),
        ("make_log", "make log"),
        ("run_log", "run log"),
        ("final_restart", "final restart"),
    )
        haskey(run, key) ? verify_file(run[key], "$role $label", issues) :
        push!(issues, "receipt lacks $role $label")
    end
end

"""
    verify_d1_evidence_receipt(path)

Revalidate every file and tree bound by a Stage D1 evidence receipt without
modifying the evidence.
"""
function verify_d1_evidence_receipt(path)
    issues = String[]
    receipt = try
        TOML.parsefile(path)
    catch error
        return (;
            ok = false,
            issues = ["invalid receipt: $(sprint(showerror, error))"],
        )
    end
    get(receipt, "schema_version", nothing) == RECEIPT_SCHEMA_VERSION ||
        push!(issues, "receipt schema differs")
    get(receipt, "kind", nothing) == RECEIPT_KIND ||
        push!(issues, "receipt kind differs")
    get(receipt, "status", nothing) == "sealed" ||
        push!(issues, "receipt status differs")
    validation = get(receipt, "validation", Dict{String, Any}())
    capture_path = get(validation, "capture_path", "")
    capture = try
        tree_record(capture_path)
    catch error
        push!(issues, "capture tree is invalid: $(sprint(showerror, error))")
        nothing
    end
    if !isnothing(capture)
        capture["file_count"] == get(receipt, "capture_file_count", -1) ||
            push!(issues, "capture tree file count differs")
        capture["sha256"] == get(validation, "capture_tree_sha256", nothing) ||
            push!(issues, "capture tree hash differs")
    end
    for (key, label) in (
        ("schema", "schema"),
        ("event_ledger", "event ledger"),
        ("raw_validator", "raw validator"),
        ("raw_validation_report", "raw validation report"),
        ("comparator", "comparator"),
        ("nonperturbation_report", "nonperturbation report"),
    )
        haskey(validation, key) ? verify_file(validation[key], label, issues) :
        push!(issues, "receipt lacks $label")
    end
    implementation = get(receipt, "implementation", Dict{String, Any}())
    haskey(implementation, "correction_patch") ?
    verify_file(
        implementation["correction_patch"],
        "correction patch",
        issues,
    ) : push!(issues, "receipt lacks correction patch")
    haskey(implementation, "corrected_ctem_state_vars") ?
    verify_matching(
        implementation["corrected_ctem_state_vars"],
        "corrected ctemStateVars source",
        issues,
    ) : push!(issues, "receipt lacks corrected ctemStateVars sources")
    instrumentation = get(receipt, "instrumentation", Dict{String, Any}())
    for (key, label) in (
        ("receipt", "instrumentation receipt"),
        ("driver_patch", "driver patch"),
        ("n_processes_patch", "n_processes patch"),
    )
        haskey(instrumentation, key) ?
        verify_file(instrumentation[key], label, issues) :
        push!(issues, "receipt lacks $label")
    end
    pristine = get(receipt, "pristine", Dict{String, Any}())
    instrumented = get(receipt, "instrumented", Dict{String, Any}())
    verify_run(pristine, "pristine", issues)
    verify_run(instrumented, "instrumented", issues)
    get(pristine, "output_inventory", nothing) ==
    get(instrumented, "output_inventory", nothing) ||
        push!(issues, "pristine and instrumented output inventories differ")
    get(pristine, "output_tree_sha256", nothing) ==
    get(instrumented, "output_tree_sha256", nothing) ||
        push!(issues, "pristine and instrumented output trees differ")
    inputs = get(receipt, "input", Dict{String, Any}())
    for (key, label) in (
        ("initialization", "initialization"),
        ("job_options", "job options"),
        ("model_parameters", "model parameters"),
    )
        haskey(inputs, key) ? verify_matching(inputs[key], label, issues) :
        push!(issues, "receipt lacks $label")
    end
    container = get(receipt, "container", Dict{String, Any}())
    kind = get(container, "kind", nothing)
    kind == "image" &&
        verify_file(container["image"], "container image", issues)
    kind == "checked_authority" &&
        verify_file(container["authority"], "container authority", issues)
    kind in ("image", "checked_authority", "not_available") ||
        push!(issues, "container binding differs")
    if isempty(issues)
        try
            raw_validator().validate_d1_raw_evidence(
                capture_path,
                validation["schema"]["path"];
                expected_events = receipt["event_count"],
                expected_fields = receipt["field_count"],
                expected_terminal_sha256 = validation["terminal_event_sha256"],
            )
            checked_comparison(
                validation["nonperturbation_report"]["path"],
                validation["nonperturbation_compared_file_count"],
            )
        catch error
            push!(issues, sprint(showerror, error))
        end
    end
    return (; ok = isempty(issues), issues)
end

end
