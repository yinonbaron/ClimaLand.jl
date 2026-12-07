#!/usr/bin/env julia

import ClimaTimeSteppers as CTS
import JSON
import SHA
using LinearAlgebra

const ROOT = "/gpfs01/home/yinonmb/git/ClimaLand.jl"
const INPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_native_inputs"
const OUTPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_local_be_matrix"
const REPORT = joinpath(OUTPUT, "local_be_matrix.json")
const SITE = "temperate_freezethaw"
const DAYS = 34
const ENDPOINT_SECONDS = DAYS * 86400
const FORCING_INTERVAL_SECONDS = 1800
const TIMESTEPS = (900.0, 450.0, 225.0)
const EXPECTED_FORCING_SHA = "08d8c640e224e2734539e23f28273c464e8e88d190c188099a569a744d541f3c"
const EXPECTED_RESTART_BUNDLE_SHA = "6ae017ab1f588938c8419999a9478b245d192e2e78e879376a289be71be2cc50"
const EXPECTED_SITE_RESTART_SHA = "2eca9175808ecb6aa6449da337e98f6a31aac3b50b027e039793b50e58c89ded"
const EXPECTED_PROVIDER_SHA = "b61cd7482a358bca5abfa199dd4fa6aa870cb296e9d5e75cd3eb5aea7a245f99"
const EXPECTED_RUNNER_SHA = "cf2b87648cc8b406d45b1acf2c1efe53e9a93316d1f7a32cf37d17feb7345149"
const EXPECTED_CONFIG_SHA = "f5c481633b7de91be2a7b82b192b9a94e3181fb4330928131bfc6e2da5f0ac88"
const EXPECTED_ANNUAL_REPORT_SHA = "3994e5280e0dcca3fb8fbc9c3735afc6cf203a14d79a24af24deef1c9c7870cb"

const RUNNER_PATH = joinpath(
    ROOT,
    "experiments/integrated/casa_clm5bgc_relaxation/native_year_runner.jl",
)
const VALIDATOR_PATH = joinpath(
    ROOT,
    "experiments/integrated/casa_clm5bgc_relaxation/validate_local_be_matrix.py",
)

include(RUNNER_PATH)

const Runner = CASACLM5BGCNativeYearRunner
const ClimaLand = Runner.ClimaLand
const Soil = ClimaLand.Soil

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

artifact(path) = Dict("path" => abspath(path), "sha256" => sha256sum(path))
field_values(field) = vec(Float64.(Array(parent(field))))

function state_profiles(model, Y)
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
    return (
        temperature = field_values(temperature),
        liquid = field_values(Y.soil.ϑ_l),
        ice = field_values(Y.soil.θ_i),
    )
end

function assert_ars111_policy()
    algorithm = Runner.native_imex_algorithm()
    algorithm.name isa CTS.ARS111 || error("bounded IMEX tableau changed")
    algorithm.newtons_method.max_iters == 3 ||
        error("bounded Newton iteration count changed")
    algorithm.newtons_method.update_j isa
    CTS.UpdateEvery{CTS.NewNewtonIteration} ||
        error("bounded Jacobian update policy changed")
    isnothing(algorithm.newtons_method.convergence_checker) ||
        error("bounded nonlinear checker changed")
    isnothing(algorithm.newtons_method.line_search) ||
        error("bounded line-search policy changed")
    return algorithm
end

function preflight()
    ispath(OUTPUT) && error("refusing to reuse local-BE matrix output root")
    forcing = joinpath(INPUT, "native_forcing_cycle_manifest.json")
    bundle_path = joinpath(INPUT, "initial_restart/native_restart_bundle.json")
    config_path = joinpath(INPUT, "relaxation_config.held.json")
    sha256sum(forcing) == EXPECTED_FORCING_SHA ||
        error("local-BE forcing manifest changed")
    sha256sum(bundle_path) == EXPECTED_RESTART_BUNDLE_SHA ||
        error("local-BE restart bundle changed")
    sha256sum(config_path) == EXPECTED_CONFIG_SHA ||
        error("local-BE held config changed")
    sha256sum(RUNNER_PATH) == EXPECTED_RUNNER_SHA ||
        error("local-BE native runner changed")
    config = JSON.parsefile(config_path)
    config["production_timestep_selected"] === false ||
        error("production timestep must remain unselected")
    config["local_phase_change_policy"] == Runner.LOCAL_PHASE_CHANGE_POLICY ||
        error("local-BE config policy changed")
    Runner.validate_time_stepping(config, FORCING_INTERVAL_SECONDS) == 1800 ||
        error("held integration timestep changed")
    assert_ars111_policy()

    provider_path, provider_sha = Runner.checked_site_provider(forcing)
    provider_sha == EXPECTED_PROVIDER_SHA ||
        error("local-BE forcing/provider receipt changed")
    sha256sum(provider_path) == EXPECTED_PROVIDER_SHA ||
        error("local-BE provider changed")
    bundle, restart_paths = Runner.validate_restart_bundle(
        bundle_path,
        EXPECTED_RESTART_BUNDLE_SHA,
        0,
    )
    bundle["initialization_receipt"]["forcing_manifest_sha256"] ==
    EXPECTED_FORCING_SHA || error("restart/forcing receipt cross-link changed")
    restart = restart_paths[SITE]
    sha256sum(restart) == EXPECTED_SITE_RESTART_SHA ||
        error("temperate restart changed")
    annual_report = config["annual_hybrid_evidence"]["path"]
    config["annual_hybrid_evidence"]["sha256"] == EXPECTED_ANNUAL_REPORT_SHA ||
        error("annual evidence config link changed")
    sha256sum(annual_report) == EXPECTED_ANNUAL_REPORT_SHA ||
        error("accepted annual evidence changed")
    all(isinteger(FORCING_INTERVAL_SECONDS / dt) for dt in TIMESTEPS) ||
        error("forcing event alignment changed")
    all(isinteger(86400 / dt) for dt in TIMESTEPS) ||
        error("daily event alignment changed")
    return (;
        forcing,
        bundle_path,
        config_path,
        provider_path,
        restart,
        annual_report,
    )
end

function run_level(provider, paths, dt)
    steps = round(Int, ENDPOINT_SECONDS / dt)
    result = Dict{String, Any}(
        "integration_timestep_seconds" => dt,
        "forcing_interval_seconds" => FORCING_INTERVAL_SECONDS,
        "requested_days" => DAYS,
        "requested_steps" => steps,
        "completed_steps" => 0,
        "completed_time_seconds" => 0.0,
        "accepted" => false,
    )
    setup = provider(Symbol(SITE), paths.forcing, paths.config_path)
    try
        model, _ = Runner.validate_setup(setup, SITE, 1800.0)
        layer_count = length(model.clm5bgc_soil.geometry)
        layer_count == 20 || error("bounded soil layer count changed")
        phase_record = Runner.new_local_phase_change_record(dt, layer_count)
        result["local_phase_change"] = phase_record
        simulation =
            Runner.native_simulation(model, paths.restart, 0, dt, phase_record)
        update_cache! = ClimaLand.make_update_cache(model)
        invariants = Runner.new_state_invariant_record(dt)
        result["state_invariants"] = invariants
        Runner.update_state_invariant!(
            invariants,
            model,
            simulation._integrator.u,
        )
        cumulative_flux = Dict(name => 0.0 for name in Runner.FLUXES)

        try
            for step in 1:steps
                update_cache!(
                    simulation._integrator.p,
                    simulation._integrator.u,
                    simulation._integrator.t,
                )
                rates = Runner.rate_snapshot(
                    model,
                    simulation._integrator.u,
                    simulation._integrator.p,
                )
                Runner.add_scaled!(cumulative_flux, rates.flux, dt)
                ClimaLand.Simulations.step!(simulation)
                update_cache!(
                    simulation._integrator.p,
                    simulation._integrator.u,
                    simulation._integrator.t,
                )
                Runner.update_state_invariant!(
                    invariants,
                    model,
                    simulation._integrator.u,
                )
                result["completed_steps"] = step
                result["completed_time_seconds"] =
                    Float64(Runner.seconds(simulation._integrator.t))
                phase_record["bound_active_count"] == 0 ||
                    error("local phase bound activation is not accepted")
                if step % round(Int, 86400 / dt) == 0
                    println(
                        "LEVEL_PROGRESS dt_s=",
                        dt,
                        " day=",
                        step * dt / 86400,
                        " phase_active=",
                        phase_record["phase_active_count"],
                        " max_residual=",
                        phase_record["maximum_absolute_residual"],
                    )
                    flush(stdout)
                end
            end
            phase_record["completed_step_count"] == steps ||
                error("local phase step coverage changed")
            phase_record["layer_solve_count"] == steps * layer_count ||
                error("local phase layer solve coverage changed")
            phase_record["last_callback_timestep_seconds"] == dt ||
                error("local phase callback timestep changed")
            representability_count =
                phase_record["representability_limited_count"]
            phase_record["representability_certificate_checked_count"] ==
            representability_count || error(
                "local phase representability certificate coverage changed",
            )
            phase_record["representability_certificate_invalid_count"] == 0 ||
                error("local phase representability certificate is invalid")
            exceeded_count = phase_record["residual_tolerance_exceeded_count"]
            certified_exceeded_count =
                phase_record["certified_representability_residual_tolerance_exceeded_count"]
            exceeded_count == certified_exceeded_count || error(
                "local phase residual tolerance exceedance coverage changed",
            )
            certified_exceeded_count <= representability_count ||
                error("local phase certified exceedance count is invalid")
            phase_record["uncertified_residual_tolerance_exceeded_count"] ==
            0 || error("local phase uncertified residual tolerance exceedance")
            certificate = phase_record["maximum_representability_certificate"]
            isnothing(certificate) == iszero(representability_count) || error(
                "local phase representability certificate presence changed",
            )
            residual_ratio = phase_record["maximum_residual_to_tolerance_ratio"]
            representability_ratio =
                phase_record["maximum_representability_residual_to_tolerance_ratio"]
            if residual_ratio > 1
                representability_count > 0 || error(
                    "local phase residual exceeds tolerance without a representability certificate",
                )
                residual_ratio == representability_ratio || error(
                    "local phase representability residual evidence changed",
                )
            end
            phase_record["maximum_water_equivalent_error_to_tolerance_ratio"] <=
            1 || error("local phase water conservation ratio changed")
            phase_record["maximum_absolute_water_equivalent_error"] <=
            phase_record["maximum_water_equivalent_tolerance"] ||
                error("local phase water conservation tolerance changed")
            phase_record["internal_energy_tolerance_J_m3"] == 0.0 ||
                error("local phase internal energy tolerance changed")
            phase_record["maximum_absolute_internal_energy_error_J_m3"] ==
            0.0 || error("local phase internal energy changed")
            phase_record["accepted"] = true
            invariants["expected_state_count"] = steps + 1
            invariants["checked_state_count"] == steps + 1 ||
                error("state invariant coverage changed")
            invariants["accepted"] = true

            stock = Runner.stock_snapshot(model, simulation._integrator.u)
            profiles = state_profiles(model, simulation._integrator.u)
            result["endpoint"] = Dict(
                "stock_kgC_m2" => [stock[name] for name in Runner.STOCKS],
                "cumulative_flux_kgC_m2" =>
                    [cumulative_flux[name] for name in Runner.FLUXES],
                "temperature_K" => profiles.temperature,
                "augmented_liquid_fraction" => profiles.liquid,
                "ice_fraction" => profiles.ice,
            )
            result["stock_names"] = collect(Runner.STOCKS)
            result["flux_names"] = collect(Runner.FLUXES)
            result["profile_orientation"] = "bottom_up"
            result["accepted"] = true
        catch error
            result["failure"] = sprint(showerror, error)
            invariants["expected_state_count"] = steps + 1
            invariants["accepted"] = false
        end
        println(
            "LEVEL_RESULT dt_s=",
            dt,
            " accepted=",
            result["accepted"],
            " completed_steps=",
            result["completed_steps"],
            " time_s=",
            result["completed_time_seconds"],
            " failure=",
            get(result, "failure", "none"),
        )
        flush(stdout)
        return result
    finally
        hasproperty(setup, :close!) && Base.invokelatest(setup.close!)
    end
end

function norm_record(coarse, fine)
    difference = coarse .- fine
    absolute = norm(difference)
    return Dict(
        "absolute_l2" => absolute,
        "relative_l2" => absolute / max(norm(fine), eps(Float64)),
        "maximum_absolute" => maximum(abs.(difference)),
    )
end

function compare_levels(coarse, fine)
    return Dict(
        "coarse_timestep_seconds" => coarse["integration_timestep_seconds"],
        "fine_timestep_seconds" => fine["integration_timestep_seconds"],
        "norm" => Dict(
            name => norm_record(
                coarse["endpoint"][name],
                fine["endpoint"][name],
            ) for name in (
                "stock_kgC_m2",
                "cumulative_flux_kgC_m2",
                "temperature_K",
                "augmented_liquid_fraction",
                "ice_fraction",
            )
        ),
    )
end

function write_report(paths, results)
    all_levels_complete =
        all(get(result, "accepted", false) for result in results)
    comparisons =
        all_levels_complete ?
        [
            compare_levels(results[index], results[index + 1]) for
            index in 1:(length(results) - 1)
        ] : Dict{String, Any}[]
    reduction =
        all_levels_complete ?
        Dict(
            name =>
                comparisons[1]["norm"][name]["absolute_l2"] /
                max(comparisons[2]["norm"][name]["absolute_l2"], eps(Float64))
            for name in keys(comparisons[1]["norm"])
        ) : Dict{String, Any}()
    all_family_l2_decrease =
        all_levels_complete && all(value > 1 for value in values(reduction))
    report = Dict(
        "schema" => "climaland-casa-clm5bgc-local-be-matrix-v1",
        "accepted" => all_levels_complete && all_family_l2_decrease,
        "site" => SITE,
        "day_count" => DAYS,
        "forcing_interval_seconds" => FORCING_INTERVAL_SECONDS,
        "integration_timestep_seconds" => collect(TIMESTEPS),
        "integrator" => Dict(
            "imex_algorithm" => "ARS111",
            "explicit_tendency" => "all configured sources except Soil.PhaseChange",
            "newton_max_iterations" => 3,
            "jacobian_update_policy" => "every_newton_iteration",
            "nonlinear_checker" => "none",
            "line_search" => "none",
        ),
        "local_phase_change_policy" => Runner.LOCAL_PHASE_CHANGE_POLICY,
        "initialization_policy" => "exact-clm-phase-mass-native-parameter-relaxation-v1",
        "event_alignment" => Dict(
            "initial_time_seconds" => 0,
            "endpoint_seconds" => ENDPOINT_SECONDS,
            "forcing_record_boundaries_aligned" => true,
            "daily_boundaries_aligned" => true,
            "rate_sampling" => "start of every integration step before stepping",
        ),
        "level" => results,
        "comparison" => comparisons,
        "coarse_to_fine_error_reduction_ratio" => reduction,
        "all_family_l2_decrease" => all_family_l2_decrease,
        "all_levels_complete" => all_levels_complete,
        "production_timestep_selected" => false,
        "artifact" => Dict(
            "forcing_manifest" => artifact(paths.forcing),
            "restart_bundle" => artifact(paths.bundle_path),
            "site_restart" => artifact(paths.restart),
            "provider" => artifact(paths.provider_path),
            "runner" => artifact(RUNNER_PATH),
            "held_config" => artifact(paths.config_path),
            "accepted_annual_report" => artifact(paths.annual_report),
            "harness" => artifact(@__FILE__),
            "validator" => artifact(VALIDATOR_PATH),
        ),
    )
    Runner.write_json(REPORT, report)
    return report
end

function main()
    paths = preflight()
    get(ENV, "CLIMALAND_LOCAL_BE_PREFLIGHT_ONLY", "0") == "1" && begin
        println("bounded ARS111 nonphase + local-BE matrix preflight accepted")
        return nothing
    end
    provider = Runner.load_provider(paths.provider_path)
    results = Dict{String, Any}[]
    for dt in TIMESTEPS
        result = try
            Base.invokelatest(run_level, provider, paths, dt)
        catch error
            Dict{String, Any}(
                "integration_timestep_seconds" => dt,
                "forcing_interval_seconds" => FORCING_INTERVAL_SECONDS,
                "requested_days" => DAYS,
                "requested_steps" => round(Int, ENDPOINT_SECONDS / dt),
                "completed_steps" => 0,
                "completed_time_seconds" => 0.0,
                "accepted" => false,
                "failure" => sprint(showerror, error),
            )
        end
        push!(results, result)
    end
    report = write_report(paths, results)
    println(REPORT)
    report["accepted"] ||
        error("local-BE matrix failed closed; structured evidence: $REPORT")
    return nothing
end

main()
