module CASACLM5BGCHybridProvider

import ClimaLand
import SHA

const CLM5BGC = ClimaLand.Soil.Biogeochemistry.CLM5BGC
const PlantCASA = ClimaLand.Vegetation.CASA
const POOL_VARIABLES = map(pool -> Symbol(:c_, pool), CLM5BGC.POOL_NAMES)
const REQUIRED_ASSET_ROLES = (
    "meteorology",
    "soil",
    "casa_c_parameters",
    "phenology",
    "fixture_manifest",
    "checkpoint_bundle",
)
const INTERVAL_SECONDS = 1800.0

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

function checked_path(path, digest, directory, label)
    resolved =
        isabspath(path) ? normpath(path) : normpath(joinpath(directory, path))
    isfile(resolved) || error("$label is missing: $resolved")
    actual = sha256sum(resolved)
    actual == lowercase(String(digest)) ||
        error("$label checksum mismatch: $resolved")
    return resolved
end

function checked_site_assets(reference)
    record = reference.casa_site_record
    manifest_directory = dirname(reference.casa_manifest_path)
    String(record["id"]) == String(reference.site) ||
        error("CASA manifest site identity differs from the reduced output")
    identities = (
        Int(record["cell_id"]),
        Int(record["pft"]),
        Int(record["grid_i"]),
        Int(record["grid_j"]),
    )
    forcing_records = get(record, "forcing_assets", Any[])
    roles = String.(getindex.(forcing_records, "role"))
    sort(collect(roles)) == sort(collect(REQUIRED_ASSET_ROLES)) ||
        error("CASA manifest forcing asset roles are incomplete or repeated")
    forcing = map(forcing_records) do asset
        role = String(asset["role"])
        path = checked_path(
            String(asset["path"]),
            String(asset["sha256"]),
            manifest_directory,
            "$role forcing asset",
        )
        (; role, path, sha256 = lowercase(String(asset["sha256"])))
    end
    coverage_grid = checked_path(
        String(record["coverage_grid"]),
        String(record["coverage_grid_sha256"]),
        manifest_directory,
        "CASA coverage grid",
    )
    provider = checked_path(
        String(record["provider"]),
        String(record["provider_sha256"]),
        manifest_directory,
        "CASA tape provider",
    )
    checkpoint_record = record["provenance"]["initial_checkpoint"]
    checkpoint = checked_path(
        String(checkpoint_record["source"]),
        String(checkpoint_record["sha256"]),
        manifest_directory,
        "CASA initial checkpoint",
    )
    site = (;
        site_id = String(reference.site),
        cell_id = identities[1],
        pft = identities[2],
        grid_i = identities[3],
        grid_j = identities[4],
        coverage_grid = (;
            path = coverage_grid,
            sha256 = lowercase(String(record["coverage_grid_sha256"])),
        ),
        checkpoint = (;
            path = checkpoint,
            sha256 = lowercase(String(checkpoint_record["sha256"])),
        ),
        forcing,
    )
    return (; site, provider, checkpoint)
end

function load_tape_provider(path)
    container = Module(gensym(:CASALitterTapeProviderContainer))
    provider = Base.include(container, path)
    hasproperty(provider, :build_site) ||
        error("pinned CASA tape provider does not expose build_site")
    return provider
end

function record_index(time, record_count)
    isfinite(time) && time >= 0 ||
        throw(ArgumentError("driver time must be finite and nonnegative"))
    index = max(1, ceil(Int, time / INTERVAL_SECONDS))
    index <= record_count ||
        throw(ArgumentError("driver time exceeds the recorded reference"))
    return index
end

function layer_driver(values, geometry)
    size(values, 1) == length(geometry) ||
        throw(ArgumentError("driver layer count differs from CLM geometry"))
    centers = -reverse(geometry.node_depth[1:length(geometry)])
    record_count = size(values, 2)
    return function (z, time)
        layer = argmin(abs.(centers .- z))
        isapprox(centers[layer], z; rtol = 0, atol = 64eps(Float64)) || throw(
            ArgumentError("driver queried outside the recorded CLM nodes"),
        )
        return values[layer, record_index(time, record_count)]
    end
end

function node_driver(values, geometry)
    size(values, 1) == length(geometry.node_depth) ||
        throw(ArgumentError("driver node count differs from CLM geometry"))
    nodes = -geometry.node_depth
    record_count = size(values, 2)
    return function (z, time)
        node = argmin(abs.(nodes .- z))
        isapprox(nodes[node], z; rtol = 0, atol = 64eps(Float64)) || throw(
            ArgumentError("driver queried outside the recorded CLM nodes"),
        )
        return values[node, record_index(time, record_count)]
    end
end

function plant_on_surface(plant, surface)
    return PlantCASA.CASAPlantModel{Float64}(;
        configuration = plant.configuration,
        parameters = plant.parameters,
        nitrogen_parameters = plant.nitrogen_parameters,
        drivers = plant.drivers,
        nitrogen_drivers = plant.nitrogen_drivers,
        domain = surface,
        temporal_mode = plant.temporal_mode,
    )
end

function build_integrated_model(reference, plant, coupling)
    bedrock_layer = count(reference.active_layer)
    reference.active_layer ==
    collect(eachindex(reference.active_layer) .<= bedrock_layer) ||
        error("active CASA tape layers must be contiguous from the surface")
    bedrock_layer > 0 || error("CASA tape has no active soil layer")
    domain =
        CLM5BGC.clm5bgc_column(Float64; layer_thicknesses = reference.thickness)
    shared_plant =
        plant_on_surface(plant, ClimaLand.Domains.obtain_surface_domain(domain))
    geometry = CLM5BGC.layer_geometry(reference.thickness; bedrock_layer)
    drivers = CLM5BGC.PrescribedDrivers(;
        soil_temperature = layer_driver(reference.soil_temperature, geometry),
        soil_matric_potential = layer_driver(
            reference.soil_matric_potential,
            geometry,
        ),
        anoxia = layer_driver(reference.anoxia, geometry),
        immobilization_fraction = layer_driver(
            reference.immobilization_fraction,
            geometry,
        ),
        sand_fraction = layer_driver(reference.sand_fraction, geometry),
        soil_organic_matter_diffusivity = node_driver(
            reference.diffusivity,
            geometry,
        ),
    )
    soil = CLM5BGC.CLM5BGCSoilModel{Float64}(;
        domain,
        geometry,
        drivers,
        temporal_mode = ClimaLand.Soil.Biogeochemistry.LegacyDaily(),
        bedrock_layer,
    )
    return ClimaLand.CASAPlantCLM5BGCSoilModel{Float64}(
        shared_plant,
        soil,
        coupling,
    )
end

function initialize_state!(Y, model, plant, checkpoint, initial_pools)
    size(initial_pools) ==
    (CLM5BGC.N_POOLS, length(model.clm5bgc_soil.geometry)) || error(
        "year-21 initial pool dimensions differ from the integrated model",
    )
    plant_state, _, _ = ClimaLand.initialize(plant)
    ClimaLand.set_initial_conditions_from_checkpoint!(
        plant_state,
        checkpoint;
        model = plant,
    )
    for variable in ClimaLand.prognostic_vars(plant)
        getproperty(Y.casa_plant, variable) .=
            getproperty(plant_state.casa_plant, variable)
    end
    for (pool, variable) in enumerate(POOL_VARIABLES)
        vec(parent(getproperty(Y.clm5bgc_soil, variable))) .=
            initial_pools[pool, :]
    end
    Y.clm5bgc_soil.c_truncation .= 0
    return Y
end

"""
    hybrid_site_setup(site, reference)

Construct the supported fixed-interval integrated model from a validated #86
bundle. The #85 manifest pins the CASA provider, forcing, coverage grid, and
pre-historical plant checkpoint; the reduced bundle supplies the exact
year-21 CLM pools and every environmental driver used by the two-day replay.
"""
function hybrid_site_setup(site, reference)
    site == reference.site || error("requested site differs from reference")
    assets = checked_site_assets(reference)
    tape_provider = load_tape_provider(assets.provider)
    plant_setup = Base.invokelatest(tape_provider.build_site, assets.site)
    model = build_integrated_model(
        reference,
        plant_setup.model,
        plant_setup.adapter.parameters,
    )
    update_forcing! =
        time -> begin
            day = fld(Int(time), 86400) + 1
            1 <= day <= 2 ||
                error("two-day CASA forcing index is out of range")
            Base.invokelatest(plant_setup.update_daily_forcing!, day)
            nothing
        end
    initialize! =
        Y -> initialize_state!(
            Y,
            model,
            model.casa_plant,
            assets.checkpoint,
            reference.initial_pools,
        )
    return (;
        model,
        initialize_state! = initialize!,
        update_forcing!,
        close! = hasproperty(plant_setup, :close!) ? plant_setup.close! :
                 () -> nothing,
    )
end

end

hybrid_site_setup = CASACLM5BGCHybridProvider.hybrid_site_setup
