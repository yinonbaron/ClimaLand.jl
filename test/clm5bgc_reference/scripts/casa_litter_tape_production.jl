module CASALitterTapeProduction

import DelimitedFiles
import NCDatasets
import TOML
import ClimaLand

include(joinpath(@__DIR__, "casa_litter_tape.jl"))

using .CASALitterTape

export AssetFile,
    ProductionConfig,
    SiteAssets,
    generate_production_bundle,
    held_daily_forcing!,
    load_production_config,
    main,
    sha256sum,
    validate_production_assets

const PRODUCTION_SCHEMA = "climaland-casa-clm5bgc-litter-tape-production"
const PRODUCTION_SCHEMA_VERSION = 1
const SECONDS_PER_DAY = 86400
const CANONICAL_SITE_IDENTITIES = Dict(
    "temperate_freezethaw" =>
        (cell_id = 10630, pft = 12, grid_i = 111, grid_j = 70),
    "semiarid_drydown" =>
        (cell_id = 152, pft = 10, grid_i = 2, grid_j = 56),
    "wet_tropical" => (cell_id = 11568, pft = 2, grid_i = 121, grid_j = 48),
    "boreal_permafrost" =>
        (cell_id = 3923, pft = 7, grid_i = 41, grid_j = 83),
)
const CANONICAL_SITE_ORDER = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)
const TEMPORAL_SEMANTICS = "start-state CASA turnover; end-of-interval record"
const RECEIVER_POLICY = "CASA turnover enters CLM transported carbon input only"

struct AssetFile
    role::String
    path::String
    sha256::String
end

struct SiteAssets
    site_id::String
    cell_id::Int
    pft::Int
    grid_i::Int
    grid_j::Int
    coverage_grid::AssetFile
    checkpoint::AssetFile
    forcing::Vector{AssetFile}
end

struct ProductionConfig
    source::String
    provider::AssetFile
    output_directory::String
    nsteps::Int
    calendar_alignment::String
    sites::Vector{SiteAssets}
end

sha256sum(path) = CASALitterTape.sha256sum(path)

function required(record, key, context)
    haskey(record, key) ||
        throw(ArgumentError("$context is missing required key `$key`"))
    return record[key]
end

function asset_file(record, role, directory)
    path = String(required(record, "path", "$role asset"))
    path =
        isabspath(path) ? normpath(path) : normpath(joinpath(directory, path))
    sha256 = lowercase(String(required(record, "sha256", "$role asset")))
    occursin(r"^[0-9a-f]{64}$", sha256) ||
        throw(ArgumentError("$role asset SHA-256 must contain 64 hex digits"))
    return AssetFile(String(role), path, sha256)
end

function site_assets(record, directory)
    site_id = String(required(record, "id", "site record"))
    haskey(CANONICAL_SITE_IDENTITIES, site_id) ||
        throw(ArgumentError("unknown CASA litter-tape reference site $site_id"))
    expected = CANONICAL_SITE_IDENTITIES[site_id]
    identity = (
        cell_id = Int(required(record, "cell_id", site_id)),
        pft = Int(required(record, "pft", site_id)),
        grid_i = Int(required(record, "grid_i", site_id)),
        grid_j = Int(required(record, "grid_j", site_id)),
    )
    identity == expected || throw(
        ArgumentError(
            "$site_id identity does not match canonical CASA cell/PFT/grid indices",
        ),
    )
    forcing = [
        asset_file(item, required(item, "role", "$site_id forcing"), directory) for item in required(record, "forcing", site_id)
    ]
    isempty(forcing) &&
        throw(ArgumentError("$site_id must declare forcing provenance"))
    count(asset -> asset.role == "meteorology", forcing) > 0 || throw(
        ArgumentError(
            "$site_id must declare at least one meteorology forcing file",
        ),
    )
    return SiteAssets(
        site_id,
        identity.cell_id,
        identity.pft,
        identity.grid_i,
        identity.grid_j,
        asset_file(
            required(record, "coverage_grid", site_id),
            "coverage_grid",
            directory,
        ),
        asset_file(
            required(record, "checkpoint", site_id),
            "checkpoint",
            directory,
        ),
        forcing,
    )
end

"Load the production contract without opening or trusting any declared asset."
function load_production_config(path)
    source = abspath(path)
    config = TOML.parsefile(source)
    required(config, "schema", "production config") == PRODUCTION_SCHEMA ||
        throw(ArgumentError("unexpected CASA litter-tape production schema"))
    Int(required(config, "schema_version", "production config")) ==
    PRODUCTION_SCHEMA_VERSION || throw(
        ArgumentError("unexpected CASA litter-tape production schema version"),
    )
    directory = dirname(source)
    sites =
        site_assets.(
            required(config, "site", "production config"),
            Ref(directory),
        )
    getproperty.(sites, :site_id) == collect(CANONICAL_SITE_ORDER) || throw(
        ArgumentError("production sites must appear once in canonical order"),
    )
    nsteps = Int(required(config, "nsteps", "production config"))
    nsteps > 0 || throw(ArgumentError("production nsteps must be positive"))
    nsteps <= 365 * 48 ||
        throw(ArgumentError("production tape cannot exceed one no-leap year"))
    output = String(required(config, "output_directory", "production config"))
    output = isabspath(output) ? output : normpath(joinpath(directory, output))
    alignment =
        String(required(config, "calendar_alignment", "production config"))
    isempty(alignment) &&
        throw(ArgumentError("calendar alignment must not be empty"))
    return ProductionConfig(
        source,
        asset_file(
            required(config, "provider", "production config"),
            "provider",
            directory,
        ),
        output,
        nsteps,
        alignment,
        sites,
    )
end

function validate_asset(asset::AssetFile)
    isfile(asset.path) ||
        throw(ArgumentError("$(asset.role) asset is missing: $(asset.path)"))
    actual = sha256sum(asset.path)
    actual == asset.sha256 || throw(
        ArgumentError(
            "$(asset.role) asset checksum mismatch: $(asset.path); expected $(asset.sha256), found $actual",
        ),
    )
    return nothing
end

function coverage_row(site::SiteAssets)
    data, header = DelimitedFiles.readdlm(
        site.coverage_grid.path,
        ',',
        Any,
        '\n';
        header = true,
    )
    names = strip.(String.(vec(header)))
    columns = Dict(name => index for (index, name) in enumerate(names))
    required_columns = ("ijcam", "ivt_igbp", "ilat", "ilon")
    all(haskey(columns, name) for name in required_columns) || throw(
        ArgumentError(
            "coverage grid lacks CASA identity columns: $(site.coverage_grid.path)",
        ),
    )
    matches = findall(
        row -> Int(data[row, columns["ijcam"]]) == site.cell_id,
        axes(data, 1),
    )
    length(matches) == 1 || throw(
        ArgumentError(
            "coverage grid does not contain exactly one row for $(site.site_id) cell $(site.cell_id)",
        ),
    )
    return data[only(matches), :], columns
end

function validate_grid_coverage(site::SiteAssets)
    row, columns = coverage_row(site)
    Int(row[columns["ivt_igbp"]]) == site.pft ||
        throw(ArgumentError("coverage-grid PFT does not match $(site.site_id)"))
    Int(row[columns["ilon"]]) == site.grid_i || throw(
        ArgumentError(
            "coverage-grid longitude index does not match $(site.site_id)",
        ),
    )
    Int(row[columns["ilat"]]) == site.grid_j || throw(
        ArgumentError(
            "coverage-grid latitude index does not match $(site.site_id)",
        ),
    )
    return nothing
end

function forcing_site_value(variable, site::SiteAssets; cell_index = nothing)
    dimensions = String.(NCDatasets.dimnames(variable))
    if Tuple(dimensions) == ("cell",)
        isnothing(cell_index) && throw(
            ArgumentError(
                "packed forcing requires a verified cell index for $(site.site_id)",
            ),
        )
        cell_index in axes(variable, 1) || throw(
            ArgumentError(
                "forcing cell dimension does not cover $(site.site_id)",
            ),
        )
        return variable[cell_index]
    end
    Set(dimensions) == Set(("lon", "lat")) || throw(
        ArgumentError(
            "forcing cell variable must have lon and lat dimensions or one packed cell dimension; found $(Tuple(dimensions))",
        ),
    )
    indices = map(dimensions) do dimension
        index = dimension == "lon" ? site.grid_i : site.grid_j
        axis = axes(variable, findfirst(==(dimension), dimensions))
        index in axis || throw(
            ArgumentError(
                "forcing $dimension dimension does not cover $(site.site_id)",
            ),
        )
        index
    end
    return variable[indices...]
end

function validate_meteorology_coverage(site::SiteAssets, asset::AssetFile)
    NCDatasets.NCDataset(asset.path) do dataset
        for name in ("cellid", "cellMissing", "landfrac")
            haskey(dataset, name) || throw(
                ArgumentError(
                    "meteorology forcing lacks `$name`: $(asset.path)",
                ),
            )
        end
        cellid = dataset["cellid"].var
        cell_dimensions = String.(NCDatasets.dimnames(cellid))
        cell_index = if Tuple(cell_dimensions) == ("cell",)
            matches = findall(==(site.cell_id), Int.(cellid[:]))
            length(matches) == 1 || throw(
                ArgumentError(
                    "packed meteorology does not contain exactly one cell $(site.cell_id) for $(site.site_id)",
                ),
            )
            only(matches)
        else
            nothing
        end
        forcing_site_value(cellid, site; cell_index) == site.cell_id || throw(
            ArgumentError(
                "meteorology forcing cell identity does not match $(site.site_id)",
            ),
        )
        iszero(
            forcing_site_value(dataset["cellMissing"].var, site; cell_index),
        ) || throw(
            ArgumentError(
                "meteorology forcing marks $(site.site_id) as missing",
            ),
        )
        forcing_site_value(dataset["landfrac"].var, site; cell_index) > 0 ||
            throw(
                ArgumentError(
                    "meteorology forcing excludes $(site.site_id) from land",
                ),
            )
    end
    return nothing
end

"Verify every source hash and exact CASA/forcing cell before generation."
function validate_production_assets(config::ProductionConfig)
    validate_asset(config.provider)
    for site in config.sites
        validate_asset(site.coverage_grid)
        validate_grid_coverage(site)
        validate_asset(site.checkpoint)
        for forcing in site.forcing
            validate_asset(forcing)
            forcing.role == "meteorology" &&
                validate_meteorology_coverage(site, forcing)
        end
    end
    return nothing
end

"Wrap a daily forcing update so repeated half-hour calls retain held values."
function held_daily_forcing!(update_daily!)
    last_day = Ref(0)
    return function (time)
        isfinite(time) && time >= 0 ||
            throw(ArgumentError("forcing time must be finite and nonnegative"))
        day = fld(Int(time), SECONDS_PER_DAY) + 1
        1 <= day <= 365 ||
            throw(ArgumentError("forcing time lies outside the no-leap year"))
        if day != last_day[]
            Base.invokelatest(update_daily!, day)
            last_day[] = day
        end
        return nothing
    end
end

function load_provider(config::ProductionConfig)
    provider = Base.include(@__MODULE__, config.provider.path)
    hasproperty(provider, :build_site) || throw(
        ArgumentError("provider script must return a value with `build_site`"),
    )
    return provider
end

function provider_site(provider, site)
    setup = Base.invokelatest(provider.build_site, site)
    for property in (:model, :adapter, :layer_geometry, :update_daily_forcing!)
        hasproperty(setup, property) || throw(
            ArgumentError(
                "provider setup for $(site.site_id) is missing `$property`",
            ),
        )
    end
    return setup
end

function initialize_from_checkpoint!(Y, model, checkpoint)
    ClimaLand.set_initial_conditions_from_checkpoint!(Y, checkpoint.path)
    return nothing
end

function tape_provenance(config, site)
    return CASALitterTape.LitterTapeProvenance(
        CASALitterTape.ProvenanceFile(
            site.checkpoint.path,
            site.checkpoint.sha256,
        ),
        [
            CASALitterTape.ProvenanceFile(asset.path, asset.sha256) for
            asset in site.forcing
        ],
        config.calendar_alignment,
    )
end

function site_identity(site, config)
    return Dict(
        "cell_id" => site.cell_id,
        "pft" => site.pft,
        "grid_i" => site.grid_i,
        "grid_j" => site.grid_j,
        "coverage_grid" => site.coverage_grid.path,
        "coverage_grid_sha256" => site.coverage_grid.sha256,
        "provider" => config.provider.path,
        "provider_sha256" => config.provider.sha256,
        "forcing_assets" => [
            Dict(
                "role" => asset.role,
                "path" => asset.path,
                "sha256" => asset.sha256,
            ) for asset in site.forcing
        ],
    )
end

"Generate and validate all four production tapes from verified external assets."
function generate_production_bundle(
    config::ProductionConfig;
    provider = nothing,
)
    validate_production_assets(config)
    isnothing(provider) && (provider = load_provider(config))
    mkpath(config.output_directory)
    entries = CASALitterTape.BundleEntry[]
    provenances = Dict{String, CASALitterTape.LitterTapeProvenance}()
    identities = Dict{String, Any}()
    shared_metadata = nothing
    for site in config.sites
        setup = provider_site(provider, site)
        provenance = tape_provenance(config, site)
        metadata = CASALitterTape.LitterTapeMetadata(;
            site_id = site.site_id,
            calendar = "365_day",
            interval_seconds = 1800.0,
            layer_geometry = String(setup.layer_geometry),
            bedrock_layer = setup.adapter.bedrock_layer,
            temporal_semantics = TEMPORAL_SEMANTICS,
            receiver_policy = RECEIVER_POLICY,
        )
        path = joinpath(config.output_directory, "$(site.site_id).nc")
        try
            CASALitterTape.generate_litter_tape(
                path,
                setup.model,
                setup.adapter;
                metadata,
                provenance,
                nsteps = config.nsteps,
                initialize_state! = Y -> initialize_from_checkpoint!(
                    Y,
                    setup.model,
                    site.checkpoint,
                ),
                update_forcing! = held_daily_forcing!(
                    setup.update_daily_forcing!,
                ),
            )
        finally
            hasproperty(setup, :close!) && Base.invokelatest(setup.close!)
        end
        push!(
            entries,
            CASALitterTape.BundleEntry(
                site.site_id,
                basename(path),
                sha256sum(path),
            ),
        )
        provenances[site.site_id] = provenance
        identities[site.site_id] = site_identity(site, config)
        isnothing(shared_metadata) && (shared_metadata = metadata)
    end
    manifest = CASALitterTape.write_bundle_manifest(
        config.output_directory,
        entries,
        shared_metadata,
        provenances;
        site_identity = identities,
    )
    report = CASALitterTape.validate_litter_tape_bundle(manifest)
    report.valid || throw(ArgumentError(join(report.errors, "; ")))
    return manifest
end

function usage_error(message)
    throw(ArgumentError("$message; usage: --config PATH [--check-assets]"))
end

function parse_arguments(arguments)
    config = nothing
    check_assets = false
    index = 1
    while index <= length(arguments)
        argument = arguments[index]
        if argument == "--config"
            index == length(arguments) &&
                usage_error("--config requires a path")
            index += 1
            config = arguments[index]
        elseif argument == "--check-assets"
            check_assets = true
        else
            usage_error("unknown argument `$argument`")
        end
        index += 1
    end
    isnothing(config) && usage_error("--config is required")
    return (; config, check_assets)
end

function main(arguments = ARGS)
    options = parse_arguments(arguments)
    config = load_production_config(options.config)
    if options.check_assets
        validate_production_assets(config)
        println("validated exact four-site CASA assets from $(config.source)")
    else
        provider = load_provider(config)
        manifest =
            Base.invokelatest(generate_production_bundle, config; provider)
        println(manifest)
    end
    return 0
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(CASALitterTapeProduction.main())
end
