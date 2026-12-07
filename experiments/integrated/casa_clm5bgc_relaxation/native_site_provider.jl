module CASACLM5BGCNativeSiteProvider

import ClimaCore
import ClimaUtilities.TimeManager: ITime, seconds
import Dates
import JSON
import NCDatasets
import SHA
import TOML
using ClimaLand

include(
    joinpath(
        @__DIR__,
        "../../../test/clm5bgc_reference/casa_forced_case/hybrid_site_provider.jl",
    ),
)

const CASA_TAPE_PROVIDER_PATH = normpath(
    joinpath(
        @__DIR__,
        "../../../test/clm5bgc_reference/scripts/casa_litter_tape_provider.jl",
    ),
)
include(CASA_TAPE_PROVIDER_PATH)

const BaseProvider = CASACLM5BGCHybridProvider
const Soil = ClimaLand.Soil
const PlantCASA = ClimaLand.Vegetation.CASA
const CLM5BGC = ClimaLand.Soil.Biogeochemistry.CLM5BGC
const DAY_SECONDS = 86400.0
const YEAR_SECONDS = 365 * DAY_SECONDS
const INTERVAL_SECONDS = 1800.0
const FORCING_SCHEMA = "climaland-casa-clm5bgc-native-forcing-cycle-v2"
const SITE_SCHEMA = "climaland-casa-clm5bgc-native-site-forcing-v2"
const PRECIPITATION_SIGN_POLICY = Dict(
    "schema" => "climaland-casa-clm5bgc-precipitation-sign-v1",
    "conversion_location" => "stage_native_forcing.write_site",
    "conversion_count" => 1,
    "source_variables" => ["RAIN", "SNOW"],
    "source_units" => "mm s-1",
    "source_sign_convention" => "nonnegative_downward",
    "native_variables" =>
        ["liquid_precipitation_m_s", "snow_precipitation_m_s"],
    "native_units" => "m s-1",
    "native_sign_convention" => "negative_downward_into_soil",
    "formula" => "native=-source*1e-3",
    "zero_normalization" => "positive_zero",
)
const PRECIPITATION_ATTRIBUTES = Dict(
    "units" => "m s-1",
    "source_units" => "mm s-1",
    "source_sign_convention" => "nonnegative_downward",
    "native_sign_convention" => "negative_downward_into_soil",
    "conversion_formula" => "native=-source*1e-3",
    "zero_normalization" => "positive_zero",
)
const INITIALIZATION_SITE_SCHEMA = "climaland-casa-clm5bgc-native-initialization-site-v1"
const INITIALIZATION_POLICY = "exact-clm-phase-mass-native-parameter-relaxation-v1"
const SITES = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)
const POOL_VARIABLES = (
    :c_litter_metabolic,
    :c_litter_cellulose,
    :c_litter_lignin,
    :c_cwd,
    :c_soil_active,
    :c_soil_slow,
    :c_soil_passive,
)

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

function checked_artifact(base, record, label)
    path = String(record["path"])
    expected = lowercase(String(record["sha256"]))
    occursin(r"^[0-9a-f]{64}$", expected) || error("invalid $label SHA-256")
    resolved = isabspath(path) ? normpath(path) : normpath(joinpath(base, path))
    isfile(resolved) || error("$label is missing: $resolved")
    sha256sum(resolved) == expected || error("$label checksum mismatch")
    return resolved
end

function site_record(records, site, label)
    matches = filter(record -> String(record["site"]) == site, records)
    length(matches) == 1 || error("$label omits or duplicates $site")
    return only(matches)
end

function casa_reference(manifest_path, site)
    manifest = TOML.parsefile(manifest_path)
    matches = filter(record -> String(record["id"]) == site, manifest["site"])
    length(matches) == 1 ||
        error("CASA litter manifest omits or duplicates $site")
    return (;
        site,
        casa_manifest_path = manifest_path,
        casa_site_record = only(matches),
    )
end

function load_casa_setup(manifest_path, site)
    reference = casa_reference(manifest_path, site)
    assets = BaseProvider.checked_site_assets(reference)
    realpath(assets.provider) == realpath(CASA_TAPE_PROVIDER_PATH) ||
        error("CASA litter manifest pins an unexpected provider source")
    record = reference.casa_site_record
    checkpoint = record["provenance"]["initial_checkpoint"]
    provider_site = merge(
        assets.site,
        (;
            coverage_grid = (;
                path = assets.site.coverage_grid.path,
                sha256 = lowercase(String(record["coverage_grid_sha256"])),
            ),
            checkpoint = (;
                path = assets.site.checkpoint.path,
                sha256 = lowercase(String(checkpoint["sha256"])),
            ),
        ),
    )
    return CASALitterTapeProvider.build_site(provider_site), assets.checkpoint
end

function canonical_variable(dataset, name, dimensions)
    variable = dataset[name]
    actual = String.(NCDatasets.dimnames(variable))
    Set(actual) == Set(dimensions) && length(actual) == length(dimensions) ||
        error("$name dimensions are $(Tuple(actual)); expected $dimensions")
    permutation =
        map(dimension -> only(findall(==(dimension), actual)), dimensions)
    return permutedims(
        Float64.(NCDatasets.nomissing(Array(variable))),
        permutation,
    )
end

function canonical_sha256(values)
    io = IOBuffer()
    for value in Float64.(values)
        write(io, htol(reinterpret(UInt64, value)))
    end
    return bytes2hex(SHA.sha256(take!(io)))
end

function load_site_forcing(path, site; predecessor = false)
    return NCDatasets.NCDataset(path) do dataset
        expected_schema =
            predecessor ? replace(SITE_SCHEMA, "v2" => "v1") : SITE_SCHEMA
        dataset.attrib["schema"] == expected_schema ||
            error("unexpected native site-forcing schema")
        if !predecessor
            JSON.parse(String(dataset.attrib["precipitation_sign_policy"])) ==
            PRECIPITATION_SIGN_POLICY ||
                error("native site precipitation sign policy changed")
        end
        dataset.attrib["site"] == site || error("native site identity changed")
        dataset.attrib["calendar"] == "365_day" ||
            error("native site forcing must use a 365_day calendar")
        Float64(dataset.attrib["interval_seconds"]) == INTERVAL_SECONDS ||
            error("native site forcing interval changed")
        time = vec(canonical_variable(dataset, "time_seconds", ("time",)))
        time == collect(INTERVAL_SECONDS:INTERVAL_SECONDS:YEAR_SECONDS) ||
            error("native site forcing chronology is incomplete")
        latitude = Float64(dataset.attrib["latitude_degrees_north"])
        longitude = Float64(dataset.attrib["longitude_degrees_east"])
        isfinite(latitude) && -90 <= latitude <= 90 ||
            error("native site latitude is invalid")
        isfinite(longitude) && 0 <= longitude < 360 ||
            error("native site longitude is invalid")
        scalar(name) = vec(canonical_variable(dataset, name, ("time",)))
        function precipitation(name, source)
            variable = dataset[name]
            if !predecessor
                expected = merge(
                    PRECIPITATION_ATTRIBUTES,
                    Dict("source_variable" => source),
                )
                for (attribute, value) in expected
                    String(variable.attrib[attribute]) == value ||
                        error("$name $attribute changed")
                end
            end
            values = scalar(name)
            all(isfinite, values) || error("$name contains nonfinite values")
            if predecessor
                all(value -> value >= 0, values) || error(
                    "$name violates the predecessor downward-positive contract",
                )
            else
                all(
                    value -> value <= 0 && !(iszero(value) && signbit(value)),
                    values,
                ) || error(
                    "$name violates the native downward-negative sign contract",
                )
            end
            return values
        end
        layer(name) = canonical_variable(dataset, name, ("time", "layer"))
        initial(name) = vec(canonical_variable(dataset, name, ("layer",)))
        return (;
            bedrock_layer = Int(dataset.attrib["bedrock_layer"]),
            latitude,
            longitude,
            liquid_precipitation = precipitation(
                "liquid_precipitation_m_s",
                "RAIN",
            ),
            snow_precipitation = precipitation(
                "snow_precipitation_m_s",
                "SNOW",
            ),
            air_temperature = scalar("air_temperature_K"),
            wind_speed = scalar("wind_speed_m_s"),
            specific_humidity = scalar("specific_humidity"),
            surface_pressure = scalar("surface_pressure_Pa"),
            shortwave_down = scalar("shortwave_down_W_m2"),
            longwave_down = scalar("longwave_down_W_m2"),
            fpi = layer("fpi"),
            anoxia = layer("anoxia"),
            sand_fraction = layer("sand_fraction_percent"),
            initial_clm_pool = canonical_variable(
                dataset,
                "initial_clm_pool_kgC_m3",
                ("pool", "layer"),
            ),
            initial_soil_temperature = initial("initial_soil_temperature_K"),
            initial_liquid_water = initial("initial_liquid_water_kg_m2"),
            initial_ice_water = initial("initial_ice_water_kg_m2"),
            initial_current_active_layer = Float64(
                dataset.attrib["initial_current_year_maximum_active_layer_depth_m"],
            ),
            initial_previous_active_layer = Float64(
                dataset.attrib["initial_previous_year_maximum_active_layer_depth_m"],
            ),
        )
    end
end

function forcing_equal_except_precipitation(predecessor, versioned)
    precipitation = (:liquid_precipitation, :snow_precipitation)
    for name in propertynames(versioned)
        name in precipitation && continue
        isequal(getproperty(predecessor, name), getproperty(versioned, name)) ||
            error("versioned forcing changed non-precipitation field $name")
    end
    for name in precipitation
        old = getproperty(predecessor, name)
        new = getproperty(versioned, name)
        all(iszero.(old) .== iszero.(new)) ||
            error("versioned precipitation zero locations changed")
        old == -new || error("versioned precipitation sign conversion changed")
    end
    return true
end

function validate_forcing_manifest(manifest)
    manifest["schema"] == FORCING_SCHEMA ||
        error("unexpected native forcing-cycle schema")
    receipt = manifest["precipitation_sign_conversion"]
    receipt["policy"] == PRECIPITATION_SIGN_POLICY ||
        error("native precipitation sign policy changed")
    records = receipt["site"]
    Tuple(record["site"] for record in records) == SITES ||
        error("native precipitation sign receipt site coverage changed")
    for record in records
        conversion = record["conversion"]
        conversion["policy"] == PRECIPITATION_SIGN_POLICY ||
            error("native precipitation sign policy changed")
        variables = conversion["variable"]
        Set(keys(variables)) == Set(("RAIN", "SNOW")) ||
            error("native precipitation sign receipt variables changed")
        for source in ("RAIN", "SNOW")
            variable = variables[source]
            for name in ("raw_canonical_sha256", "native_canonical_sha256")
                occursin(r"^[0-9a-f]{64}$", String(variable[name])) ||
                    error("native precipitation sign receipt checksum changed")
            end
            variable["maximum_relation_error"] == 0 ||
                error("native precipitation conversion relation changed")
            raw_min = Float64(variable["raw_min"])
            raw_max = Float64(variable["raw_max"])
            native_min = Float64(variable["native_min"])
            native_max = Float64(variable["native_max"])
            all(isfinite, (raw_min, raw_max, native_min, native_max)) ||
                error("native precipitation sign receipt extrema are nonfinite")
            0 <= raw_min <= raw_max ||
                error("native precipitation raw extrema changed")
            native_min <= native_max <= 0 ||
                error("native precipitation native extrema changed")
            expected_min = iszero(raw_max) ? 0.0 : -raw_max * 1e-3
            expected_max = iszero(raw_min) ? 0.0 : -raw_min * 1e-3
            native_min == expected_min && native_max == expected_max ||
                error("native precipitation extrema relation changed")
        end
    end
    return manifest
end

function site_precipitation_receipt(manifest, site)
    records = manifest["precipitation_sign_conversion"]["site"]
    matches = filter(record -> record["site"] == site, records)
    length(matches) == 1 ||
        error("native precipitation sign receipt site coverage changed")
    return only(matches)["conversion"]
end

function validate_site_precipitation_receipt(forcing, receipt)
    for (source, field) in
        ("RAIN" => :liquid_precipitation, "SNOW" => :snow_precipitation)
        values = getproperty(forcing, field)
        variable = receipt["variable"][source]
        canonical_sha256(values) == variable["native_canonical_sha256"] ||
            error("$source native precipitation checksum differs from receipt")
        minimum(values) == Float64(variable["native_min"]) &&
            maximum(values) == Float64(variable["native_max"]) ||
            error("$source native precipitation extrema differ from receipt")
    end
    return forcing
end

forcing_time_seconds(time::ITime) = seconds(time)
forcing_time_seconds(time::Real) = Float64(time)

function record_index(time)
    time_seconds = forcing_time_seconds(time)
    isfinite(time_seconds) && time_seconds >= 0 ||
        error("native forcing time is invalid")
    return floor(Int, mod(time_seconds, YEAR_SECONDS) / INTERVAL_SECONDS) + 1
end

time_driver(values) = time -> values[record_index(time)]

function layer_driver(values, geometry)
    centers = geometry.node_depth[1:length(geometry)]
    size(values, 2) == length(centers) || error("forcing layer count changed")
    return function (z, time)
        layer = argmin(abs.(centers .- (-z)))
        isapprox(centers[layer], -z; rtol = 0, atol = 64eps(Float64)) ||
            error("native layer driver queried outside the pinned nodes")
        return values[record_index(time), layer]
    end
end

function continuous_plant(plant_setup)
    fixed = plant_setup.model
    current_day = Ref(0)
    function update_day!(time)
        time_seconds = forcing_time_seconds(time)
        day = floor(Int, mod(time_seconds, YEAR_SECONDS) / DAY_SECONDS) + 1
        if day != current_day[]
            plant_setup.update_daily_forcing!(day)
            current_day[] = day
        end
        return nothing
    end
    driver(source) = time -> begin
        update_day!(time)
        source(time)
    end
    fixed_drivers = fixed.drivers
    drivers = PlantCASA.PrescribedDrivers(
        driver(fixed_drivers.gross_primary_production),
        driver(fixed_drivers.air_temperature),
        driver(fixed_drivers.soil_temperature),
        driver(fixed_drivers.water_stress),
        driver(fixed_drivers.phenology_phase),
        driver(fixed_drivers.npp_scalar),
        driver(fixed_drivers.labile_fraction),
    )
    return drivers
end

function site_domain(thickness)
    interfaces = CLM5BGC.layer_interfaces(thickness)
    return ClimaLand.Domains.Column(;
        zlim = (first(interfaces), last(interfaces)),
        nelements = length(thickness),
        z_interfaces = interfaces,
    )
end

function transfer_site_field(source, target_space)
    source_values = ClimaCore.Fields.field_values(source)
    values = [source_values[index] for index in 1:length(source_values)]
    target = map(
        _ -> first(values),
        ClimaCore.Fields.coordinate_field(target_space).z,
    )
    target_values = ClimaCore.Fields.field_values(target)
    for index in eachindex(values)
        target_values[index] = values[index]
    end
    return target
end

function site_soil_parameters(
    domain,
    thickness,
    longitude,
    latitude,
    parameters,
)
    interfaces = CLM5BGC.layer_interfaces(thickness)
    sampling_domain = ClimaLand.Domains.Column(;
        zlim = (first(interfaces), last(interfaces)),
        nelements = length(thickness),
        z_interfaces = interfaces,
        longlat = (longitude, latitude),
    )
    sample_space = sampling_domain.space.subsurface
    target_space = domain.space.subsurface
    retention_sample =
        Soil.rosetta_soil_vangenuchten_parameters(sample_space, Float64)
    composition_sample = Soil.soil_composition_parameters(sample_space, Float64)
    transfer(table) =
        map(value -> transfer_site_field(value, target_space), table)
    surface_value(value) = ClimaCore.Fields.field_values(value)[1]
    albedo_sample =
        Soil.clm_soil_albedo_parameters(sampling_domain.space.surface)
    albedo = Soil.CLMTwoBandSoilAlbedo{Float64}(;
        map(surface_value, albedo_sample)...,
    )
    f_max = transfer_site_field(
        Soil.topmodel_fmax(sampling_domain.space.surface, Float64),
        domain.space.surface,
    )
    runoff = Soil.Runoff.TOPMODELRunoff(parameters; f_max)
    S_s = ClimaCore.Fields.zeros(target_space) .+ 1e-3
    return (;
        retention_parameters = transfer(retention_sample),
        composition_parameters = transfer(composition_sample),
        albedo,
        runoff,
        S_s,
    )
end

function without_explicit_phase_change(
    soil::Soil.EnergyHydrology{FT},
) where {FT}
    phase_count = count(source -> source isa Soil.PhaseChange, soil.sources)
    phase_count == 1 || error(
        "native local phase split requires exactly one explicit PhaseChange source",
    )
    sources = Tuple(
        source for source in soil.sources if !(source isa Soil.PhaseChange)
    )
    split = Soil.EnergyHydrology{
        FT,
        typeof(soil.parameters),
        typeof(soil.domain),
        typeof(soil.boundary_conditions),
        typeof(sources),
    }(
        soil.parameters,
        soil.domain,
        soil.boundary_conditions,
        sources,
        soil.lateral_flow,
    )
    length(split.sources) == length(soil.sources) - 1 ||
        error("native local phase split removed an unexpected soil source")
    all(
        split.sources[index] === sources[index] for index in eachindex(sources)
    ) || error("native local phase split changed a retained soil source")
    return split
end

function build_model(site, forcing, plant_setup)
    FT = Float64
    thickness = Float64.(plant_setup.adapter.geometry.thickness)
    domain = site_domain(thickness)
    geometry =
        CLM5BGC.layer_geometry(thickness; bedrock_layer = forcing.bedrock_layer)
    plant = PlantCASA.CASAPlantModel{FT}(;
        parameters = plant_setup.model.parameters,
        drivers = continuous_plant(plant_setup),
        domain = ClimaLand.Domains.obtain_surface_domain(domain),
        temporal_mode = PlantCASA.ContinuousRate(),
    )
    sand = layer_driver(forcing.sand_fraction, geometry)
    soil = CLM5BGC.CLM5BGCSoilModel{FT}(;
        domain,
        drivers = CLM5BGC.PrescribedDrivers(;
            soil_temperature = (z, t) -> FT(273.15),
            soil_matric_potential = (z, t) -> FT(-1),
            sand_fraction = sand,
        ),
        temporal_mode = ClimaLand.ContinuousRate(),
        geometry,
    )
    carbon = ClimaLand.CASAPlantCLM5BGCSoilModel{FT}(
        plant,
        soil,
        plant_setup.adapter.parameters,
    )
    parameters = ClimaLand.Parameters.create_toml_dict(FT)
    start_date = Dates.DateTime(2001, 1, 1)
    atmosphere = ClimaLand.PrescribedAtmosphere(
        ClimaLand.TimeVaryingInput(time_driver(forcing.liquid_precipitation)),
        ClimaLand.TimeVaryingInput(time_driver(forcing.snow_precipitation)),
        ClimaLand.TimeVaryingInput(time_driver(forcing.air_temperature)),
        ClimaLand.TimeVaryingInput(time_driver(forcing.wind_speed)),
        ClimaLand.TimeVaryingInput(time_driver(forcing.specific_humidity)),
        ClimaLand.TimeVaryingInput(time_driver(forcing.surface_pressure)),
        start_date,
        FT(32),
        parameters,
    )
    radiation = ClimaLand.PrescribedRadiativeFluxes(
        FT,
        ClimaLand.TimeVaryingInput(time_driver(forcing.shortwave_down)),
        ClimaLand.TimeVaryingInput(time_driver(forcing.longwave_down)),
        start_date,
    )
    soil_parameters = site_soil_parameters(
        domain,
        thickness,
        forcing.longitude,
        forcing.latitude,
        parameters,
    )
    energy_hydrology = Soil.EnergyHydrology{FT}(
        domain,
        (; atmos = atmosphere, radiation),
        parameters;
        soil_parameters...,
    )
    energy_hydrology = without_explicit_phase_change(energy_hydrology)
    model = ClimaLand.CASAPlantEnergyHydrologyModel{FT}(
        energy_hydrology,
        carbon;
        rooting_depth = plant_setup.adapter.parameters.rooting_depth,
        fpi_policy = ClimaLand.PrescribedFPI(
            layer_driver(forcing.fpi, geometry),
        ),
        anoxia_policy = ClimaLand.PrescribedAnoxia(
            layer_driver(forcing.anoxia, geometry),
        ),
    )
    model.soil.sources === energy_hydrology.sources ||
        error("integrated native model changed the retained soil source tuple")
    return model
end

function initialize_soil_state!(Y, model, liquid, ice, temperature)
    vec(parent(Y.soil.ϑ_l)) .= liquid
    vec(parent(Y.soil.θ_i)) .= ice
    earth = model.soil.parameters.earth_param_set
    physical_liquid = @. Soil.volumetric_liquid_fraction(
        Y.soil.ϑ_l,
        model.soil.parameters.ν - Y.soil.θ_i,
        model.soil.parameters.θ_r,
    )
    heat_capacity = @. Soil.volumetric_heat_capacity(
        physical_liquid,
        Y.soil.θ_i,
        model.soil.parameters.ρc_ds,
        earth,
    )
    @. Y.soil.ρe_int = Soil.volumetric_internal_energy(
        Y.soil.θ_i,
        heat_capacity,
        temperature,
        earth,
    )
    return Y
end

field_values(field) = vec(Float64.(Array(parent(field))))

function initialization_site_receipt(Y, p, model, forcing, site)
    thickness = reverse(Float64.(model.clm5bgc_soil.geometry.thickness))
    earth = model.soil.parameters.earth_param_set
    liquid_density = Soil.LP.ρ_cloud_liq(earth)
    ice_density = Soil.LP.ρ_cloud_ice(earth)
    source_liquid = sum(forcing.initial_liquid_water)
    source_ice = sum(forcing.initial_ice_water)
    native_liquid = sum(field_values(Y.soil.ϑ_l) .* thickness) * liquid_density
    native_ice = sum(field_values(Y.soil.θ_i) .* thickness) * ice_density
    liquid_tolerance = 256eps(Float64) * max(source_liquid, 1)
    ice_tolerance = 256eps(Float64) * max(source_ice, 1)
    abs(native_liquid - source_liquid) <= liquid_tolerance ||
        error("$site initial liquid-water mass changed during native mapping")
    abs(native_ice - source_ice) <= ice_tolerance ||
        error("$site initial ice-water mass changed during native mapping")
    source_temperature = reverse(forcing.initial_soil_temperature)
    temperature_error =
        maximum(abs.(field_values(p.soil.T) .- source_temperature))
    temperature_tolerance =
        256eps(Float64) * max(maximum(abs.(source_temperature)), 1)
    temperature_error <= temperature_tolerance ||
        error("$site initial source temperature changed during energy mapping")
    internal_energy = sum(field_values(Y.soil.ρe_int) .* thickness)
    isfinite(internal_energy) ||
        error("$site initial internal energy is nonfinite")
    return Dict(
        "schema" => INITIALIZATION_SITE_SCHEMA,
        "policy" => INITIALIZATION_POLICY,
        "site" => site,
        "source_liquid_water_kg_m2" => source_liquid,
        "native_augmented_liquid_water_kg_m2" => native_liquid,
        "source_ice_water_kg_m2" => source_ice,
        "native_ice_water_kg_m2" => native_ice,
        "source_temperature_max_abs_error_K" => temperature_error,
        "native_internal_energy_J_m2" => internal_energy,
    )
end

function initialize_state!(Y, model, forcing, casa_checkpoint, casa_model)
    casa_state, _ =
        ClimaLand.read_checkpoint(casa_checkpoint; model = casa_model)
    for variable in ClimaLand.prognostic_vars(model.casa_plant)
        getproperty(Y.casa_plant, variable) .=
            getproperty(casa_state.casa_plant, variable)
    end
    for (pool, variable) in enumerate(POOL_VARIABLES)
        vec(parent(getproperty(Y.clm5bgc_soil, variable))) .=
            reverse(forcing.initial_clm_pool[pool, :])
    end
    Y.clm5bgc_soil.c_truncation .= 0
    thickness = model.clm5bgc_soil.geometry.thickness
    earth = model.soil.parameters.earth_param_set
    liquid_density = Soil.LP.ρ_cloud_liq(earth)
    ice_density = Soil.LP.ρ_cloud_ice(earth)
    liquid =
        reverse(forcing.initial_liquid_water ./ liquid_density ./ thickness)
    ice = reverse(forcing.initial_ice_water ./ ice_density ./ thickness)
    temperature = reverse(forcing.initial_soil_temperature)
    initialize_soil_state!(Y, model, liquid, ice, temperature)
    Y.clm5bgc_active_layer.current_year_maximum_active_layer_depth .=
        forcing.initial_current_active_layer
    Y.clm5bgc_active_layer.previous_year_maximum_active_layer_depth .=
        forcing.initial_previous_active_layer
    return Y
end

function native_year_site_setup(site_name, manifest_path, _)
    site = String(site_name)
    site in SITES || error("unsupported native site $site")
    manifest = JSON.parsefile(manifest_path)
    validate_forcing_manifest(manifest)
    base = dirname(abspath(manifest_path))
    site_path = checked_artifact(
        base,
        site_record(manifest["site_forcing"], site, "native site forcing"),
        "$site native site forcing",
    )
    casa_manifest = checked_artifact(
        base,
        manifest["casa_litter_manifest"],
        "CASA litter manifest",
    )
    checked_artifact(base, manifest["source_sites"], "site metadata")
    checked_artifact(
        base,
        manifest["source_surface_dataset"],
        "surface dataset",
    )
    forcing = load_site_forcing(site_path, site)
    validate_site_precipitation_receipt(
        forcing,
        site_precipitation_receipt(manifest, site),
    )
    plant_setup, casa_checkpoint = load_casa_setup(casa_manifest, site)
    model = build_model(site, forcing, plant_setup)
    initialize! =
        Y -> initialize_state!(
            Y,
            model,
            forcing,
            casa_checkpoint,
            plant_setup.model,
        )
    initialization_receipt =
        (Y, p) -> initialization_site_receipt(Y, p, model, forcing, site)
    close! =
        hasproperty(plant_setup, :close!) ? plant_setup.close! : () -> nothing
    return (;
        model,
        dt_seconds = INTERVAL_SECONDS,
        initialize!,
        initialization_receipt,
        close!,
    )
end

function native_year_cache_comparison_setup(
    site_name,
    predecessor_manifest_path,
    manifest_path,
)
    site = String(site_name)
    site in SITES || error("unsupported native site $site")
    predecessor_manifest = JSON.parsefile(predecessor_manifest_path)
    predecessor_manifest["schema"] ==
    "climaland-casa-clm5bgc-native-forcing-cycle-v1" ||
        error("unexpected predecessor forcing schema")
    manifest = JSON.parsefile(manifest_path)
    validate_forcing_manifest(manifest)
    old_base = dirname(abspath(predecessor_manifest_path))
    base = dirname(abspath(manifest_path))
    old_path = checked_artifact(
        old_base,
        site_record(
            predecessor_manifest["site_forcing"],
            site,
            "predecessor site forcing",
        ),
        "$site predecessor site forcing",
    )
    path = checked_artifact(
        base,
        site_record(manifest["site_forcing"], site, "native site forcing"),
        "$site native site forcing",
    )
    predecessor_forcing = load_site_forcing(old_path, site; predecessor = true)
    forcing = load_site_forcing(path, site)
    forcing_equal_except_precipitation(predecessor_forcing, forcing)
    casa_manifest = checked_artifact(
        base,
        manifest["casa_litter_manifest"],
        "CASA litter manifest",
    )
    function setup(source)
        plant_setup, casa_checkpoint = load_casa_setup(casa_manifest, site)
        model = build_model(site, source, plant_setup)
        initialize! =
            Y -> initialize_state!(
                Y,
                model,
                source,
                casa_checkpoint,
                plant_setup.model,
            )
        close! =
            hasproperty(plant_setup, :close!) ? plant_setup.close! :
            () -> nothing
        return (; model, initialize!, close!)
    end
    return (
        predecessor = setup(predecessor_forcing),
        versioned = setup(forcing),
    )
end

end

native_year_site_setup = CASACLM5BGCNativeSiteProvider.native_year_site_setup
native_year_cache_comparison_setup =
    CASACLM5BGCNativeSiteProvider.native_year_cache_comparison_setup
