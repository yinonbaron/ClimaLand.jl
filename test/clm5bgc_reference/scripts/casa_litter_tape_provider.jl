module CASALitterTapeProvider

import ClimaLand
import SHA
import TOML

include(
    joinpath(
        @__DIR__,
        "..",
        "..",
        "testbed_validation",
        "selected_casa_workflow.jl",
    ),
)

const SelectedCASA = TestbedSelectedCASAWorkflow
const ReferenceCells = TestbedReferenceCellComparisons
const CLM5BGC = ClimaLand.Soil.Biogeochemistry.CLM5BGC

export build_site

const REQUIRED_ASSET_ROLES = (
    "meteorology",
    "soil",
    "casa_c_parameters",
    "phenology",
    "fixture_manifest",
    "checkpoint_bundle",
)
const BEDROCK_LAYER = Dict(
    "temperate_freezethaw" => 20,
    "semiarid_drydown" => 20,
    "wet_tropical" => 20,
    "boreal_permafrost" => 9,
)
const CLM_20SL_LAYER_THICKNESSES = Float64[
    0.02,
    0.04,
    0.06,
    0.08,
    0.12,
    0.16,
    0.20,
    0.24,
    0.28,
    0.32,
    0.36,
    0.40,
    0.44,
    0.54,
    0.64,
    0.74,
    0.84,
    0.94,
    1.04,
    1.14,
]
const CLM_DECOMPOSITION_EFOLDING_DEPTH = 10.0

function asset_paths(site)
    by_role = Dict{String, String}()
    for asset in site.forcing
        role = String(asset.role)
        role in REQUIRED_ASSET_ROLES || throw(
            ArgumentError(
                "unsupported concrete CASA provider asset role `$role`",
            ),
        )
        haskey(by_role, role) && throw(
            ArgumentError(
                "concrete CASA provider requires exactly one `$role` asset",
            ),
        )
        by_role[role] = asset.path
    end
    missing = filter(role -> !haskey(by_role, role), REQUIRED_ASSET_ROLES)
    isempty(missing) || throw(
        ArgumentError(
            "concrete CASA provider is missing required assets: $(join(missing, ", "))",
        ),
    )
    return by_role
end

function role_asset(site, role)
    matches = filter(asset -> asset.role == role, site.forcing)
    length(matches) == 1 ||
        error("validated provider role `$role` is not unique")
    return only(matches)
end

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

function verify_path_record(path, digest, label)
    path = String(path)
    isfile(path) || throw(ArgumentError("$label is missing: $path"))
    lowercase(String(digest)) == sha256sum(path) ||
        throw(ArgumentError("$label SHA-256 does not match its file"))
    return nothing
end

function verify_file_record(record, asset, label)
    normpath(abspath(String(record["path"]))) ==
    normpath(abspath(asset.path)) || throw(
        ArgumentError("$label path does not match the declared provider asset"),
    )
    lowercase(String(record["sha256"])) == asset.sha256 || throw(
        ArgumentError(
            "$label SHA-256 does not match the declared provider asset",
        ),
    )
    return nothing
end

function validate_manifest_linkage(site, paths)
    fixture_asset = role_asset(site, "fixture_manifest")
    fixture = TOML.parsefile(fixture_asset.path)
    get(fixture, "schema", nothing) ==
    "climaland-casa-four-site-input-fixture" ||
        throw(ArgumentError("unexpected CASA four-site fixture schema"))
    get(fixture, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unexpected CASA four-site fixture schema version"))
    audit = get(fixture, "audit", Dict())
    all(
        get(audit, key, false) === true for key in (
            "archive_members_match_extracted_sources",
            "source_selection_exact",
            "fixture_roundtrip_exact",
            "repository_inputs_match_commit",
        )
    ) || throw(ArgumentError("CASA fixture audit is incomplete"))
    files = get(fixture, "file", Dict())
    for (role, name) in (
        "meteorology" => "forcing",
        "soil" => "soil",
        "casa_c_parameters" => "casa_c_parameters",
        "phenology" => "phenology",
    )
        haskey(files, name) ||
            throw(ArgumentError("CASA fixture manifest is missing `$name`"))
        verify_file_record(
            files[name],
            role_asset(site, role),
            "fixture `$name`",
        )
    end
    haskey(files, "grid") ||
        throw(ArgumentError("CASA fixture manifest is missing `grid`"))
    verify_file_record(files["grid"], site.coverage_grid, "fixture `grid`")

    bundle = TOML.parsefile(paths["checkpoint_bundle"])
    get(bundle, "schema", nothing) ==
    "climaland-casa-prehistorical-checkpoints" ||
        throw(ArgumentError("unexpected CASA checkpoint bundle schema"))
    get(bundle, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unexpected CASA checkpoint bundle schema version"))
    get(bundle, "status", nothing) == "complete" ||
        throw(ArgumentError("CASA checkpoint bundle is not complete"))
    get(bundle, "configuration", nothing) == "CASA carbon-only" ||
        throw(ArgumentError("CASA checkpoint bundle is not carbon-only"))
    get(bundle, "handoff_stage", nothing) == "normal_spin" || throw(
        ArgumentError("CASA checkpoint bundle handoff is not normal_spin"),
    )
    get(bundle, "source_commit", nothing) ==
    "27ae1a0b673411642cd780ecad66d1c8f84e6a58" || throw(
        ArgumentError("CASA checkpoint bundle source commit is not pinned"),
    )
    verify_file_record(
        Dict(
            "path" => bundle["fixture_manifest"],
            "sha256" => bundle["fixture_manifest_sha256"],
        ),
        fixture_asset,
        "checkpoint fixture manifest",
    )
    sites = filter(record -> record["id"] == site.site_id, bundle["site"])
    length(sites) == 1 ||
        throw(ArgumentError("checkpoint bundle site is missing or duplicated"))
    record = only(sites)
    for name in ("cell_id", "pft", "grid_i", "grid_j")
        Int(record[name]) == getproperty(site, Symbol(name)) ||
            throw(ArgumentError("checkpoint bundle site identity mismatch"))
    end
    get(record, "checkpoint_components", Any[]) == ["casa_plant"] ||
        throw(ArgumentError("checkpoint bundle is not CASA-plant-only"))
    verify_file_record(
        Dict(
            "path" => record["checkpoint"],
            "sha256" => record["checkpoint_sha256"],
        ),
        site.checkpoint,
        "site checkpoint",
    )

    for (path_key, hash_key, label) in (
        (
            "source_four_point_checkpoint",
            "source_four_point_checkpoint_sha256",
            "source four-point checkpoint",
        ),
        (
            "workflow_manifest",
            "workflow_manifest_sha256",
            "normal-spin workflow manifest",
        ),
    )
        haskey(record, path_key) && haskey(record, hash_key) ||
            throw(ArgumentError("checkpoint bundle is missing $label linkage"))
        verify_path_record(record[path_key], record[hash_key], label)
    end

    validation_record = get(bundle, "independent_fortran_validation", nothing)
    validation_record isa AbstractDict ||
        throw(ArgumentError("checkpoint bundle lacks independent Fortran validation"))
    get(validation_record, "accepted", false) === true ||
        throw(ArgumentError("checkpoint bundle Fortran validation is not accepted"))
    for key in ("path", "sha256")
        haskey(validation_record, key) ||
            throw(ArgumentError("Fortran validation record is missing `$key`"))
    end
    verify_path_record(
        validation_record["path"],
        validation_record["sha256"],
        "independent Fortran validation report",
    )
    validation = TOML.parsefile(validation_record["path"])
    get(validation, "schema", nothing) ==
    "climaland-casa-fortran-handoff-validation" ||
        throw(ArgumentError("unexpected Fortran handoff validation schema"))
    get(validation, "schema_version", nothing) == 1 ||
        throw(ArgumentError("unexpected Fortran handoff validation version"))
    get(validation, "accepted", false) === true ||
        throw(ArgumentError("independent Fortran validation is not accepted"))
    get(validation, "source_commit", nothing) == bundle["source_commit"] ||
        throw(ArgumentError("Fortran validation source commit differs"))
    get(get(validation, "comparison", Dict()), "all_match", false) === true ||
        throw(ArgumentError("fresh-Fortran handoff comparison did not match"))
    Int.(get(validation, "cell_ids", Int[])) ==
    [10630, 152, 11568, 3923] ||
        throw(ArgumentError("Fortran validation cells are not canonical"))
    for (
        report_path_key,
        report_hash_key,
        bundle_path_key,
        bundle_hash_key,
        label,
    ) in (
        (
            "checkpoint",
            "checkpoint_sha256",
            "source_four_point_checkpoint",
            "source_four_point_checkpoint_sha256",
            "validated source checkpoint",
        ),
        (
            "workflow_manifest",
            "workflow_manifest_sha256",
            "workflow_manifest",
            "workflow_manifest_sha256",
            "validated normal-spin workflow",
        ),
    )
        get(validation, report_path_key, nothing) == record[bundle_path_key] &&
            get(validation, report_hash_key, nothing) ==
            record[bundle_hash_key] ||
            throw(ArgumentError("$label linkage differs from the bundle"))
    end
    for (path_key, hash_key, label) in (
        (
            "fortran_boundary",
            "fortran_boundary_sha256",
            "fresh Fortran boundary",
        ),
        (
            "fortran_workflow_metadata",
            "fortran_workflow_metadata_sha256",
            "fresh Fortran workflow metadata",
        ),
    )
        haskey(validation, path_key) && haskey(validation, hash_key) ||
            throw(ArgumentError("Fortran validation is missing $label"))
        verify_path_record(validation[path_key], validation[hash_key], label)
    end
    return nothing
end

function site_collection(site, paths)
    cell = ReferenceCells.ReferenceCell(
        site.cell_id,
        site.pft,
        ["issue 85 CASA litter boundary"],
    )
    files = Dict(
        "forcing" => paths["meteorology"],
        "grid" => site.coverage_grid.path,
        "soil" => paths["soil"],
        "casa_c_parameters" => paths["casa_c_parameters"],
        "phenology" => paths["phenology"],
    )
    return ReferenceCells.ReferenceCellCollection(
        "issue-85 $(site.site_id)",
        [cell],
        Dict{String, Any}(),
        files,
    )
end

function fixed_interval_plant(selected_parameters)
    FT = Float64
    buffers = (;
        gpp = Ref(zero(FT)),
        air_temperature = Ref(zero(FT)),
        soil_temperature = Ref(zero(FT)),
        water_stress = Ref(zero(FT)),
        phase = Ref(zero(FT)),
    )
    drivers = ClimaLand.Vegetation.CASA.PrescribedDrivers(
        _ -> buffers.gpp[],
        _ -> buffers.air_temperature[],
        _ -> buffers.soil_temperature[],
        _ -> buffers.water_stress[],
        _ -> buffers.phase[],
        _ -> one(FT),
        _ -> zero(FT),
    )
    return ClimaLand.Vegetation.CASA.CASAPlantModel{FT}(;
        parameters = SelectedCASA.native_casa().carbon_only_plant_parameters(
            selected_parameters,
        ),
        drivers,
        domain = ClimaLand.Domains.Point(; z_sfc = zero(FT)),
        temporal_mode = ClimaLand.Vegetation.CASA.FixedInterval(FT(1800)),
    ),
    buffers
end

function update_point_forcing!(setup, buffers, day)
    SelectedCASA.update_forcing!(setup.forcing, nothing, day, 0.0)
    for name in keys(buffers)
        source = getproperty(setup.buffers, name)
        values = vec(Array(parent(source)))
        isempty(values) && error("forcing buffer is empty")
        all(==(first(values)), values) ||
            error("forcing buffer is not spatially constant")
        getproperty(buffers, name)[] = first(values)
    end
    return nothing
end

function litter_adapter(site, selected_parameters)
    haskey(BEDROCK_LAYER, site.site_id) || throw(
        ArgumentError("unsupported CASA litter-tape site $(site.site_id)"),
    )
    geometry = CLM5BGC.layer_geometry(
        CLM_20SL_LAYER_THICKNESSES;
        bedrock_layer = BEDROCK_LAYER[site.site_id],
    )
    parameters = ClimaLand.CLM5BGCLitterCouplingParameters{Float64}(;
        leaf_metabolic_fraction = SelectedCASA.native_casa().metabolic_fraction(
            selected_parameters,
            :leaf,
        ),
        root_metabolic_fraction = SelectedCASA.native_casa().metabolic_fraction(
            selected_parameters,
            :root,
        ),
        leaf_lignin_fraction = selected_parameters.lignin_leaf,
        root_lignin_fraction = selected_parameters.lignin_root,
        leaf_efolding_depth = CLM_DECOMPOSITION_EFOLDING_DEPTH,
        rooting_depth = selected_parameters.root_depth,
    )
    return ClimaLand.CASACLM5BGCLitterAdapter(parameters, geometry)
end

"Build one exact production site from the checkpoint producer's fixture assets."
function build_site(site)
    paths = asset_paths(site)
    validate_manifest_linkage(site, paths)
    collection = site_collection(site, paths)
    setup = SelectedCASA.load_setup(:carbon_only; collection)
    length(setup.grid) == 1 ||
        error("provider setup must contain one CASA cell")
    point = only(setup.grid)
    (point.cell_id, point.pft) == (site.cell_id, site.pft) || throw(
        ArgumentError(
            "provider fixture cell/PFT does not match $(site.site_id)",
        ),
    )
    selected_parameters = setup.normal.parameters[site.pft]
    model, buffers = fixed_interval_plant(selected_parameters)
    adapter = litter_adapter(site, selected_parameters)
    return (;
        model,
        adapter,
        selected_parameters,
        layer_geometry = "CLM 20-layer 8.6 m decomposition column",
        update_daily_forcing! = day ->
            update_point_forcing!(setup, buffers, day),
        close! = () -> nothing,
    )
end

end


(; build_site = CASALitterTapeProvider.build_site)
