export casa_clm5bgc_temporal_provenance

function validate_casa_clm5bgc_temporal_modes(
    plant_mode::Vegetation.CASA.ContinuousRate,
    ::ContinuousRate,
)
    return plant_mode
end

function validate_casa_clm5bgc_temporal_modes(
    ::Vegetation.CASA.ContinuousRate,
    soil_mode,
)
    error(
        "CASA-CLM5BGC continuous coupling requires paired ContinuousRate plant and soil modes.",
    )
end

function validate_casa_clm5bgc_temporal_modes(
    plant_mode,
    ::ContinuousRate,
)
    error(
        "CASA-CLM5BGC continuous coupling requires paired ContinuousRate plant and soil modes.",
    )
end

"""
    casa_clm5bgc_temporal_provenance(model)

Return serializable metadata describing the CASA-CLM5BGC temporal semantics
and their numerical acceptance policy. Continuous-rate trajectories are
accepted by conservation, restart, nonnegativity, and timestep convergence;
their difference from fixed-interval trajectories is measured, not required
to vanish.
"""
function casa_clm5bgc_temporal_provenance(
    model::CASAPlantCLM5BGCSoilModel,
)
    return _casa_clm5bgc_temporal_provenance(
        model.casa_plant.temporal_mode,
        model.clm5bgc_soil.temporal_mode,
    )
end

function _casa_clm5bgc_temporal_provenance(
    plant_mode::Vegetation.CASA.FixedInterval,
    ::LegacyDaily,
)
    return (
        temporal_mode = "fixed_interval",
        plant_temporal_mode = "fixed_interval",
        soil_temporal_mode = "reference_replicating",
        numerical_acceptance = "coupling_equivalence",
        fixed_interval_relation = "reference_replicating",
        interval_seconds = Vegetation.CASA.transition_interval(plant_mode),
    )
end

function _casa_clm5bgc_temporal_provenance(
    ::Vegetation.CASA.ContinuousRate,
    ::ContinuousRate,
)
    return (
        temporal_mode = "continuous_rate",
        plant_temporal_mode = "continuous_rate",
        soil_temporal_mode = "continuous_rate",
        numerical_acceptance = "timestep_convergence",
        fixed_interval_relation = "measured_difference",
    )
end

function _set_continuous_casa_clm5bgc_budget_residuals!(p, dY, model)
    plant_fluxes = p.casa_plant.carbon_fluxes[]
    plant_change = sum(
        getproperty(dY.casa_plant, variable)[] for
        variable in prognostic_vars(model.casa_plant)
    )
    plant_expected =
        plant_fluxes[14] -
        plant_fluxes[16] -
        sum(plant_fluxes[8:10]) -
        plant_fluxes[21]
    plant_residual = plant_change - plant_expected

    soil_change = _clm5bgc_column_inventory(
        dY.clm5bgc_soil,
        model.clm5bgc_soil.geometry,
    )
    respiration = _clm5bgc_column_respiration(
        p.clm5bgc_soil,
        model.clm5bgc_soil.geometry,
    )
    supplied = sum(p.clm5bgc_surface_input[])
    soil_residual = soil_change + respiration - supplied
    coupled_external =
        plant_fluxes[14] - plant_fluxes[16] - plant_fluxes[21]
    coupled_residual =
        plant_change + soil_change + respiration - coupled_external

    p.casa_plant_carbon_budget_residual .= plant_residual
    p.clm5bgc_soil_carbon_budget_residual .= soil_residual
    p.coupled_carbon_budget_residual .= coupled_residual
    return nothing
end

function make_exp_tendency(
    model::CASAPlantCLM5BGCSoilModel{FT, P, S, C, A, TM, SC},
) where {FT, P, S, C, A, TM <: Vegetation.CASA.ContinuousRate, SC}
    update_cache! = make_update_cache(model)
    compute_plant_tendency! = make_compute_exp_tendency(model.casa_plant)
    compute_soil_tendency! = make_compute_exp_tendency(model.clm5bgc_soil)
    function exp_tendency!(dY, Y, p, t)
        update_cache!(p, Y, t)
        compute_plant_tendency!(dY, Y, p, t)
        compute_soil_tendency!(dY, Y, p, t)
        _set_continuous_casa_clm5bgc_budget_residuals!(p, dY, model)
        return nothing
    end
    return exp_tendency!
end
