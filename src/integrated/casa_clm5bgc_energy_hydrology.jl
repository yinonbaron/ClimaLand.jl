export CASAPlantEnergyHydrologyCLM5BGCSoilModel,
    UnityFPI,
    PrescribedFPI,
    UnityAnoxia,
    PrescribedAnoxia,
    casa_clm5bgc_native_provenance

abstract type CLM5BGCFPIPolicy end
abstract type CLM5BGCAnoxiaPolicy end

"Use unity FPI, representing potential decomposition without nitrogen limitation."
struct UnityFPI <: CLM5BGCFPIPolicy end

"Evaluate a prescribed layerwise FPI provider with signature `(z, t)`."
struct PrescribedFPI{F} <: CLM5BGCFPIPolicy
    provider::F
end

"Use unity anoxia, matching CLM when methane is disabled."
struct UnityAnoxia <: CLM5BGCAnoxiaPolicy end

"Evaluate a prescribed layerwise anoxia provider with signature `(z, t)`."
struct PrescribedAnoxia{F} <: CLM5BGCAnoxiaPolicy
    provider::F
end

Base.broadcastable(policy::CLM5BGCFPIPolicy) = tuple(policy)
Base.broadcastable(policy::CLM5BGCAnoxiaPolicy) = tuple(policy)

@inline _native_fpi(::UnityFPI, z, t) = one(z)
@inline _native_anoxia(::UnityAnoxia, z, t) = one(z)

@inline function _native_fpi(policy::PrescribedFPI, z, t)
    value = policy.provider(z, t)
    isfinite(value) && zero(value) <= value <= one(value) ||
        error("prescribed CLM5BGC FPI must be finite and lie in [0, 1].")
    return value
end

@inline function _native_anoxia(policy::PrescribedAnoxia, z, t)
    value = policy.provider(z, t)
    isfinite(value) && zero(value) <= value <= one(value) ||
        error("prescribed CLM5BGC anoxia must be finite and lie in [0, 1].")
    return value
end

_fpi_policy_name(::UnityFPI) = "unity"
_fpi_policy_name(::PrescribedFPI) = "prescribed"
_anoxia_policy_name(::UnityAnoxia) = "unity_methane_disabled"
_anoxia_policy_name(::PrescribedAnoxia) = "prescribed"
_decomposition_name(::UnityFPI) = "potential"
_decomposition_name(::PrescribedFPI) = "fpi_limited"

"""
    CASAPlantEnergyHydrologyCLM5BGCSoilModel

Continuous CASA-CLM5BGC coupled to native prognostic soil energy and
hydrology. EnergyHydrology and CLM5BGC share one column mesh. Layerwise soil
temperature and liquid-water matric potential replace the CLM prescribed
drivers at every cache update.

Construct with [`CASAPlantEnergyHydrologyModel`](@ref), passing a continuous
[`CASAPlantCLM5BGCSoilModel`](@ref). FPI and anoxia are explicit typed
policies: unity is the default for each, while `PrescribedFPI(provider)` and
`PrescribedAnoxia(provider)` accept layerwise `(z, t)` providers.
"""
struct CASAPlantEnergyHydrologyCLM5BGCSoilModel{
    FT,
    H,
    P,
    S,
    C,
    A,
    TM,
    R,
    AL,
    FPI,
    AN,
} <: CASAPlantEnergyHydrologyModel{FT}
    soil::H
    casa_plant::P
    clm5bgc_soil::S
    coupling::C
    litter_adapter::A
    temporal_mode::TM
    rooting_depth::R
    clm5bgc_active_layer::AL
    fpi_policy::FPI
    anoxia_policy::AN
end

"""
    CASAPlantEnergyHydrologyModel{FT}(
        soil,
        casa_clm5bgc;
        rooting_depth,
        fpi_policy = UnityFPI(),
        anoxia_policy = UnityAnoxia(),
    )

Drive a continuous CASA-CLM5BGC column with native EnergyHydrology. The two
soil components must use the same domain, including all layer interfaces.
"""
function CASAPlantEnergyHydrologyModel{FT}(
    soil::Soil.EnergyHydrology{FT},
    model::CASAPlantCLM5BGCSoilModel{FT};
    rooting_depth = model.coupling.rooting_depth,
    fpi_policy::CLM5BGCFPIPolicy = UnityFPI(),
    anoxia_policy::CLM5BGCAnoxiaPolicy = UnityAnoxia(),
) where {FT}
    model.casa_plant.temporal_mode isa Vegetation.CASA.ContinuousRate &&
        model.clm5bgc_soil.temporal_mode isa ContinuousRate || error(
        "native EnergyHydrology CASA-CLM5BGC coupling requires paired continuous modes.",
    )
    soil.domain == model.clm5bgc_soil.domain || error(
        "EnergyHydrology and CLM5BGC must share the same subsurface domain and layer interfaces.",
    )
    validate_rooting_depth(rooting_depth, soil.domain, FT)
    active_layer = CLM5BGCActiveLayerState{FT}(
        soil.domain,
        model.clm5bgc_soil.geometry,
        model.clm5bgc_soil.parameters.freezing_temperature,
    )
    args = (
        soil,
        model.casa_plant,
        model.clm5bgc_soil,
        model.coupling,
        model.litter_adapter,
        model.temporal_mode,
        rooting_depth,
        active_layer,
        fpi_policy,
        anoxia_policy,
    )
    return CASAPlantEnergyHydrologyCLM5BGCSoilModel{
        FT,
        typeof.(args)...,
    }(args...)
end

land_components(::CASAPlantEnergyHydrologyCLM5BGCSoilModel) =
    (:soil, :casa_plant, :clm5bgc_soil, :clm5bgc_active_layer)

const _NATIVE_CASA_CLM5BGC_AUX_VARS = (
    ROOT_WEIGHTED_SOIL_VARS...,
    _CASA_CLM5BGC_AUX_VARS...,
    :clm5bgc_native_soil_temperature,
    :clm5bgc_native_soil_matric_potential,
    :clm5bgc_native_fpi,
    :clm5bgc_native_anoxia,
)

lsm_aux_vars(::CASAPlantEnergyHydrologyCLM5BGCSoilModel) =
    _NATIVE_CASA_CLM5BGC_AUX_VARS
function lsm_aux_types(
    ::CASAPlantEnergyHydrologyCLM5BGCSoilModel{FT},
) where {FT}
    return (
        ntuple(_ -> FT, length(ROOT_WEIGHTED_SOIL_VARS))...,
        _casa_clm5bgc_aux_types(FT)...,
        FT,
        FT,
        FT,
        FT,
    )
end

lsm_aux_domain_names(::CASAPlantEnergyHydrologyCLM5BGCSoilModel) = (
    ntuple(_ -> :surface, length(ROOT_WEIGHTED_SOIL_VARS))...,
    _CASA_CLM5BGC_AUX_DOMAINS...,
    :subsurface,
    :subsurface,
    :subsurface,
    :subsurface,
)

function update_native_clm5bgc_drivers!(p, Y, model, t)
    soil_parameters = model.soil.parameters
    clm_parameters = model.clm5bgc_soil.parameters
    cache = p.clm5bgc_soil
    state = Y.clm5bgc_soil
    z = model.clm5bgc_soil.domain.fields.z
    FT = eltype(model.clm5bgc_soil.geometry.thickness)
    (; ν, θ_r, hydrology_cm, earth_param_set) = soil_parameters
    pressure_to_mpa =
        LP.ρ_cloud_liq(earth_param_set) * LP.grav(earth_param_set) / FT(1e6)
    minimum_driver_mpa = FT(-15)

    @. cache.soil_temperature = p.soil.T
    @. cache.soil_matric_potential = clamp(
        Soil.matric_potential(
            hydrology_cm,
            clamp(
                Soil.effective_saturation(ν, p.soil.θ_l, θ_r),
                eps(FT),
                one(FT),
            ),
        ) * pressure_to_mpa,
        minimum_driver_mpa,
        zero(FT),
    )
    @. cache.immobilization_fraction =
        _native_fpi(model.fpi_policy, z, t)
    @. cache.anoxia_modifier = _native_anoxia(model.anoxia_policy, z, t)

    @. cache.temperature_modifier = _CASACLM5BGCSoil.temperature_modifier(
        clm_parameters,
        cache.soil_temperature,
    )
    @. cache.water_modifier = _CASACLM5BGCSoil.water_modifier(
        clm_parameters,
        cache.soil_matric_potential,
    )
    @. cache.depth_modifier =
        _CASACLM5BGCSoil.depth_modifier(clm_parameters, z)
    @. cache.rate_modifier =
        cache.temperature_modifier * cache.water_modifier *
        cache.depth_modifier * cache.anoxia_modifier
    @. cache.cascade_fluxes = _CASACLM5BGCSoil.cascade_flux_bundle(
        clm_parameters,
        cache.sand_fraction,
        state.c_litter_metabolic,
        state.c_litter_cellulose,
        state.c_litter_lignin,
        state.c_cwd,
        state.c_soil_active,
        state.c_soil_slow,
        state.c_soil_passive,
        cache.rate_modifier,
        cache.immobilization_fraction,
    )
    @. cache.heterotrophic_respiration =
        _CASACLM5BGCSoil.total_respiration(cache.cascade_fluxes)

    @. p.clm5bgc_native_soil_temperature = cache.soil_temperature
    @. p.clm5bgc_native_soil_matric_potential = cache.soil_matric_potential
    @. p.clm5bgc_native_fpi = cache.immobilization_fraction
    @. p.clm5bgc_native_anoxia = cache.anoxia_modifier
    return nothing
end

function make_update_aux(model::CASAPlantEnergyHydrologyCLM5BGCSoilModel)
    update_soil_aux! = make_update_aux(model.soil)
    update_plant_aux! = make_update_aux(model.casa_plant)
    update_clm_aux! = make_update_aux(model.clm5bgc_soil)
    function update_aux!(p, Y, t)
        update_soil_aux!(p, Y, t)
        update_plant_aux!(p, Y, t)
        update_root_weighted_soil_drivers!(p, Y, model)
        update_native_plant_drivers!(
            p,
            Y,
            model.casa_plant,
            t,
            model.casa_plant.configuration,
        )
        update_casa_clm5bgc_litter!(p, model)
        update_clm_aux!(p, Y, t)
        update_native_clm5bgc_drivers!(p, Y, model, t)
        update_native_active_layer!(p, Y, model)
        p.clm5bgc_transported_input .=
            p.clm5bgc_soil.transported_carbon_input
        return nothing
    end
    return update_aux!
end

function make_update_boundary_fluxes(
    model::CASAPlantEnergyHydrologyCLM5BGCSoilModel,
)
    update_soil_boundary! = make_update_boundary_fluxes(model.soil)
    update_plant_boundary! = make_update_boundary_fluxes(model.casa_plant)
    update_clm_boundary! = make_update_boundary_fluxes(model.clm5bgc_soil)
    function update_boundary_fluxes!(p, Y, t)
        update_soil_boundary!(p, Y, t)
        update_plant_boundary!(p, Y, t)
        update_clm_boundary!(p, Y, t)
        return nothing
    end
    return update_boundary_fluxes!
end

function make_set_initial_cache(
    model::CASAPlantEnergyHydrologyCLM5BGCSoilModel,
)
    update_drivers! = make_update_drivers(get_drivers(model))
    update_cache! = make_update_cache(model)
    function set_initial_cache!(p, Y, t)
        _CASACLM5BGCSoil.remap_initial_below_bedrock!(Y, model.clm5bgc_soil)
        update_drivers!(p, t)
        update_cache!(p, Y, t)
        return nothing
    end
    return set_initial_cache!
end

function make_update_implicit_cache(
    model::CASAPlantEnergyHydrologyCLM5BGCSoilModel,
)
    update_soil_implicit_aux! = make_update_implicit_aux(model.soil)
    update_clm_implicit_aux! = make_update_implicit_aux(model.clm5bgc_soil)
    update_soil_implicit_boundary! =
        make_update_implicit_boundary_fluxes(model.soil)
    update_clm_implicit_boundary! =
        make_update_implicit_boundary_fluxes(model.clm5bgc_soil)
    function update_implicit_cache!(p, Y, t)
        update_soil_implicit_aux!(p, Y, t)
        update_clm_implicit_aux!(p, Y, t)
        update_native_active_layer!(p, Y, model)
        update_soil_implicit_boundary!(p, Y, t)
        update_clm_implicit_boundary!(p, Y, t)
        return nothing
    end
    return update_implicit_cache!
end

function make_exp_tendency(model::CASAPlantEnergyHydrologyCLM5BGCSoilModel)
    update_cache! = make_update_cache(model)
    compute_soil_tendency! = make_compute_exp_tendency(model.soil)
    compute_plant_tendency! = make_compute_exp_tendency(model.casa_plant)
    compute_clm_tendency! = make_compute_exp_tendency(model.clm5bgc_soil)
    compute_active_layer_tendency! =
        make_compute_exp_tendency(model.clm5bgc_active_layer)
    function exp_tendency!(dY, Y, p, t)
        update_cache!(p, Y, t)
        compute_soil_tendency!(dY, Y, p, t)
        compute_plant_tendency!(dY, Y, p, t)
        compute_clm_tendency!(dY, Y, p, t)
        compute_active_layer_tendency!(dY, Y, p, t)
        _set_continuous_casa_clm5bgc_budget_residuals!(p, dY, model)
        return nothing
    end
    return exp_tendency!
end

function casa_clm5bgc_temporal_provenance(
    model::CASAPlantEnergyHydrologyCLM5BGCSoilModel,
)
    return _casa_clm5bgc_temporal_provenance(
        model.casa_plant.temporal_mode,
        model.clm5bgc_soil.temporal_mode,
    )
end

"""
    casa_clm5bgc_native_provenance(model)

Return serializable metadata for a native EnergyHydrology CASA-CLM5BGC run,
including temporal and nitrogen semantics, policies, mesh, and layer drivers.
"""
function casa_clm5bgc_native_provenance(
    model::CASAPlantEnergyHydrologyCLM5BGCSoilModel,
)
    temporal = casa_clm5bgc_temporal_provenance(model)
    geometry = model.clm5bgc_soil.geometry
    return merge(
        temporal,
        (
            nitrogen_mode = "carbon_only",
            decomposition = _decomposition_name(model.fpi_policy),
            fpi_policy = _fpi_policy_name(model.fpi_policy),
            anoxia_policy = _anoxia_policy_name(model.anoxia_policy),
            mesh_policy = "shared_energy_hydrology_layers",
            layer_count = length(geometry.thickness),
            layer_thicknesses = collect(geometry.thickness),
            active_layer_policy =
                "contiguous_surface_thaw_linear_node_crossing",
            active_layer_calendar = "no_leap_365_day",
            active_layer_memory =
                "checkpointed_current_and_previous_year_maximum",
            bedrock_transport_policy = "exact_zero_flux_and_input",
            temperature_driver = "EnergyHydrology layer temperature (K)",
            matric_potential_driver =
                "EnergyHydrology liquid water retention head converted to MPa",
        ),
    )
end
