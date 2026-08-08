function clm5bgc_diagnostic(
    short_name,
    long_name,
    variable;
    source = :aux,
    units = "",
    comments = long_name,
    index = 0,
)
    return (; short_name, long_name, units, comments, source, variable, index)
end

const CLM5BGC_DIAGNOSTICS = let
    pool_stocks = map(enumerate(POOL_NAMES)) do (index, pool)
        pool_name = replace(String(pool), "_" => " ")
        clm5bgc_diagnostic(
            "clm5bgc_soil_c_$(pool)",
            "CLM5BGC soil $(pool_name) carbon",
            Symbol(:c_, pool);
            source = :state,
            units = "kg C m^-3",
            comments = "Volumetric carbon stock in the CLM5BGC $(pool_name) pool.",
        )
    end
    pool_inputs = map(enumerate(POOL_NAMES)) do (index, pool)
        pool_name = replace(String(pool), "_" => " ")
        clm5bgc_diagnostic(
            "clm5bgc_soil_transported_$(pool)_input",
            "CLM5BGC transported $(pool_name) carbon input",
            :transported_carbon_input;
            units = "kg C m^-3 s^-1",
            comments = "Volumetric transported input to the CLM5BGC $(pool_name) pool.",
            index,
        )
    end
    scalar_fields = (
        clm5bgc_diagnostic(
            "clm5bgc_soil_c_truncation",
            "CLM5BGC truncated carbon",
            :c_truncation;
            source = :state,
            units = "kg C m^-3",
            comments = "Running volumetric carbon total removed by CLM5BGC precision control.",
        ),
        clm5bgc_diagnostic(
            "clm5bgc_soil_heterotrophic_respiration",
            "CLM5BGC soil heterotrophic respiration",
            :heterotrophic_respiration;
            units = "kg C m^-3 s^-1",
        ),
        clm5bgc_diagnostic(
            "clm5bgc_soil_temperature",
            "CLM5BGC soil temperature",
            :soil_temperature;
            units = "K",
        ),
        clm5bgc_diagnostic(
            "clm5bgc_soil_matric_potential",
            "CLM5BGC soil matric potential",
            :soil_matric_potential;
            units = "MPa",
        ),
        clm5bgc_diagnostic(
            "clm5bgc_soil_temperature_modifier",
            "CLM5BGC temperature rate modifier",
            :temperature_modifier,
        ),
        clm5bgc_diagnostic(
            "clm5bgc_soil_water_modifier",
            "CLM5BGC water rate modifier",
            :water_modifier,
        ),
        clm5bgc_diagnostic(
            "clm5bgc_soil_depth_modifier",
            "CLM5BGC depth rate modifier",
            :depth_modifier,
        ),
        clm5bgc_diagnostic(
            "clm5bgc_soil_anoxia_modifier",
            "CLM5BGC anoxia rate modifier",
            :anoxia_modifier,
        ),
        clm5bgc_diagnostic(
            "clm5bgc_soil_rate_modifier",
            "CLM5BGC combined rate modifier",
            :rate_modifier,
        ),
        clm5bgc_diagnostic(
            "clm5bgc_soil_immobilization_fraction",
            "CLM5BGC fraction of potential immobilization",
            :immobilization_fraction,
        ),
        clm5bgc_diagnostic(
            "clm5bgc_soil_face_diffusivity",
            "CLM5BGC soil organic matter diffusivity",
            :face_diffusivity;
            units = "m^2 s^-1",
        ),
    )
    (pool_stocks..., pool_inputs..., scalar_fields...)
end

const CLM5BGC_DIAGNOSTIC_NAMES =
    map(spec -> spec.short_name, CLM5BGC_DIAGNOSTICS)
const CLM5BGC_SHORT_DIAGNOSTIC_NAMES = [
    ("clm5bgc_soil_c_$(pool)" for pool in POOL_NAMES)...,
    "clm5bgc_soil_heterotrophic_respiration",
]

function casa_clm5bgc_diagnostic(
    short_name,
    long_name,
    variable;
    units = "kg C m^-2 s^-1",
    comments = long_name,
    index = 0,
)
    return (; short_name, long_name, units, comments, variable, index)
end

const CASA_CLM5BGC_DIAGNOSTICS = let
    turnover = (
        casa_clm5bgc_diagnostic(
            "casa_clm5bgc_leaf_turnover",
            "CASA leaf turnover supplied to CLM5BGC",
            :casa_leaf_turnover,
        ),
        casa_clm5bgc_diagnostic(
            "casa_clm5bgc_wood_turnover",
            "CASA wood turnover supplied to CLM5BGC",
            :casa_wood_turnover,
        ),
        casa_clm5bgc_diagnostic(
            "casa_clm5bgc_fine_root_turnover",
            "CASA fine-root turnover supplied to CLM5BGC",
            :casa_fine_root_turnover,
        ),
        casa_clm5bgc_diagnostic(
            "casa_clm5bgc_root_exudate",
            "CASA root exudate at the CLM5BGC coupling boundary",
            :casa_root_exudate,
        ),
    )
    mapped_litter = map(enumerate(POOL_NAMES)) do (index, pool)
        pool_name = replace(String(pool), "_" => " ")
        casa_clm5bgc_diagnostic(
            "casa_clm5bgc_mapped_$(pool)_litter",
            "CASA litter mapped to CLM5BGC $(pool_name)",
            :clm5bgc_surface_input;
            comments = "Surface litter flux mapped to the CLM5BGC $(pool_name) pool.",
            index,
        )
    end
    budgets = (
        casa_clm5bgc_diagnostic(
            "casa_clm5bgc_plant_carbon_budget_residual",
            "CASA plant carbon-budget residual",
            :casa_plant_carbon_budget_residual,
        ),
        casa_clm5bgc_diagnostic(
            "casa_clm5bgc_soil_carbon_budget_residual",
            "CLM5BGC soil carbon-budget residual",
            :clm5bgc_soil_carbon_budget_residual,
        ),
        casa_clm5bgc_diagnostic(
            "casa_clm5bgc_carbon_budget_residual",
            "Coupled CASA-CLM5BGC carbon-budget residual",
            :coupled_carbon_budget_residual,
        ),
    )
    (turnover..., mapped_litter..., budgets...)
end

const CASA_CLM5BGC_DIAGNOSTIC_NAMES =
    map(spec -> spec.short_name, CASA_CLM5BGC_DIAGNOSTICS)
const CASA_CLM5BGC_SHORT_DIAGNOSTIC_NAMES =
    collect(CASA_CLM5BGC_DIAGNOSTIC_NAMES)

function diagnostic_output(field, state)
    if eltype(field) <: Number
        return similar(field)
    end
    return similar(getproperty(state, first(propertynames(state))))
end

function compute_clm5bgc_diagnostic!(out, Y, p, spec)
    state = Y.clm5bgc_soil
    source = spec.source == :state ? state : p.clm5bgc_soil
    field = getproperty(source, spec.variable)
    isnothing(out) && (out = diagnostic_output(field, state))
    if iszero(spec.index)
        out .= field
    else
        index = spec.index
        @. out = getindex(field, index)
    end
    return out
end

function compute_casa_clm5bgc_diagnostic!(out, Y, p, spec)
    field = getproperty(p, spec.variable)
    isnothing(out) && (out = similar(Y.casa_plant.c_leaf))
    if iszero(spec.index)
        out .= field
    else
        index = spec.index
        @. out = getindex(field, index)
    end
    return out
end

function define_clm5bgc_diagnostics!(requested_diags)
    for spec in CLM5BGC_DIAGNOSTICS
        conditional_add_diagnostic_variable!(
            requested_diags;
            short_name = spec.short_name,
            long_name = spec.long_name,
            units = spec.units,
            comments = spec.comments,
            compute! = (out, Y, p, t) ->
                compute_clm5bgc_diagnostic!(out, Y, p, spec),
        )
    end
    return nothing
end

function define_diagnostics!(::CLM5BGCSoilModel, requested_diags)
    define_clm5bgc_diagnostics!(requested_diags)
    return nothing
end
function define_casa_clm5bgc_coupling_diagnostics!(requested_diags)
    for spec in CASA_CLM5BGC_DIAGNOSTICS
        conditional_add_diagnostic_variable!(
            requested_diags;
            short_name = spec.short_name,
            long_name = spec.long_name,
            units = spec.units,
            comments = spec.comments,
            compute! = (out, Y, p, t) ->
                compute_casa_clm5bgc_diagnostic!(out, Y, p, spec),
        )
    end
    return nothing
end

function define_diagnostics!(
    land_model::CASAPlantCLM5BGCSoilModel,
    requested_diags,
)
    define_testbed_diagnostics!(land_model, requested_diags)
    define_clm5bgc_diagnostics!(requested_diags)
    define_casa_clm5bgc_coupling_diagnostics!(requested_diags)
    return nothing
end

function define_diagnostics!(
    land_model::CASAPlantEnergyHydrologyCLM5BGCSoilModel,
    requested_diags,
)
    for component_name in ClimaLand.land_components(land_model)
        component = getproperty(land_model, component_name)
        component_diags = get_possible_diagnostics(component)
        if !(requested_diags isa Val)
            component_diags = filter(
                diagnostic -> diagnostic in requested_diags,
                component_diags,
            )
        end
        define_diagnostics!(component, component_diags)
    end
    define_casa_clm5bgc_coupling_diagnostics!(requested_diags)
    return nothing
end
