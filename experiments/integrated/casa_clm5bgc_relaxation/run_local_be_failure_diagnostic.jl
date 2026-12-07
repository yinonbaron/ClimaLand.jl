#!/usr/bin/env julia

import ClimaTimeSteppers as CTS
import JSON
import SHA

const ROOT = "/gpfs01/home/yinonmb/git/ClimaLand.jl"
const INPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_native_inputs"
const OUTPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_local_be_failure_diagnostic"
const REPORT = joinpath(OUTPUT, "local_be_failure_diagnostic.json")
const SITE = "temperate_freezethaw"
const TIMESTEP = 225.0
const FORCING_INTERVAL_SECONDS = 1800
const EXPECTED_ATTEMPTED_STEP = 3656
const EXPECTED_ATTEMPTED_TIME_SECONDS = EXPECTED_ATTEMPTED_STEP * TIMESTEP
const EXPECTED_COMPLETED_STEP = EXPECTED_ATTEMPTED_STEP - 1
const EXPECTED_COMPLETED_TIME_SECONDS = EXPECTED_COMPLETED_STEP * TIMESTEP
const EXPECTED_FORCING_SHA = "08d8c640e224e2734539e23f28273c464e8e88d190c188099a569a744d541f3c"
const EXPECTED_RESTART_BUNDLE_SHA = "6ae017ab1f588938c8419999a9478b245d192e2e78e879376a289be71be2cc50"
const EXPECTED_SITE_RESTART_SHA = "2eca9175808ecb6aa6449da337e98f6a31aac3b50b027e039793b50e58c89ded"
const EXPECTED_PROVIDER_SHA = "b61cd7482a358bca5abfa199dd4fa6aa870cb296e9d5e75cd3eb5aea7a245f99"
const EXPECTED_RUNNER_SHA = "a022bdb0e92a9faac07db7ebe2ae200e041dd7ea9e03297050f274d136896a35"
const EXPECTED_CONFIG_SHA = "f5c481633b7de91be2a7b82b192b9a94e3181fb4330928131bfc6e2da5f0ac88"
const EXPECTED_MATRIX_REPORT_SHA = "10f4cd62e10d2698512ffae71bb73afaedc9d446a6d6469490cf80db88840b68"
const EXPECTED_MATRIX_LOG_SHA = "65ff9d3083add0dec9fb1b3f91686de83b8e98c3b31f72b704b95d4b62c8a437"

const RUNNER_PATH = joinpath(
    ROOT,
    "experiments/integrated/casa_clm5bgc_relaxation/native_year_runner.jl",
)
const VALIDATOR_PATH = joinpath(
    ROOT,
    "experiments/integrated/casa_clm5bgc_relaxation/validate_local_be_failure_diagnostic.py",
)
const MATRIX_REPORT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_local_be_matrix/local_be_matrix.json"
const MATRIX_LOG = "/work/yinonmb/climaland-casa-clm5bgc/logs/issue93-local-be-matrix.log"

include(RUNNER_PATH)

const Runner = CASACLM5BGCNativeYearRunner
const ClimaLand = Runner.ClimaLand

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

artifact(path) = Dict("path" => abspath(path), "sha256" => sha256sum(path))

function preflight()
    ispath(OUTPUT) &&
        error("refusing to reuse local-BE failure diagnostic output")
    forcing = joinpath(INPUT, "native_forcing_cycle_manifest.json")
    bundle_path = joinpath(INPUT, "initial_restart/native_restart_bundle.json")
    config_path = joinpath(INPUT, "relaxation_config.held.json")
    sha256sum(forcing) == EXPECTED_FORCING_SHA ||
        error("failure diagnostic forcing manifest changed")
    sha256sum(bundle_path) == EXPECTED_RESTART_BUNDLE_SHA ||
        error("failure diagnostic restart bundle changed")
    sha256sum(config_path) == EXPECTED_CONFIG_SHA ||
        error("failure diagnostic held config changed")
    sha256sum(RUNNER_PATH) == EXPECTED_RUNNER_SHA ||
        error("failure diagnostic native runner changed")
    sha256sum(MATRIX_REPORT) == EXPECTED_MATRIX_REPORT_SHA ||
        error("source bounded matrix report changed")
    sha256sum(MATRIX_LOG) == EXPECTED_MATRIX_LOG_SHA ||
        error("source bounded matrix log changed")

    config = JSON.parsefile(config_path)
    config["production_timestep_selected"] === false ||
        error("production timestep must remain unselected")
    config["local_phase_change_policy"] == Runner.LOCAL_PHASE_CHANGE_POLICY ||
        error("failure diagnostic local phase policy changed")
    Runner.validate_time_stepping(config, FORCING_INTERVAL_SECONDS) == 1800 ||
        error("held integration timestep changed")
    algorithm = Runner.native_imex_algorithm()
    algorithm.name isa CTS.ARS111 ||
        error("failure diagnostic IMEX tableau changed")

    provider_path, provider_sha = Runner.checked_site_provider(forcing)
    provider_sha == EXPECTED_PROVIDER_SHA ||
        error("failure diagnostic forcing/provider receipt changed")
    sha256sum(provider_path) == EXPECTED_PROVIDER_SHA ||
        error("failure diagnostic provider changed")
    bundle, restart_paths = Runner.validate_restart_bundle(
        bundle_path,
        EXPECTED_RESTART_BUNDLE_SHA,
        0,
    )
    bundle["initialization_receipt"]["forcing_manifest_sha256"] ==
    EXPECTED_FORCING_SHA || error("restart/forcing receipt cross-link changed")
    restart = restart_paths[SITE]
    sha256sum(restart) == EXPECTED_SITE_RESTART_SHA ||
        error("failure diagnostic temperate restart changed")
    return (; forcing, bundle_path, config_path, provider_path, restart)
end

function replay_expected_failure(provider, paths)
    setup = provider(Symbol(SITE), paths.forcing, paths.config_path)
    try
        model, _ = Runner.validate_setup(setup, SITE, 1800.0)
        layer_count = length(model.clm5bgc_soil.geometry)
        layer_count == 20 || error("diagnostic soil layer count changed")
        phase_record =
            Runner.new_local_phase_change_record(TIMESTEP, layer_count)
        simulation = Runner.native_simulation(
            model,
            paths.restart,
            0,
            TIMESTEP,
            phase_record,
        )
        update_cache! = ClimaLand.make_update_cache(model)
        invariant = Runner.new_state_invariant_record(TIMESTEP)
        Runner.update_state_invariant!(
            invariant,
            model,
            simulation._integrator.u,
        )
        completed_step = 0
        completed_time = 0.0
        caught = nothing
        for attempted_step in 1:EXPECTED_ATTEMPTED_STEP
            update_cache!(
                simulation._integrator.p,
                simulation._integrator.u,
                simulation._integrator.t,
            )
            Runner.rate_snapshot(
                model,
                simulation._integrator.u,
                simulation._integrator.p,
            )
            try
                ClimaLand.Simulations.step!(simulation)
            catch error
                caught = error
                attempted_step == EXPECTED_ATTEMPTED_STEP ||
                    error("failure diagnostic failed earlier than expected")
                break
            end
            update_cache!(
                simulation._integrator.p,
                simulation._integrator.u,
                simulation._integrator.t,
            )
            Runner.update_state_invariant!(
                invariant,
                model,
                simulation._integrator.u,
            )
            completed_step = attempted_step
            completed_time = Float64(Runner.seconds(simulation._integrator.t))
            attempted_step % round(Int, 86400 / TIMESTEP) == 0 && begin
                println(
                    "DIAGNOSTIC_PROGRESS day=",
                    attempted_step * TIMESTEP / 86400,
                )
                flush(stdout)
            end
        end
        isnothing(caught) &&
            error("expected local-BE dt225 failure did not occur")
        caught isa DomainError ||
            error("failure diagnostic exception type changed")
        occursin(
            "initial liquid storage is below residual",
            sprint(showerror, caught),
        ) || error("failure diagnostic exception message changed")
        completed_step == EXPECTED_COMPLETED_STEP ||
            error("failure diagnostic completed step changed")
        completed_time == EXPECTED_COMPLETED_TIME_SECONDS ||
            error("failure diagnostic completed time changed")
        phase_record["completed_step_count"] == EXPECTED_COMPLETED_STEP ||
            error("failure diagnostic phase callback count changed")
        failure = phase_record["failure"]
        failure isa AbstractDict ||
            error("failure diagnostic scalar context is absent")
        failure["attempted_step"] == EXPECTED_ATTEMPTED_STEP ||
            error("failure diagnostic attempted step changed")
        failure["attempted_time_seconds"] == EXPECTED_ATTEMPTED_TIME_SECONDS ||
            error("failure diagnostic attempted time changed")
        failure["state_unchanged_on_failure"] === true ||
            error("failure diagnostic phase state mutated")
        return (;
            completed_step,
            completed_time,
            failure,
            phase_record,
            invariant,
        )
    finally
        hasproperty(setup, :close!) && Base.invokelatest(setup.close!)
    end
end

function write_report(paths, result)
    report = Dict(
        "schema" => "climaland-casa-clm5bgc-local-be-failure-diagnostic-v1",
        "accepted" => true,
        "diagnostic_only" => true,
        "site" => SITE,
        "integration_timestep_seconds" => TIMESTEP,
        "forcing_interval_seconds" => FORCING_INTERVAL_SECONDS,
        "expected_failure_attempted_step" => EXPECTED_ATTEMPTED_STEP,
        "expected_failure_attempted_time_seconds" =>
            EXPECTED_ATTEMPTED_TIME_SECONDS,
        "completed_step_count" => result.completed_step,
        "completed_time_seconds" => result.completed_time,
        "failure" => result.failure,
        "local_phase_change" => result.phase_record,
        "state_invariants_before_failure" => result.invariant,
        "production_timestep_selected" => false,
        "artifact" => Dict(
            "forcing_manifest" => artifact(paths.forcing),
            "restart_bundle" => artifact(paths.bundle_path),
            "site_restart" => artifact(paths.restart),
            "provider" => artifact(paths.provider_path),
            "runner" => artifact(RUNNER_PATH),
            "held_config" => artifact(paths.config_path),
            "source_matrix_report" => artifact(MATRIX_REPORT),
            "source_matrix_log" => artifact(MATRIX_LOG),
            "harness" => artifact(@__FILE__),
            "validator" => artifact(VALIDATOR_PATH),
        ),
    )
    Runner.write_json(REPORT, report)
    return report
end

function main()
    paths = preflight()
    get(ENV, "CLIMALAND_LOCAL_BE_FAILURE_PREFLIGHT_ONLY", "0") == "1" && begin
        println("local-BE dt225 failure diagnostic preflight accepted")
        return nothing
    end
    provider = Runner.load_provider(paths.provider_path)
    result = Base.invokelatest(replay_expected_failure, provider, paths)
    write_report(paths, result)
    println(REPORT)
    return nothing
end

main()
