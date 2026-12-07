using Test

const ROOT = "/gpfs01/home/yinonmb/git/ClimaLand.jl"
const INPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_native_inputs"
const SITE = "temperate_freezethaw"

include(joinpath(@__DIR__, "native_year_runner.jl"))

const Runner = CASACLM5BGCNativeYearRunner
const ClimaLand = Runner.ClimaLand

function one_step_lifecycle(provider, forcing, config, restart)
    setup = provider(Symbol(SITE), forcing, config)
    try
        model, _ = Runner.validate_setup(setup, SITE, 1800.0)
        phase_record = Runner.new_local_phase_change_record(
            900.0,
            length(model.clm5bgc_soil.geometry),
        )
        simulation =
            Runner.native_simulation(model, restart, 0, 900.0, phase_record)
        ClimaLand.Simulations.step!(simulation)
        update_cache! = ClimaLand.make_update_cache(model)
        update_cache!(
            simulation._integrator.p,
            simulation._integrator.u,
            simulation._integrator.t,
        )
        invariant = Runner.new_state_invariant_record(900.0)
        Runner.update_state_invariant!(
            invariant,
            model,
            simulation._integrator.u,
        )
        return phase_record, invariant, simulation._integrator.t
    finally
        hasproperty(setup, :close!) && Base.invokelatest(setup.close!)
    end
end

function direct_dynamic_lifecycle(provider_path, forcing, config, restart)
    provider = Runner.load_provider(provider_path)
    return one_step_lifecycle(provider, forcing, config, restart)
end

function latest_dynamic_lifecycle(provider_path, forcing, config, restart)
    provider = Runner.load_provider(provider_path)
    return Base.invokelatest(
        one_step_lifecycle,
        provider,
        forcing,
        config,
        restart,
    )
end

@testset "bounded matrix crosses the dynamic-provider world-age boundary" begin
    forcing = joinpath(INPUT, "native_forcing_cycle_manifest.json")
    config = joinpath(INPUT, "relaxation_config.held.json")
    bundle_path = joinpath(INPUT, "initial_restart/native_restart_bundle.json")
    bundle = Runner.load_json(bundle_path)
    entry = only(filter(bundle["site_restart"]) do record
        record["site"] == SITE
    end)
    restart = joinpath(dirname(bundle_path), entry["path"])
    provider_path, _ = Runner.checked_site_provider(forcing)

    @test_throws MethodError direct_dynamic_lifecycle(
        provider_path,
        forcing,
        config,
        restart,
    )

    phase_record, invariant, final_time =
        latest_dynamic_lifecycle(provider_path, forcing, config, restart)
    @test phase_record["completed_step_count"] == 1
    @test phase_record["layer_solve_count"] == 20
    @test phase_record["bound_active_count"] == 0
    @test phase_record["maximum_residual_to_tolerance_ratio"] <= 1
    @test phase_record["maximum_water_equivalent_error_to_tolerance_ratio"] <= 1
    @test phase_record["maximum_absolute_internal_energy_error_J_m3"] == 0
    @test invariant["checked_state_count"] == 1
    @test Float64(Runner.seconds(final_time)) == 900.0

    harness_source = read(joinpath(@__DIR__, "run_local_be_matrix.jl"), String)
    @test occursin(
        r"Base\.invokelatest\(\s*run_level,\s*provider,\s*paths,\s*dt",
        harness_source,
    )
end
