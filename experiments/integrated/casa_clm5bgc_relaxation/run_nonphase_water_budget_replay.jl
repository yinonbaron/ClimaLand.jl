#!/usr/bin/env julia

import ClimaTimeSteppers as CTS
import JSON
import SHA

const ROOT = "/gpfs01/home/yinonmb/git/ClimaLand.jl"
const INPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_native_inputs"
const OUTPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_nonphase_water_budget_replay"
const REPORT = joinpath(OUTPUT, "nonphase_water_budget_replay.json")
const SITE = "temperate_freezethaw"
const TIMESTEP = 225.0
const FORCING_INTERVAL_SECONDS = 1800
const EXPECTED_ATTEMPTED_STEP = 12946
const EXPECTED_ATTEMPTED_TIME_SECONDS = EXPECTED_ATTEMPTED_STEP * TIMESTEP
const EXPECTED_COMPLETED_STEP = EXPECTED_ATTEMPTED_STEP - 1
const EXPECTED_COMPLETED_TIME_SECONDS = EXPECTED_COMPLETED_STEP * TIMESTEP
const EXPECTED_FORCING_SHA = "08d8c640e224e2734539e23f28273c464e8e88d190c188099a569a744d541f3c"
const EXPECTED_RESTART_BUNDLE_SHA = "6ae017ab1f588938c8419999a9478b245d192e2e78e879376a289be71be2cc50"
const EXPECTED_SITE_RESTART_SHA = "2eca9175808ecb6aa6449da337e98f6a31aac3b50b027e039793b50e58c89ded"
const EXPECTED_PROVIDER_SHA = "b61cd7482a358bca5abfa199dd4fa6aa870cb296e9d5e75cd3eb5aea7a245f99"
const EXPECTED_RUNNER_SHA = "d58c67edbb297c22de939241d800ff9716db408ff728d07fecc71a5189111fcf"
const EXPECTED_CONFIG_SHA = "966ae077a8be3eff581b233335df63a163c8479f3e39fe10546a5db6bb5dd2c1"
const EXPECTED_MATRIX_REPORT_SHA = "ff2aa0f208d999a516080c242489d0abb4b9100ad6c76b744f63d57267bc7e34"
const EXPECTED_MATRIX_LOG_SHA = "f6dfe9e6bd33e9218a6fbe5bb7695d0fb36583eeced6b210dc6577d7c2fe459c"
const EXPECTED_SOLVER_SHA = "c0c9cc91c29739d7b2031fae4e3fba5fc028240f767270d419bc2f6ee8abe03b"

const RUNNER_PATH = joinpath(
    ROOT,
    "experiments/integrated/casa_clm5bgc_relaxation/native_year_runner.jl",
)
const VALIDATOR_PATH = joinpath(
    ROOT,
    "experiments/integrated/casa_clm5bgc_relaxation/validate_nonphase_water_budget_replay.py",
)
const SOLVER_PATH =
    joinpath(ROOT, "src/standalone/Soil/soil_heat_parameterizations.jl")
const MATRIX_REPORT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_local_be_constrained_matrix/constrained_local_be_matrix.json"
const MATRIX_LOG = "/work/yinonmb/climaland-casa-clm5bgc/logs/issue93-local-be-constrained-matrix.log"

include(RUNNER_PATH)

const Runner = CASACLM5BGCNativeYearRunner
const ClimaLand = Runner.ClimaLand

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

artifact(path) = Dict("path" => abspath(path), "sha256" => sha256sum(path))
field_values(field) = vec(Float64.(Array(parent(field))))

function values_digest(values)
    bytes = reinterpret(UInt8, values)
    return bytes2hex(SHA.sha256(bytes))
end

function state_digest(Y)
    values = Float64[]
    for variable in (:ρe_int, :ϑ_l, :θ_i)
        append!(values, field_values(getproperty(Y.soil, variable)))
    end
    return values_digest(values)
end

function cache_digest(cache)
    values = Float64[]
    for (tendency_name, weight_name) in ((:T_exp, :b_exp), (:T_imp, :b_imp))
        tendencies = getproperty(cache, tendency_name)
        weights = getproperty(cache.tableau, weight_name).coeffs
        for stage in eachindex(weights)
            iszero(weights[stage]) && continue
            for variable in (:ρe_int, :ϑ_l, :θ_i)
                field =
                    getproperty(getproperty(tendencies[stage], :soil), variable)
                append!(values, field_values(field))
            end
        end
    end
    return values_digest(values)
end

function ars111_tableau(cache)
    explicit = Float64.(collect(cache.tableau.b_exp.coeffs))
    implicit = Float64.(collect(cache.tableau.b_imp.coeffs))
    explicit == [1.0, 0.0] || error("ARS111 explicit weights changed")
    implicit == [0.0, 1.0] || error("ARS111 implicit weights changed")
    return Dict(
        "explicit_weights" => explicit,
        "implicit_weights" => implicit,
        "increment_source" => "stored CTS ARS111 T_exp/T_imp stages used by the accepted nonphase step",
    )
end

function preflight()
    ispath(OUTPUT) && error("refusing to reuse nonphase water-budget output")
    forcing = joinpath(INPUT, "native_forcing_cycle_manifest.json")
    bundle_path = joinpath(INPUT, "initial_restart/native_restart_bundle.json")
    config_path = joinpath(INPUT, "relaxation_config.constrained-held.json")
    for (path, expected_sha, label) in (
        (forcing, EXPECTED_FORCING_SHA, "forcing manifest"),
        (bundle_path, EXPECTED_RESTART_BUNDLE_SHA, "restart bundle"),
        (config_path, EXPECTED_CONFIG_SHA, "constrained held config"),
        (RUNNER_PATH, EXPECTED_RUNNER_SHA, "native runner"),
        (SOLVER_PATH, EXPECTED_SOLVER_SHA, "local phase solver"),
        (MATRIX_REPORT, EXPECTED_MATRIX_REPORT_SHA, "source matrix report"),
        (MATRIX_LOG, EXPECTED_MATRIX_LOG_SHA, "source matrix log"),
    )
        sha256sum(path) == expected_sha ||
            error("nonphase replay $label changed")
    end
    config = JSON.parsefile(config_path)
    config["production_timestep_selected"] === false ||
        error("production timestep must remain unselected")
    config["local_phase_change_policy"] == Runner.LOCAL_PHASE_CHANGE_POLICY ||
        error("nonphase replay local phase policy changed")
    Runner.validate_time_stepping(config, FORCING_INTERVAL_SECONDS) == 1800 ||
        error("held integration timestep changed")
    algorithm = Runner.native_imex_algorithm()
    algorithm.name isa CTS.ARS111 || error("nonphase replay tableau changed")

    provider_path, provider_sha = Runner.checked_site_provider(forcing)
    provider_sha == EXPECTED_PROVIDER_SHA ||
        error("nonphase replay forcing/provider receipt changed")
    sha256sum(provider_path) == EXPECTED_PROVIDER_SHA ||
        error("nonphase replay provider changed")
    bundle, restart_paths = Runner.validate_restart_bundle(
        bundle_path,
        EXPECTED_RESTART_BUNDLE_SHA,
        0,
    )
    bundle["initialization_receipt"]["forcing_manifest_sha256"] ==
    EXPECTED_FORCING_SHA || error("restart/forcing receipt cross-link changed")
    restart = restart_paths[SITE]
    sha256sum(restart) == EXPECTED_SITE_RESTART_SHA ||
        error("nonphase replay temperate restart changed")
    matrix = JSON.parsefile(MATRIX_REPORT)
    source_level = only(
        filter(
            level -> level["integration_timestep_seconds"] == TIMESTEP,
            matrix["level"],
        ),
    )
    source_failure = source_level["local_phase_change"]["failure"]
    return (;
        forcing,
        bundle_path,
        config_path,
        provider_path,
        restart,
        source_failure,
    )
end

function replay_expected_failure(provider, paths)
    setup = provider(Symbol(SITE), paths.forcing, paths.config_path)
    try
        model, _ = Runner.validate_setup(setup, SITE, 1800.0)
        layer_count = length(model.clm5bgc_soil.geometry)
        layer_count == 20 || error("nonphase replay soil layer count changed")
        phase_record =
            Runner.new_local_phase_change_record(TIMESTEP, layer_count)
        pre_liquid = Ref{Float64}(NaN)
        pre_ice = Ref{Float64}(NaN)
        pre_time = Ref(0.0)
        latest_budget = Ref{Any}(nothing)
        observer_count = Ref(0)
        all_state_unchanged = Ref(true)
        all_cache_unchanged = Ref(true)
        last_hashes = Dict{String, Any}()
        observer = function (integrator, observed_model)
            state_before = state_digest(integrator.u)
            cache_before = cache_digest(integrator.cache)
            budget = Runner.capture_nonphase_water_budget(
                integrator,
                observed_model,
                pre_liquid[],
                pre_ice[],
                pre_time[],
            )
            state_after = state_digest(integrator.u)
            cache_after = cache_digest(integrator.cache)
            state_before == state_after ||
                error("observer mutated prognostic state")
            cache_before == cache_after ||
                error("observer mutated ARS111 cache")
            all_state_unchanged[] &= state_before == state_after
            all_cache_unchanged[] &= cache_before == cache_after
            observer_count[] += 1
            latest_budget[] = budget
            last_hashes["last_state_hash_before"] = state_before
            last_hashes["last_state_hash_after"] = state_after
            last_hashes["last_cache_hash_before"] = cache_before
            last_hashes["last_cache_hash_after"] = cache_after
            return nothing
        end
        simulation = Runner.native_simulation(
            model,
            paths.restart,
            0,
            TIMESTEP,
            phase_record;
            pre_phase_observer = observer,
        )
        top_layer = layer_count
        pre_liquid[] =
            field_values(simulation._integrator.u.soil.ϑ_l)[top_layer]
        pre_ice[] = field_values(simulation._integrator.u.soil.θ_i)[top_layer]
        tableau = ars111_tableau(simulation._integrator.cache)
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
                    error("nonphase replay failed earlier than expected")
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
            pre_liquid[] =
                field_values(simulation._integrator.u.soil.ϑ_l)[top_layer]
            pre_ice[] =
                field_values(simulation._integrator.u.soil.θ_i)[top_layer]
            pre_time[] = completed_time
            attempted_step % round(Int, 86400 / TIMESTEP) == 0 && begin
                println("NONPHASE_BUDGET_PROGRESS day=", completed_time / 86400)
                flush(stdout)
            end
        end
        isnothing(caught) &&
            error("expected dt225 local phase failure did not occur")
        caught isa DomainError ||
            error("nonphase replay exception type changed")
        occursin(
            "water-equivalent storage is infeasible",
            sprint(showerror, caught),
        ) || error("nonphase replay exception message changed")
        completed_step == EXPECTED_COMPLETED_STEP ||
            error("nonphase replay completed step changed")
        completed_time == EXPECTED_COMPLETED_TIME_SECONDS ||
            error("nonphase replay completed time changed")
        observer_count[] == EXPECTED_ATTEMPTED_STEP ||
            error("nonphase replay observer coverage changed")
        phase_record["completed_step_count"] == EXPECTED_COMPLETED_STEP ||
            error("nonphase replay phase callback count changed")
        failure = phase_record["failure"]
        failure isa AbstractDict ||
            error("nonphase replay failure context is absent")
        failure["attempted_step"] == EXPECTED_ATTEMPTED_STEP ||
            error("nonphase replay attempted step changed")
        failure["attempted_time_seconds"] == EXPECTED_ATTEMPTED_TIME_SECONDS ||
            error("nonphase replay attempted time changed")
        failure["bottom_up_layer"] == top_layer ||
            error("nonphase replay failure layer changed")
        failure["state_unchanged_on_failure"] === true ||
            error("nonphase replay phase state mutated")
        failure == paths.source_failure ||
            error("nonphase replay failure differs from pinned matrix")
        budget = latest_budget[]
        budget isa AbstractDict || error("nonphase replay budget is absent")
        budget["timing"]["pre_step_accepted_time_seconds"] ==
        EXPECTED_COMPLETED_TIME_SECONDS ||
            error("nonphase replay pre-step snapshot changed")
        budget["timing"]["callback_entry_post_nonphase_time_seconds"] ==
        EXPECTED_ATTEMPTED_TIME_SECONDS ||
            error("nonphase replay callback time changed")
        budget["state_fraction"]["post_nonphase_augmented_liquid"] ==
        failure["augmented_liquid_fraction"] ||
            error("nonphase replay liquid/failure cross-link changed")
        budget["state_fraction"]["post_nonphase_ice"] ==
        failure["ice_fraction"] ||
            error("nonphase replay ice/failure cross-link changed")
        return (;
            completed_step,
            completed_time,
            failure,
            phase_record,
            invariant,
            budget,
            observer_count = observer_count[],
            mutation = merge(
                Dict(
                    "checked_call_count" => observer_count[],
                    "all_state_unchanged" => all_state_unchanged[],
                    "all_cache_unchanged" => all_cache_unchanged[],
                ),
                last_hashes,
            ),
            tableau,
        )
    finally
        hasproperty(setup, :close!) && Base.invokelatest(setup.close!)
    end
end

function write_report(paths, result)
    report = Dict(
        "schema" => "climaland-casa-clm5bgc-nonphase-water-budget-replay-v1",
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
        "observer_call_count" => result.observer_count,
        "ars111_tableau" => result.tableau,
        "observer_nonmutation" => result.mutation,
        "last_nonphase_water_budget" => result.budget,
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
            "phase_solver" => artifact(SOLVER_PATH),
            "constrained_held_config" => artifact(paths.config_path),
            "source_constrained_matrix_report" => artifact(MATRIX_REPORT),
            "source_constrained_matrix_log" => artifact(MATRIX_LOG),
            "harness" => artifact(@__FILE__),
            "validator" => artifact(VALIDATOR_PATH),
        ),
    )
    Runner.write_json(REPORT, report)
    return report
end

function main()
    paths = preflight()
    get(ENV, "CLIMALAND_NONPHASE_BUDGET_PREFLIGHT_ONLY", "0") == "1" && begin
        println("nonphase water-budget dt225 replay preflight accepted")
        return nothing
    end
    provider = Runner.load_provider(paths.provider_path)
    result = Base.invokelatest(replay_expected_failure, provider, paths)
    write_report(paths, result)
    println(REPORT)
    return nothing
end

main()
