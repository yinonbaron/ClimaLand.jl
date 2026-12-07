module ClassicStageD1TrajectoryBundleValidator

import SHA
import TOML

if !isdefined(Main, :ClassicTrajectoryBundle)
    Base.include(Main, joinpath(@__DIR__, "..", "trajectory_bundle", "trajectory_bundle.jl"))
end
if !isdefined(Main, :StageD1RawEvidenceValidator)
    Base.include(Main, joinpath(@__DIR__, "..", "stage_d1_snapshots", "raw_evidence_validator.jl"))
end
if !isdefined(Main, :StageD1EvidenceSeal)
    Base.include(Main, joinpath(@__DIR__, "..", "stage_d1_snapshots", "evidence_seal.jl"))
end

const Bundle = Main.ClassicTrajectoryBundle
const EvidenceSeal = Main.StageD1EvidenceSeal
const INTERCALL_NAME = "forcing.intercall_nlitr_nitrogen_delta"
const DERIVED_NAMES = Set((
    INTERCALL_NAME,
    "audit.litter_clamp_correction",
    "audit.soil_clamp_correction",
    "audit.turbation_litter_column_residual",
    "audit.turbation_soil_column_residual",
    "audit.ammonium_nitrogen_budget_residual",
    "audit.nitrate_nitrogen_budget_residual",
    "audit.plant_nitrogen_budget_residual",
    "audit.organic_nitrogen_budget_residual",
    "audit.coupled_nitrogen_budget_residual",
))

export direct_field_digest, validate_stage_d1_trajectory_bundle

sha256sum(path) = bytes2hex(open(SHA.sha256, path))

function direct_field_digest(records)
    input = IOBuffer()
    for record in records
        record["name"] in DERIVED_NAMES && continue
        println(input, record["name"], " ", record["sha256"])
    end
    return bytes2hex(SHA.sha256(take!(input)))
end

function checked_regular_file(root, relative, expected_sha256, issues, label)
    path = relative isa AbstractString ? Bundle.safe_payload_path(root, relative) : nothing
    if isnothing(path) || !isfile(path) || islink(path)
        push!(issues, "$label is missing, linked, or outside the bundle")
    elseif sha256sum(path) != expected_sha256
        push!(issues, "$label SHA-256 differs")
    end
    return path
end

function physical_payload_inventory(root, issues)
    payload_root = joinpath(root, "payloads")
    if !isdir(payload_root)
        push!(issues, "D1 payload directory is missing")
        return String[]
    end
    islink(payload_root) && push!(issues, "D1 payload directory is linked")
    paths = String[]
    for (directory, directories, files) in walkdir(payload_root; follow_symlinks = false)
        any(name -> islink(joinpath(directory, name)), directories) &&
            push!(issues, "D1 payload tree contains a linked directory")
        for file in files
            path = joinpath(directory, file)
            if !isfile(path) || islink(path)
                push!(issues, "D1 payload tree contains a non-regular file")
            else
                push!(paths, replace(relpath(path, root), '\\' => '/'))
            end
        end
    end
    return sort!(paths)
end

function raw_event_digest(capture_root, raw_schema, position)
    event_root = joinpath(
        capture_root,
        "daily",
        "event_$(lpad(position, 8, '0')).raw",
    )
    input = IOBuffer()
    for field in sort(raw_schema["field"]; by = field -> field["name"])
        name = field["name"]
        payload = joinpath(event_root, name * ".bin")
        shape_path = joinpath(event_root, name * ".shape")
        if !isfile(payload) || islink(payload) || !isfile(shape_path) || islink(shape_path)
            return nothing
        end
        shape = parse.(Int, split(strip(read(shape_path, String))))
        shape == field["shape"] || return nothing
        println(
            input,
            name,
            " ",
            sha256sum(payload),
            " ",
            join(shape, ","),
            " ",
            field["dtype"],
        )
    end
    return bytes2hex(SHA.sha256(take!(input)))
end

function raw_fixed_digest(capture_root, raw_schema, fixed)
    by_name = Dict(field["name"] => field for field in raw_schema["field"])
    event_root = joinpath(capture_root, "daily", "event_00000001.raw")
    input = IOBuffer()
    for record in fixed
        name = record["name"]
        name in DERIVED_NAMES && continue
        haskey(by_name, name) || return nothing
        payload = joinpath(event_root, name * ".bin")
        if !isfile(payload) || islink(payload)
            return nothing
        end
        println(input, name, " ", sha256sum(payload))
    end
    return bytes2hex(SHA.sha256(take!(input)))
end

function read_little_float64(path)
    bytes = read(path)
    length(bytes) % 8 == 0 || return nothing
    words = reinterpret(UInt64, bytes)
    return reinterpret(Float64, ltoh.(words))
end

function raw_nlitr(capture_root, position, prefix)
    path = joinpath(
        capture_root,
        "daily",
        "event_$(lpad(position, 8, '0')).raw",
        "$prefix.nlitr_nitrogen.bin",
    )
    return isfile(path) && !islink(path) ? read_little_float64(path) : nothing
end

function intercall_record(step)
    matches = filter(record -> record["name"] == INTERCALL_NAME, step["field"])
    return length(matches) == 1 ? only(matches) : nothing
end

bitwise_equal(first, second) =
    !isnothing(first) && !isnothing(second) &&
    length(first) == length(second) &&
    reinterpret(UInt64, first) == reinterpret(UInt64, second)

function validate_intercall_transfer!(
    issues,
    root,
    steps,
    capture_root,
    site,
    year,
    expected_events,
)
    for position in eachindex(steps)
        record = intercall_record(steps[position])
        if isnothing(record)
            push!(issues, "D1 inter-call transfer record is missing or duplicated")
            continue
        end
        path = Bundle.safe_payload_path(root, record["path"])
        actual = isnothing(path) ? nothing : read_little_float64(path)
        current = raw_nlitr(capture_root, position, "pre")
        prior = position == 1 ? nothing : raw_nlitr(capture_root, position - 1, "post")
        expected = position == 1 && !isnothing(current) ?
            zeros(Float64, length(current)) :
            isnothing(current) || isnothing(prior) ? nothing : current .- prior
        bitwise_equal(actual, expected) ||
            push!(issues, "D1 inter-call transfer differs from sealed raw evidence")
        if position > 1 && !isnothing(actual) && !isnothing(prior) && !isnothing(current)
            bitwise_equal(prior .+ actual, current) ||
                push!(issues, "D1 inter-call transfer does not reconstruct recurrent state")
        end
    end
    if expected_events == 366 && site == "DE-Hai" && year == 2000
        transfers = [
            begin
                record = intercall_record(step)
                isnothing(record) ? nothing :
                    read_little_float64(Bundle.safe_payload_path(root, record["path"]))
            end for step in steps
        ]
        (!isnothing(transfers[1]) && all(iszero, transfers[1]) && all(!signbit, transfers[1])) ||
            push!(issues, "accepted D1 event-1 inter-call transfer is not exact +0")
        (!isnothing(transfers[2]) && all(iszero, transfers[2])) ||
            push!(issues, "accepted D1 event-2 inter-call transfer is not zero")
        all(
            delta ->
                !isnothing(delta) && count(!iszero, delta) == 1 &&
                !iszero(delta[4]),
            transfers[3:end],
        ) || push!(issues, "accepted D1 inter-call transfer signature differs")
    end
    return nothing
end

function validate_stage_d1_trajectory_bundle(root, schema_path; expected_events = 366)
    generic = Bundle.validate_bundle(root, schema_path)
    generic.ok || return (; ok = false, issues = generic.issues, manifest = generic.manifest)
    issues = String[]
    manifest = generic.manifest
    schema = generic.schema
    get(manifest, "contract_version", nothing) == "stage_d1_v1" ||
        push!(issues, "D1 manifest contract differs")
    length(schema["field"]) == 342 || push!(issues, "D1 schema field count differs")
    fixed = manifest["field"]
    steps = manifest["step"]
    length(fixed) == 103 || push!(issues, "D1 fixed record count differs")
    length(steps) == expected_events || push!(issues, "D1 step count differs")
    all(step -> length(step["field"]) == 239, steps) ||
        push!(issues, "D1 per-step record count differs")
    referenced = String[
        record["path"] for record in
        Iterators.flatten((fixed, (step["field"] for step in steps)...))
    ]
    length(referenced) == 103 + 239 * expected_events ||
        push!(issues, "D1 total referenced payload count differs")
    length(unique(referenced)) == length(referenced) ||
        push!(issues, "D1 referenced payload paths are not unique")
    sort(referenced) == physical_payload_inventory(root, issues) ||
        push!(issues, "D1 physical payload inventory differs from manifest")

    evidence = get(manifest, "evidence", Dict{String,Any}())
    evidence_paths = Dict{String,Any}()
    for (path_key, hash_key, label) in (
        ("evidence_seal_path", "evidence_seal_sha256", "D1 evidence seal"),
        ("base_source_authority_path", "base_source_authority_sha256", "D1 base-source authority"),
        ("event_ledger_path", "event_ledger_sha256", "D1 event ledger"),
        ("sealed_event_index_path", "sealed_event_index_sha256", "D1 sealed event index"),
    )
        evidence_paths[path_key] = checked_regular_file(
            root,
            get(evidence, path_key, nothing),
            get(evidence, hash_key, nothing),
            issues,
            label,
        )
    end

    seal_path = get(evidence_paths, "evidence_seal_path", nothing)
    seal = nothing
    if !isnothing(seal_path) && isfile(seal_path)
        seal = TOML.parsefile(seal_path)
        verification = EvidenceSeal.verify_d1_evidence_receipt(seal_path)
        verification.ok || append!(
            issues,
            ["D1 copied evidence seal is invalid: $issue" for issue in verification.issues],
        )
        for key in ("oracle_kind", "published_output_parity_claimed")
            get(manifest, key, nothing) == get(seal, key, nothing) ||
                push!(issues, "D1 manifest $key differs from the sealed evidence")
            get(evidence, key, nothing) == get(seal, key, nothing) ||
                push!(issues, "D1 evidence $key differs from the sealed evidence")
        end
        get(seal, "event_count", nothing) == expected_events ||
            push!(issues, "D1 seal event count differs")
        trajectory = get(manifest, "trajectory", Dict{String,Any}())
        get(trajectory, "site", nothing) == get(seal, "site", nothing) ||
            push!(issues, "D1 trajectory site differs from the sealed evidence")
        get(trajectory, "year", nothing) == get(seal, "year", nothing) ||
            push!(issues, "D1 trajectory year differs from the sealed evidence")
    end
    get(manifest, "fixed_record_count", nothing) == 103 ||
        push!(issues, "D1 declared fixed record count differs")
    get(manifest, "per_step_record_count", nothing) == 239 ||
        push!(issues, "D1 declared per-step record count differs")
    get(manifest, "total_payload_count", nothing) == 103 + 239 * expected_events ||
        push!(issues, "D1 declared total payload count differs")

    index_path = get(evidence_paths, "sealed_event_index_path", nothing)
    if !isnothing(index_path) && isfile(index_path)
        index = TOML.parsefile(index_path)
        get(index, "schema_version", nothing) == 1 ||
            push!(issues, "D1 sealed event index schema differs")
        get(index, "contract_version", nothing) == "stage_d1_v1" ||
            push!(issues, "D1 sealed event index contract differs")
        if !isnothing(seal)
            get(index, "site", nothing) == get(seal, "site", nothing) ||
                push!(issues, "D1 sealed event-index site differs")
            get(index, "year", nothing) == get(seal, "year", nothing) ||
                push!(issues, "D1 sealed event-index year differs")
        end
        fixed_digest = direct_field_digest(fixed)
        get(index, "fixed_direct_field_sha256", nothing) == fixed_digest ||
            push!(issues, "D1 fixed direct-field digest differs")
        if !isnothing(seal)
            raw_schema = TOML.parsefile(seal["validation"]["schema"]["path"])
            capture_root = seal["validation"]["capture_path"]
            fixed_digest == raw_fixed_digest(capture_root, raw_schema, fixed) ||
                push!(issues, "D1 fixed records differ from sealed raw event 1")
        end
        events = get(index, "event", Any[])
        length(events) == expected_events || push!(issues, "D1 sealed event index count differs")
        if length(events) == length(steps)
            raw_schema = isnothing(seal) ? nothing :
                TOML.parsefile(seal["validation"]["schema"]["path"])
            capture_root = isnothing(seal) ? nothing :
                seal["validation"]["capture_path"]
            for position in eachindex(events)
                event = events[position]
                step = steps[position]
                get(event, "index", nothing) == position || push!(issues, "D1 sealed event ordinal differs")
                get(event, "iday", nothing) == position || push!(issues, "D1 sealed day-of-year differs")
                for key in ("time_start", "time_end", "raw_event_sha256")
                    get(event, key, nothing) == get(step, key, nothing) ||
                        push!(issues, "D1 sealed event $key differs")
                end
                get(event, "copied_direct_field_sha256", nothing) == direct_field_digest(step["field"]) ||
                    push!(issues, "D1 copied direct-field digest differs")
                if !isnothing(raw_schema)
                    get(event, "raw_event_sha256", nothing) ==
                    raw_event_digest(capture_root, raw_schema, position) ||
                        push!(issues, "D1 sealed raw-event digest differs")
                end
            end
        end
    end
    if !isnothing(seal) && length(steps) == expected_events
        validate_intercall_transfer!(
            issues,
            root,
            steps,
            seal["validation"]["capture_path"],
            get(seal, "site", nothing),
            get(seal, "year", nothing),
            expected_events,
        )
    end
    get(manifest["provenance"], "schema_sha256", nothing) == sha256sum(schema_path) ||
        push!(issues, "D1 schema provenance differs")
    return (; ok = isempty(issues), issues, manifest)
end

end





