using Test

using ClimaLand
import ClimaTimeSteppers as CTS

include("casa_clm5bgc_test_utils.jl")

const Soil = ClimaLand.Soil

function native_coupled_model(
    ::Type{FT};
    layer_thicknesses = FT[0.04, 0.11, 0.23, 0.37],
    fpi_policy = UnityFPI(),
    anoxia_policy = UnityAnoxia(),
) where {FT}
    carbon = coupled_model(
        FT;
        plant_temporal_mode = PlantCASA.ContinuousRate(),
        soil_temporal_mode = ContinuousRate(),
        layer_thicknesses,
    )
    toml_dict = ClimaLand.Parameters.create_toml_dict(FT)
    atmos, radiation = ClimaLand.prescribed_analytic_forcing(FT; toml_dict)
    energy_hydrology = Soil.EnergyHydrology{FT}(
        carbon.clm5bgc_soil.domain,
        (; atmos, radiation),
        toml_dict;
        column_energy_hydrology_kwargs(FT)...,
    )
    return CASAPlantEnergyHydrologyModel{FT}(
        energy_hydrology,
        carbon;
        rooting_depth = FT(0.5),
        fpi_policy,
        anoxia_policy,
    )
end

function initialize_native_coupled_state!(Y, model, ::Type{FT}) where {FT}
    set_coupled_initial_state!(Y, FT)
    Y.clm5bgc_active_layer .= zero(FT)
    liquid = FT(0.21)
    ice = zero(FT)
    Y.soil.ϑ_l .= liquid
    Y.soil.θ_i .= ice
    z = model.soil.domain.fields.z
    temperature = @. FT(281) + FT(6) * z
    heat_capacity = @. Soil.volumetric_heat_capacity(
        liquid,
        ice,
        model.soil.parameters.ρc_ds,
        model.soil.parameters.earth_param_set,
    )
    Y.soil.ρe_int .=
        Soil.volumetric_internal_energy.(
            ice,
            heat_capacity,
            temperature,
            model.soil.parameters.earth_param_set,
        )
    return temperature
end

function native_state_values(model, Y)
    values = eltype(Y)[]
    for component in ClimaLand.land_components(model)
        component_model = getproperty(model, component)
        state = getproperty(Y, component)
        for variable in ClimaLand.prognostic_vars(component_model)
            append!(values, vec(Array(parent(getproperty(state, variable)))))
        end
    end
    return values
end

function advance_native_coupled(model, initial, stop_time, dt)
    FT = eltype(initial)
    Y, p, _ = ClimaLand.initialize(model)
    Y .= initial
    ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))
    jacobian = ClimaLand.initialize_jacobian(Y)
    problem = CTS.ODEProblem(
        CTS.ClimaODEFunction(
            T_exp! = ClimaLand.make_exp_tendency(model),
            T_imp! = CTS.ODEFunction(
                ClimaLand.make_compute_imp_tendency(model);
                jac_prototype = jacobian,
                Wfact = ClimaLand.make_compute_jacobian(model),
            ),
            dss! = ClimaLand.dss!,
            cache_imp! = (state, cache, time) ->
                ClimaLand.make_update_implicit_cache(model)(
                    cache,
                    state,
                    time,
                ),
        ),
        Y,
        (zero(FT), FT(stop_time)),
        p,
    )
    algorithm = CTS.IMEXAlgorithm(
        CTS.ARS111(),
        CTS.NewtonsMethod(
            max_iters = 1,
            update_j = CTS.UpdateEvery(CTS.NewNewtonIteration),
        ),
    )
    integrator = CTS.init(
        problem,
        algorithm;
        dt = FT(dt),
        save_everystep = false,
    )
    for _ in 1:round(Int, stop_time / dt)
        CTS.step!(integrator)
    end
    return (; state = copy(integrator.u), cache = integrator.p, integrator.t)
end

@testset "Native EnergyHydrology CASA-CLM5BGC drivers" begin
    for FT in (Float32, Float64)
        thicknesses = FT[0.04, 0.11, 0.23, 0.37]
        model = native_coupled_model(FT; layer_thicknesses = thicknesses)
        @test model.soil.domain == model.clm5bgc_soil.domain
        @test model.clm5bgc_soil.geometry.thickness ≈ thicknesses rtol =
            8eps(FT)
        @test ClimaLand.land_components(model) ==
              (:soil, :casa_plant, :clm5bgc_soil, :clm5bgc_active_layer)

        additional_thicknesses = FT[0.02, 0.03, 0.05, 0.08, 0.13, 0.21]
        additional_model = native_coupled_model(
            FT;
            layer_thicknesses = additional_thicknesses,
        )
        @test additional_model.soil.domain ==
              additional_model.clm5bgc_soil.domain
        @test additional_model.clm5bgc_soil.geometry.thickness ≈
              additional_thicknesses rtol = 8eps(FT)

        Y, p, _ = ClimaLand.initialize(model)
        expected_temperature = initialize_native_coupled_state!(Y, model, FT)
        ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))

        @test parent(p.clm5bgc_soil.soil_temperature) ≈
              parent(expected_temperature)
        density =
            ClimaLand.LP.ρ_cloud_liq(model.soil.parameters.earth_param_set)
        gravity = ClimaLand.LP.grav(model.soil.parameters.earth_param_set)
        (; ν, θ_r, hydrology_cm) = model.soil.parameters
        saturation = @. clamp(
            Soil.effective_saturation(ν, p.soil.θ_l, θ_r),
            eps(FT),
            one(FT),
        )
        expected_mpa = @. clamp(
            Soil.matric_potential(hydrology_cm, saturation) *
            density *
            gravity / FT(1e6),
            FT(-15),
            zero(FT),
        )
        @test parent(p.clm5bgc_soil.soil_matric_potential) ≈
              parent(expected_mpa)
        @test all(==(one(FT)), parent(p.clm5bgc_soil.immobilization_fraction))
        @test all(==(one(FT)), parent(p.clm5bgc_soil.anoxia_modifier))
        @test parent(p.clm5bgc_native_fpi) ==
              parent(p.clm5bgc_soil.immobilization_fraction)
        @test parent(p.clm5bgc_native_anoxia) ==
              parent(p.clm5bgc_soil.anoxia_modifier)

        Y.soil.ϑ_l .= zero(FT)
        ClimaLand.make_update_aux(model)(p, Y, one(FT))
        @test all(==(FT(-15)), parent(p.clm5bgc_soil.soil_matric_potential))
        @test all(==(one(FT)), parent(p.clm5bgc_soil.anoxia_modifier))
    end
end

@testset "Native EnergyHydrology explicit FPI and anoxia policies" begin
    FT = Float64
    fpi = PrescribedFPI((z, t) -> FT(0.65) + FT(0.05) * exp(z))
    anoxia = PrescribedAnoxia((z, t) -> FT(0.8) + FT(0.1) * exp(z))
    model = native_coupled_model(FT; fpi_policy = fpi, anoxia_policy = anoxia)
    Y, p, _ = ClimaLand.initialize(model)
    initialize_native_coupled_state!(Y, model, FT)
    ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))
    z = model.soil.domain.fields.z

    @test parent(p.clm5bgc_soil.immobilization_fraction) ≈
          parent(@. fpi.provider(z, zero(FT)))
    @test parent(p.clm5bgc_soil.anoxia_modifier) ≈
          parent(@. anoxia.provider(z, zero(FT)))
    @test_throws "FPI" begin
        invalid = native_coupled_model(
            FT;
            fpi_policy = PrescribedFPI((z, t) -> FT(1.1)),
        )
        invalid_Y, invalid_p, _ = ClimaLand.initialize(invalid)
        initialize_native_coupled_state!(invalid_Y, invalid, FT)
        ClimaLand.make_set_initial_cache(invalid)(invalid_p, invalid_Y, 0)
    end
    @test_throws "anoxia" begin
        invalid = native_coupled_model(
            FT;
            anoxia_policy = PrescribedAnoxia((z, t) -> FT(-0.1)),
        )
        invalid_Y, invalid_p, _ = ClimaLand.initialize(invalid)
        initialize_native_coupled_state!(invalid_Y, invalid, FT)
        ClimaLand.make_set_initial_cache(invalid)(invalid_p, invalid_Y, 0)
    end
end

@testset "Native EnergyHydrology CASA-CLM5BGC lifecycle and provenance" begin
    FT = Float64
    model = native_coupled_model(FT)
    Y, p, _ = ClimaLand.initialize(model)
    initialize_native_coupled_state!(Y, model, FT)
    ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))
    dY = similar(Y)
    ClimaLand.make_exp_tendency(model)(dY, Y, p, zero(FT))
    @test all(isfinite, native_state_values(model, dY))
    implicit_temperature = FT(279)
    heat_capacity = @. Soil.volumetric_heat_capacity(
        p.soil.θ_l,
        Y.soil.θ_i,
        model.soil.parameters.ρc_ds,
        model.soil.parameters.earth_param_set,
    )
    @. Y.soil.ρe_int = Soil.volumetric_internal_energy(
        Y.soil.θ_i,
        heat_capacity,
        implicit_temperature,
        model.soil.parameters.earth_param_set,
    )
    ClimaLand.make_update_implicit_cache(model)(p, Y, zero(FT))
    @test all(≈(implicit_temperature), parent(p.soil.T))
    ClimaLand.make_compute_imp_tendency(model)(dY, Y, p, zero(FT))
    @test all(isfinite, native_state_values(model, dY))
    @test abs(p.casa_plant_carbon_budget_residual[]) <= FT(1e-18)
    @test abs(p.clm5bgc_soil_carbon_budget_residual[]) <= FT(1e-18)
    @test abs(p.coupled_carbon_budget_residual[]) <= FT(1e-18)

    result = advance_native_coupled(model, Y, FT(120), FT(60))
    @test result.t == FT(120)
    @test all(isfinite, native_state_values(model, result.state))
    @test abs(result.cache.casa_plant_carbon_budget_residual[]) <= FT(1e-18)
    @test abs(result.cache.clm5bgc_soil_carbon_budget_residual[]) <= FT(1e-18)
    @test abs(result.cache.coupled_carbon_budget_residual[]) <= FT(1e-18)

    provenance = casa_clm5bgc_native_provenance(model)
    @test provenance.temporal_mode == "continuous_rate"
    @test provenance.nitrogen_mode == "carbon_only"
    @test provenance.fpi_policy == "unity"
    @test provenance.anoxia_policy == "unity_methane_disabled"
    @test provenance.decomposition == "potential"
    @test provenance.mesh_policy == "shared_energy_hydrology_layers"
    @test provenance.layer_count == 4
    @test provenance.layer_thicknesses ≈ [0.04, 0.11, 0.23, 0.37]
    @test provenance.active_layer_calendar == "no_leap_365_day"
    @test provenance.bedrock_transport_policy == "exact_zero_flux_and_input"
    @test occursin("temperature", provenance.temperature_driver)
    @test occursin("MPa", provenance.matric_potential_driver)

    prescribed = native_coupled_model(
        FT;
        fpi_policy = PrescribedFPI((z, t) -> FT(0.7)),
        anoxia_policy = PrescribedAnoxia((z, t) -> FT(0.9)),
    )
    prescribed_provenance = casa_clm5bgc_native_provenance(prescribed)
    @test prescribed_provenance.fpi_policy == "prescribed"
    @test prescribed_provenance.anoxia_policy == "prescribed"
    @test prescribed_provenance.decomposition == "fpi_limited"

    mismatched = coupled_model(
        FT;
        plant_temporal_mode = PlantCASA.ContinuousRate(),
        soil_temporal_mode = ContinuousRate(),
        layer_thicknesses = FT[0.25, 0.5],
    )
    @test_throws "same subsurface" CASAPlantEnergyHydrologyModel{FT}(
        model.soil,
        mismatched;
        rooting_depth = FT(0.5),
    )

    fixed = coupled_model(FT)
    toml_dict = ClimaLand.Parameters.create_toml_dict(FT)
    atmos, radiation = ClimaLand.prescribed_analytic_forcing(FT; toml_dict)
    energy_hydrology = Soil.EnergyHydrology{FT}(
        fixed.clm5bgc_soil.domain,
        (; atmos, radiation),
        toml_dict;
        column_energy_hydrology_kwargs(FT)...,
    )
    @test_throws "continuous" CASAPlantEnergyHydrologyModel{FT}(
        energy_hydrology,
        fixed;
        rooting_depth = FT(0.5),
    )
end
