import StaticArrays

export CASAPlantCLM5BGCSoilModel

const _CASACLM5BGCSoil = Soil.Biogeochemistry.CLM5BGC

"""
    CASAPlantCLM5BGCSoilModel{FT}(casa_plant, clm5bgc_soil, coupling)

One-column carbon-only CASA plant and CLM5BGC soil composition. CASA turnover
is sampled from the shared state, routed entirely through CLM's
transported-input path, and direct input and root exudation must remain zero.

The fixed replicating configuration requires a CASA `FixedInterval(1800)`
transition and CLM5BGC `LegacyDaily` ordering. The continuous configuration
pairs CASA and CLM5BGC `ContinuousRate` modes and uses the standard ClimaLand
IMEX lifecycle with timestep-convergence acceptance.

The fixed model exposes ClimaLand's standard lifecycle, but its explicit
tendency represents one complete discrete 1800 s map. It must therefore be
advanced with a one-stage explicit Euler method at exactly 1800 s; multistage
or fractional-step evaluation does not preserve the replicating sequence.
The host-only fixed model owns reusable mapping and state workspaces and must
not be shared concurrently by multiple integrators.

The same public type also accepts paired CASA and CLM5BGC `ContinuousRate`
modes. That configuration uses the standard IMEX lifecycle and is accepted by
timestep convergence rather than fixed-trajectory parity.
"""
struct CASAPlantCLM5BGCSoilModel{FT, P, S, C, A, TM, SC} <:
       AbstractLandModel{FT}
    casa_plant::P
    clm5bgc_soil::S
    coupling::C
    litter_adapter::A
    temporal_mode::TM
    scratch::SC
end

function validate_casa_clm5bgc_temporal_modes(plant_mode, soil_mode)
    error(
        "CASA-CLM5BGC replicating coupling requires CASA FixedInterval(1800 s) and CLM5BGC LegacyDaily temporal modes.",
    )
end

function validate_casa_clm5bgc_temporal_modes(
    plant_mode::Vegetation.CASA.FixedInterval,
    soil_mode::LegacyDaily,
)
    Vegetation.CASA.transition_interval(plant_mode) == 1800 || error(
        "CASA-CLM5BGC replicating coupling requires CASA FixedInterval(1800 s).",
    )
    return plant_mode
end

function CASAPlantCLM5BGCSoilModel{FT}(
    casa_plant::Vegetation.CASA.CASAPlantModel{FT},
    clm5bgc_soil::_CASACLM5BGCSoil.CLM5BGCSoilModel{FT},
    coupling::CLM5BGCLitterCouplingParameters{FT},
) where {FT}
    temporal_mode = validate_casa_clm5bgc_temporal_modes(
        casa_plant.temporal_mode,
        clm5bgc_soil.temporal_mode,
    )
    casa_plant.configuration isa Soil.Biogeochemistry.CarbonOnly || error(
        "CASA-CLM5BGC currently supports the carbon-only CASA configuration.",
    )
    casa_plant.parameters isa Vegetation.CASA.CASAPlantModelParameters{FT} ||
        error(
            "CASA-CLM5BGC's host-side one-column adapter requires point CASA parameters.",
        )
    clm5bgc_soil.domain isa Domains.Column || error(
        "CASA-CLM5BGC's host-side litter adapter requires a Column soil domain.",
    )
    casa_plant.domain == Domains.obtain_surface_domain(clm5bgc_soil.domain) ||
        error("CASA and CLM5BGC must share the same surface domain.")
    iszero(
        Vegetation.CASA.root_exudate_fraction(casa_plant.parameters),
    ) || error("CASA-CLM5BGC coupling requires zero root exudation.")
    clm5bgc_soil.drivers.direct_carbon_input ===
    _CASACLM5BGCSoil.no_pool_input || error(
        "CASA-CLM5BGC coupling requires zero direct carbon input.",
    )

    litter_adapter = CASACLM5BGCLitterAdapter(coupling, clm5bgc_soil.geometry)
    drivers = clm5bgc_soil.drivers
    coupled_drivers = _CASACLM5BGCSoil.PrescribedDrivers(;
        soil_temperature = drivers.soil_temperature,
        soil_matric_potential = drivers.soil_matric_potential,
        anoxia = drivers.anoxia,
        immobilization_fraction = drivers.immobilization_fraction,
        sand_fraction = drivers.sand_fraction,
        transported_carbon_input = litter_adapter,
        direct_carbon_input = _CASACLM5BGCSoil.no_pool_input,
        transported_nitrogen_input = drivers.transported_nitrogen_input,
        direct_nitrogen_input = drivers.direct_nitrogen_input,
        soil_organic_matter_diffusivity =
            drivers.soil_organic_matter_diffusivity,
        active_layer_thickness = drivers.active_layer_thickness,
        previous_year_maximum_active_layer_thickness =
            drivers.previous_year_maximum_active_layer_thickness,
    )
    coupled_soil = _CASACLM5BGCSoil.CLM5BGCSoilModel{FT}(;
        parameters = clm5bgc_soil.parameters,
        drivers = coupled_drivers,
        domain = clm5bgc_soil.domain,
        temporal_mode = clm5bgc_soil.temporal_mode,
        bedrock_layer = clm5bgc_soil.geometry.bedrock_layer,
    )
    coordinates = merge(
        Domains.coordinates(casa_plant),
        Domains.coordinates(coupled_soil),
    )
    plant_scratch = getproperty(
        initialize_prognostic(casa_plant, coordinates),
        :casa_plant,
    )
    soil_scratch = getproperty(
        initialize_prognostic(coupled_soil, coordinates),
        :clm5bgc_soil,
    )
    scratch = ClimaCore.Fields.FieldVector(;
        casa_plant = plant_scratch,
        clm5bgc_soil = soil_scratch,
    )
    args = (
        casa_plant,
        coupled_soil,
        coupling,
        litter_adapter,
        temporal_mode,
        scratch,
    )
    return CASAPlantCLM5BGCSoilModel{FT, typeof.(args)...}(args...)
end

land_components(::CASAPlantCLM5BGCSoilModel) =
    (:casa_plant, :clm5bgc_soil)
get_domain(model::CASAPlantCLM5BGCSoilModel) = model.clm5bgc_soil.domain

const _CASA_CLM5BGC_AUX_VARS = (
    :casa_leaf_turnover,
    :casa_wood_turnover,
    :casa_fine_root_turnover,
    :casa_root_exudate,
    :clm5bgc_surface_input,
    :clm5bgc_transported_input,
    :casa_plant_carbon_budget_residual,
    :clm5bgc_soil_carbon_budget_residual,
    :coupled_carbon_budget_residual,
)

lsm_aux_vars(::CASAPlantCLM5BGCSoilModel) = _CASA_CLM5BGC_AUX_VARS
_casa_clm5bgc_aux_types(::Type{FT}) where {FT} = (
    FT,
    FT,
    FT,
    FT,
    StaticArrays.SVector{_CASACLM5BGCSoil.N_POOLS, FT},
    StaticArrays.SVector{_CASACLM5BGCSoil.N_POOLS, FT},
    FT,
    FT,
    FT,
)
const _CASA_CLM5BGC_AUX_DOMAINS = (
    :surface,
    :surface,
    :surface,
    :surface,
    :surface,
    :subsurface,
    :surface,
    :surface,
    :surface,
)
lsm_aux_types(::CASAPlantCLM5BGCSoilModel{FT}) where {FT} =
    _casa_clm5bgc_aux_types(FT)
lsm_aux_domain_names(::CASAPlantCLM5BGCSoilModel) =
    _CASA_CLM5BGC_AUX_DOMAINS

function update_casa_clm5bgc_litter!(p, model)
    fluxes = p.casa_plant.carbon_fluxes[]
    snapshot = CASATurnoverSnapshot{eltype(fluxes)}(;
        leaf = fluxes[8],
        wood = fluxes[9],
        fine_root = fluxes[10],
        root_exudate = fluxes[20],
    )
    map_casa_litter!(model.litter_adapter, snapshot)
    p.casa_leaf_turnover .= snapshot.leaf
    p.casa_wood_turnover .= snapshot.wood
    p.casa_fine_root_turnover .= snapshot.fine_root
    p.casa_root_exudate .= snapshot.root_exudate
    p.clm5bgc_surface_input .= StaticArrays.SVector{
        _CASACLM5BGCSoil.N_POOLS,
        eltype(fluxes),
    }(model.litter_adapter.surface_flux)
    return nothing
end

function make_update_aux(model::CASAPlantCLM5BGCSoilModel)
    update_plant_aux! = make_update_aux(model.casa_plant)
    update_soil_aux! = make_update_aux(model.clm5bgc_soil)
    function update_aux!(p, Y, t)
        update_plant_aux!(p, Y, t)
        update_casa_clm5bgc_litter!(p, model)
        update_soil_aux!(p, Y, t)
        p.clm5bgc_transported_input .=
            p.clm5bgc_soil.transported_carbon_input
        return nothing
    end
    return update_aux!
end

function make_set_initial_cache(model::CASAPlantCLM5BGCSoilModel)
    update_aux! = make_update_aux(model)
    function set_initial_cache!(p, Y, t)
        _CASACLM5BGCSoil.remap_initial_below_bedrock!(Y, model.clm5bgc_soil)
        update_aux!(p, Y, t)
        return nothing
    end
    return set_initial_cache!
end

function _copy_casa_clm5bgc_state!(destination, source, model)
    for component in land_components(model)
        component_model = getproperty(model, component)
        destination_component = getproperty(destination, component)
        source_component = getproperty(source, component)
        for variable in prognostic_vars(component_model)
            getproperty(destination_component, variable) .=
                getproperty(source_component, variable)
        end
    end
    return destination
end

function _clm5bgc_column_inventory(state, geometry)
    total = zero(eltype(state.c_truncation))
    for variable in (
        map(pool -> Symbol(:c_, pool), _CASACLM5BGCSoil.POOL_NAMES)...,
        :c_truncation,
    )
        values = _CASACLM5BGCSoil.column_matrix(
            getproperty(state, variable),
        )
        n = length(geometry)
        for layer in 1:n
            total += values[n + 1 - layer, 1] * geometry.thickness[layer]
        end
    end
    return total
end

function _clm5bgc_column_respiration(cache, geometry)
    values = _CASACLM5BGCSoil.column_matrix(
        cache.heterotrophic_respiration,
    )
    total = zero(eltype(cache.heterotrophic_respiration))
    n = length(geometry)
    for layer in 1:n
        total += values[n + 1 - layer, 1] * geometry.thickness[layer]
    end
    return total
end

function _set_casa_clm5bgc_budget_residuals!(
    p,
    Y,
    dY,
    next_state,
    model,
    dt,
)
    fluxes = p.casa_plant.carbon_fluxes[]
    plant_change = sum(
        getproperty(dY.casa_plant, variable)[] for
        variable in prognostic_vars(model.casa_plant)
    )
    # Root exudation is constructor-forbidden in this coupling policy.
    plant_expected =
        fluxes[14] - fluxes[16] - sum(fluxes[8:10]) - fluxes[21]
    plant_residual = plant_change - plant_expected

    initial_soil = _clm5bgc_column_inventory(
        Y.clm5bgc_soil,
        model.clm5bgc_soil.geometry,
    )
    final_soil = _clm5bgc_column_inventory(
        next_state.clm5bgc_soil,
        model.clm5bgc_soil.geometry,
    )
    soil_change = (final_soil - initial_soil) / dt
    respiration = _clm5bgc_column_respiration(
        p.clm5bgc_soil,
        model.clm5bgc_soil.geometry,
    )
    supplied = sum(model.litter_adapter.surface_flux)
    soil_residual = soil_change + respiration - supplied
    coupled_external = fluxes[14] - fluxes[16] - fluxes[21]
    coupled_residual =
        plant_change + soil_change + respiration - coupled_external

    p.casa_plant_carbon_budget_residual .= plant_residual
    p.clm5bgc_soil_carbon_budget_residual .= soil_residual
    p.coupled_carbon_budget_residual .= coupled_residual
    return nothing
end

function make_exp_tendency(
    model::CASAPlantCLM5BGCSoilModel{FT, P, S, C, A, TM, SC},
) where {FT, P, S, C, A, TM <: Vegetation.CASA.FixedInterval, SC}
    update_plant_aux! = make_update_aux(model.casa_plant)
    compute_plant_tendency! = make_compute_exp_tendency(model.casa_plant)
    legacy_soil_step! = _CASACLM5BGCSoil.make_legacy_step(model.clm5bgc_soil)
    dt = FT(Vegetation.CASA.transition_interval(model.temporal_mode))
    function exp_tendency!(dY, Y, p, t)
        update_plant_aux!(p, Y, t)
        update_casa_clm5bgc_litter!(p, model)
        compute_plant_tendency!(dY, Y, p, t)

        scratch = model.scratch
        _copy_casa_clm5bgc_state!(scratch, Y, model)
        # CLM driver tapes label a record by the end of the step it drives.
        legacy_soil_step!(scratch, p, t + dt, dt)
        for variable in prognostic_vars(model.clm5bgc_soil)
            tendency = getproperty(dY.clm5bgc_soil, variable)
            next_value = getproperty(scratch.clm5bgc_soil, variable)
            value = getproperty(Y.clm5bgc_soil, variable)
            @. tendency = (next_value - value) / dt
        end
        p.clm5bgc_transported_input .=
            p.clm5bgc_soil.transported_carbon_input
        _set_casa_clm5bgc_budget_residuals!(p, Y, dY, scratch, model, dt)
        return nothing
    end
    return exp_tendency!
end

function make_compute_imp_tendency(
    model::CASAPlantCLM5BGCSoilModel{FT, P, S, C, A, TM, SC},
) where {FT, P, S, C, A, TM <: Vegetation.CASA.FixedInterval, SC}
    function compute_imp_tendency!(dY, Y, p, t)
        for component in land_components(model)
            component_model = getproperty(model, component)
            for variable in prognostic_vars(component_model)
                getproperty(getproperty(dY, component), variable) .= zero(FT)
            end
        end
        return nothing
    end
    return compute_imp_tendency!
end
