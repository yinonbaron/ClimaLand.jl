module ClassicStageCInactiveStageBConsistency

import SHA
import TOML
import Tar

const Bundle = Main.ClassicTrajectoryBundle
const ArchiveInventory = parentmodule(@__MODULE__).ArchiveInventory
const SHA256_PATTERN = r"^[0-9a-f]{64}$"
const SPECIALIZED_STAGE_C_SITES = Set(("CA-Mer", "CA-WP1"))
const STAGE_B_SCHEMA_PATH =
    normpath(joinpath(@__DIR__, "..", "trajectory_bundle", "schema.toml"))
const STAGE_B_EXTRA_EVIDENCE = (
    ("command_sha256", "command.txt"),
    ("run_log_sha256", "run.log"),
    ("resource_time_sha256", "resource_time.txt"),
    ("oracle_output_manifest_sha256", "oracle_outputs.sha256"),
    ("oracle_receipt_sha256", "oracle_receipt.toml"),
)
const DERIVED_TRAJECTORY_AUDITS = Set((
    "audit.litter_clamp_correction",
    "audit.soil_clamp_correction",
    "audit.turbation_litter_column_residual",
    "audit.turbation_soil_column_residual",
))

"""
    SiteConfiguration

Static Stage C pathway configuration decoded from validated bundle payloads.

# Fields

- `peatland_type`: CLASSIC peatland code (`0` mineral, `1` Bog, `2` Fen).
- `moss_type`: CLASSIC moss code (`0` absent, `1` Sphagnum).
- `mineral_mask`: one only when the mineral-soil kernel is applicable.
- `turbation_on`: configured turbation switch.
"""
struct SiteConfiguration
    peatland_type::Int32
    moss_type::Int32
    mineral_mask::Int32
    turbation_on::Int32
end

"""
    SharedInventory

Compact exact comparison inventory for one validated Stage B or Stage C
trajectory.

# Fields

- `site`: canonical site identifier.
- `field_count`: raw shared source-field count.
- `step_count`: chronological daily interval count.
- `comparison_count`: fixed and dated payload comparisons represented.
- `chronology_sha256`: ordered interval inventory hash.
- `inventory_sha256`: ordered field/date/payload inventory hash.
- `configuration`: decoded Stage C static configuration, or `nothing` for a
  Stage B inventory.
"""
struct SharedInventory
    site::String
    field_count::Int
    step_count::Int
    comparison_count::Int
    chronology_sha256::String
    inventory_sha256::String
    configuration::Union{Nothing, SiteConfiguration}
end

"""
    PackageRecord

Validated promoted Stage B package identity retained by the private context.

# Fields

- `site`, `status`: canonical identity and active/inactive applicability.
- `archive`, `receipt_path`: resolved immutable external package paths.
- `archive_sha256`, `receipt_sha256`: exact promoted package hashes.
- `turbation_observed`: whether promoted Stage B activity identifies the
  mineral turbation pathway as active.
"""
struct PackageRecord
    site::String
    status::String
    archive::String
    receipt_path::String
    archive_sha256::String
    receipt_sha256::String
    turbation_observed::Bool
end

"""
    ConsistencyContext

One campaign-scoped promoted Stage B authority shared by all 59 Stage C site
consumptions.

# Fields

- `report_path`, `report_sha256`: promoted report identity.
- `policy_sha256`: canonical shared site-policy authority.
- `sites`: exact 59-site order.
- `mineral_sites`: exact 57-site numeric comparison order.
- `packages`: canonical site-to-`PackageRecord` map.
- `package_inventory_sha256`: compact ordered lineage hash.
"""
struct ConsistencyContext
    report_path::String
    report_sha256::String
    policy_sha256::String
    sites::Vector{String}
    mineral_sites::Vector{String}
    packages::Dict{String, PackageRecord}
    package_inventory_sha256::String
end

file_sha256(path) = bytes2hex(open(SHA.sha256, path))
valid_sha256(value) =
    value isa AbstractString && occursin(SHA256_PATTERN, value)

"""
    required_file(path, label)

Resolve a nonempty, non-symlinked evidence file; Stage B authority and archive
validators call this before parsing or hashing external evidence.
"""
function required_file(path, label)
    path isa AbstractString &&
        isfile(path) &&
        !islink(path) &&
        filesize(path) > 0 ||
        throw(ArgumentError("$label is missing or unsafe"))
    return abspath(path)
end

"""
    canonical_archive_inventory(records)

Hash the ordered promoted Stage B archive identities; `load_consistency_context`
uses this to verify the report authority.
"""
function canonical_archive_inventory(records)
    lines = [
        join(
            (
                record["site"],
                record["archive_sha256"],
                record["archive_receipt_sha256"],
            ),
            '\t',
        ) for record in records
    ]
    return bytes2hex(SHA.sha256(join(lines, "\n") * "\n"))
end

"""
    package_inventory_sha256(records)

Hash ordered Stage B applicability and package identities;
`load_consistency_context` publishes the result through its private context.
"""
function package_inventory_sha256(records)
    lines = [
        join(
            (
                record["site"],
                record["stage_b_status"],
                record["archive_sha256"],
                record["archive_receipt_sha256"],
            ),
            '\t',
        ) for record in records
    ]
    return bytes2hex(SHA.sha256(join(lines, "\n") * "\n"))
end

"""
    validate_report_site(record, expected_site)

Validate one promoted Stage B site record and its external receipt;
`load_consistency_context` calls this for all 59 canonical sites.
"""
function validate_report_site(record, expected_site)
    get(record, "site", nothing) == expected_site ||
        throw(ArgumentError("Stage B acceptance site order differs"))
    status = get(record, "stage_b_status", nothing)
    status in ("active", "inactive") ||
        throw(ArgumentError("$expected_site Stage B applicability differs"))
    get(record, "evidence_complete", nothing) === true ||
        throw(ArgumentError("$expected_site Stage B evidence is incomplete"))
    get(record, "stage_b_parity_observed", nothing) === (status == "active") ||
        throw(
            ArgumentError(
                "$expected_site Stage B parity classification differs",
            ),
        )
    get(record, "replay_claimed", nothing) === (status == "active") || throw(
        ArgumentError("$expected_site Stage B replay classification differs"),
    )
    status == "active" ||
        get(record, "deferred_issue", nothing) == 108 ||
        throw(ArgumentError("$expected_site Stage B inactive lineage differs"))

    archive = required_file(
        get(record, "archive_path", nothing),
        "$expected_site Stage B archive",
    )
    receipt_path = required_file(
        get(record, "archive_receipt_path", nothing),
        "$expected_site Stage B archive receipt",
    )
    get(record, "archive_sha256", nothing) == file_sha256(archive) ||
        throw(ArgumentError("$expected_site Stage B archive SHA-256 differs"))
    get(record, "archive_receipt_sha256", nothing) ==
    file_sha256(receipt_path) ||
        throw(ArgumentError("$expected_site Stage B receipt SHA-256 differs"))
    receipt = TOML.parsefile(receipt_path)
    get(receipt, "schema_version", nothing) == 1 &&
        get(receipt, "site", nothing) == expected_site &&
        get(receipt, "status", nothing) == "complete" &&
        get(receipt, "reference_kind", nothing) == "fresh_local_fortran" &&
        get(receipt, "oracle_contract", nothing) == "stage_b_v5" &&
        get(receipt, "synthetic_data_used", nothing) === false &&
        get(receipt, "stage_b_status", nothing) == status ||
        throw(ArgumentError("$expected_site Stage B external receipt differs"))
    normpath(get(receipt, "archive_path", "")) == archive &&
        get(receipt, "archive_sha256", nothing) == file_sha256(archive) &&
        get(receipt, "trajectory_schema_sha256", nothing) ==
        file_sha256(STAGE_B_SCHEMA_PATH) ||
        throw(ArgumentError("$expected_site Stage B receipt binding differs"))
    activity = get(record, "activity", nothing)
    activity isa AbstractDict ||
        throw(ArgumentError("$expected_site Stage B activity is missing"))
    active_pathways = get(activity, "active_pathways", nothing)
    active_pathways isa AbstractVector ||
        throw(ArgumentError("$expected_site Stage B activity differs"))
    return PackageRecord(
        expected_site,
        status,
        archive,
        receipt_path,
        record["archive_sha256"],
        record["archive_receipt_sha256"],
        "turbation" in active_pathways,
    )
end

"""
    load_consistency_context(config, policy)

Load and independently validate the promoted Stage B all-site authority used
by the Stage C campaign consumer. This is a private campaign seam; callers are
`consume_stage_c_campaign` and its focused tests.
"""
function load_consistency_context(config, policy)
    report_path = required_file(
        get(config, "stage_b_acceptance_report_path", nothing),
        "promoted Stage B acceptance report",
    )
    expected_sha256 = get(config, "stage_b_acceptance_report_sha256", nothing)
    valid_sha256(expected_sha256) &&
        file_sha256(report_path) == expected_sha256 || throw(
        ArgumentError("promoted Stage B acceptance report SHA-256 differs"),
    )
    report = TOML.parsefile(report_path)
    get(report, "schema_version", nothing) == 1 &&
        get(report, "report_kind", nothing) == "all_site_stage_b_acceptance" &&
        get(report, "status", nothing) == "complete" &&
        get(report, "approval_status", nothing) ==
        "direct_user_approval_recorded" &&
        get(report, "scientific_status", nothing) == "accepted" &&
        get(report, "seasonal_parity_claimed", nothing) === true &&
        get(report, "checksum_status", nothing) == "promoted" ||
        throw(ArgumentError("promoted Stage B acceptance status differs"))
    all(
        valid_sha256(get(report, key, nothing)) for key in (
            "source_draft_sha256",
            "approved_draft_sha256",
            "archive_inventory_sha256",
            "policy_inventory_sha256",
        )
    ) ||
        throw(ArgumentError("promoted Stage B report provenance is incomplete"))
    report["source_draft_sha256"] == report["approved_draft_sha256"] ||
        throw(ArgumentError("promoted Stage B draft approval binding differs"))
    report["policy_inventory_sha256"] == policy.sha256 ||
        throw(ArgumentError("promoted Stage B policy authority differs"))
    get(report, "site_count", nothing) == 59 &&
        get(report, "active_site_count", nothing) == 57 &&
        get(report, "inactive_site_count", nothing) == 2 ||
        throw(ArgumentError("promoted Stage B applicability counts differ"))
    records = get(report, "site", Any[])
    length(records) == 59 && getindex.(records, "site") == policy.names ||
        throw(
            ArgumentError("promoted Stage B canonical site inventory differs"),
        )
    canonical_archive_inventory(records) ==
    report["archive_inventory_sha256"] ||
        throw(ArgumentError("promoted Stage B archive inventory differs"))

    packages = Dict{String, PackageRecord}()
    for (record, site) in zip(records, policy.names)
        packages[site] = validate_report_site(record, site)
    end
    inactive = Set(
        site for (site, package) in packages if package.status == "inactive"
    )
    inactive == SPECIALIZED_STAGE_C_SITES || throw(
        ArgumentError("promoted Stage B inactive-site classification differs"),
    )
    mineral_sites =
        [site for site in policy.names if packages[site].status == "active"]
    return ConsistencyContext(
        report_path,
        expected_sha256,
        policy.sha256,
        copy(policy.names),
        mineral_sites,
        packages,
        package_inventory_sha256(records),
    )
end

"""
    record_map(records, label)

Build a duplicate-free field map; `bundle_inventory` and
`stage_c_shared_inventory` use it for exact payload selection.
"""
function record_map(records, label)
    names = [get(record, "name", nothing) for record in records]
    length(names) == length(unique(names)) ||
        throw(ArgumentError("$label contains duplicate fields"))
    return Dict(record["name"] => record for record in records)
end

"""
    record_line(coordinate, record)

Canonicalize one payload identity for hashing; `bundle_inventory` and the
Stage B/Stage C `delzw` adapters are its callers.
"""
function record_line(coordinate, record)
    shape = isempty(record["shape"]) ? [1] : record["shape"]
    return join(
        (
            coordinate,
            record["dtype"],
            join(shape, ','),
            string(record["bytes"]),
            record["sha256"],
        ),
        '\t',
    )
end

"""
    stage_b_source_name(name)

Map one Stage B trajectory field to its Stage C raw-source owner;
`validate_schema_relation` constructs the checked 66-field mapping with it.
"""
function stage_b_source_name(name)
    name == "static.delzw" && return "initial.delzw"
    startswith(name, "initial.") && return replace(name, "initial." => "pre.")
    startswith(name, "driver.") && return replace(name, "driver." => "forcing.")
    startswith(name, "reference.after_pool_update_") && return replace(
        name,
        "reference.after_pool_update_" => "intermediate.after_pool_update_",
    )
    startswith(name, "reference.before_turbation_") && return replace(
        name,
        "reference.before_turbation_" => "intermediate.before_turbation_",
    )
    startswith(name, "reference.post_") &&
        return replace(name, "reference.post_" => "post.")
    startswith(name, "audit.") && return name
    startswith(name, "static.") && return name
    startswith(name, "parameter.") ||
        throw(ArgumentError("unsupported Stage B source field $name"))
    suffix = replace(name, "parameter." => "")
    return "static." * (suffix == "deltat_days" ? "deltat" : suffix)
end

"""
    schema_shape(field, schema)

Resolve a field's concrete schema extents; `validate_schema_relation` uses
this to reject cross-stage shape drift.
"""
function schema_shape(field, schema)
    shape = [schema["dimensions"][name] for name in field["dimensions"]]
    return isempty(shape) ? [1] : shape
end

"""
    validate_schema_relation(stage_c_schema_path)

Validate and return the exact 66-field Stage B-to-Stage C schema mapping;
`stage_b_shared_inventory` and `stage_c_shared_inventory` are its callers.
"""
function validate_schema_relation(stage_c_schema_path)
    stage_b = Bundle.load_bundle_schema(STAGE_B_SCHEMA_PATH)
    stage_c = Bundle.load_bundle_schema(stage_c_schema_path)
    stage_b_fields = Dict(field["name"] => field for field in stage_b["field"])
    stage_c_fields = Dict(field["name"] => field for field in stage_c["field"])
    length(stage_b_fields) == 70 ||
        throw(ArgumentError("Stage B trajectory schema is not 70 fields"))
    stage_b_names =
        setdiff(Set(keys(stage_b_fields)), DERIVED_TRAJECTORY_AUDITS)
    length(stage_b_names) == 66 ||
        throw(ArgumentError("Stage B source-field scope is not 66 fields"))
    mappings = sort!([
        (stage_b_name, stage_b_source_name(stage_b_name)) for
        stage_b_name in stage_b_names
    ])
    length(unique(last.(mappings))) == 66 &&
        all(last(mapping) in keys(stage_c_fields) for mapping in mappings) ||
        throw(ArgumentError("Stage B/Stage C shared schema relation differs"))
    for (stage_b_name, stage_c_name) in mappings
        left = stage_b_fields[stage_b_name]
        right = stage_c_fields[stage_c_name]
        left["dtype"] == right["dtype"] &&
            left["units"] == right["units"] &&
            schema_shape(left, stage_b) == schema_shape(right, stage_c) ||
            throw(
                ArgumentError(
                    "shared schema metadata differs for $stage_b_name",
                ),
            )
    end
    return mappings
end

"""
    bundle_inventory(root, schema_path, site, side, mappings, stage_c,
                     supplied_validation = nothing)

Build a canonical chronology and payload hash inventory from a validated
bundle; both cross-stage shared-inventory constructors call this seam.
"""
function bundle_inventory(
    root,
    schema_path,
    site,
    side,
    mappings,
    stage_c,
    supplied_validation = nothing,
)
    validation =
        isnothing(supplied_validation) ?
        Bundle.validate_bundle(root, schema_path) : supplied_validation
    validation.ok || throw(
        ArgumentError(
            "$site $side shared bundle is invalid: " *
            join(validation.issues, "; "),
        ),
    )
    manifest = validation.manifest
    fixed = record_map(manifest["field"], "$site $side fixed inventory")
    steps = manifest["step"]
    isempty(steps) && throw(ArgumentError("$site $side chronology is empty"))
    chronology = [
        string(step["index"], '\t', step["time_start"], '\t', step["time_end"]) for step in steps
    ]
    lines = String[]
    for (stage_b_name, stage_c_name) in mappings
        stage_b_name == "static.delzw" && continue
        name = stage_c ? stage_c_name : stage_b_name
        if haskey(fixed, name)
            push!(lines, record_line("fixed\t$stage_b_name", fixed[name]))
        else
            for step in steps
                records = record_map(
                    step["field"],
                    "$site $side step $(step["index"])",
                )
                haskey(records, name) || throw(
                    ArgumentError("$site $side step lacks shared field $name"),
                )
                coordinate = string(
                    "step\t",
                    step["index"],
                    '\t',
                    step["time_start"],
                    '\t',
                    step["time_end"],
                    '\t',
                    stage_b_name,
                )
                push!(lines, record_line(coordinate, records[name]))
            end
        end
    end
    return (; validation, manifest, fixed, steps, chronology, lines)
end

"""
    stage_b_shared_inventory(root, site, stage_c_schema_path,
                             validation = nothing)

Build the exact 66-field/date inventory for an extracted Stage B bundle. A
validated report supplied by `extract_stage_b_archive` avoids revalidating the
manifest; direct focused tests may omit it. Called by `verify_site_consistency`.
"""
function stage_b_shared_inventory(
    root,
    site,
    stage_c_schema_path,
    validation = nothing,
)
    mappings = validate_schema_relation(stage_c_schema_path)
    bundle = bundle_inventory(
        root,
        STAGE_B_SCHEMA_PATH,
        site,
        "Stage B",
        mappings,
        false,
        validation,
    )
    delzw = get(bundle.fixed, "static.delzw", nothing)
    isnothing(delzw) &&
        throw(ArgumentError("$site Stage B bundle lacks fixed static.delzw"))
    for step in bundle.steps
        coordinate = string(
            "step\t",
            step["index"],
            '\t',
            step["time_start"],
            '\t',
            step["time_end"],
            "\tstatic.delzw",
        )
        push!(bundle.lines, record_line(coordinate, delzw))
    end
    sort!(bundle.lines)
    return SharedInventory(
        site,
        66,
        length(bundle.steps),
        length(bundle.lines),
        bytes2hex(SHA.sha256(join(bundle.chronology, "\n"))),
        bytes2hex(SHA.sha256(join(bundle.lines, "\n"))),
        nothing,
    )
end

"""
    stage_c_shared_inventory(root, site, stage_c_schema_path)

Build the exact 66-field/date comparison inventory while a validated Stage C
archive is extracted. Called only by `consume_stage_c_archive`.
"""
function stage_c_shared_inventory(root, site, stage_c_schema_path)
    mappings = validate_schema_relation(stage_c_schema_path)
    bundle = bundle_inventory(
        root,
        stage_c_schema_path,
        site,
        "Stage C",
        mappings,
        true,
    )
    for step in bundle.steps
        records =
            record_map(step["field"], "$site Stage C step $(step["index"])")
        delzw = get(records, "initial.delzw", nothing)
        isnothing(delzw) &&
            throw(ArgumentError("$site Stage C step lacks initial.delzw"))
        coordinate = string(
            "step\t",
            step["index"],
            '\t',
            step["time_start"],
            '\t',
            step["time_end"],
            "\tstatic.delzw",
        )
        push!(bundle.lines, record_line(coordinate, delzw))
    end
    sort!(bundle.lines)
    static_value(name) = begin
        record = get(bundle.fixed, name, nothing)
        isnothing(record) &&
        throw(ArgumentError("$site Stage C bundle lacks $name"))
        get(record, "dtype", nothing) == "int32" && record["bytes"] == 4 ||
        throw(ArgumentError("$site Stage C $name is not scalar int32"))
        path = joinpath(root, record["path"])
        open(path) do io
            reinterpret(Int32, ltoh(read(io, UInt32)))
        end
    end
    configuration = SiteConfiguration(
        static_value("static.peatland_type"),
        static_value("static.moss_type"),
        static_value("static.mineral_mask"),
        static_value("static.turbation_on"),
    )
    return SharedInventory(
        site,
        66,
        length(bundle.steps),
        length(bundle.lines),
        bytes2hex(SHA.sha256(join(bundle.chronology, "\n"))),
        bytes2hex(SHA.sha256(join(bundle.lines, "\n"))),
        configuration,
    )
end

"""
    stage_b_extra_evidence_files(root, capture)

Validate the five canonical Stage B execution-evidence files against the
hashes recorded by the producer and return their archive-relative paths.
`expected_stage_b_files` uses this before exact member validation.
"""
function stage_b_extra_evidence_files(root, capture)
    provenance = get(capture, "provenance", Dict())
    return map(STAGE_B_EXTRA_EVIDENCE) do (key, filename)
        expected = get(provenance, key, nothing)
        valid_sha256(expected) ||
            throw(ArgumentError("Stage B capture provenance lacks $key"))
        relative = joinpath("evidence", filename)
        path = required_file(
            joinpath(root, relative),
            "Stage B $filename evidence",
        )
        file_sha256(path) == expected ||
            throw(ArgumentError("Stage B $filename evidence hash differs"))
        return relative
    end
end

"""
    expected_stage_b_files(root, manifest)

Build the exact Stage B control, payload, and evidence file set from a
validated manifest and capture receipt. `validate_stage_b_member_inventory`
uses this after extraction.
"""
function expected_stage_b_files(root, manifest)
    capture_path = joinpath(root, "capture_receipt.toml")
    capture =
        TOML.parsefile(required_file(capture_path, "Stage B capture receipt"))
    required_files = collect(stage_b_extra_evidence_files(root, capture))
    if get(capture, "stage_b_status", nothing) == "inactive"
        push!(required_files, joinpath("evidence", "inactive_stage_b.toml"))
    end
    return ArchiveInventory.expected_archive_files(
        manifest,
        ("manifest.toml", "capture_receipt.toml", "field_activity.toml"),
        "Stage B archive";
        evidence_documents = (get(capture, "provenance", Dict()),),
        required_files = Tuple(required_files),
    )
end

"""
    validate_stage_b_member_inventory(root, headers, validation)

Require extracted Stage B members to equal the validated manifest and receipt
inventory. `extract_stage_b_archive` calls this before exposing its callback.
"""
function validate_stage_b_member_inventory(root, headers, validation)
    expected_files = expected_stage_b_files(root, validation.manifest)
    return ArchiveInventory.validate_exact_archive_inventory(
        root,
        headers,
        expected_files,
        "Stage B archive",
    )
end

"""
    extract_stage_b_archive(callback, archive)

Validate unique and safe TAR headers, extract into a temporary directory,
validate the checked Stage B manifest/schema and exact declared member
inventory, then call `callback`. The callback may accept `(root, validation)`
or only `root`; the directory is removed on return. Called by
`verify_site_consistency`.
"""
function extract_stage_b_archive(callback, archive)
    headers = Tar.list(archive; strict = true)
    ArchiveInventory.validate_archive_headers(
        headers,
        "Stage B archive";
        required_files = (
            "manifest.toml",
            "capture_receipt.toml",
            "field_activity.toml",
        ),
    )
    return mktempdir() do root
        Tar.extract(archive, root)
        validation = Bundle.validate_bundle(root, STAGE_B_SCHEMA_PATH)
        validation.ok || throw(
            ArgumentError(
                "Stage B shared bundle is invalid: " *
                join(validation.issues, "; "),
            ),
        )
        validate_stage_b_member_inventory(root, headers, validation)
        return applicable(callback, root, validation) ?
               callback(root, validation) : callback(root)
    end
end

"""
    verify_site_consistency(context, site, stage_c_inventory,
                            stage_c_schema_path; trusted_stage_b_inventory)

Verify one mineral site's exact Stage B/Stage C shared inventory. The optional
trusted inventory is confined to the existing injected archive-consumer test
seam; the production caller always extracts and validates the promoted Stage B
package. Called by `consume_stage_c_campaign`.
"""
function verify_site_consistency(
    context,
    site,
    stage_c_inventory,
    stage_c_schema_path;
    trusted_stage_b_inventory = nothing,
)
    site in context.mineral_sites ||
        throw(ArgumentError("$site is not a Stage B mineral comparison site"))
    stage_b_inventory = if isnothing(trusted_stage_b_inventory)
        package = context.packages[site]
        extract_stage_b_archive(package.archive) do root, validation
            stage_b_shared_inventory(root, site, stage_c_schema_path, validation)
        end
    else
        trusted_stage_b_inventory
    end
    stage_b_inventory isa SharedInventory &&
        stage_c_inventory isa SharedInventory ||
        throw(ArgumentError("$site shared-field inventory type differs"))
    stage_b_inventory.site == site == stage_c_inventory.site ||
        throw(ArgumentError("$site shared-field inventory identity differs"))
    stage_b_inventory.field_count == stage_c_inventory.field_count == 66 ||
        throw(ArgumentError("$site shared-field count differs"))
    stage_b_inventory.step_count == stage_c_inventory.step_count ||
        throw(ArgumentError("$site shared chronology length differs"))
    stage_b_inventory.chronology_sha256 ==
    stage_c_inventory.chronology_sha256 ||
        throw(ArgumentError("$site shared chronology differs"))
    stage_b_inventory.comparison_count == stage_c_inventory.comparison_count ||
        throw(ArgumentError("$site shared comparison count differs"))
    stage_b_inventory.inventory_sha256 == stage_c_inventory.inventory_sha256 ||
        throw(ArgumentError("$site shared Stage B/Stage C payload differs"))
    package = context.packages[site]
    return (;
        site,
        field_count = 66,
        step_count = stage_c_inventory.step_count,
        comparison_count = stage_c_inventory.comparison_count,
        chronology_sha256 = stage_c_inventory.chronology_sha256,
        comparison_inventory_sha256 = stage_c_inventory.inventory_sha256,
        stage_b_archive_sha256 = package.archive_sha256,
        stage_b_receipt_sha256 = package.receipt_sha256,
        maximum_absolute_error = 0.0,
        exact = true,
    )
end

"""
    validate_site_pathways(context, site, inventory, observed_pathways)

Compare site-specific static pathway expectations with measured activity;
`consume_stage_c_campaign` publishes the returned per-path records.
"""
function validate_site_pathways(context, site, inventory, observed_pathways)
    inventory isa SharedInventory && !isnothing(inventory.configuration) ||
        throw(ArgumentError("$site lacks Stage C static pathway configuration"))
    configuration = inventory.configuration
    observed = Set(String.(observed_pathways))
    allowed = Set(("peat", "moss", "mineral_turbation"))
    observed ⊆ allowed ||
        throw(ArgumentError("$site contains an unknown pathway activation"))
    expected =
        Dict("peat" => false, "moss" => false, "mineral_turbation" => false)
    if site == "CA-Mer"
        configuration.peatland_type == 1 &&
            configuration.moss_type == 1 &&
            configuration.mineral_mask == 0 || throw(
            ArgumentError("CA-Mer Stage C Bog/Sphagnum configuration differs"),
        )
        expected["peat"] = true
        expected["moss"] = true
    elseif site == "CA-WP1"
        configuration.peatland_type == 2 &&
            configuration.moss_type == 1 &&
            configuration.mineral_mask == 0 || throw(
            ArgumentError("CA-WP1 Stage C Fen/Sphagnum configuration differs"),
        )
        expected["peat"] = true
        expected["moss"] = true
    else
        configuration.peatland_type == 0 &&
            configuration.moss_type == 0 &&
            configuration.mineral_mask == 1 ||
            throw(ArgumentError("$site Stage C mineral configuration differs"))
        expected["mineral_turbation"] =
            configuration.turbation_on != 0 &&
            context.packages[site].turbation_observed
    end
    records = [
        Dict(
            "name" => name,
            "expected_active" => expected[name],
            "observed_active" => name in observed,
            "status" =>
                expected[name] == (name in observed) ? "match" : "mismatch",
        ) for name in sort!(collect(keys(expected)))
    ]
    all(record -> record["status"] == "match", records) ||
        throw(ArgumentError("$site pathway activation differs"))
    return records
end

"""
    inactive_lineage(context)

Return the two hash-bound inactive Stage B applicability package records for
CA-Mer and CA-WP1. `consume_stage_c_campaign` publishes them as lineage and
does not include them in the 57-site numeric denominator.
"""
function inactive_lineage(context)
    return [
        begin
            package = context.packages[site]
            Dict(
                "site" => site,
                "stage_b_status" => "inactive",
                "deferred_issue" => 108,
                "archive_sha256" => package.archive_sha256,
                "archive_receipt_sha256" => package.receipt_sha256,
            )
        end for site in sort!(collect(SPECIALIZED_STAGE_C_SITES))
    ]
end

end
