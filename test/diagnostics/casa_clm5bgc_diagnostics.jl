using Dates
using Test

import ClimaComms
ClimaComms.@import_required_backends
import ClimaDiagnostics
import ClimaTimeSteppers as CTS
import StaticArrays

using ClimaLand

include(joinpath(@__DIR__, "..", "integrated", "casa_clm5bgc_test_utils.jl"))

function diagnostic_value(model, Y, p, short_name, time)
    diagnostic = ClimaLand.Diagnostics.get_diagnostic_variable(short_name)
    return diagnostic.compute!(nothing, Y, p, time)
end

function native_diagnostic_model(::Type{FT}) where {FT}
    carbon = coupled_model(
        FT;
        plant_temporal_mode = PlantCASA.ContinuousRate(),
        soil_temporal_mode = ContinuousRate(),
    )
    toml_dict = ClimaLand.Parameters.create_toml_dict(FT)
    atmos, radiation = ClimaLand.prescribed_analytic_forcing(FT; toml_dict)
    energy_hydrology = ClimaLand.Soil.EnergyHydrology{FT}(
        carbon.clm5bgc_soil.domain,
        (; atmos, radiation),
        toml_dict;
        column_energy_hydrology_kwargs(FT)...,
    )
    return CASAPlantEnergyHydrologyModel{FT}(
        energy_hydrology,
        carbon;
        rooting_depth = FT(0.5),
    )
end

function initialize_native_diagnostic_state!(Y, model, ::Type{FT}) where {FT}
    set_coupled_initial_state!(Y, FT)
    Y.clm5bgc_active_layer .= zero(FT)
    Y.soil.ϑ_l .= FT(0.21)
    Y.soil.θ_i .= zero(FT)
    heat_capacity = @. ClimaLand.Soil.volumetric_heat_capacity(
        Y.soil.ϑ_l,
        Y.soil.θ_i,
        model.soil.parameters.ρc_ds,
        model.soil.parameters.earth_param_set,
    )
    @. Y.soil.ρe_int = ClimaLand.Soil.volumetric_internal_energy(
        Y.soil.θ_i,
        heat_capacity,
        FT(278),
        model.soil.parameters.earth_param_set,
    )
    return Y
end

@testset "CASA-CLM5BGC standard diagnostics" begin
    FT = Float64
    model = coupled_model(FT)
    Y, p, _ = ClimaLand.initialize(model)
    set_coupled_initial_state!(Y, FT)
    ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))

    dY = similar(Y)
    ClimaLand.make_exp_tendency(model)(dY, Y, p, zero(FT))

    plant_stocks = [
        "casa_plant_c_leaf",
        "casa_plant_c_wood",
        "casa_plant_c_fine_root",
        "casa_plant_c_labile",
    ]
    soil_stocks = ["clm5bgc_soil_c_$(pool)" for pool in CLM5BGC.POOL_NAMES]
    turnover = [
        "casa_clm5bgc_leaf_turnover",
        "casa_clm5bgc_wood_turnover",
        "casa_clm5bgc_fine_root_turnover",
        "casa_clm5bgc_root_exudate",
    ]
    mapped_litter =
        ["casa_clm5bgc_mapped_$(pool)_litter" for pool in CLM5BGC.POOL_NAMES]
    environmental = [
        "clm5bgc_soil_temperature_modifier",
        "clm5bgc_soil_water_modifier",
        "clm5bgc_soil_depth_modifier",
        "clm5bgc_soil_anoxia_modifier",
        "clm5bgc_soil_immobilization_fraction",
        "clm5bgc_soil_face_diffusivity",
    ]
    budgets = [
        "casa_clm5bgc_plant_carbon_budget_residual",
        "casa_clm5bgc_soil_carbon_budget_residual",
        "casa_clm5bgc_carbon_budget_residual",
    ]
    expected = vcat(
        plant_stocks,
        soil_stocks,
        turnover,
        mapped_litter,
        environmental,
        budgets,
        [
            "casa_plant_gpp",
            "casa_plant_npp",
            "casa_plant_autotrophic_respiration",
            "clm5bgc_soil_heterotrophic_respiration",
            "clm5bgc_soil_c_truncation",
        ],
    )

    possible = ClimaLand.Diagnostics.get_possible_diagnostics(model)
    @test all(in(possible), expected)

    writer = ClimaDiagnostics.Writers.DictWriter()
    scheduled = ClimaLand.default_diagnostics(
        model,
        DateTime(2000);
        output_writer = writer,
        output_vars = :long,
        reduction_period = :every_dt,
        reduction_type = :instantaneous,
        dt = FIXED_STEP,
    )
    @test length(scheduled) == length(possible)

    for short_name in possible
        @testset "$short_name" begin
            value = diagnostic_value(model, Y, p, short_name, zero(FT))
            @test all(isfinite, vec(Array(parent(value))))
        end
    end

    @test diagnostic_value(model, Y, p, "casa_plant_c_leaf", zero(FT))[] ==
          Y.casa_plant.c_leaf[]
    @test diagnostic_value(
        model,
        Y,
        p,
        "clm5bgc_soil_c_litter_metabolic",
        zero(FT),
    ) == Y.clm5bgc_soil.c_litter_metabolic
    @test diagnostic_value(
        model,
        Y,
        p,
        "casa_clm5bgc_leaf_turnover",
        zero(FT),
    )[] == p.casa_leaf_turnover[]
    @test diagnostic_value(
        model,
        Y,
        p,
        "casa_clm5bgc_mapped_litter_metabolic_litter",
        zero(FT),
    )[] == p.clm5bgc_surface_input[][CLM5BGC.I_LITTER_METABOLIC]
    @test diagnostic_value(
        model,
        Y,
        p,
        "casa_clm5bgc_carbon_budget_residual",
        zero(FT),
    )[] == p.coupled_carbon_budget_residual[]
end

@testset "Native CASA-CLM5BGC standard diagnostics" begin
    FT = Float64
    model = native_diagnostic_model(FT)
    Y, p, _ = ClimaLand.initialize(model)
    initialize_native_diagnostic_state!(Y, model, FT)
    ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))

    dY = similar(Y)
    ClimaLand.make_exp_tendency(model)(dY, Y, p, zero(FT))

    required = [
        "swc",
        "casa_plant_c_leaf",
        "clm5bgc_soil_c_litter_metabolic",
        "casa_clm5bgc_leaf_turnover",
        "casa_clm5bgc_mapped_litter_metabolic_litter",
        "casa_clm5bgc_carbon_budget_residual",
    ]
    possible = ClimaLand.Diagnostics.get_possible_diagnostics(model)
    @test isempty(setdiff(required, possible))

    writer = ClimaDiagnostics.Writers.DictWriter()
    scheduled = ClimaLand.default_diagnostics(
        model,
        DateTime(2000);
        output_writer = writer,
        output_vars = :long,
        reduction_period = :every_dt,
        reduction_type = :instantaneous,
        dt = FIXED_STEP,
    )
    @test length(scheduled) == length(possible)

    for short_name in required
        value = diagnostic_value(model, Y, p, short_name, zero(FT))
        @test all(isfinite, vec(Array(parent(value))))
    end
end
