#!/usr/bin/env julia

module CASACLM5BGCNativeYearRunner

import ClimaTimeSteppers as CTS
import JSON
import SHA
import ClimaLand

const DAY_SECONDS = 86400
const YEAR_SECONDS = 365 * DAY_SECONDS
const SITES = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)
const STOCKS = (
    "c_leaf",
    "c_wood",
    "c_fine_root",
    "c_labile",
    "c_litter_metabolic",
    "c_litter_cellulose",
    "c_litter_lignin",
    "c_cwd",
    "c_soil_active",
    "c_soil_slow",
    "c_soil_passive",
    "c_truncation",
)
const DEPTH_POOLS = STOCKS[5:end]
const LITTER_INPUTS = DEPTH_POOLS[1:4]
const FLUXES = (
    "gross_primary_productivity",
    "autotrophic_respiration",
    "labile_carbon_loss",
    "leaf_litter",
    "wood_litter",
    "fine_root_litter",
    "root_exudate",
    "heterotrophic_respiration",
)
const BUDGETS = ("plant", "soil", "coupled")
const ENVIRONMENT = (
    "soil_temperature_K",
    "soil_water_potential_MPa",
    "temperature_factor",
    "water_factor",
    "depth_factor",
    "anoxia_factor",
    "fpi",
    "decomposition_rate_s_1",
)
const MONTH_LENGTHS = (31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)

const FORCING_SCHEMA = "climaland-casa-clm5bgc-native-forcing-cycle-v1"
const CONFIG_SCHEMA = "climaland-casa-clm5bgc-relaxation-config-v1"
const RESTART_SCHEMA = "climaland-casa-clm5bgc-native-restart-bundle-v1"
const YEAR_SCHEMA = "climaland-casa-clm5bgc-native-year-v1"
const DIAGNOSTIC_SCHEMA = "climaland-casa-clm5bgc-native-diagnostics-v1"
const PROVENANCE_SCHEMA = "climaland-casa-clm5bgc-native-runner-provenance-v2"
const SCIENTIFIC_SOURCE_EXTENSIONS = Set((
    ".c",
    ".cc",
    ".cpp",
    ".f",
    ".f90",
    ".h",
    ".hpp",
    ".ipynb",
    ".jl",
    ".json",
    ".md",
    ".py",
    ".sh",
    ".toml",
    ".yaml",
    ".yml",
))
const HDF5_SIGNATURE = UInt8[0x89, 0x48, 0x44, 0x46, 0x0d, 0x0a, 0x1a, 0x0a]

const MODEL_POLICY = Dict(
    "model_type" => "CASAPlantEnergyHydrologyModel",
    "carbon_model" => "CASAPlantCLM5BGCSoilModel",
    "temporal_mode" => "continuous_rate",
    "plant_temporal_mode" => "continuous_rate",
    "soil_temporal_mode" => "continuous_rate",
    "numerical_acceptance" => "timestep_convergence",
    "fixed_interval_relation" => "measured_difference",
)
const ACTIVE_LAYER_POLICY = Dict(
    "component" => "clm5bgc_active_layer",
    "active_layer_policy" => "contiguous_surface_thaw_linear_node_crossing",
    "active_layer_calendar" => "no_leap_365_day",
    "active_layer_memory" => "checkpointed_current_and_previous_year_maximum",
    "bedrock_transport_policy" => "exact_zero_flux_and_input",
)
const SCIENTIFIC_POLICY = Dict(
    "carbon_configuration" => "carbon_only",
    "nitrogen_limitation_policy" => "forcing_cycle_prescribed_fpi",
    "anoxia_policy" => "forcing_cycle_prescribed_anoxia",
    "root_exudation_policy" => "exact_zero",
    "forcing_repetition_policy" => "identical_checksummed_365_day_cycle",
)

export ACTIVE_LAYER_POLICY,
    capture_git_source_state,
    FORCING_SCHEMA,
    MODEL_POLICY,
    SCIENTIFIC_POLICY,
    SITES,
    YEAR_SECONDS,
    checked_site_provider,
    main,
    native_imex_algorithm,
    parse_cli,
    sha256sum,
    write_json

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

function write_json(path, value)
    mkpath(dirname(abspath(path)))
    temporary = path * ".tmp"
    open(temporary, "w") do io
        JSON.print(io, value, 2)
        println(io)
    end
    mv(temporary, path; force = true)
    return path
end

load_json(path) = JSON.parsefile(path)

function resolve_artifact(base, record, label)
    record isa AbstractDict || error("$label artifact record is absent")
    path = get(record, "path", nothing)
    expected = lowercase(String(get(record, "sha256", "")))
    path isa AbstractString && !isempty(path) || error("$label path is absent")
    occursin(r"^[0-9a-f]{64}$", expected) || error("invalid $label SHA-256")
    absolute = isabspath(path) ? path : normpath(joinpath(base, path))
    isfile(absolute) || error("$label artifact is missing: $absolute")
    sha256sum(absolute) == expected || error("$label checksum mismatch")
    return absolute, expected
end

function checked_site_provider(forcing_manifest)
    manifest = load_json(forcing_manifest)
    manifest["schema"] == FORCING_SCHEMA ||
        error("unexpected native forcing-cycle schema")
    manifest["calendar"] == "365_day" ||
        error("native forcing cycle must use a 365_day calendar")
    manifest["day_count"] == 365 ||
        error("native forcing cycle must contain 365 days")
    Tuple(manifest["site_order"]) == SITES ||
        error("native forcing-cycle site order changed")
    return resolve_artifact(
        dirname(abspath(forcing_manifest)),
        manifest["site_provider"],
        "native site provider",
    )
end

function parse_cli(arguments)
    iseven(length(arguments)) ||
        throw(ArgumentError("runner arguments must be --key value pairs"))
    values = Dict{String, String}()
    for index in 1:2:length(arguments)
        key = arguments[index]
        startswith(key, "--") ||
            throw(ArgumentError("unexpected runner argument: $key"))
        haskey(values, key) &&
            throw(ArgumentError("duplicate runner argument: $key"))
        values[key] = arguments[index + 1]
    end
    required = (
        "--config",
        "--phase",
        "--year",
        "--input-restart",
        "--input-restart-sha256",
        "--start-time-seconds",
        "--output",
    )
    Set(keys(values)) == Set(required) ||
        throw(ArgumentError("runner requires exactly $(join(required, ", "))"))
    phase = values["--phase"]
    phase in ("relaxation", "production") ||
        throw(ArgumentError("phase must be relaxation or production"))
    year = tryparse(Int, values["--year"])
    !isnothing(year) && year > 0 ||
        throw(ArgumentError("year must be positive"))
    start = tryparse(Int, values["--start-time-seconds"])
    !isnothing(start) && start >= 0 && start % YEAR_SECONDS == 0 || throw(
        ArgumentError("start time must be a nonnegative no-leap-year boundary"),
    )
    restart_sha = lowercase(values["--input-restart-sha256"])
    occursin(r"^[0-9a-f]{64}$", restart_sha) ||
        throw(ArgumentError("input restart SHA-256 is invalid"))
    return (;
        config = abspath(values["--config"]),
        phase,
        year,
        input_restart = abspath(values["--input-restart"]),
        input_restart_sha256 = restart_sha,
        start_time_seconds = start,
        output = abspath(values["--output"]),
    )
end

function validate_restart_bundle(path, expected_sha, expected_time)
    sha256sum(path) == expected_sha ||
        error("input restart bundle checksum mismatch")
    bundle = load_json(path)
    bundle["schema"] == RESTART_SCHEMA ||
        error("unexpected restart bundle schema")
    Tuple(bundle["site_order"]) == SITES || error("restart site order changed")
    bundle["time_seconds"] == expected_time || error("restart time changed")
    bundle["contains_active_layer_memory"] === true ||
        error("restart omits active-layer memory")
    entries = bundle["site_restart"]
    Tuple(entry["site"] for entry in entries) == SITES ||
        error("restart site artifacts are incomplete")
    base = dirname(abspath(path))
    paths = Dict{String, String}()
    for entry in entries
        restart, _ = resolve_artifact(base, entry, "$(entry["site"]) restart")
        open(restart) do io
            read(io, length(HDF5_SIGNATURE)) == HDF5_SIGNATURE ||
                error("restart is not HDF5: $restart")
        end
        paths[entry["site"]] = restart
    end
    return bundle, paths
end

function load_provider(path)
    container = Module(gensym(:CASACLM5BGCNativeProvider))
    Base.include(container, path)
    isdefined(container, :native_year_site_setup) || error(
        "native provider must define native_year_site_setup(site, forcing_manifest, config)",
    )
    provider = Base.invokelatest(getfield, container, :native_year_site_setup)
    return (arguments...) -> Base.invokelatest(provider, arguments...)
end

function validate_setup(setup, site)
    hasproperty(setup, :model) || error("native setup for $site omits model")
    hasproperty(setup, :dt_seconds) ||
        error("native setup for $site omits dt_seconds")
    model = setup.model
    model isa ClimaLand.CASAPlantEnergyHydrologyCLM5BGCSoilModel || error(
        "native setup for $site must use the public CASAPlantEnergyHydrologyModel/CASAPlantCLM5BGC model",
    )
    provenance = ClimaLand.casa_clm5bgc_native_provenance(model)
    provenance.temporal_mode == "continuous_rate" ||
        error("native setup for $site is not continuous-rate")
    provenance.nitrogen_mode == "carbon_only" ||
        error("native setup for $site is not carbon-only")
    provenance.fpi_policy == "prescribed" || error(
        "native setup for $site must prescribe FPI from the forcing cycle",
    )
    provenance.anoxia_policy == "prescribed" || error(
        "native setup for $site must prescribe anoxia from the forcing cycle",
    )
    model.casa_plant.parameters.root_exudate_fraction == 0 ||
        error("native setup for $site must disable root exudation")
    dt = Float64(setup.dt_seconds)
    isfinite(dt) && dt > 0 && isinteger(DAY_SECONDS / dt) ||
        error("native setup dt_seconds must divide one day exactly")
    return model, dt
end

function native_imex_algorithm()
    return CTS.IMEXAlgorithm(
        CTS.ARS111(),
        CTS.NewtonsMethod(
            max_iters = 3,
            update_j = CTS.UpdateEvery(CTS.NewNewtonIteration),
        ),
    )
end

function scalar_value(field)
    return Float64(only(parent(field)))
end

function top_down(field)
    return Float64.(reverse(vec(Array(parent(field)))))
end

function mapped_pool(field, pool)
    values = ClimaLand.Soil.Biogeochemistry.CLM5BGC.column_matrix(field)
    return reverse(Float64.(vec(values[:, pool])))
end

function face_top_down(field)
    return Float64.(reverse(vec(Array(parent(field)))))
end

function zero_series(names)
    return Dict(name => zeros(Float64, 365) for name in names)
end

function profile_series(names)
    return Dict(name => Vector{Vector{Float64}}() for name in names)
end

function geometry_record(model)
    geometry = model.clm5bgc_soil.geometry
    n = length(geometry)
    bedrock = geometry.bedrock_layer
    bedrock_depth = Float64(geometry.interface_depth[bedrock + 1])
    return Dict(
        "orientation" => "surface_to_bedrock",
        "layer_count" => n,
        "face_count" => n + 1,
        "face_depth_m" => Float64.(geometry.interface_depth[1:(n + 1)]),
        "layer_center_depth_m" => Float64.(geometry.node_depth[1:n]),
        "layer_thickness_m" => Float64.(geometry.thickness),
        "bedrock_depth_m" => bedrock_depth,
        "below_bedrock_layer" => [layer > bedrock for layer in 1:n],
        "blocked_bedrock_face" => [face >= bedrock + 1 for face in 1:(n + 1)],
    )
end

function stock_snapshot(model, Y)
    result = Dict{String, Float64}(
        "c_leaf" => scalar_value(Y.casa_plant.c_leaf),
        "c_wood" => scalar_value(Y.casa_plant.c_wood),
        "c_fine_root" => scalar_value(Y.casa_plant.c_fine_root),
        "c_labile" => scalar_value(Y.casa_plant.c_labile),
    )
    thickness = model.clm5bgc_soil.geometry.thickness
    for name in DEPTH_POOLS
        profile = top_down(getproperty(Y.clm5bgc_soil, Symbol(name)))
        result[name] = sum(profile .* thickness)
    end
    return result
end

function depth_snapshot(Y)
    return Dict(
        name => top_down(getproperty(Y.clm5bgc_soil, Symbol(name))) for
        name in DEPTH_POOLS
    )
end

function rate_snapshot(model, Y, p)
    flux = p.casa_plant.carbon_fluxes[]
    thickness = model.clm5bgc_soil.geometry.thickness
    respiration = top_down(p.clm5bgc_soil.heterotrophic_respiration)
    surface = p.clm5bgc_surface_input[]
    base_rate = first(
        ClimaLand.Soil.Biogeochemistry.CLM5BGC.base_rate_constants(
            model.clm5bgc_soil.parameters,
        ),
    )
    environment = Dict(
        "soil_temperature_K" => top_down(p.clm5bgc_soil.soil_temperature),
        "soil_water_potential_MPa" =>
            top_down(p.clm5bgc_soil.soil_matric_potential),
        "temperature_factor" =>
            top_down(p.clm5bgc_soil.temperature_modifier),
        "water_factor" => top_down(p.clm5bgc_soil.water_modifier),
        "depth_factor" => top_down(p.clm5bgc_soil.depth_modifier),
        "anoxia_factor" => top_down(p.clm5bgc_soil.anoxia_modifier),
        "fpi" => top_down(p.clm5bgc_soil.immobilization_fraction),
        "decomposition_rate_s_1" =>
            base_rate .* top_down(p.clm5bgc_soil.rate_modifier),
    )
    return (
        flux = Dict(
            "gross_primary_productivity" => Float64(flux[14]),
            "autotrophic_respiration" => Float64(flux[16]),
            "labile_carbon_loss" => Float64(flux[21]),
            "leaf_litter" => Float64(flux[8]),
            "wood_litter" => Float64(flux[9]),
            "fine_root_litter" => Float64(flux[10]),
            "root_exudate" => Float64(flux[20]),
            "heterotrophic_respiration" => sum(respiration .* thickness),
        ),
        budget = Dict(
            "plant" => scalar_value(p.casa_plant_carbon_budget_residual),
            "soil" => scalar_value(p.clm5bgc_soil_carbon_budget_residual),
            "coupled" => scalar_value(p.coupled_carbon_budget_residual),
        ),
        surface = Dict(
            name => Float64(surface[index]) for
            (index, name) in enumerate(LITTER_INPUTS)
        ),
        mapped = Dict(
            name => mapped_pool(p.clm5bgc_soil.transported_carbon_input, index)
            for (index, name) in enumerate(LITTER_INPUTS)
        ),
        environment,
        diffusivity = face_top_down(p.clm5bgc_soil.face_diffusivity),
    )
end

function add_scaled!(destination, source, scale)
    for key in keys(destination)
        destination[key] = destination[key] + scale * source[key]
    end
    return destination
end

function daily_diagnostics(model, simulation, dt)
    Y = simulation._integrator.u
    p = simulation._integrator.p
    update_cache! = ClimaLand.make_update_cache(model)
    steps_per_day = round(Int, DAY_SECONDS / dt)
    daily_stock = zero_series(STOCKS)
    daily_flux = zero_series(FLUXES)
    daily_budget = zero_series(BUDGETS)
    daily_depth = profile_series(DEPTH_POOLS)
    daily_surface = zero_series(LITTER_INPUTS)
    daily_mapped = profile_series(LITTER_INPUTS)
    daily_environment = profile_series(ENVIRONMENT)
    daily_diffusivity = Vector{Vector{Float64}}()
    active = zeros(Float64, 365)
    current_maximum = zeros(Float64, 365)
    previous_maximum = zeros(Float64, 365)
    minimum_pool = zeros(Float64, 365)

    for day in 1:365
        flux_sum = Dict(name => 0.0 for name in FLUXES)
        budget_sum = Dict(name => 0.0 for name in BUDGETS)
        surface_sum = Dict(name => 0.0 for name in LITTER_INPUTS)
        mapped_sum = Dict(
            name => zeros(Float64, length(model.clm5bgc_soil.geometry)) for
            name in LITTER_INPUTS
        )
        environment_sum = Dict(
            name => zeros(Float64, length(model.clm5bgc_soil.geometry)) for
            name in ENVIRONMENT
        )
        diffusivity_sum =
            zeros(Float64, length(model.clm5bgc_soil.geometry) + 1)
        for _ in 1:steps_per_day
            update_cache!(p, Y, simulation._integrator.t)
            rates = rate_snapshot(model, Y, p)
            add_scaled!(flux_sum, rates.flux, dt)
            add_scaled!(budget_sum, rates.budget, dt)
            add_scaled!(surface_sum, rates.surface, dt)
            add_scaled!(mapped_sum, rates.mapped, dt)
            add_scaled!(environment_sum, rates.environment, dt / DAY_SECONDS)
            diffusivity_sum .+= (dt / DAY_SECONDS) .* rates.diffusivity
            ClimaLand.Simulations.step!(simulation)
        end
        update_cache!(p, Y, simulation._integrator.t)
        stocks = stock_snapshot(model, Y)
        depth = depth_snapshot(Y)
        for name in STOCKS
            daily_stock[name][day] = stocks[name]
        end
        for name in FLUXES
            daily_flux[name][day] = flux_sum[name]
        end
        for name in BUDGETS
            daily_budget[name][day] = budget_sum[name]
        end
        for name in DEPTH_POOLS
            push!(daily_depth[name], depth[name])
        end
        for name in LITTER_INPUTS
            daily_surface[name][day] = surface_sum[name]
            push!(daily_mapped[name], mapped_sum[name])
        end
        for name in ENVIRONMENT
            push!(daily_environment[name], environment_sum[name])
        end
        push!(daily_diffusivity, diffusivity_sum)
        active[day] = scalar_value(p.clm5bgc_active_layer.active_layer_depth)
        current_maximum[day] = scalar_value(
            Y.clm5bgc_active_layer.current_year_maximum_active_layer_depth,
        )
        previous_maximum[day] = scalar_value(
            Y.clm5bgc_active_layer.previous_year_maximum_active_layer_depth,
        )
        minimum_pool[day] = minimum(
            minimum(profile) for
            (name, profile) in depth if name != "c_truncation"
        )
    end
    return Dict(
        "day" => collect(1:365),
        "end_stock_kgC_m2" => daily_stock,
        "flux_kgC_m2" => daily_flux,
        "budget_residual_kgC_m2" => daily_budget,
        "active_layer_depth_m" => active,
        "current_year_maximum_active_layer_depth_m" => current_maximum,
        "previous_year_maximum_active_layer_depth_m" => previous_maximum,
        "minimum_pool_kgC_m3" => minimum_pool,
        "end_depth_pool_kgC_m3" => daily_depth,
        "surface_litter_input_kgC_m2" => daily_surface,
        "mapped_litter_input_kgC_m3" => daily_mapped,
        "decomposition_environment" => daily_environment,
        "face_diffusivity_m2_s" => daily_diffusivity,
    )
end

function month_bounds()
    first_days = Int[]
    last_days = Int[]
    first_day = 1
    for length in MONTH_LENGTHS
        push!(first_days, first_day)
        push!(last_days, first_day + length - 1)
        first_day += length
    end
    return first_days, last_days
end

sum_rows(rows) = reduce((left, right) -> left .+ right, rows)
mean_rows(rows) = sum_rows(rows) ./ length(rows)

function aggregate_table(table, first_days, last_days, reducer)
    return Dict(
        name => [
            reducer(values[first:last]) for
            (first, last) in zip(first_days, last_days)
        ] for (name, values) in table
    )
end

function reduce_diagnostics(daily)
    first_days, last_days = month_bounds()
    end_values(table) = Dict(
        name => [values[last] for last in last_days] for
        (name, values) in table
    )
    monthly = Dict(
        "month" => collect(1:12),
        "first_day" => first_days,
        "last_day" => last_days,
        "end_stock_kgC_m2" => end_values(daily["end_stock_kgC_m2"]),
        "flux_kgC_m2" => aggregate_table(
            daily["flux_kgC_m2"],
            first_days,
            last_days,
            sum,
        ),
        "budget_residual_kgC_m2" => aggregate_table(
            daily["budget_residual_kgC_m2"],
            first_days,
            last_days,
            sum,
        ),
        "active_layer_depth_m" => [
            maximum(daily["active_layer_depth_m"][first:last]) for
            (first, last) in zip(first_days, last_days)
        ],
        "current_year_maximum_active_layer_depth_m" => [
            maximum(
                daily["current_year_maximum_active_layer_depth_m"][first:last],
            ) for (first, last) in zip(first_days, last_days)
        ],
        "previous_year_maximum_active_layer_depth_m" => [
            maximum(
                daily["previous_year_maximum_active_layer_depth_m"][first:last],
            ) for (first, last) in zip(first_days, last_days)
        ],
        "minimum_pool_kgC_m3" => [
            minimum(daily["minimum_pool_kgC_m3"][first:last]) for
            (first, last) in zip(first_days, last_days)
        ],
        "end_depth_pool_kgC_m3" =>
            end_values(daily["end_depth_pool_kgC_m3"]),
        "surface_litter_input_kgC_m2" => aggregate_table(
            daily["surface_litter_input_kgC_m2"],
            first_days,
            last_days,
            sum,
        ),
        "mapped_litter_input_kgC_m3" => aggregate_table(
            daily["mapped_litter_input_kgC_m3"],
            first_days,
            last_days,
            sum_rows,
        ),
        "decomposition_environment" => aggregate_table(
            daily["decomposition_environment"],
            first_days,
            last_days,
            mean_rows,
        ),
        "face_diffusivity_m2_s" => [
            mean_rows(daily["face_diffusivity_m2_s"][first:last]) for
            (first, last) in zip(first_days, last_days)
        ],
    )
    annual = Dict(
        "end_stock_kgC_m2" => Dict(
            name => last(values) for
            (name, values) in daily["end_stock_kgC_m2"]
        ),
        "flux_kgC_m2" => Dict(
            name => sum(values) for (name, values) in daily["flux_kgC_m2"]
        ),
        "budget_residual_kgC_m2" => Dict(
            name => sum(values) for
            (name, values) in daily["budget_residual_kgC_m2"]
        ),
        "maximum_active_layer_depth_m" =>
            maximum(daily["active_layer_depth_m"]),
        "end_current_year_maximum_active_layer_depth_m" =>
            last(daily["current_year_maximum_active_layer_depth_m"]),
        "end_previous_year_maximum_active_layer_depth_m" =>
            last(daily["previous_year_maximum_active_layer_depth_m"]),
        "minimum_pool_kgC_m3" => minimum(daily["minimum_pool_kgC_m3"]),
        "end_depth_pool_kgC_m3" => Dict(
            name => [last(values)] for
            (name, values) in daily["end_depth_pool_kgC_m3"]
        ),
        "surface_litter_input_kgC_m2" => Dict(
            name => [sum(values)] for
            (name, values) in daily["surface_litter_input_kgC_m2"]
        ),
        "mapped_litter_input_kgC_m3" => Dict(
            name => [sum_rows(values)] for
            (name, values) in daily["mapped_litter_input_kgC_m3"]
        ),
        "decomposition_environment" => Dict(
            name => [mean_rows(values)] for
            (name, values) in daily["decomposition_environment"]
        ),
        "face_diffusivity_m2_s" =>
            [mean_rows(daily["face_diffusivity_m2_s"])],
    )
    return monthly, annual
end

function native_simulation(model, restart_path, start_time, dt)
    loaded, restart_time = ClimaLand.read_checkpoint(restart_path; model)
    Float64(restart_time) == Float64(start_time) ||
        error("checkpoint state time differs from the restart bundle")
    function set_ic!(Y, _, _, _)
        Y .= loaded
        return nothing
    end
    return ClimaLand.Simulations.LandSimulation(
        Float64(start_time),
        Float64(start_time + YEAR_SECONDS),
        dt,
        model;
        set_ic!,
        timestepper = native_imex_algorithm(),
        user_callbacks = (),
        diagnostics = (),
        updateat = dt,
        solver_kwargs = (; save_everystep = false),
    )
end

function checkpoint_site!(simulation, model, output, site)
    directory = joinpath(output, "restart", site)
    mkpath(directory)
    ClimaLand.save_checkpoint(
        simulation._integrator.u,
        Float64(simulation._integrator.t),
        directory;
        model,
    )
    checkpoints =
        filter(path -> endswith(path, ".hdf5"), readdir(directory; join = true))
    length(checkpoints) == 1 ||
        error("expected exactly one output checkpoint for $site")
    return only(checkpoints)
end

function run_site_setup(setup, site, restart, args)
    model, dt = validate_setup(setup, site)
    simulation = native_simulation(model, restart, args.start_time_seconds, dt)
    daily = daily_diagnostics(model, simulation, dt)
    monthly, annual = reduce_diagnostics(daily)
    diagnostics = Dict(
        "schema" => DIAGNOSTIC_SCHEMA,
        "site" => site,
        "phase" => args.phase,
        "year_index" => args.year,
        "calendar" => "365_day",
        "geometry" => geometry_record(model),
        "daily" => daily,
        "monthly" => monthly,
        "annual" => annual,
    )
    checkpoint = checkpoint_site!(simulation, model, args.output, site)
    return diagnostics, checkpoint, dt
end

function run_site(provider, site, forcing_manifest, config_path, restart, args)
    setup = provider(Symbol(site), forcing_manifest, config_path)
    try
        return run_site_setup(setup, site, restart, args)
    finally
        if hasproperty(setup, :close!)
            Base.invokelatest(getproperty(setup, :close!))
        end
    end
end

function repository_root()
    candidate = normpath(joinpath(@__DIR__, "../../.."))
    return readchomp(`git -C $candidate rev-parse --show-toplevel`)
end

function scientific_source(path)
    return lowercase(splitext(path)[2]) in SCIENTIFIC_SOURCE_EXTENSIONS ||
           lowercase(basename(path)) == "makefile"
end

function capture_git_source_state(root = repository_root())
    root = abspath(root)
    revision = readchomp(`git -C $root rev-parse HEAD`)
    status = read(
        `git -C $root -c core.quotePath=false status --porcelain=v1 --untracked-files=all`,
        String,
    )
    tracked_diff = read(
        `git -C $root diff --binary --full-index --no-ext-diff --no-textconv HEAD --`,
        String,
    )
    untracked_output =
        read(`git -C $root ls-files --others --exclude-standard -z`, String)
    untracked_paths = sort(filter(!isempty, split(untracked_output, '\0')))
    untracked_scientific_sources = [
        Dict("path" => path, "sha256" => sha256sum(joinpath(root, path)))
        for path in untracked_paths if
        scientific_source(path) && isfile(joinpath(root, path))
    ]
    return Dict(
        "head_revision" => revision,
        "dirty" => !isempty(status),
        "status_porcelain_v1" => status,
        "tracked_diff" => tracked_diff,
        "untracked_scientific_sources" => untracked_scientific_sources,
    )
end

function source_state_artifact(path, output)
    return Dict(
        "path" => relpath(path, output),
        "sha256" => sha256sum(path),
        "bytes" => filesize(path),
    )
end

function write_source_state(output, state)
    status_path = joinpath(output, "source_state_status.txt")
    diff_path = joinpath(output, "source_state_tracked.diff")
    write(status_path, state["status_porcelain_v1"])
    write(diff_path, state["tracked_diff"])
    return Dict(
        "head_revision" => state["head_revision"],
        "dirty" => state["dirty"],
        "status_porcelain_v1" => source_state_artifact(status_path, output),
        "tracked_diff" => source_state_artifact(diff_path, output),
        "untracked_scientific_sources" => state["untracked_scientific_sources"],
    )
end

function path_is_within(path, root)
    relative = relpath(abspath(path), abspath(root))
    components = splitpath(relative)
    return relative == "." ||
           (!isabspath(relative) && first(components) != "..")
end

function run(args)
    config = load_json(args.config)
    config["schema"] == CONFIG_SCHEMA ||
        error("unexpected relaxation config schema")
    config["model_policy"] == MODEL_POLICY ||
        error("native model policy changed")
    config["active_layer_policy"] == ACTIVE_LAYER_POLICY ||
        error("native active-layer policy changed")
    config["scientific_policy"] == SCIENTIFIC_POLICY ||
        error("native scientific policy changed")
    config_base = dirname(args.config)
    annual_path, annual_sha = resolve_artifact(
        config_base,
        config["annual_hybrid_evidence"],
        "annual hybrid report",
    )
    forcing_manifest, forcing_sha = resolve_artifact(
        config_base,
        config["forcing_cycle_manifest"],
        "forcing-cycle manifest",
    )
    provider_path, provider_sha = checked_site_provider(forcing_manifest)
    _, restart_paths = validate_restart_bundle(
        args.input_restart,
        args.input_restart_sha256,
        args.start_time_seconds,
    )
    root = repository_root()
    path_is_within(args.output, root) &&
        error("native year output must be outside the ClimaLand worktree")
    source_state = capture_git_source_state(root)
    runner_source_sha = sha256sum(@__FILE__)
    provider = load_provider(provider_path)
    mkpath(args.output)
    diagnostic_entries = Dict{String, Any}[]
    restart_entries = Dict{String, Any}[]
    timestep_seconds = Dict{String, Float64}()
    for site in SITES
        diagnostics, checkpoint, dt = Base.invokelatest(
            run_site,
            provider,
            site,
            forcing_manifest,
            args.config,
            restart_paths[site],
            args,
        )
        diagnostic_path = joinpath(args.output, "diagnostics_$site.json")
        write_json(diagnostic_path, diagnostics)
        push!(
            diagnostic_entries,
            Dict(
                "site" => site,
                "path" => relpath(diagnostic_path, args.output),
                "sha256" => sha256sum(diagnostic_path),
            ),
        )
        push!(
            restart_entries,
            Dict(
                "site" => site,
                "path" => relpath(checkpoint, args.output),
                "sha256" => sha256sum(checkpoint),
            ),
        )
        timestep_seconds[site] = dt
    end
    end_time = args.start_time_seconds + YEAR_SECONDS
    restart_bundle = joinpath(args.output, "restart_bundle.json")
    write_json(
        restart_bundle,
        Dict(
            "schema" => RESTART_SCHEMA,
            "site_order" => collect(SITES),
            "time_seconds" => end_time,
            "representation" => "standard ClimaLand HDF5 prognostic FieldVector per site",
            "contains_active_layer_memory" => true,
            "site_restart" => restart_entries,
        ),
    )
    capture_git_source_state(root) == source_state ||
        error("ClimaLand source state changed during native year execution")
    sha256sum(@__FILE__) == runner_source_sha ||
        error("native year runner source changed during execution")
    sha256sum(provider_path) == provider_sha ||
        error("native site provider source changed during execution")
    archived_source_state = write_source_state(args.output, source_state)
    provenance_path = joinpath(args.output, "runner_provenance.json")
    write_json(
        provenance_path,
        Dict(
            "schema" => PROVENANCE_SCHEMA,
            "runner_source" => abspath(@__FILE__),
            "runner_source_sha256" => runner_source_sha,
            "site_provider" => provider_path,
            "site_provider_sha256" => provider_sha,
            "climaland_revision" => source_state["head_revision"],
            "source_state" => archived_source_state,
            "julia_version" => string(VERSION),
            "imex_algorithm" => "ARS111 with Newton iteration",
            "timestep_seconds_by_site" => timestep_seconds,
            "evidence_kind" => "native Julia simulation; not synthetic evidence",
            "model_policy" => MODEL_POLICY,
            "active_layer_policy" => ACTIVE_LAYER_POLICY,
            "scientific_policy" => SCIENTIFIC_POLICY,
        ),
    )
    manifest = Dict(
        "schema" => YEAR_SCHEMA,
        "phase" => args.phase,
        "year_index" => args.year,
        "calendar" => "365_day",
        "day_count" => 365,
        "source_config_sha256" => sha256sum(args.config),
        "annual_hybrid_report_sha256" => annual_sha,
        "forcing_cycle_manifest_sha256" => forcing_sha,
        "input_restart_bundle_sha256" => args.input_restart_sha256,
        "start_time_seconds" => args.start_time_seconds,
        "end_time_seconds" => end_time,
        "model_policy" => MODEL_POLICY,
        "active_layer_policy" => ACTIVE_LAYER_POLICY,
        "scientific_policy" => SCIENTIFIC_POLICY,
        "runner_provenance" => Dict(
            "path" => basename(provenance_path),
            "sha256" => sha256sum(provenance_path),
        ),
        "output_restart_bundle" => Dict(
            "path" => basename(restart_bundle),
            "sha256" => sha256sum(restart_bundle),
        ),
        "site_diagnostics" => diagnostic_entries,
    )
    write_json(joinpath(args.output, "year_manifest.json"), manifest)
    return manifest
end

function main(arguments = ARGS)
    try
        run(parse_cli(arguments))
        return 0
    catch exception
        showerror(stderr, exception, catch_backtrace())
        println(stderr)
        return 1
    end
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(CASACLM5BGCNativeYearRunner.main())
end
