using Test

import ClimaTimeSteppers as CTS
import StaticArrays

using ClimaLand

include("casa_clm5bgc_test_utils.jl")

function continuous_coupled_model(::Type{FT}) where {FT}
    return coupled_model(
        FT;
        plant_temporal_mode = PlantCASA.ContinuousRate(),
        soil_temporal_mode = ContinuousRate(),
        soil_organic_matter_diffusivity = (z, t) -> FT(1e-8),
    )
end

function state_values(model, Y)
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

function soil_column_rate(model, state)
    FT = eltype(state.c_truncation)
    total = zero(FT)
    for variable in ClimaLand.prognostic_vars(model.clm5bgc_soil)
        values = reverse(vec(Array(parent(getproperty(state, variable)))))
        total += sum(values .* model.clm5bgc_soil.geometry.thickness)
    end
    return total
end

function continuous_fluxes(model, Y, p, t)
    ClimaLand.make_update_cache(model)(p, Y, t)
    plant_fluxes = p.casa_plant.carbon_fluxes[]
    layer_respiration = reverse(
        vec(Array(parent(p.clm5bgc_soil.heterotrophic_respiration))),
    )
    soil_respiration =
        sum(layer_respiration .* model.clm5bgc_soil.geometry.thickness)
    return StaticArrays.SVector(
        plant_fluxes[14],
        plant_fluxes[16],
        plant_fluxes[21],
        sum(p.clm5bgc_surface_input[]),
        soil_respiration,
    )
end

function carbon_budget_residuals(p)
    return StaticArrays.SVector(
        abs(p.casa_plant_carbon_budget_residual[]),
        abs(p.clm5bgc_soil_carbon_budget_residual[]),
        abs(p.coupled_carbon_budget_residual[]),
    )
end

function continuous_algorithm()
    return CTS.IMEXAlgorithm(
        CTS.ARS111(),
        CTS.NewtonsMethod(
            max_iters = 1,
            update_j = CTS.UpdateEvery(CTS.NewNewtonIteration),
        ),
    )
end

function run_continuous(model, initial, start_time, stop_time, dt)
    FT = eltype(initial)
    Y, p, _ = ClimaLand.initialize(model)
    Y .= initial
    ClimaLand.make_set_initial_cache(model)(p, Y, start_time)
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
        (FT(start_time), FT(stop_time)),
        p,
    )
    integrator = CTS.init(
        problem,
        continuous_algorithm();
        dt = FT(dt),
        save_everystep = false,
    )
    cumulative_fluxes = zeros(FT, 5)
    minimum_pool = minimum(state_values(model, integrator.u))
    maximum_budget_residuals = carbon_budget_residuals(integrator.p)
    step_count = round(Int, (stop_time - start_time) / dt)
    for _ in 1:step_count
        rates = continuous_fluxes(
            model,
            integrator.u,
            integrator.p,
            integrator.t,
        )
        cumulative_fluxes .+= FT(dt) .* rates
        CTS.step!(integrator)
        minimum_pool =
            min(minimum_pool, minimum(state_values(model, integrator.u)))
        maximum_budget_residuals = max.(
            maximum_budget_residuals,
            carbon_budget_residuals(integrator.p),
        )
    end
    return (
        state = copy(integrator.u),
        cumulative_fluxes,
        cache = integrator.p,
        minimum_pool,
        maximum_budget_residuals,
    )
end

function all_pools_nonnegative(model, Y, tolerance)
    for component in ClimaLand.land_components(model)
        component_model = getproperty(model, component)
        state = getproperty(Y, component)
        for variable in ClimaLand.prognostic_vars(component_model)
            minimum(vec(Array(parent(getproperty(state, variable))))) >=
                -tolerance || return false
        end
    end
    return true
end

function test_continuous_acceptance(result, ::Type{FT}) where {FT}
    @test result.minimum_pool >= -FT(1e-12)
    @test maximum(result.maximum_budget_residuals) <= FT(1e-18)
end

function continuous_checkpoint_path(output_dir)
    return only(
        filter(
            path -> endswith(path, ".hdf5"),
            readdir(output_dir; join = true),
        ),
    )
end

@testset "CASA-CLM5BGC continuous constructor and provenance" begin
    FT = Float64
    model = continuous_coupled_model(FT)
    @test model.casa_plant.temporal_mode isa PlantCASA.ContinuousRate
    @test model.clm5bgc_soil.temporal_mode isa ContinuousRate

    @test_throws "paired" coupled_model(
        FT;
        plant_temporal_mode = PlantCASA.ContinuousRate(),
        soil_temporal_mode = LegacyDaily(),
    )
    @test_throws "paired" coupled_model(
        FT;
        plant_temporal_mode = PlantCASA.FixedInterval(FT(FIXED_STEP)),
        soil_temporal_mode = ContinuousRate(),
    )

    provenance = ClimaLand.casa_clm5bgc_temporal_provenance(model)
    @test provenance.temporal_mode == "continuous_rate"
    @test provenance.plant_temporal_mode == "continuous_rate"
    @test provenance.soil_temporal_mode == "continuous_rate"
    @test provenance.numerical_acceptance == "timestep_convergence"
    @test provenance.fixed_interval_relation == "measured_difference"

    fixed_provenance = ClimaLand.casa_clm5bgc_temporal_provenance(
        coupled_model(FT),
    )
    @test fixed_provenance.temporal_mode == "fixed_interval"
    @test fixed_provenance.interval_seconds == FT(FIXED_STEP)
end

@testset "CASA-CLM5BGC continuous lifecycle and budgets" begin
    FT = Float64
    model = continuous_coupled_model(FT)
    Y, p, _ = ClimaLand.initialize(model)
    set_coupled_initial_state!(Y, FT)
    z = model.clm5bgc_soil.domain.fields.z
    @. Y.clm5bgc_soil.c_soil_slow = FT(0.02) * exp(z / FT(0.1))
    ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))

    explicit_tendency = similar(Y)
    implicit_tendency = similar(Y)
    ClimaLand.make_exp_tendency(model)(
        explicit_tendency,
        Y,
        p,
        zero(FT),
    )
    ClimaLand.make_compute_imp_tendency(model)(
        implicit_tendency,
        Y,
        p,
        zero(FT),
    )
    @test all(isfinite, state_values(model, explicit_tendency))
    @test all(isfinite, state_values(model, implicit_tendency))
    @test abs(soil_column_rate(model, implicit_tendency.clm5bgc_soil)) <=
          FT(32) * eps(FT)
    @test abs(p.casa_plant_carbon_budget_residual[]) <= FT(1e-18)
    @test abs(p.clm5bgc_soil_carbon_budget_residual[]) <= FT(1e-18)
    @test abs(p.coupled_carbon_budget_residual[]) <= FT(1e-18)

    stop_time = FT(2 * 86400)
    result = run_continuous(
        model,
        copy(Y),
        zero(FT),
        stop_time,
        FT(1800),
    )
    test_continuous_acceptance(result, FT)
    @test all_pools_nonnegative(model, result.state, FT(1e-12))
end

@testset "CASA-CLM5BGC continuous restart equivalence" begin
    FT = Float64
    model = continuous_coupled_model(FT)
    Y, _, _ = ClimaLand.initialize(model)
    set_coupled_initial_state!(Y, FT)
    z = model.clm5bgc_soil.domain.fields.z
    @. Y.clm5bgc_soil.c_soil_slow = FT(0.02) * exp(z / FT(0.1))
    midpoint = FT(86400)
    stop_time = FT(2) * midpoint
    dt = FT(1800)

    uninterrupted =
        run_continuous(model, copy(Y), zero(FT), stop_time, dt)
    first_half =
        run_continuous(model, copy(Y), zero(FT), midpoint, dt)
    test_continuous_acceptance(uninterrupted, FT)
    test_continuous_acceptance(first_half, FT)

    mktempdir() do output_dir
        ClimaLand.save_checkpoint(first_half.state, midpoint, output_dir; model)
        restored, restored_time = ClimaLand.read_checkpoint(
            continuous_checkpoint_path(output_dir);
            model,
        )
        restarted =
            run_continuous(model, restored, restored_time, stop_time, dt)
        test_continuous_acceptance(restarted, FT)
        @test state_values(model, restarted.state) ==
              state_values(model, uninterrupted.state)
    end
end

@testset "CASA-CLM5BGC continuous timestep convergence" begin
    FT = Float64
    model = continuous_coupled_model(FT)
    Y, _, _ = ClimaLand.initialize(model)
    set_coupled_initial_state!(Y, FT)
    z = model.clm5bgc_soil.domain.fields.z
    @. Y.clm5bgc_soil.c_soil_slow = FT(0.02) * exp(z / FT(0.1))
    stop_time = FT(2 * 86400)
    timesteps = FT[3600, 1800, 900]
    runs = map(timesteps) do dt
        run_continuous(model, copy(Y), zero(FT), stop_time, dt)
    end
    foreach(run -> test_continuous_acceptance(run, FT), runs)

    stock_values = map(run -> state_values(model, run.state), runs)
    flux_values = map(run -> run.cumulative_fluxes, runs)
    stock_errors = [
        sum(abs, stock_values[index] - stock_values[index + 1]) for
        index in 1:2
    ]
    flux_errors = [
        sum(abs, flux_values[index] - flux_values[index + 1]) for
        index in 1:2
    ]
    @test stock_errors[2] < FT(0.75) * stock_errors[1]
    @test flux_errors[2] < FT(0.75) * flux_errors[1]

    fixed_model = coupled_model(
        FT;
        soil_organic_matter_diffusivity = (z, t) -> FT(1e-8),
    )
    fixed_final, _ = step_coupled(
        fixed_model,
        copy(Y),
        zero(FT),
        round(Int, stop_time / FT(FIXED_STEP)),
    )
    fixed_difference = sum(
        abs,
        state_values(model, runs[end].state) -
        state_values(fixed_model, fixed_final),
    )
    @info "CASA-CLM5BGC temporal-mode comparison" stock_errors flux_errors fixed_difference
    @test isfinite(fixed_difference)
    @test fixed_difference > FT(100) * eps(FT)
end
