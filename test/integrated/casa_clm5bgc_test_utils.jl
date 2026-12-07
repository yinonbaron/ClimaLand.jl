const PlantCASA = ClimaLand.Vegetation.CASA
const CLM5BGC = ClimaLand.Soil.Biogeochemistry.CLM5BGC
const FIXED_STEP = 1800.0
const FORWARD_EULER = CTS.ExplicitAlgorithm(
    CTS.ExplicitTableau(;
        a = zeros(Int, 1, 1),
        b = ones(Int, 1),
        c = zeros(Int, 1),
    ),
)

function column_energy_hydrology_kwargs(::Type{FT}) where {FT}
    return (
        albedo = ClimaLand.Soil.ConstantTwoBandSoilAlbedo{FT}(),
        runoff = ClimaLand.Soil.Runoff.NoRunoff(),
        S_s = FT(1e-3),
        retention_parameters = (
            ν = FT(0.45),
            hydrology_cm = ClimaLand.Soil.vanGenuchten{FT}(;
                α = FT(2.6),
                n = FT(1.43),
            ),
            K_sat = FT(1e-6),
            θ_r = FT(0.1),
        ),
        composition_parameters = (
            ν_ss_om = zero(FT),
            ν_ss_quartz = one(FT),
            ν_ss_gravel = zero(FT),
        ),
    )
end

function coupled_plant_parameters(
    ::Type{FT};
    root_exudate_fraction = zero(FT),
) where {FT}
    day = FT(86400)
    year = FT(365) * day
    return PlantCASA.CASAPlantModelParameters{FT}(;
        allocation = (FT(0.4), FT(0.15), FT(0.45)),
        turnover_rates = (inv(year), inv(FT(40) * year), inv(FT(5) * year)),
        maintenance_rates = (FT(0.1) / year, FT(6) / year, FT(6) / year),
        plant_nitrogen = (FT(2.2e-3), FT(2.5e-3), FT(19e-3)),
        leaf_phosphorus_to_nitrogen = inv(FT(15)),
        labile_loss_rate = inv(FT(0.2) * year),
        specific_leaf_area = FT(9.92),
        minimum_leaf_area_index = FT(0.1),
        maximum_leaf_area_index = FT(3),
        shedding_temperature = FT(277.15),
        cold_turnover_maximum = inv(year),
        cold_turnover_exponent = FT(3),
        drought_turnover_maximum = FT(0.1) / year,
        drought_turnover_exponent = FT(3),
        freezing_temperature = FT(273.15),
        root_exudate_fraction,
    )
end

function coupled_litter_parameters(::Type{FT}) where {FT}
    return ClimaLand.CLM5BGCLitterCouplingParameters{FT}(;
        leaf_metabolic_fraction = FT(0.5),
        root_metabolic_fraction = FT(0.25),
        leaf_lignin_fraction = FT(0.2),
        root_lignin_fraction = FT(0.3),
        leaf_efolding_depth = FT(0.1),
        rooting_depth = FT(0.5),
    )
end

function coupled_model(
    ::Type{FT};
    plant_temporal_mode = PlantCASA.FixedInterval(FT(FIXED_STEP)),
    soil_temporal_mode = LegacyDaily(),
    root_exudate_fraction = zero(FT),
    plant_domain = nothing,
    direct_carbon_input = CLM5BGC.no_pool_input,
    soil_temperature = (z, t) -> FT(280),
    soil_organic_matter_diffusivity = (z, t) -> zero(FT),
    layer_thicknesses = FT[0.1, 0.2, 0.3],
    bedrock_layer = nothing,
) where {FT}
    thicknesses = FT.(collect(layer_thicknesses))
    soil_domain = CLM5BGC.clm5bgc_column(FT; layer_thicknesses = thicknesses)
    geometry = CLM5BGC.layer_geometry(
        thicknesses;
        bedrock_layer = isnothing(bedrock_layer) ? length(thicknesses) : bedrock_layer,
    )
    surface_domain =
        isnothing(plant_domain) ?
        ClimaLand.Domains.obtain_surface_domain(soil_domain) : plant_domain
    plant = PlantCASA.CASAPlantModel{FT}(;
        parameters = coupled_plant_parameters(FT; root_exudate_fraction),
        drivers = PlantCASA.PrescribedDrivers(
            t -> FT(2e-7),
            t -> FT(283.15),
            t -> FT(278.15),
            t -> FT(0.7),
            t -> FT(2),
            t -> one(FT),
            t -> zero(FT),
        ),
        domain = surface_domain,
        temporal_mode = plant_temporal_mode,
    )
    soil = CLM5BGC.CLM5BGCSoilModel{FT}(;
        domain = soil_domain,
        geometry,
        drivers = CLM5BGC.PrescribedDrivers(;
            soil_temperature,
            soil_matric_potential = (z, t) -> FT(-15),
            direct_carbon_input,
            soil_organic_matter_diffusivity,
        ),
        temporal_mode = soil_temporal_mode,
        bedrock_layer,
    )
    return CASAPlantCLM5BGCSoilModel{FT}(
        plant,
        soil,
        coupled_litter_parameters(FT),
    )
end

function set_coupled_initial_state!(Y, ::Type{FT}) where {FT}
    Y.casa_plant.c_leaf .= FT(0.09)
    Y.casa_plant.c_wood .= FT(0.37)
    Y.casa_plant.c_fine_root .= FT(0.14)
    Y.casa_plant.c_labile .= FT(0.01)
    Y.clm5bgc_soil .= zero(FT)
    return Y
end

function step_coupled(model, initial, start_time, step_count)
    Y, p, _ = ClimaLand.initialize(model)
    Y .= initial
    ClimaLand.make_set_initial_cache(model)(p, Y, start_time)
    stop_time = start_time + step_count * FIXED_STEP
    problem = CTS.ODEProblem(
        CTS.ClimaODEFunction((T_exp!) = ClimaLand.make_exp_tendency(model)),
        Y,
        (Float64(start_time), Float64(stop_time)),
        p,
    )
    integrator = CTS.init(
        problem,
        FORWARD_EULER;
        dt = FIXED_STEP,
        save_everystep = false,
    )
    for _ in 1:step_count
        CTS.step!(integrator)
    end
    return integrator.u, integrator.p
end
