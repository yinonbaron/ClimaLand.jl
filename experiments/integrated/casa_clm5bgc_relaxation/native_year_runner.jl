#!/usr/bin/env julia

module CASACLM5BGCNativeYearRunner

import ClimaTimeSteppers as CTS
import ClimaCore
import ClimaUtilities.TimeManager: seconds
import JSON
import SHA
import ClimaLand

const Soil = ClimaLand.Soil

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
const VERSIONED_FORCING_SCHEMA = "climaland-casa-clm5bgc-native-forcing-cycle-v2"
const CONFIG_SCHEMA = "climaland-casa-clm5bgc-relaxation-config-v1"
const RESTART_SCHEMA = "climaland-casa-clm5bgc-native-restart-bundle-v1"
const VERSIONED_RESTART_SCHEMA = "climaland-casa-clm5bgc-native-restart-bundle-v2"
const YEAR_SCHEMA = "climaland-casa-clm5bgc-native-year-v1"
const DIAGNOSTIC_SCHEMA = "climaland-casa-clm5bgc-native-diagnostics-v1"
const PROVENANCE_SCHEMA = "climaland-casa-clm5bgc-native-runner-provenance-v2"
const INITIALIZATION_RECEIPT_SCHEMA = "climaland-casa-clm5bgc-native-initialization-receipt-v1"
const INITIALIZATION_SITE_SCHEMA = "climaland-casa-clm5bgc-native-initialization-site-v1"
const INITIALIZATION_POLICY = "exact-clm-phase-mass-native-parameter-relaxation-v1"
const HYDROLOGY_INVARIANT_SCHEMA = "climaland-casa-clm5bgc-per-step-hydrology-invariants-v1"
const LOCAL_PHASE_CHANGE_SCHEMA = "climaland-casa-clm5bgc-local-phase-change-v1"
const LOCAL_PHASE_CHANGE_FAILURE_SCHEMA = "climaland-casa-clm5bgc-local-phase-change-failure-v1"
const NONPHASE_WATER_BUDGET_SCHEMA = "climaland-casa-clm5bgc-nonphase-water-budget-v1"
const HYDROLOGY_ROUNDOFF_ALLOWANCE = 64eps(Float64)
const HYDROLOGY_INVARIANT_POLICY = Dict(
    "checked_states" => "initial state and every completed integration step",
    "finite_fields" => [
        "soil.ρe_int",
        "soil.ϑ_l",
        "soil.θ_i",
        "reconstructed_soil_temperature",
    ],
    "negative_roundoff_allowance_fraction" => HYDROLOGY_ROUNDOFF_ALLOWANCE,
    "temperature_acceptance" => "finite successful reconstruction; extrema recorded without a policy range",
)
const DEPTH_WEIGHTED_VARIATIONAL_INEQUALITY_DIAGNOSTICS = Dict(
    "scope" => "accepted_variational_inequality_events_only",
    "layer_orientation" => "bottom_up",
    "mass_scale" => "rho_l_kg_m3_times_layer_thickness_m",
    "phase_transfer_quantity" => "phase_transfer_liquid_fraction_q",
    "complementarity_reaction_quantity" => "discrete_residual_F_equals_q_minus_dt_times_phase_source",
    "sign_convention" => "positive_q_and_F_are_freezing",
    "units" => "kg_liquid_water_equivalent_m-2",
    "commit_order" => "after_result_certificate_water_and_energy_validation",
)
const LOCAL_PHASE_CHANGE_POLICY = Dict(
    "enabled" => true,
    "method" => "local_conservative_backward_euler",
    "splitting" => "first_order_lie_after_accepted_nonphase_ars111_step",
    "execution" => "cpu_only_scalar_bound_constrained_bisection",
    "phase_source" => "ClimaLand.Soil.phase_change_source",
    "water_policy" => "fixed_water_equivalent_storage",
    "energy_policy" => "fixed_internal_energy",
    "root_solver" => "deterministic_bisection_for_interior_roots",
    "tolerance_policy" => "16eps_scale_aware_transfer_and_residual",
    "iteration_limit_policy" => "twice_floating_point_precision_bits",
    "representability_policy" => "adjacent_finite_opposite_sign_bracket_minimum_residual_endpoint",
    "bound_constraint_policy" => "finite_endpoint_variational_inequality",
    "complementarity_policy" => "exact_bound_equality_and_oriented_nonnegative_multiplier",
    "depth_weighted_variational_inequality_diagnostics" =>
        DEPTH_WEIGHTED_VARIATIONAL_INEQUALITY_DIAGNOSTICS,
)
const INITIALIZATION_MAPPINGS = Dict(
    "liquid_mapping" => "H2OSOI_LIQ / (liquid density * layer thickness) -> soil.ϑ_l",
    "ice_mapping" => "H2OSOI_ICE / (ice density * layer thickness) -> soil.θ_i",
    "energy_mapping" => "source temperature with runtime physical liquid phase partition",
    "pressure_mapping" => "not preserved; pressure relaxes under pinned native soil parameters",
)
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
    apply_local_phase_change!,
    capture_nonphase_water_budget,
    capture_git_source_state,
    FORCING_SCHEMA,
    HYDROLOGY_INVARIANT_POLICY,
    LOCAL_PHASE_CHANGE_POLICY,
    MODEL_POLICY,
    SCIENTIFIC_POLICY,
    SITES,
    YEAR_SECONDS,
    checked_site_provider,
    main,
    native_imex_algorithm,
    local_phase_change_layer_thicknesses,
    local_phase_change_parameters,
    local_phase_representability_certificate,
    new_local_phase_change_record,
    valid_local_phase_result,
    new_state_invariant_record,
    parse_cli,
    sha256sum,
    update_state_invariant!,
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

function checked_site_provider(
    forcing_manifest;
    expected_schema = FORCING_SCHEMA,
    expected_precipitation_receipt = nothing,
)
    manifest = load_json(forcing_manifest)
    manifest["schema"] == expected_schema ||
        error("unexpected native forcing-cycle schema")
    manifest["calendar"] == "365_day" ||
        error("native forcing cycle must use a 365_day calendar")
    manifest["day_count"] == 365 ||
        error("native forcing cycle must contain 365 days")
    manifest["interval_seconds"] == 1800 ||
        error("native forcing cycle must use 1800-second records")
    Tuple(manifest["site_order"]) == SITES ||
        error("native forcing-cycle site order changed")
    if expected_schema == VERSIONED_FORCING_SCHEMA
        expected_precipitation_receipt isa AbstractDict ||
            error("versioned forcing requires a precipitation-sign receipt")
        manifest["precipitation_sign_conversion"] ==
        expected_precipitation_receipt ||
            error("versioned forcing precipitation-sign receipt changed")
    end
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

function validate_restart_bundle(
    path,
    expected_sha,
    expected_time;
    expected_schema = RESTART_SCHEMA,
)
    sha256sum(path) == expected_sha ||
        error("input restart bundle checksum mismatch")
    bundle = load_json(path)
    bundle["schema"] == expected_schema ||
        error("unexpected restart bundle schema")
    Tuple(bundle["site_order"]) == SITES || error("restart site order changed")
    bundle["time_seconds"] == expected_time || error("restart time changed")
    bundle["contains_active_layer_memory"] === true ||
        error("restart omits active-layer memory")
    receipt = bundle["initialization_receipt"]
    receipt["schema"] == INITIALIZATION_RECEIPT_SCHEMA ||
        error("unexpected initialization receipt schema")
    receipt["policy"] == INITIALIZATION_POLICY ||
        error("native initialization policy changed")
    for (name, value) in INITIALIZATION_MAPPINGS
        receipt[name] == value || error("native initialization $name changed")
    end
    forcing_sha = lowercase(String(receipt["forcing_manifest_sha256"]))
    occursin(r"^[0-9a-f]{64}$", forcing_sha) ||
        error("initialization receipt forcing manifest SHA-256 is invalid")
    sites = receipt["site"]
    Tuple(record["site"] for record in sites) == SITES ||
        error("initialization receipt site coverage changed")
    numeric = (
        "source_liquid_water_kg_m2",
        "native_augmented_liquid_water_kg_m2",
        "source_ice_water_kg_m2",
        "native_ice_water_kg_m2",
        "source_temperature_max_abs_error_K",
        "native_internal_energy_J_m2",
    )
    for record in sites
        record["schema"] == INITIALIZATION_SITE_SCHEMA ||
            error("unexpected initialization site receipt schema")
        record["policy"] == INITIALIZATION_POLICY ||
            error("initialization site policy changed")
        all(isfinite(Float64(record[name])) for name in numeric) ||
            error("initialization site receipt contains nonfinite values")
        for (source, native, label) in (
            (
                "source_liquid_water_kg_m2",
                "native_augmented_liquid_water_kg_m2",
                "liquid-water",
            ),
            ("source_ice_water_kg_m2", "native_ice_water_kg_m2", "ice-water"),
        )
            source_value = Float64(record[source])
            tolerance = 256eps(Float64) * max(abs(source_value), 1)
            abs(Float64(record[native]) - source_value) <= tolerance ||
                error("initialization receipt $label mass changed")
        end
        Float64(record["source_temperature_max_abs_error_K"]) <=
        256eps(Float64) * 400 ||
            error("initialization receipt source temperature changed")
    end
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

function validate_time_stepping(config, forcing_interval_seconds)
    policy = config["time_stepping"]
    policy["forcing_interval_seconds"] == forcing_interval_seconds ||
        error("configured forcing interval differs from the forcing manifest")
    policy["imex_algorithm"] == "ARS111" ||
        error("native IMEX algorithm changed")
    policy["newton_max_iterations"] == 3 ||
        error("native Newton iteration policy changed")
    policy["jacobian_update_policy"] == "every_newton_iteration" ||
        error("native Jacobian update policy changed")
    dt = Float64(policy["integration_timestep_seconds"])
    isfinite(dt) && dt > 0 && isinteger(DAY_SECONDS / dt) ||
        error("native integration timestep must divide one day exactly")
    isinteger(forcing_interval_seconds / dt) || error(
        "native integration timestep must divide the forcing interval exactly",
    )
    return dt
end

function validate_setup(setup, site, configured_dt)
    hasproperty(setup, :model) || error("native setup for $site omits model")
    hasproperty(setup, :dt_seconds) ||
        error("native setup for $site omits dt_seconds")
    model = setup.model
    model isa ClimaLand.CASAPlantEnergyHydrologyCLM5BGCSoilModel || error(
        "native setup for $site must use the public CASAPlantEnergyHydrologyModel/CASAPlantCLM5BGC model",
    )
    any(source -> source isa Soil.PhaseChange, model.soil.sources) &&
        error("native setup for $site retains explicit PhaseChange")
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
    dt == configured_dt || error(
        "native setup dt_seconds differs from configured integration timestep",
    )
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

point_parameter(value::ClimaCore.Fields.Field, layer) =
    ClimaCore.Fields.field_values(value)[layer]
point_parameter(value, _) = value

function local_phase_change_layer_thicknesses(model)
    thickness = vec(parent(model.soil.domain.fields.Δz))
    length(thickness) == length(model.clm5bgc_soil.geometry) ||
        error("native local phase layer geometry changed")
    return collect(thickness)
end

function local_phase_change_parameters(model, layer)
    parameters = model.soil.parameters
    earth = parameters.earth_param_set
    FT = typeof(parameters.α)
    return Soil.LocalPhaseChangeParameters(;
        ν = FT(point_parameter(parameters.ν, layer)),
        θ_r = FT(point_parameter(parameters.θ_r, layer)),
        ρc_ds = FT(point_parameter(parameters.ρc_ds, layer)),
        κ_dry = FT(point_parameter(parameters.κ_dry, layer)),
        κ_sat_unfrozen = FT(point_parameter(parameters.κ_sat_unfrozen, layer)),
        κ_sat_frozen = FT(point_parameter(parameters.κ_sat_frozen, layer)),
        α = FT(parameters.α),
        β = FT(parameters.β),
        ν_ss_om = FT(point_parameter(parameters.ν_ss_om, layer)),
        ν_ss_quartz = FT(point_parameter(parameters.ν_ss_quartz, layer)),
        ν_ss_gravel = FT(point_parameter(parameters.ν_ss_gravel, layer)),
        hydrology_cm = point_parameter(parameters.hydrology_cm, layer),
        ρ_i = FT(Soil.LP.ρ_cloud_ice(earth)),
        ρ_l = FT(Soil.LP.ρ_cloud_liq(earth)),
        cp_i = FT(Soil.LP.cp_i(earth)),
        cp_l = FT(Soil.LP.cp_l(earth)),
        T_0 = FT(Soil.LP.T_0(earth)),
        LH_f0 = FT(Soil.LP.LH_f0(earth)),
        T_freeze = FT(Soil.LP.T_freeze(earth)),
        grav = FT(Soil.LP.grav(earth)),
    )
end

function new_local_phase_change_record(dt, layer_count)
    return Dict{String, Any}(
        "schema" => LOCAL_PHASE_CHANGE_SCHEMA,
        "policy" => LOCAL_PHASE_CHANGE_POLICY,
        "configured_timestep_seconds" => Float64(dt),
        "expected_layer_count" => layer_count,
        "removed_explicit_phase_change_source_count" => 1,
        "completed_step_count" => 0,
        "layer_solve_count" => 0,
        "phase_active_count" => 0,
        "bound_active_count" => 0,
        "variational_inequality_bound_count" => 0,
        "upper_bound_variational_inequality_count" => 0,
        "lower_bound_variational_inequality_count" => 0,
        "representability_limited_count" => 0,
        "representability_certificate_checked_count" => 0,
        "representability_certificate_invalid_count" => 0,
        "residual_tolerance_exceeded_count" => 0,
        "certified_representability_residual_tolerance_exceeded_count" => 0,
        "certified_variational_inequality_residual_tolerance_exceeded_count" =>
            0,
        "uncertified_residual_tolerance_exceeded_count" => 0,
        "maximum_iterations" => 0,
        "maximum_absolute_residual" => 0.0,
        "maximum_residual_tolerance" => 0.0,
        "maximum_residual_to_tolerance_ratio" => 0.0,
        "maximum_representability_residual_to_tolerance_ratio" => 0.0,
        "maximum_representability_certificate" => nothing,
        "maximum_absolute_phase_transfer_liquid_fraction" => 0.0,
        "cumulative_absolute_bound_active_phase_transfer_liquid_fraction" =>
            0.0,
        "maximum_absolute_bound_active_phase_transfer_liquid_fraction" => 0.0,
        "cumulative_signed_complementarity_reaction" => 0.0,
        "cumulative_absolute_complementarity_reaction" => 0.0,
        "maximum_absolute_complementarity_reaction" => 0.0,
        "maximum_variational_inequality_certificate" => nothing,
        "cumulative_signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2" =>
            0.0,
        "cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2" =>
            0.0,
        "maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2" =>
            0.0,
        "cumulative_signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2" =>
            0.0,
        "cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2" =>
            0.0,
        "maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2" =>
            0.0,
        "maximum_depth_weighted_variational_inequality_certificate" => nothing,
        "maximum_absolute_water_equivalent_error" => 0.0,
        "maximum_water_equivalent_tolerance" => 0.0,
        "maximum_water_equivalent_error_to_tolerance_ratio" => 0.0,
        "maximum_absolute_internal_energy_error_J_m3" => 0.0,
        "internal_energy_tolerance_J_m3" => 0.0,
        "conservation_tolerance_policy" => "16eps_scale_aware_water_and_bitwise_internal_energy",
        "residual_acceptance_policy" => "residual_tolerance_or_adjacent_sign_change_or_finite_endpoint_variational_inequality_certificate",
        "last_callback_timestep_seconds" => nothing,
        "last_pre_phase_active_layer_depth_m" => nothing,
        "last_post_phase_active_layer_depth_m" => nothing,
        "failure" => nothing,
        "accepted" => false,
    )
end

function valid_local_phase_result(result)
    transfer = result.phase_transfer_liquid_fraction
    residual = result.residual
    tolerance = result.residual_tolerance
    all(isfinite, (transfer, residual, tolerance)) || return false
    FT = typeof(transfer)
    expected_tolerance =
        FT(16) * eps(FT) * max(one(FT), abs(transfer), abs(transfer - residual))
    tolerance === expected_tolerance || return false

    if result.variational_inequality_limited
        bound = result.variational_inequality_bound
        bound in (:lower, :upper) || return false
        lower = result.initial_bracket_lower
        upper = result.initial_bracket_upper
        lower_residual = result.initial_lower_residual
        upper_residual = result.initial_upper_residual
        all(isfinite, (lower, upper, lower_residual, upper_residual)) ||
            return false
        expected_transfer = bound == :upper ? upper : lower
        expected_residual = bound == :upper ? upper_residual : lower_residual
        expected_reason =
            bound == :upper ? :upper_bound_variational_inequality :
            :lower_bound_variational_inequality
        expected_endpoint = bound
        expected_reaction = expected_residual
        expected_multiplier =
            bound == :upper ? -expected_reaction : expected_reaction
        return result.convergence_reason == expected_reason &&
               result.solver == :bound_constrained_backward_euler &&
               result.converged &&
               result.selected_bracket_endpoint == expected_endpoint &&
               transfer === expected_transfer &&
               residual === expected_residual &&
               result.final_bracket_lower === expected_transfer &&
               result.final_bracket_upper === expected_transfer &&
               result.final_lower_residual === expected_residual &&
               result.final_upper_residual === expected_residual &&
               result.absolute_bound_active_phase_transfer_liquid_fraction ===
               abs(expected_transfer) &&
               result.zero_transfer_in_physical_bracket ==
               (lower <= zero(FT) <= upper) &&
               result.signed_complementarity_reaction === expected_reaction &&
               result.absolute_complementarity_reaction ===
               abs(expected_reaction) &&
               result.complementarity_multiplier === expected_multiplier &&
               expected_multiplier >= zero(FT) &&
               iszero(result.complementarity_slack) &&
               iszero(result.complementarity_violation) &&
               iszero(result.complementarity_product) &&
               result.variational_inequality_satisfied &&
               result.bound_active &&
               !result.representability_limited &&
               !result.representability_bracket_adjacent
    end

    if !result.representability_limited
        return result.convergence_reason != :representability_limited &&
               result.variational_inequality_bound == :none &&
               !result.representability_bracket_adjacent &&
               abs(residual) <= tolerance
    end

    lower = result.final_bracket_lower
    upper = result.final_bracket_upper
    lower_residual = result.final_lower_residual
    upper_residual = result.final_upper_residual
    all(isfinite, (lower, upper, lower_residual, upper_residual)) ||
        return false
    opposite_signs =
        !iszero(lower_residual) &&
        !iszero(upper_residual) &&
        signbit(lower_residual) != signbit(upper_residual)
    select_lower = abs(lower_residual) <= abs(upper_residual)
    selected_endpoint = select_lower ? :lower : :upper
    selected_transfer = select_lower ? lower : upper
    selected_residual = select_lower ? lower_residual : upper_residual
    return result.convergence_reason == :representability_limited &&
           result.representability_bracket_adjacent &&
           nextfloat(lower) == upper &&
           opposite_signs &&
           result.selected_bracket_endpoint == selected_endpoint &&
           transfer === selected_transfer &&
           residual === selected_residual
end

function local_phase_variational_inequality_certificate(
    result,
    completed_step,
    layer,
)
    result.variational_inequality_limited ||
        error("local phase result is not variational-inequality limited")
    valid_local_phase_result(result) || error(
        "local phase result lacks a valid variational-inequality certificate",
    )
    completed_step > 0 || error("local phase certificate step must be positive")
    layer > 0 || error("local phase certificate layer must be positive")
    return Dict{String, Any}(
        "completed_step" => completed_step,
        "bottom_up_layer" => layer,
        "bound" => String(result.variational_inequality_bound),
        "convergence_reason" => String(result.convergence_reason),
        "initial_bracket_lower" => result.initial_bracket_lower,
        "initial_bracket_upper" => result.initial_bracket_upper,
        "zero_transfer_in_physical_bracket" =>
            result.zero_transfer_in_physical_bracket,
        "phase_transfer_liquid_fraction" =>
            result.phase_transfer_liquid_fraction,
        "absolute_bound_active_phase_transfer_liquid_fraction" =>
            result.absolute_bound_active_phase_transfer_liquid_fraction,
        "residual" => result.residual,
        "residual_tolerance" => result.residual_tolerance,
        "residual_to_tolerance_ratio" =>
            abs(result.residual) / result.residual_tolerance,
        "initial_lower_residual" => result.initial_lower_residual,
        "initial_upper_residual" => result.initial_upper_residual,
        "signed_complementarity_reaction" =>
            result.signed_complementarity_reaction,
        "absolute_complementarity_reaction" =>
            result.absolute_complementarity_reaction,
        "complementarity_multiplier" => result.complementarity_multiplier,
        "complementarity_slack" => result.complementarity_slack,
        "complementarity_violation" => result.complementarity_violation,
        "complementarity_product" => result.complementarity_product,
    )
end

function local_phase_variational_inequality_certificate(
    result,
    completed_step,
    layer,
    liquid_water_density,
    layer_thickness,
)
    all(isfinite, (liquid_water_density, layer_thickness)) ||
        error("local phase depth-weighting parameters are nonfinite")
    liquid_water_density > 0 ||
        error("local phase liquid-water density must be positive")
    layer_thickness > 0 || error("local phase layer thickness must be positive")
    certificate = local_phase_variational_inequality_certificate(
        result,
        completed_step,
        layer,
    )
    mass_scale = liquid_water_density * layer_thickness
    phase_transfer_mass = mass_scale * result.phase_transfer_liquid_fraction
    discrete_reaction_mass = mass_scale * result.signed_complementarity_reaction
    merge!(
        certificate,
        Dict{String, Any}(
            "liquid_water_density_kg_m3" => liquid_water_density,
            "layer_thickness_m" => layer_thickness,
            "signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2" =>
                phase_transfer_mass,
            "absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2" =>
                abs(phase_transfer_mass),
            "signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2" =>
                discrete_reaction_mass,
            "absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2" =>
                abs(discrete_reaction_mass),
        ),
    )
    return certificate
end

function local_phase_representability_certificate(result, completed_step, layer)
    result.representability_limited ||
        error("local phase result is not representability limited")
    valid_local_phase_result(result) ||
        error("local phase result lacks a valid representability certificate")
    completed_step > 0 || error("local phase certificate step must be positive")
    layer > 0 || error("local phase certificate layer must be positive")
    return Dict{String, Any}(
        "completed_step" => completed_step,
        "bottom_up_layer" => layer,
        "convergence_reason" => String(result.convergence_reason),
        "final_bracket_lower" => result.final_bracket_lower,
        "final_bracket_upper" => result.final_bracket_upper,
        "final_bracket_width" =>
            result.final_bracket_upper - result.final_bracket_lower,
        "final_lower_residual" => result.final_lower_residual,
        "final_upper_residual" => result.final_upper_residual,
        "selected_bracket_endpoint" => String(result.selected_bracket_endpoint),
        "phase_transfer_liquid_fraction" =>
            result.phase_transfer_liquid_fraction,
        "residual" => result.residual,
        "residual_tolerance" => result.residual_tolerance,
        "residual_to_tolerance_ratio" =>
            abs(result.residual) / result.residual_tolerance,
    )
end

function failure_endpoint_residual(
    transfer,
    initial_liquid,
    water_equivalent,
    lower,
    upper,
    density_ratio,
    energy,
    timestep,
    layer_thickness,
    parameters,
)
    try
        phase = Soil._local_phase_state(
            transfer,
            initial_liquid,
            water_equivalent,
            lower,
            upper,
            density_ratio,
            parameters.θ_r,
        )
        source = Soil._local_phase_source(
            (;
                augmented_liquid_fraction = phase.augmented_liquid_fraction,
                ice_fraction = phase.ice_fraction,
                internal_energy = energy,
            ),
            layer_thickness,
            parameters,
        )
        value = transfer - timestep * source
        return Dict{String, Any}(
            "evaluated" => true,
            "finite" => isfinite(value),
            "value" => value,
            "error_type" => nothing,
            "error_message" => nothing,
        )
    catch error
        return Dict{String, Any}(
            "evaluated" => false,
            "finite" => false,
            "value" => nothing,
            "error_type" => String(nameof(typeof(error))),
            "error_message" => sprint(showerror, error),
        )
    end
end

function local_phase_change_failure_context(
    error,
    model,
    liquid,
    ice,
    energy,
    timestep,
    layer_thickness,
    layer;
    attempted_step,
    attempted_time_seconds,
)
    parameters = local_phase_change_parameters(model, layer)
    density_ratio = parameters.ρ_i / parameters.ρ_l
    water_equivalent = liquid + density_ratio * ice
    lower = -density_ratio * ice
    upper = liquid - parameters.θ_r
    lower_record = failure_endpoint_residual(
        lower,
        liquid,
        water_equivalent,
        lower,
        upper,
        density_ratio,
        energy,
        timestep,
        layer_thickness,
        parameters,
    )
    upper_record = failure_endpoint_residual(
        upper,
        liquid,
        water_equivalent,
        lower,
        upper,
        density_ratio,
        energy,
        timestep,
        layer_thickness,
        parameters,
    )
    both_finite =
        lower_record["evaluated"] &&
        upper_record["evaluated"] &&
        lower_record["finite"] &&
        upper_record["finite"]
    strict_opposite_signs =
        both_finite &&
        !iszero(lower_record["value"]) &&
        !iszero(upper_record["value"]) &&
        signbit(lower_record["value"]) != signbit(upper_record["value"])
    layer_count = length(local_phase_change_layer_thicknesses(model))
    return Dict{String, Any}(
        "schema" => LOCAL_PHASE_CHANGE_FAILURE_SCHEMA,
        "attempted_step" => attempted_step,
        "attempted_time_seconds" => attempted_time_seconds,
        "bottom_up_layer" => layer,
        "top_down_layer" => layer_count - layer + 1,
        "layer_count" => layer_count,
        "error_type" => String(nameof(typeof(error))),
        "error_message" => sprint(showerror, error),
        "residual_liquid_fraction" => parameters.θ_r,
        "augmented_liquid_fraction" => liquid,
        "ice_fraction" => ice,
        "internal_energy_J_m3" => energy,
        "density_ratio_ice_to_liquid" => density_ratio,
        "water_equivalent_fraction" => water_equivalent,
        "water_equivalent_feasible" =>
            isfinite(water_equivalent) && water_equivalent >= parameters.θ_r,
        "liquid_storage_feasible" =>
            isfinite(liquid) && liquid >= parameters.θ_r,
        "physical_transfer_lower" => lower,
        "physical_transfer_upper" => upper,
        "zero_transfer_in_physical_bracket" =>
            isfinite(lower) && isfinite(upper) && lower <= 0 <= upper,
        "endpoint_residuals" => Dict(
            "lower" => lower_record,
            "upper" => upper_record,
            "strict_opposite_signs" => strict_opposite_signs,
        ),
    )
end

function apply_local_phase_change!(
    record,
    model,
    Y,
    timestep;
    attempted_step = record["completed_step_count"] + 1,
    attempted_time_seconds = nothing,
)
    thickness = local_phase_change_layer_thicknesses(model)
    layer_count = length(thickness)
    record["expected_layer_count"] == layer_count ||
        error("native local phase record layer count changed")
    liquid = copy(vec(parent(Y.soil.ϑ_l)))
    ice = copy(vec(parent(Y.soil.θ_i)))
    energy = copy(vec(parent(Y.soil.ρe_int)))
    all(length(values) == layer_count for values in (liquid, ice, energy)) ||
        error("native local phase state layer count changed")

    results = map(1:layer_count) do layer
        try
            Soil.local_phase_change_update(
                liquid[layer],
                ice[layer],
                energy[layer],
                timestep,
                thickness[layer],
                local_phase_change_parameters(model, layer),
            )
        catch error
            try
                record["failure"] = local_phase_change_failure_context(
                    error,
                    model,
                    liquid[layer],
                    ice[layer],
                    energy[layer],
                    timestep,
                    thickness[layer],
                    layer;
                    attempted_step,
                    attempted_time_seconds,
                )
                record["failure"]["state_unchanged_on_failure"] =
                    isequal(vec(parent(Y.soil.ϑ_l)), liquid) &&
                    isequal(vec(parent(Y.soil.θ_i)), ice) &&
                    isequal(vec(parent(Y.soil.ρe_int)), energy)
            catch context_error
                record["failure"] = Dict{String, Any}(
                    "schema" => LOCAL_PHASE_CHANGE_FAILURE_SCHEMA,
                    "attempted_step" => attempted_step,
                    "attempted_time_seconds" => attempted_time_seconds,
                    "bottom_up_layer" => layer,
                    "top_down_layer" => layer_count - layer + 1,
                    "layer_count" => layer_count,
                    "error_type" => String(nameof(typeof(error))),
                    "error_message" => sprint(showerror, error),
                    "context_evaluation_error_type" =>
                        String(nameof(typeof(context_error))),
                    "context_evaluation_error_message" =>
                        sprint(showerror, context_error),
                )
            end
            rethrow()
        end
    end
    final_liquid = getproperty.(results, :augmented_liquid_fraction)
    final_ice = getproperty.(results, :ice_fraction)
    final_energy = getproperty.(results, :internal_energy)
    earth = model.soil.parameters.earth_param_set
    density_ratio = Soil.LP.ρ_cloud_ice(earth) / Soil.LP.ρ_cloud_liq(earth)
    initial_water = liquid .+ density_ratio .* ice
    final_water = final_liquid .+ density_ratio .* final_ice
    water_errors = abs.(final_water .- initial_water)
    water_tolerances =
        @. 16eps(Float64) * max(1.0, abs(initial_water), abs(final_water))
    water_error = maximum(water_errors)
    water_tolerance = maximum(water_tolerances)
    water_error_ratio = maximum(water_errors ./ water_tolerances)
    energy_error = maximum(abs.(final_energy .- energy))
    residuals = abs.(getproperty.(results, :residual))
    residual_tolerances = getproperty.(results, :residual_tolerance)
    residual_ratio = maximum(residuals ./ residual_tolerances)
    valid_results = valid_local_phase_result.(results)
    representability_limited = getproperty.(results, :representability_limited)
    representability_count = count(representability_limited)
    variational_inequality_limited =
        getproperty.(results, :variational_inequality_limited)
    variational_inequality_count = count(variational_inequality_limited)
    residual_tolerance_exceeded = residuals .> residual_tolerances
    certified_representability = valid_results .& representability_limited
    certified_variational_inequality =
        valid_results .& variational_inequality_limited
    certified_representability_exceeded =
        residual_tolerance_exceeded .& certified_representability
    certified_variational_inequality_exceeded =
        residual_tolerance_exceeded .& certified_variational_inequality
    uncertified_exceeded =
        residual_tolerance_exceeded .&
        .!(certified_representability .| certified_variational_inequality)
    representability_residual_ratio = if iszero(representability_count)
        0.0
    else
        maximum(
            residuals[representability_limited] ./
            residual_tolerances[representability_limited],
        )
    end
    all(
        isfinite,
        (
            water_error,
            water_tolerance,
            water_error_ratio,
            energy_error,
            maximum(residuals),
            maximum(residual_tolerances),
            residual_ratio,
        ),
    ) || error("native local phase conservation diagnostic is nonfinite")
    all(water_errors .<= water_tolerances) ||
        error("native local phase water conservation exceeds roundoff")
    all(isequal.(final_energy, energy)) ||
        error("native local phase internal energy changed")
    all(valid_results) ||
        error("native local phase result lacks a valid convergence certificate")
    all(valid_results[variational_inequality_limited]) || error(
        "native local phase result lacks a valid variational-inequality certificate",
    )
    !any(uncertified_exceeded) || error(
        "native local phase residual exceeds tolerance without a certificate",
    )
    liquid_water_densities = map(eachindex(results)) do layer
        local_phase_change_parameters(model, layer).ρ_l
    end
    all(isfinite, liquid_water_densities) && all(liquid_water_densities .> 0) ||
        error("native local phase liquid-water density is invalid")
    all(isfinite, thickness) && all(thickness .> 0) ||
        error("native local phase layer thickness is invalid")
    mass_scales = liquid_water_densities .* thickness
    all(isfinite, mass_scales) && all(mass_scales .> 0) ||
        error("native local phase depth-weighting scale is invalid")
    signed_depth_weighted_transfers = map(eachindex(results)) do layer
        variational_inequality_limited[layer] ?
        mass_scales[layer] * results[layer].phase_transfer_liquid_fraction :
        0.0
    end
    signed_depth_weighted_reactions = map(eachindex(results)) do layer
        variational_inequality_limited[layer] ?
        mass_scales[layer] * results[layer].signed_complementarity_reaction : 0.0
    end
    all(
        isfinite,
        (
            signed_depth_weighted_transfers...,
            signed_depth_weighted_reactions...,
        ),
    ) || error("native local phase depth-weighted diagnostic is nonfinite")

    vec(parent(Y.soil.ϑ_l)) .= final_liquid
    vec(parent(Y.soil.θ_i)) .= final_ice
    vec(parent(Y.soil.ρe_int)) .= final_energy
    record["completed_step_count"] += 1
    record["layer_solve_count"] += layer_count
    record["phase_active_count"] +=
        count(result.phase_active for result in results)
    record["bound_active_count"] +=
        count(result.bound_active for result in results)
    record["variational_inequality_bound_count"] += variational_inequality_count
    record["upper_bound_variational_inequality_count"] += count(
        result.variational_inequality_bound == :upper for result in results
    )
    record["lower_bound_variational_inequality_count"] += count(
        result.variational_inequality_bound == :lower for result in results
    )
    record["representability_limited_count"] += representability_count
    record["representability_certificate_checked_count"] +=
        count(valid_results .& representability_limited)
    record["representability_certificate_invalid_count"] +=
        count((.!valid_results) .& representability_limited)
    record["residual_tolerance_exceeded_count"] +=
        count(residual_tolerance_exceeded)
    record["certified_representability_residual_tolerance_exceeded_count"] +=
        count(certified_representability_exceeded)
    record["certified_variational_inequality_residual_tolerance_exceeded_count"] +=
        count(certified_variational_inequality_exceeded)
    record["uncertified_residual_tolerance_exceeded_count"] +=
        count(uncertified_exceeded)
    record["maximum_iterations"] = max(
        record["maximum_iterations"],
        maximum(result.iterations for result in results),
    )
    record["maximum_absolute_residual"] =
        max(record["maximum_absolute_residual"], maximum(residuals))
    record["maximum_residual_tolerance"] =
        max(record["maximum_residual_tolerance"], maximum(residual_tolerances))
    record["maximum_residual_to_tolerance_ratio"] =
        max(record["maximum_residual_to_tolerance_ratio"], residual_ratio)
    record["maximum_representability_residual_to_tolerance_ratio"] = max(
        record["maximum_representability_residual_to_tolerance_ratio"],
        representability_residual_ratio,
    )
    for layer in eachindex(results)
        representability_limited[layer] || continue
        certificate = local_phase_representability_certificate(
            results[layer],
            record["completed_step_count"],
            layer,
        )
        current = record["maximum_representability_certificate"]
        if isnothing(current) ||
           certificate["residual_to_tolerance_ratio"] >
           current["residual_to_tolerance_ratio"]
            record["maximum_representability_certificate"] = certificate
        end
    end
    bound_transfers =
        getproperty.(
            results,
            :absolute_bound_active_phase_transfer_liquid_fraction,
        )
    signed_reactions = getproperty.(results, :signed_complementarity_reaction)
    absolute_reactions =
        getproperty.(results, :absolute_complementarity_reaction)
    record["cumulative_absolute_bound_active_phase_transfer_liquid_fraction"] +=
        sum(bound_transfers)
    record["maximum_absolute_bound_active_phase_transfer_liquid_fraction"] =
        max(
            record["maximum_absolute_bound_active_phase_transfer_liquid_fraction"],
            maximum(bound_transfers),
        )
    record["cumulative_signed_complementarity_reaction"] +=
        sum(signed_reactions)
    record["cumulative_absolute_complementarity_reaction"] +=
        sum(absolute_reactions)
    record["maximum_absolute_complementarity_reaction"] = max(
        record["maximum_absolute_complementarity_reaction"],
        maximum(absolute_reactions),
    )
    record["cumulative_signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] +=
        sum(signed_depth_weighted_transfers)
    record["cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] +=
        sum(abs, signed_depth_weighted_transfers)
    record["maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] =
        max(
            record["maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"],
            maximum(abs, signed_depth_weighted_transfers),
        )
    record["cumulative_signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] +=
        sum(signed_depth_weighted_reactions)
    record["cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] +=
        sum(abs, signed_depth_weighted_reactions)
    record["maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] =
        max(
            record["maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"],
            maximum(abs, signed_depth_weighted_reactions),
        )
    for layer in eachindex(results)
        variational_inequality_limited[layer] || continue
        raw_certificate = local_phase_variational_inequality_certificate(
            results[layer],
            record["completed_step_count"],
            layer,
        )
        current_raw = record["maximum_variational_inequality_certificate"]
        if isnothing(current_raw) ||
           raw_certificate["absolute_complementarity_reaction"] >
           current_raw["absolute_complementarity_reaction"]
            record["maximum_variational_inequality_certificate"] =
                raw_certificate
        end
        weighted_certificate = local_phase_variational_inequality_certificate(
            results[layer],
            record["completed_step_count"],
            layer,
            liquid_water_densities[layer],
            thickness[layer],
        )
        current_weighted =
            record["maximum_depth_weighted_variational_inequality_certificate"]
        if isnothing(current_weighted) ||
           weighted_certificate["absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] >
           current_weighted["absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"]
            record["maximum_depth_weighted_variational_inequality_certificate"] =
                weighted_certificate
        end
    end
    record["maximum_absolute_phase_transfer_liquid_fraction"] = max(
        record["maximum_absolute_phase_transfer_liquid_fraction"],
        maximum(
            abs(result.phase_transfer_liquid_fraction) for result in results
        ),
    )
    record["maximum_absolute_water_equivalent_error"] =
        max(record["maximum_absolute_water_equivalent_error"], water_error)
    record["maximum_water_equivalent_tolerance"] =
        max(record["maximum_water_equivalent_tolerance"], water_tolerance)
    record["maximum_water_equivalent_error_to_tolerance_ratio"] = max(
        record["maximum_water_equivalent_error_to_tolerance_ratio"],
        water_error_ratio,
    )
    record["maximum_absolute_internal_energy_error_J_m3"] =
        max(record["maximum_absolute_internal_energy_error_J_m3"], energy_error)
    return results
end

function local_phase_change_callback(model, record)
    return local_phase_change_callback(model, record, nothing)
end

function local_phase_change_callback(model, record, pre_phase_observer)
    update_soil_aux! = ClimaLand.make_update_aux(model.soil)
    function affect!(integrator)
        isnothing(pre_phase_observer) || pre_phase_observer(integrator, model)
        pre_depth = ClimaLand.active_layer_depth(
            integrator.p.soil.T,
            model.clm5bgc_active_layer,
        )
        timestep = Float64(seconds(integrator.dt))
        attempted_step = record["completed_step_count"] + 1
        attempted_time_seconds = Float64(seconds(integrator.t))
        apply_local_phase_change!(
            record,
            model,
            integrator.u,
            timestep;
            attempted_step,
            attempted_time_seconds,
        )
        update_soil_aux!(integrator.p, integrator.u, integrator.t)
        post_depth = ClimaLand.active_layer_depth(
            integrator.p.soil.T,
            model.clm5bgc_active_layer,
        )
        record["last_callback_timestep_seconds"] = timestep
        record["last_pre_phase_active_layer_depth_m"] = Float64(pre_depth)
        record["last_post_phase_active_layer_depth_m"] = Float64(post_depth)
        return nothing
    end
    return CTS.DiscreteCallback((_, _, _) -> true, affect!)
end


function _stage_increment(cache, tendency_name, variable, layer, timestep)
    tendencies = getproperty(cache, tendency_name)
    weights =
        getproperty(
            cache.tableau,
            Symbol("b_", split(String(tendency_name), "_")[2]),
        ).coeffs
    return sum(
        stage for stage in eachindex(weights) if !iszero(weights[stage])
    ) do stage
        tendency = getproperty(getproperty(tendencies[stage], :soil), variable)
        timestep *
        Float64(weights[stage]) *
        Float64(vec(parent(tendency))[layer])
    end
end

function _budget_context(model, p)
    scalar(field) = Float64(only(parent(field)))
    optional_scalar(object, name) =
        hasproperty(object, name) ? scalar(getproperty(object, name)) : nothing
    return Dict{String, Any}(
        "interpretation" => "instantaneous endpoint cache context; not time integrated and not a causal budget attribution",
        "flux_sign_convention" => "negative surface water flux is downward into soil; positive is upward/outward",
        "flux_units" => "m_s-1",
        "liquid_precipitation_flux_m_s" => scalar(p.drivers.P_liq),
        "snow_precipitation_flux_m_s" => scalar(p.drivers.P_snow),
        "infiltration_flux_m_s" => scalar(p.soil.infiltration),
        "liquid_vapor_flux_m_s" =>
            scalar(p.soil.turbulent_fluxes.vapor_flux_liq),
        "ice_vapor_flux_liquid_equivalent_m_s" =>
            scalar(p.soil.turbulent_fluxes.vapor_flux_ice),
        "top_boundary_water_flux_m_s" => scalar(p.soil.top_bc.water),
        "bottom_boundary_water_flux_m_s" => scalar(p.soil.bottom_bc.water),
        "surface_runoff_flux_m_s" => optional_scalar(p.soil, :R_s),
        "subsurface_runoff_flux_m_s" => optional_scalar(p.soil, :R_ss),
        "saturated_height_m" => optional_scalar(p.soil, :h∇),
        "retained_nonphase_soil_sources" => [
            Dict(
                "type" => String(nameof(typeof(source))),
                "explicit" => source.explicit,
            ) for source in model.soil.sources
        ],
        "vertical_richards_divergence" => "not separately evaluated; included in aggregate implicit liquid increment",
        "other_nonphase_water_sources" => "explicit ice increment is SoilSublimation; implicit liquid increment combines Richards transport and TOPMODEL subsurface runoff",
    )
end

function capture_nonphase_water_budget(
    integrator,
    model,
    pre_liquid,
    pre_ice,
    pre_time_seconds,
)
    timestep = Float64(seconds(integrator.dt))
    callback_time = Float64(seconds(integrator.t))
    callback_time - timestep == pre_time_seconds ||
        error("nonphase water-budget snapshot time changed")
    layer = length(vec(parent(integrator.u.soil.ϑ_l)))
    post_liquid = Float64(vec(parent(integrator.u.soil.ϑ_l))[layer])
    post_ice = Float64(vec(parent(integrator.u.soil.θ_i))[layer])
    pre_liquid = Float64(pre_liquid)
    pre_ice = Float64(pre_ice)
    parameters = local_phase_change_parameters(model, layer)
    density_ratio = Float64(parameters.ρ_i / parameters.ρ_l)
    layer_thickness =
        Float64(local_phase_change_layer_thicknesses(model)[layer])
    liquid_density = Float64(parameters.ρ_l)
    mass_scale = liquid_density * layer_thickness
    liquid_increment = post_liquid - pre_liquid
    ice_increment = post_ice - pre_ice
    ice_water_equivalent_increment = density_ratio * ice_increment
    water_increment = liquid_increment + ice_water_equivalent_increment
    explicit_liquid_increment =
        _stage_increment(integrator.cache, :T_exp, :ϑ_l, layer, timestep)
    explicit_ice_increment =
        _stage_increment(integrator.cache, :T_exp, :θ_i, layer, timestep)
    implicit_liquid_increment =
        _stage_increment(integrator.cache, :T_imp, :ϑ_l, layer, timestep)
    implicit_ice_increment =
        _stage_increment(integrator.cache, :T_imp, :θ_i, layer, timestep)
    reconstructed_liquid = explicit_liquid_increment + implicit_liquid_increment
    reconstructed_ice = explicit_ice_increment + implicit_ice_increment
    reconstructed_water =
        reconstructed_liquid + density_ratio * reconstructed_ice
    liquid_closure_error = liquid_increment - reconstructed_liquid
    ice_closure_error = ice_increment - reconstructed_ice
    water_closure_error = water_increment - reconstructed_water
    closure_tolerance(value, reconstructed) =
        16eps(Float64) * max(1.0, abs(value), abs(reconstructed))
    liquid_tolerance = closure_tolerance(liquid_increment, reconstructed_liquid)
    ice_tolerance = closure_tolerance(ice_increment, reconstructed_ice)
    water_tolerance = closure_tolerance(water_increment, reconstructed_water)
    maximum_ratio = maximum((
        abs(liquid_closure_error) / liquid_tolerance,
        abs(ice_closure_error) / ice_tolerance,
        abs(water_closure_error) / water_tolerance,
    ))
    maximum_ratio <= 1 || error("nonphase water-budget stage closure failed")
    return Dict{String, Any}(
        "schema" => NONPHASE_WATER_BUDGET_SCHEMA,
        "site_layer" => Dict(
            "bottom_up_layer" => layer,
            "top_down_layer" => 1,
            "layer_thickness_m" => layer_thickness,
            "liquid_water_density_kg_m3" => liquid_density,
            "ice_to_liquid_density_ratio" => density_ratio,
        ),
        "timing" => Dict(
            "pre_step_accepted_time_seconds" => pre_time_seconds,
            "callback_entry_post_nonphase_time_seconds" => callback_time,
            "integration_timestep_seconds" => timestep,
            "observer_order" => "first_statement_before_local_phase_and_active_layer_read",
        ),
        "state_fraction" => Dict(
            "pre_step_augmented_liquid" => pre_liquid,
            "post_nonphase_augmented_liquid" => post_liquid,
            "pre_step_ice" => pre_ice,
            "post_nonphase_ice" => post_ice,
            "pre_step_water_equivalent" =>
                pre_liquid + density_ratio * pre_ice,
            "post_nonphase_water_equivalent" =>
                post_liquid + density_ratio * post_ice,
            "liquid_increment" => liquid_increment,
            "ice_increment" => ice_increment,
            "ice_water_equivalent_increment" =>
                ice_water_equivalent_increment,
            "water_equivalent_increment" => water_increment,
        ),
        "actual_ars111_increment_fraction" => Dict(
            "explicit_liquid" => explicit_liquid_increment,
            "explicit_ice" => explicit_ice_increment,
            "explicit_ice_water_equivalent" =>
                density_ratio * explicit_ice_increment,
            "implicit_liquid_aggregate_richards_and_subsurface_runoff" =>
                implicit_liquid_increment,
            "implicit_ice" => implicit_ice_increment,
            "implicit_ice_water_equivalent" =>
                density_ratio * implicit_ice_increment,
            "reconstructed_water_equivalent" => reconstructed_water,
        ),
        "mass_per_area_kg_m2" => Dict(
            "scale_kg_m2_per_fraction" => mass_scale,
            "liquid_increment" => mass_scale * liquid_increment,
            "ice_water_equivalent_increment" =>
                mass_scale * ice_water_equivalent_increment,
            "water_equivalent_increment" => mass_scale * water_increment,
            "explicit_liquid_increment" =>
                mass_scale * explicit_liquid_increment,
            "explicit_sublimation_ice_water_equivalent_increment" =>
                mass_scale * density_ratio * explicit_ice_increment,
            "implicit_liquid_aggregate_richards_and_subsurface_runoff" =>
                mass_scale * implicit_liquid_increment,
        ),
        "closure" => Dict(
            "policy" => "16eps_scale_aware_exact_ars111_stored_stage_increments",
            "liquid_error" => liquid_closure_error,
            "liquid_tolerance" => liquid_tolerance,
            "ice_error" => ice_closure_error,
            "ice_tolerance" => ice_tolerance,
            "water_equivalent_error" => water_closure_error,
            "water_equivalent_tolerance" => water_tolerance,
            "maximum_error_to_tolerance_ratio" => maximum_ratio,
            "accepted" => true,
        ),
        "instantaneous_context" => _budget_context(model, integrator.p),
    )
end

function new_state_invariant_record(dt)
    return Dict{String, Any}(
        "schema" => HYDROLOGY_INVARIANT_SCHEMA,
        "policy" => HYDROLOGY_INVARIANT_POLICY,
        "forcing_interval_seconds" => 1800,
        "integration_timestep_seconds" => Float64(dt),
        "checked_state_count" => 0,
        "all_finite" => true,
        "minimum_reconstructed_temperature_K" => Inf,
        "maximum_reconstructed_temperature_K" => -Inf,
        "minimum_augmented_liquid_fraction" => Inf,
        "minimum_ice_fraction" => Inf,
        "accepted" => false,
    )
end

function update_state_invariant!(record, temperature, liquid, ice, energy)
    for (name, values) in (
        "reconstructed soil temperature" => temperature,
        "augmented liquid fraction" => liquid,
        "ice fraction" => ice,
        "soil internal energy" => energy,
    )
        all(isfinite, values) || error("nonfinite $name in native state")
    end
    allowance = HYDROLOGY_ROUNDOFF_ALLOWANCE
    minimum(liquid) >= -allowance ||
        error("native augmented liquid fraction is negative beyond roundoff")
    minimum(ice) >= -allowance ||
        error("native ice fraction is negative beyond roundoff")
    record["checked_state_count"] += 1
    record["minimum_reconstructed_temperature_K"] =
        min(record["minimum_reconstructed_temperature_K"], minimum(temperature))
    record["maximum_reconstructed_temperature_K"] =
        max(record["maximum_reconstructed_temperature_K"], maximum(temperature))
    record["minimum_augmented_liquid_fraction"] =
        min(record["minimum_augmented_liquid_fraction"], minimum(liquid))
    record["minimum_ice_fraction"] =
        min(record["minimum_ice_fraction"], minimum(ice))
    return record
end

field_values(field) = vec(Float64.(Array(parent(field))))

function update_state_invariant!(record, model, Y)
    parameters = model.soil.parameters
    physical_liquid = @. Soil.volumetric_liquid_fraction(
        Y.soil.ϑ_l,
        parameters.ν - Y.soil.θ_i,
        parameters.θ_r,
    )
    heat_capacity = @. Soil.volumetric_heat_capacity(
        physical_liquid,
        Y.soil.θ_i,
        parameters.ρc_ds,
        parameters.earth_param_set,
    )
    temperature = @. Soil.temperature_from_ρe_int(
        Y.soil.ρe_int,
        Y.soil.θ_i,
        heat_capacity,
        parameters.earth_param_set,
    )
    return update_state_invariant!(
        record,
        field_values(temperature),
        field_values(Y.soil.ϑ_l),
        field_values(Y.soil.θ_i),
        field_values(Y.soil.ρe_int),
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
    state_invariants = new_state_invariant_record(dt)
    update_state_invariant!(state_invariants, model, Y)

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
            update_cache!(p, simulation._integrator.u, simulation._integrator.t)
            update_state_invariant!(
                state_invariants,
                model,
                simulation._integrator.u,
            )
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
    state_invariants["expected_state_count"] = round(Int, YEAR_SECONDS / dt) + 1
    state_invariants["checked_state_count"] ==
    state_invariants["expected_state_count"] ||
        error("native hydrology invariant state count changed")
    state_invariants["accepted"] = true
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
    ),
    state_invariants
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

function native_simulation(
    model,
    restart_path,
    start_time,
    dt,
    phase_record;
    pre_phase_observer = nothing,
)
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
        user_callbacks = (
            local_phase_change_callback(
                model,
                phase_record,
                pre_phase_observer,
            ),
        ),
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

function run_site_setup(setup, site, restart, args, configured_dt)
    model, dt = validate_setup(setup, site, configured_dt)
    phase_record =
        new_local_phase_change_record(dt, length(model.clm5bgc_soil.geometry))
    simulation = native_simulation(
        model,
        restart,
        args.start_time_seconds,
        dt,
        phase_record,
    )
    daily, state_invariants = daily_diagnostics(model, simulation, dt)
    expected_steps = round(Int, YEAR_SECONDS / dt)
    phase_record["completed_step_count"] == expected_steps ||
        error("native local phase callback count changed")
    phase_record["layer_solve_count"] ==
    expected_steps * phase_record["expected_layer_count"] ||
        error("native local phase layer solve count changed")
    phase_record["accepted"] = true
    monthly, annual = reduce_diagnostics(daily)
    diagnostics = Dict(
        "schema" => DIAGNOSTIC_SCHEMA,
        "site" => site,
        "phase" => args.phase,
        "year_index" => args.year,
        "calendar" => "365_day",
        "geometry" => geometry_record(model),
        "per_step_hydrology_invariants" => state_invariants,
        "local_phase_change" => phase_record,
        "daily" => daily,
        "monthly" => monthly,
        "annual" => annual,
    )
    checkpoint = checkpoint_site!(simulation, model, args.output, site)
    return diagnostics, checkpoint, dt
end

function run_site(
    provider,
    site,
    forcing_manifest,
    config_path,
    restart,
    args,
    configured_dt,
)
    setup = provider(Symbol(site), forcing_manifest, config_path)
    try
        return run_site_setup(setup, site, restart, args, configured_dt)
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
    config["local_phase_change_policy"] == LOCAL_PHASE_CHANGE_POLICY ||
        error("native local phase-change policy changed")
    config["production_timestep_selected"] === true ||
        error("native production timestep is not selected")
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
    forcing = load_json(forcing_manifest)
    configured_dt = validate_time_stepping(config, forcing["interval_seconds"])
    provider_path, provider_sha = checked_site_provider(forcing_manifest)
    input_bundle, restart_paths = validate_restart_bundle(
        args.input_restart,
        args.input_restart_sha256,
        args.start_time_seconds,
    )
    input_bundle["initialization_receipt"]["forcing_manifest_sha256"] ==
    forcing_sha || error("initialization receipt forcing manifest changed")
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
            configured_dt,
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
            "initialization_receipt" => input_bundle["initialization_receipt"],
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
            "forcing_interval_seconds" => forcing["interval_seconds"],
            "timestep_seconds_by_site" => timestep_seconds,
            "time_stepping" => config["time_stepping"],
            "initialization_policy" => INITIALIZATION_POLICY,
            "initialization_receipt" => input_bundle["initialization_receipt"],
            "hydrology_invariant_policy" => HYDROLOGY_INVARIANT_POLICY,
            "local_phase_change_policy" => LOCAL_PHASE_CHANGE_POLICY,
            "production_timestep_selected" => true,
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
        "time_stepping" => config["time_stepping"],
        "hydrology_invariant_policy" => HYDROLOGY_INVARIANT_POLICY,
        "local_phase_change_policy" => LOCAL_PHASE_CHANGE_POLICY,
        "production_timestep_selected" => true,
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
