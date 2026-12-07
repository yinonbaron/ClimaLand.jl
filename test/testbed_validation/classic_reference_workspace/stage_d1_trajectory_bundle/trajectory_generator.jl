module ClassicStageD1TrajectoryGenerator

using Dates
import SHA
import TOML

if !isdefined(Main, :ClassicTrajectoryBundle)
    Base.include(
        Main,
        joinpath(@__DIR__, "..", "trajectory_bundle", "trajectory_bundle.jl"),
    )
end
if !isdefined(Main, :StageD1RawEvidenceValidator)
    Base.include(
        Main,
        joinpath(
            @__DIR__,
            "..",
            "stage_d1_snapshots",
            "raw_evidence_validator.jl",
        ),
    )
end
if !isdefined(Main, :StageD1EvidenceSeal)
    Base.include(
        Main,
        joinpath(@__DIR__, "..", "stage_d1_snapshots", "evidence_seal.jl"),
    )
end
if !isdefined(Main, :ClassicTrajectoryGenerator)
    Base.include(
        Main,
        joinpath(@__DIR__, "..", "trajectory_bundle", "trajectory_generator.jl"),
    )
end
if !isdefined(Main, :ClassicStageD1TrajectoryBundleValidator)
    Base.include(Main, joinpath(@__DIR__, "trajectory_bundle_validator.jl"))
end

const Bundle = Main.ClassicTrajectoryBundle
const EvidenceSeal = Main.StageD1EvidenceSeal
const BaseGenerator = Main.ClassicTrajectoryGenerator
const D1Validator = Main.ClassicStageD1TrajectoryBundleValidator
const CANONICAL_TRAJECTORY_SCHEMA_SHA256 =
    "5d5bb94409acf7f95d7c416758c863ffb57ed8bee4da4a15c81383c184205b1a"
const CANONICAL_BASE_SOURCE_AUTHORITY_SHA256 =
    "6c6a48f0140cf196499a92d6297a6c7b99c51437369edbf82e77721f38cea6cb"
const DEFAULT_BASE_SOURCE_AUTHORITY =
    joinpath(@__DIR__, "base_source_authority.toml")
const AUTHORITY_KIND = "classic_stage_d1_base_source_authority"

export generate_stage_d1_trajectory_bundle

sha256sum(path) = bytes2hex(open(SHA.sha256, path))

function checked_authority(path, receipt, expected_sha256)
    sha256sum(path) == expected_sha256 ||
        throw(ArgumentError("D1 base-source authority hash differs"))
    authority = TOML.parsefile(path)
    get(authority, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unsupported D1 base-source authority"))
    get(authority, "kind", nothing) == AUTHORITY_KIND ||
        throw(ArgumentError("invalid D1 base-source authority kind"))
    get(authority, "status", nothing) == "accepted" ||
        throw(ArgumentError("D1 base-source authority is not accepted"))
    for key in (
        "source_archive_sha256",
        "source_tree_sha256",
        "stage_c_receipt_sha256",
    )
        Bundle.valid_sha256(get(authority, key, nothing)) ||
            throw(ArgumentError("D1 base-source authority lacks $key"))
    end
    Bundle.valid_commit(get(authority, "source_commit", nothing)) ||
        throw(ArgumentError("D1 base-source authority has invalid commit"))
    authority["source_commit"] == receipt["source_commit"] ||
        throw(ArgumentError("D1 seal and base-source commits differ"))
    instrumentation = TOML.parsefile(receipt["instrumentation"]["receipt"]["path"])
    get(instrumentation, "stage_c_receipt_sha256", nothing) ==
    authority["stage_c_receipt_sha256"] || throw(
        ArgumentError("D1 instrumentation and Stage C authority differ"),
    )
    return authority
end

function checked_seal(capture_root, raw_schema_path, seal_path)
    verification = EvidenceSeal.verify_d1_evidence_receipt(seal_path)
    verification.ok || throw(
        ArgumentError(
            "D1 evidence seal is invalid: $(join(verification.issues, "; "))",
        ),
    )
    receipt = TOML.parsefile(seal_path)
    get(receipt, "kind", nothing) == "classic_stage_d1_raw_evidence_seal" ||
        throw(ArgumentError("D1 evidence has the wrong seal kind"))
    get(receipt, "status", nothing) == "sealed" ||
        throw(ArgumentError("D1 evidence is not sealed"))
    get(receipt, "contract_version", nothing) == "stage_d1_v1" ||
        throw(ArgumentError("D1 evidence has the wrong contract"))
    get(receipt, "field_count", nothing) == 332 ||
        throw(ArgumentError("D1 evidence is not the 332-field capture"))
    realpath(receipt["validation"]["capture_path"]) == realpath(capture_root) ||
        throw(ArgumentError("D1 seal does not bind the supplied capture"))
    receipt["validation"]["schema"]["sha256"] == sha256sum(raw_schema_path) ||
        throw(ArgumentError("D1 seal does not bind the supplied raw schema"))
    return receipt
end

function checked_schema(path, contract, count, expected_sha256)
    sha256sum(path) == expected_sha256 ||
        throw(ArgumentError("D1 trajectory schema hash differs"))
    schema = Bundle.load_bundle_schema(path)
    get(schema, "contract_version", nothing) == contract ||
        throw(ArgumentError("trajectory schema has the wrong contract"))
    length(schema["field"]) == count ||
        throw(ArgumentError("trajectory schema has the wrong field count"))
    return schema
end

function checked_raw_schema(path)
    schema = TOML.parsefile(path)
    get(schema, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unsupported D1 raw schema"))
    get(schema, "contract_version", nothing) == "stage_d1_v1" ||
        throw(ArgumentError("raw schema has the wrong contract"))
    length(get(schema, "field", Any[])) == 332 ||
        throw(ArgumentError("raw schema is not the 332-field contract"))
    return schema
end

function validate_event(event_root, raw_schema, staging_root)
    expected = Dict(field["name"] => field for field in raw_schema["field"])
    entries = readdir(event_root)
    payloads = Set(name[1:(end - 4)] for name in entries if endswith(name, ".bin"))
    shapes = Set(name[1:(end - 6)] for name in entries if endswith(name, ".shape"))
    payloads == Set(keys(expected)) ||
        throw(ArgumentError("D1 raw payload inventory differs"))
    shapes == payloads || throw(ArgumentError("D1 raw shape inventory differs"))
    length(entries) == 2 * length(expected) ||
        throw(ArgumentError("D1 raw event has unexpected entries"))
    mkpath(staging_root)
    for field in values(expected)
        name = field["name"]
        for extension in (".bin", ".shape")
            source = joinpath(event_root, name * extension)
            expected_hash = sha256sum(source)
            destination = joinpath(staging_root, name * extension)
            cp(source, destination)
            sha256sum(destination) == expected_hash ||
                throw(ArgumentError("staged D1 raw file hash differs for $name"))
            sha256sum(source) == expected_hash ||
                throw(ArgumentError("D1 raw file changed while staging $name"))
        end
    end
    return Dict(
        name => BaseGenerator.raw_field(staging_root, field) for
        (name, field) in expected
    )
end

read_field(fields, name) = BaseGenerator.read_raw(fields[name])

function checked_acceptance_configuration(fields, step_days)
    step_days == 1.0 ||
        throw(ArgumentError("D1 trajectory schema step must be one day"))
    only(read_field(fields, "static.spinfast")) == 1 ||
        throw(ArgumentError("D1 acceptance requires static.spinfast=1"))
    only(read_field(fields, "static.peatland_type")) == 0 ||
        throw(ArgumentError("D1 acceptance requires mineral soil"))
    only(read_field(fields, "static.moss_type")) == 0 ||
        throw(ArgumentError("D1 acceptance requires no moss"))
    only(read_field(fields, "static.mineral_mask")) == 1 ||
        throw(ArgumentError("D1 acceptance requires static.mineral_mask=1"))
    only(read_field(fields, "static.deltat")) == step_days ||
        throw(ArgumentError("D1 deltat differs from the trajectory step"))
    coverage = read_field(fields, "forcing.fcancmx")
    all(isfinite, coverage) ||
        throw(ArgumentError("D1 PFT coverage contains a nonfinite value"))
    all(>=(0.0), coverage) ||
        throw(ArgumentError("D1 PFT coverage contains a negative value"))
    sum(coverage) <= 1.0 ||
        throw(ArgumentError("D1 PFT coverage exceeds the tile area"))
    return nothing
end

bitwise_equal(first, second) =
    size(first) == size(second) &&
    eltype(first) == eltype(second) &&
    reinterpret(UInt8, vec(first)) == reinterpret(UInt8, vec(second))

function recurrent_equal(first, second)
    length(first) == length(second) || return false
    return all(bitwise_equal(a, b) for (a, b) in zip(first, second))
end

function recurrent_initial_state(fields)
    names = (
        "pre.litrmass",
        "pre.soilcmas",
        "initial.moss_litter",
        "initial.upland_moss_soil_carbon",
        "initial.moss_biomass",
        "initial.peat_soil_carbon",
        "initial.peat_depth",
        "initial.soil_depth",
        "pre.nlitr_nitrogen",
        "pre.soil_nitrogen",
        "pre.ammonium_nitrogen",
        "pre.nitrate_nitrogen",
        "pre.moss_litter_nitrogen",
        "pre.upland_moss_soil_nitrogen",
    )
    return tuple((read_field(fields, name) for name in names)...)
end

function recurrent_final_state(fields)
    peat =
        read_field(fields, "intermediate.after_pool_update_peat_soil_carbon") .+
        read_field(fields, "audit.static_peat_reset_correction")
    values = (
        read_field(fields, "post.litrmass"),
        read_field(fields, "post.soilcmas"),
        read_field(fields, "intermediate.after_pool_update_moss_litter"),
        read_field(
            fields,
            "intermediate.after_pool_update_upland_moss_soil_carbon",
        ),
        read_field(fields, "intermediate.after_moss_update_biomass"),
        peat,
        read_field(fields, "post.peat_depth"),
        read_field(fields, "post.soil_depth"),
        read_field(fields, "post.nlitr_nitrogen"),
        read_field(fields, "post.soil_nitrogen"),
        read_field(fields, "post.ammonium_nitrogen"),
        read_field(fields, "post.nitrate_nitrogen"),
        read_field(fields, "post.moss_litter_nitrogen"),
        read_field(fields, "post.upland_moss_soil_nitrogen"),
    )
    return values
end

function active_uptake(fields, mineral)
    return read_field(fields, "audit.nuptakeveg_p_$mineral") .+
           read_field(fields, "audit.nuptakeveg_a_actl_$mineral")
end

function derive_d1_budget(name, fields)
    if name == "audit.ammonium_nitrogen_budget_residual"
        post = read_field(fields, "post.ammonium_nitrogen")
        baseline = read_field(
            fields,
            "intermediate.after_nitrogen_initialization_ammonium_nitrogen",
        )
        expected = baseline .+
                   read_field(fields, "audit.appl_fert") .+
                   read_field(fields, "audit.ndep_nh4") .-
                   read_field(fields, "audit.nvolveg") .-
                   read_field(fields, "audit.nitrifveg") .-
                   read_field(fields, "audit.no_nitveg") .-
                   read_field(fields, "audit.n2o_nitveg") .+
                   read_field(fields, "audit.nmineralveg_litr") .+
                   read_field(fields, "audit.nmineralveg_humus") .-
                   read_field(fields, "audit.nimmobilveg_nh4")
        expected[:, 1:12] .-= active_uptake(fields, "nh4")
        return abs.(post .- expected)
    elseif name == "audit.nitrate_nitrogen_budget_residual"
        post = read_field(fields, "post.nitrate_nitrogen")
        baseline = read_field(
            fields,
            "intermediate.after_nitrogen_initialization_nitrate_nitrogen",
        )
        expected = baseline .+
                   read_field(fields, "audit.ndep_no3") .+
                   read_field(fields, "audit.nitrifveg") .-
                   read_field(fields, "audit.denitveg") .-
                   read_field(fields, "audit.nleachveg") .-
                   read_field(fields, "audit.nimmobilveg_no3")
        expected[:, 1:12] .-= active_uptake(fields, "no3")
        return abs.(post .- expected)
    elseif name == "audit.plant_nitrogen_budget_residual"
        stems = ("plant_green_leaf", "plant_brown_leaf", "plant_stem", "plant_root")
        post = sum(read_field(fields, "post.$(stem)_nitrogen") for stem in stems)
        baseline = sum(
            read_field(
                fields,
                "intermediate.after_nitrogen_initialization_$(stem)_nitrogen",
            ) for stem in stems
        )
        uptake = active_uptake(fields, "nh4") .+ active_uptake(fields, "no3")
        expected = baseline .+ uptake .+
                   read_field(fields, "audit.bnf_nat") .+
                   read_field(fields, "audit.bnf_ant") .-
                   read_field(fields, "audit.nlitrveg_l") .-
                   read_field(fields, "audit.nlitrveg_s") .-
                   read_field(fields, "audit.nlitrveg_r")
        return abs.(post .- expected)
    elseif name == "audit.organic_nitrogen_budget_residual"
        post = read_field(fields, "post.nlitr_nitrogen") .+
               read_field(fields, "post.soil_nitrogen")
        baseline = read_field(
            fields,
            "intermediate.after_nitrogen_initialization_nlitr_nitrogen",
        ) .+ read_field(
            fields,
            "intermediate.after_nitrogen_initialization_soil_nitrogen",
        )
        litter = read_field(fields, "audit.nlitrveg_l") .+
                 read_field(fields, "audit.nlitrveg_s") .+
                 read_field(fields, "audit.nlitrveg_r")
        expected = baseline .+
                   read_field(fields, "audit.bnf_free") .-
                   read_field(fields, "audit.nmineralveg_litr") .-
                   read_field(fields, "audit.nmineralveg_humus") .+
                   read_field(fields, "audit.nimmobilveg_nh4") .+
                   read_field(fields, "audit.nimmobilveg_no3")
        expected[:, 1:12] .+= litter
        return abs.(post .- expected)
    elseif name == "audit.coupled_nitrogen_budget_residual"
        coverage = read_field(fields, "forcing.fcancmx")
        bare = 1.0 - sum(coverage)
        weighted13(values) =
            sum(values[:, 1:12] .* coverage) + values[1, 13] * bare
        function aggregate(prefix)
            separator = prefix == "post" ? "." : "_"
            return sum(
                read_field(
                    fields,
                    "$(prefix)$(separator)$(stem)_nitrogen",
                ) for stem in
                ("plant_green_leaf", "plant_brown_leaf", "plant_stem", "plant_root")
            )
        end
        baseline = weighted13(
            read_field(
                fields,
                "intermediate.after_nitrogen_initialization_ammonium_nitrogen",
            ) .+ read_field(
                fields,
                "intermediate.after_nitrogen_initialization_nitrate_nitrogen",
            ) .+ read_field(
                fields,
                "intermediate.after_nitrogen_initialization_nlitr_nitrogen",
            ) .+ read_field(
                fields,
                "intermediate.after_nitrogen_initialization_soil_nitrogen",
            ),
        ) + sum(
            aggregate("intermediate.after_nitrogen_initialization") .* coverage,
        )
        post = weighted13(
            read_field(fields, "post.ammonium_nitrogen") .+
            read_field(fields, "post.nitrate_nitrogen") .+
            read_field(fields, "post.nlitr_nitrogen") .+
            read_field(fields, "post.soil_nitrogen"),
        ) + sum(aggregate("post") .* coverage)
        external = read_field(fields, "audit.bnf_tot") .+
                   read_field(fields, "audit.appl_fert") .+
                   read_field(fields, "audit.ndep_nh4") .+
                   read_field(fields, "audit.ndep_no3") .-
                   read_field(fields, "audit.nvolveg") .-
                   read_field(fields, "audit.nleachveg") .-
                   read_field(fields, "audit.no_nitveg") .-
                   read_field(fields, "audit.n2o_nitveg") .-
                   read_field(fields, "audit.denitveg")
        return fill(abs(post - (baseline + weighted13(external))), 1)
    end
    return nothing
end

function derived_field(name, fields)
    d1 = derive_d1_budget(name, fields)
    return isnothing(d1) ? BaseGenerator.derived_field(name, fields) : d1
end

function write_little_endian(path, values)
    open(path, "w") do io
        for value in values
            if value isa Float64
                write(io, htol(reinterpret(UInt64, value)))
            elseif value isa Int32
                write(io, htol(reinterpret(UInt32, value)))
            else
                throw(ArgumentError("unsupported D1 trajectory dtype"))
            end
        end
    end
end

function write_record(
    root,
    field,
    raw_fields,
    raw_hashes,
    suffix,
    dimensions;
    derived_override = nothing,
)
    name = field["name"]
    raw = get(raw_fields, name, nothing)
    derived =
        isnothing(raw) && !isnothing(derived_override) ? derived_override :
        isnothing(raw) ? derived_field(name, raw_fields) : nothing
    isnothing(raw) && isnothing(derived) &&
        throw(ArgumentError("D1 trajectory field $name has no source"))
    relative = joinpath("payloads", suffix, replace(name, "." => "_") * ".bin")
    path = joinpath(root, relative)
    mkpath(dirname(path))
    isnothing(raw) ? write_little_endian(path, derived) : cp(raw.payload, path)
    if !isnothing(raw)
        expected = raw_hashes[name]
        sha256sum(path) == expected ||
            throw(ArgumentError("copied D1 raw payload hash differs for $name"))
        sha256sum(raw.payload) == expected ||
            throw(ArgumentError("D1 raw payload changed while copying $name"))
    end
    shape = [dimensions[dimension] for dimension in field["dimensions"]]
    return Dict(
        "name" => name,
        "section" => field["section"],
        "role" => field["role"],
        "units" => field["units"],
        "dtype" => field["dtype"],
        "dimensions" => field["dimensions"],
        "shape" => shape,
        "sampling" => field["sampling"],
        "application_phase" => field["application_phase"],
        "path" => relative,
        "bytes" => filesize(path),
        "sha256" => sha256sum(path),
    )
end

function validate_d1_bundle_structure(root, manifest)
    fixed = manifest["field"]
    length(fixed) == 103 ||
        throw(ArgumentError("D1 bundle does not contain 103 fixed records"))
    steps = manifest["step"]
    all(step -> length(step["field"]) == 239, steps) ||
        throw(ArgumentError("D1 bundle does not contain 239 records per step"))
    declared = sort!(
        String[
            record["path"] for record in
            Iterators.flatten((fixed, (step["field"] for step in steps)...))
        ],
    )
    payload_root = joinpath(root, "payloads")
    actual = String[]
    for (directory, _, files) in walkdir(payload_root)
        for file in files
            push!(actual, replace(relpath(joinpath(directory, file), root), '\\' => '/'))
        end
    end
    sort!(actual)
    actual == declared ||
        throw(ArgumentError("D1 bundle payload inventory contains missing or extra files"))
    length(unique(declared)) == length(declared) ||
        throw(ArgumentError("D1 bundle payload paths are not unique"))
    return nothing
end

function combined_patch_digest(receipt)
    driver = receipt["instrumentation"]["driver_patch"]["sha256"]
    process = receipt["instrumentation"]["n_processes_patch"]["sha256"]
    return bytes2hex(SHA.sha256(driver * "\n" * process * "\n"))
end

function copy_evidence(temporary, seal_path, authority_path, ledger_path)
    root = joinpath(temporary, "evidence")
    mkpath(root)
    destinations = Dict(
        "evidence_seal" => joinpath(root, "evidence-seal.toml"),
        "base_source_authority" => joinpath(root, "base-source-authority.toml"),
        "event_ledger" => joinpath(root, "event-ledger.raw"),
    )
    sources = Dict(
        "evidence_seal" => seal_path,
        "base_source_authority" => authority_path,
        "event_ledger" => ledger_path,
    )
    for key in keys(destinations)
        cp(sources[key], destinations[key])
        sha256sum(destinations[key]) == sha256sum(sources[key]) ||
            throw(ArgumentError("copied D1 evidence hash differs for $key"))
    end
    return destinations
end

"""
    generate_stage_d1_trajectory_bundle(output_root, capture_root,
                                        trajectory_schema_path,
                                        raw_schema_path, evidence_seal_path;
                                        base_source_authority_path)

Transform sealed Stage D1 daily call snapshots into one non-overwriting,
portable 342-field trajectory bundle. Chronology comes from the sealed year
and exact `forcing.day_of_year` payloads; plant nitrogen is not recurrent.
"""
function _generate_stage_d1_trajectory_bundle(
    output_root,
    capture_root,
    trajectory_schema_path,
    raw_schema_path,
    evidence_seal_path;
    base_source_authority_path,
    expected_authority_sha256,
    expected_schema_sha256,
    expected_site,
    expected_year,
    expected_events,
    require_complete,
)
    ispath(output_root) &&
        throw(ArgumentError("Stage D1 trajectory bundle already exists"))
    initial_seal_sha256 = sha256sum(evidence_seal_path)
    receipt = checked_seal(capture_root, raw_schema_path, evidence_seal_path)
    authority = checked_authority(
        base_source_authority_path,
        receipt,
        expected_authority_sha256,
    )
    schema = checked_schema(
        trajectory_schema_path,
        "stage_d1_v1",
        342,
        expected_schema_sha256,
    )
    raw_schema = checked_raw_schema(raw_schema_path)
    raw_names = [field["name"] for field in raw_schema["field"]]
    trajectory_names = [field["name"] for field in schema["field"]]
    trajectory_names[1:332] == raw_names ||
        throw(ArgumentError("D1 trajectory does not preserve the raw prefix"))
    trajectory_names[333] == "forcing.intercall_nlitr_nitrogen_delta" ||
        throw(ArgumentError("D1 inter-call litter-nitrogen driver differs"))
    trajectory_names[334:337] == [
        "audit.litter_clamp_correction",
        "audit.soil_clamp_correction",
        "audit.turbation_litter_column_residual",
        "audit.turbation_soil_column_residual",
    ] || throw(ArgumentError("D1 inherited Stage C audits differ"))
    trajectory_names[338:342] == [
        "audit.ammonium_nitrogen_budget_residual",
        "audit.nitrate_nitrogen_budget_residual",
        "audit.plant_nitrogen_budget_residual",
        "audit.organic_nitrogen_budget_residual",
        "audit.coupled_nitrogen_budget_residual",
    ] || throw(ArgumentError("D1 derived nitrogen audits differ"))
    receipt["site"] == expected_site ||
        throw(ArgumentError("D1 sealed site differs"))
    receipt["year"] == expected_year ||
        throw(ArgumentError("D1 sealed year differs"))
    receipt["event_count"] == expected_events ||
        throw(ArgumentError("D1 sealed event count differs"))
    event_count = expected_events
    year = expected_year
    complete_cycle = event_count == daysinyear(Date(year, 1, 1))
    (!require_complete || complete_cycle) ||
        throw(ArgumentError("D1 production evidence is not a complete cycle"))

    parent = dirname(abspath(output_root))
    mkpath(parent)
    temporary = mktempdir(parent; prefix = ".classic-stage-d1-trajectory-")
    staging_root = joinpath(temporary, ".sealed-raw-staging")
    try
        fields_by_event = Dict{String,Any}[]
    intercall_deltas = Array{Float64}[]
    event_hashes = String[]
    raw_hashes_by_event = Dict{String,String}[]
    previous_final = nothing
    first_static = nothing
    first_delzw_sha256 = nothing
    for event_index in 1:event_count
        event_root = joinpath(
            capture_root,
            "daily",
            "event_$(lpad(event_index, 8, '0')).raw",
        )
        fields = validate_event(
            event_root,
            raw_schema,
            joinpath(staging_root, "event_$(lpad(event_index, 8, '0')).raw"),
        )
        checked_acceptance_configuration(fields, schema["time"]["step_days"])
        day = only(read_field(fields, "forcing.day_of_year"))
        day == event_index ||
            throw(ArgumentError("D1 day-of-year chronology is not gap-free"))
        current_initial = recurrent_initial_state(fields)
        intercall_delta = if isnothing(previous_final)
            zeros(Float64, size(current_initial[9]))
        else
            current_initial[9] .- previous_final[9]
        end
        expected_initial = if isnothing(previous_final)
            nothing
        else
            Base.setindex(
                previous_final,
                previous_final[9] .+ intercall_delta,
                9,
            )
        end
        !isnothing(expected_initial) &&
            !recurrent_equal(current_initial, expected_initial) &&
            throw(
                ArgumentError(
                    "D1 recurrent state is bitwise discontinuous after the inter-call nitrogen transfer",
                ),
            )
        push!(intercall_deltas, intercall_delta)
        previous_final = recurrent_final_state(fields)
        static_names = sort!(filter(name -> startswith(name, "static."), collect(keys(fields))))
        static_values =
            [sha256sum(fields[name].payload) for name in static_names]
        if isnothing(first_static)
            first_static = static_values
        elseif static_values != first_static
            throw(ArgumentError("D1 static parameters change at the bit level"))
        end
        delzw_sha256 = sha256sum(fields["initial.delzw"].payload)
        if isnothing(first_delzw_sha256)
            first_delzw_sha256 = delzw_sha256
        elseif delzw_sha256 != first_delzw_sha256
            throw(ArgumentError("outer CLASS initial.delzw changes at the bit level"))
        end
        raw_hashes = Dict(
            name => sha256sum(field.payload) for (name, field) in fields
        )
        push!(fields_by_event, fields)
        push!(raw_hashes_by_event, raw_hashes)
        push!(event_hashes, BaseGenerator.raw_event_sha256(fields))
    end
    if require_complete
        all(iszero, intercall_deltas[1]) &&
            all(!signbit, intercall_deltas[1]) ||
            throw(ArgumentError("D1 first inter-call nitrogen transfer is not exact +0"))
        all(iszero, intercall_deltas[2]) ||
            throw(ArgumentError("accepted D1 event-2 inter-call transfer is not zero"))
        all(
            delta -> count(!iszero, delta) == 1 && !iszero(vec(delta)[4]),
            intercall_deltas[3:end],
        ) || throw(
            ArgumentError(
                "accepted D1 nonzero inter-call nitrogen transfers are not confined to category 4",
            ),
        )
    end
    checked_seal(capture_root, raw_schema_path, evidence_seal_path)
    sha256sum(evidence_seal_path) == initial_seal_sha256 ||
        throw(ArgumentError("D1 evidence seal changed during raw traversal"))

    evidence_status = complete_cycle ? "complete" : "partial"
    fixed_fields = filter(
            field -> field["section"] in ("static_data", "initial_state"),
            schema["field"],
        )
        fixed = [
            write_record(
                temporary,
                field,
                first(fields_by_event),
                first(raw_hashes_by_event),
                "fixed",
                schema["dimensions"],
            ) for field in fixed_fields
        ]
        step_fields = filter(
            field -> field["section"] in
                     ("drivers", "reference_state", "audit_diagnostics"),
            schema["field"],
        )
        steps = Dict{String,Any}[]
        start_of_year = Date(year, 1, 1)
        for event_index in 1:event_count
            start = start_of_year + Day(event_index - 1)
            stop = start + Day(1)
            records = [
                write_record(
                    temporary,
                    field,
                    fields_by_event[event_index],
                    raw_hashes_by_event[event_index],
                    "step_$(lpad(event_index, 8, '0'))",
                    schema["dimensions"];
                    derived_override =
                        field["name"] ==
                        "forcing.intercall_nlitr_nitrogen_delta" ?
                        intercall_deltas[event_index] : nothing,
                ) for field in step_fields
            ]
            push!(
                steps,
                Dict(
                    "index" => event_index,
                    "time_start" => string(DateTime(start)),
                    "time_end" => string(DateTime(stop)),
                    "duration_days" => 1.0,
                    "raw_event_sha256" => event_hashes[event_index],
                    "field" => records,
                ),
            )
        end
        rm(staging_root; recursive = true)
        event_index_path = joinpath(temporary, "evidence", "sealed_event_index.toml")
        mkpath(dirname(event_index_path))
        open(event_index_path, "w") do io
            TOML.print(
                io,
                Dict(
                    "schema_version" => 1,
                    "contract_version" => "stage_d1_v1",
                    "site" => expected_site,
                    "year" => expected_year,
                    "fixed_direct_field_sha256" =>
                        D1Validator.direct_field_digest(fixed),
                    "event" => [
                        Dict(
                            "index" => position,
                            "iday" => position,
                            "time_start" => steps[position]["time_start"],
                            "time_end" => steps[position]["time_end"],
                            "raw_event_sha256" => event_hashes[position],
                            "copied_direct_field_sha256" =>
                                D1Validator.direct_field_digest(
                                    steps[position]["field"],
                                ),
                        ) for position in eachindex(steps)
                    ],
                );
                sorted = true,
            )
        end
        ledger_path = receipt["validation"]["event_ledger"]["path"]
        copied = copy_evidence(
            temporary,
            evidence_seal_path,
            base_source_authority_path,
            ledger_path,
        )
        provenance = Dict(
            "source_archive_sha256" => authority["source_archive_sha256"],
            "source_tree_sha256" => authority["source_tree_sha256"],
            "source_commit" => authority["source_commit"],
            "executable_sha256" =>
                receipt["instrumented"]["executable"]["sha256"],
            "parameter_namelist_sha256" =>
                receipt["input"]["model_parameters"]["sha256"],
            "job_options_sha256" => receipt["input"]["job_options"]["sha256"],
            "initial_condition_sha256" =>
                receipt["input"]["initialization"]["sha256"],
            "instrumentation_patch_sha256" => combined_patch_digest(receipt),
            "schema_sha256" => sha256sum(trajectory_schema_path),
            "raw_schema_sha256" => sha256sum(raw_schema_path),
            "evidence_seal_sha256" => sha256sum(evidence_seal_path),
            "base_source_authority_sha256" =>
                sha256sum(base_source_authority_path),
            "driver_patch_sha256" =>
                receipt["instrumentation"]["driver_patch"]["sha256"],
            "n_processes_patch_sha256" =>
                receipt["instrumentation"]["n_processes_patch"]["sha256"],
            "correction_patch_sha256" =>
                receipt["implementation"]["correction_patch"]["sha256"],
        )
        evidence = Dict(
            "status" => "sealed",
            "source" => "issue_111_stage_d1_call_snapshots",
            "event_count" => event_count,
            "field_count" => receipt["field_count"],
            "contiguous" => true,
            "complete_seasonal_cycle" => complete_cycle,
            "replay_result" => "not_run",
            "recurrent_state_replacement" => false,
            "evidence_seal_path" => relpath(copied["evidence_seal"], temporary),
            "evidence_seal_sha256" => sha256sum(evidence_seal_path),
            "base_source_authority_path" =>
                relpath(copied["base_source_authority"], temporary),
            "base_source_authority_sha256" =>
                sha256sum(base_source_authority_path),
            "event_ledger_path" => relpath(copied["event_ledger"], temporary),
            "event_ledger_sha256" => sha256sum(ledger_path),
            "sealed_event_index_path" =>
                relpath(event_index_path, temporary),
            "sealed_event_index_sha256" => sha256sum(event_index_path),
            "oracle_kind" => receipt["oracle_kind"],
            "published_output_parity_claimed" =>
                receipt["published_output_parity_claimed"],
            "scientific_scope" =>
                TOML.parsefile(
                    receipt["instrumentation"]["receipt"]["path"],
                )["scientific_scope"],
            "supplemental_caveat_sha256" =>
                TOML.parsefile(
                    receipt["instrumentation"]["receipt"]["path"],
                )["supplemental_caveat_sha256"],
        )
        manifest = Dict(
            "schema_version" => 1,
            "contract_version" => "stage_d1_v1",
            "oracle_kind" => receipt["oracle_kind"],
            "published_output_parity_claimed" =>
                receipt["published_output_parity_claimed"],
            "storage_order" => schema["storage_order"],
            "fixed_record_count" => length(fixed),
            "per_step_record_count" => 239,
            "total_payload_count" => length(fixed) + sum(length(step["field"]) for step in steps),
            "intercall_transfer" => Dict(
                "name" => "forcing.intercall_nlitr_nitrogen_delta",
                "source_boundary" =>
                    "aggregate outer CLASS transfer between consecutive Stage D1 calls",
                "formula" =>
                    "event 1: exact +0; event t>1: pre.nlitr_nitrogen[t] - post.nlitr_nitrogen[t-1]",
                "application_phase" => "outer_class_between_d1_calls",
                "recurrent_state_replacement" => false,
            ),
            "endianness" => schema["endianness"],
            "trajectory" => Dict(
                "site" => receipt["site"],
                "year" => receipt["year"],
                "calendar" => schema["time"]["calendar"],
                "time_standard" => schema["time"]["time_standard"],
                "timestamp_format" => schema["time"]["timestamp_format"],
                "evidence_status" => evidence_status,
            ),
            "provenance" => provenance,
            "dimensions" => schema["dimensions"],
            "evidence" => evidence,
            "field" => fixed,
            "step" => steps,
        )
        validate_d1_bundle_structure(temporary, manifest)
        open(joinpath(temporary, "manifest.toml"), "w") do io
            TOML.print(io, manifest; sorted = true)
        end
        report = D1Validator.validate_stage_d1_trajectory_bundle(
            temporary,
            trajectory_schema_path;
            expected_events = event_count,
        )
        report.ok || throw(
            ArgumentError(
                "generated D1 bundle is invalid: $(join(report.issues, "; "))",
            ),
        )
        checked_seal(capture_root, raw_schema_path, evidence_seal_path)
        sha256sum(evidence_seal_path) == initial_seal_sha256 ||
            throw(ArgumentError("D1 evidence seal changed before publication"))
        mv(temporary, output_root)
    catch
        ispath(temporary) && rm(temporary; recursive = true)
        rethrow()
    end
    return output_root
end

function generate_stage_d1_trajectory_bundle(
    output_root,
    capture_root,
    trajectory_schema_path,
    raw_schema_path,
    evidence_seal_path,
)
    return _generate_stage_d1_trajectory_bundle(
        output_root,
        capture_root,
        trajectory_schema_path,
        raw_schema_path,
        evidence_seal_path;
        base_source_authority_path = DEFAULT_BASE_SOURCE_AUTHORITY,
        expected_authority_sha256 =
            CANONICAL_BASE_SOURCE_AUTHORITY_SHA256,
        expected_schema_sha256 = CANONICAL_TRAJECTORY_SCHEMA_SHA256,
        expected_site = "DE-Hai",
        expected_year = 2000,
        expected_events = 366,
        require_complete = true,
    )
end

end


















