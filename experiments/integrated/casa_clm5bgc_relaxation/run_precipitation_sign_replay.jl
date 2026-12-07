#!/usr/bin/env julia

import JSON
import SHA

const ROOT = "/gpfs01/home/yinonmb/git/ClimaLand.jl"
const INPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_native_inputs_precipitation_v2_retry2"
const OUTPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_precipitation_sign_replay_corrected"
const REPORT = joinpath(OUTPUT, "precipitation_sign_replay.json")
const SITE = "temperate_freezethaw"
const DT = 225.0
const TARGET_STEPS = (12946, 12947)
const FINAL_TIME = TARGET_STEPS[end] * DT

const EXPECTED = Dict(
    "forcing" => "d7f5c8bb753e45b60f0067fadb03722c645b7d5c343e7c1799b8dba42bc2b01a",
    "bundle" => "85cbeebecd757daf1aae4fa7b6a17013894a257ec4da3297326732712a75a651",
    "restart" => "63124db764ccae7ccddd06c2c2e3524907dcfb64296e61aa9fce84dfe087cae5",
    "provider" => "ffb7da2c357f8bce8705fdf454d137114d6bd2a06906032e4fe67d612a4444cf",
    "config" => "e5e15f4e21f76045ab510f270f1162ada8fe85340901f93a9174b99b2259dec1",
    "workflow" => "73741973700e779a950fa576defb1fd248405c8bab38f24f5f84dff07ad8ec60",
    "runner" => "9c09793369ace88a2f17536842943feb77a758ab1e3a63aef6a057036a0de56c",
    "solver" => "c0c9cc91c29739d7b2031fae4e3fba5fc028240f767270d419bc2f6ee8abe03b",
    "prior_matrix_report" => "ff2aa0f208d999a516080c242489d0abb4b9100ad6c76b744f63d57267bc7e34",
    "prior_matrix_log" => "f6dfe9e6bd33e9218a6fbe5bb7695d0fb36583eeced6b210dc6577d7c2fe459c",
    "prior_budget_report" => "9badb191697eacbf78ee59400f9a85d2a184a35750ed92d2a9aa7fc8647bc4ac",
    "prior_budget_log" => "6f863fa096b1529b82ba9d4752a299e31d0c653a08bd604b876044674bf4c472",
)

const RUNNER_PATH = joinpath(
    ROOT,
    "experiments/integrated/casa_clm5bgc_relaxation/native_year_runner.jl",
)
const SOLVER_PATH =
    joinpath(ROOT, "src/standalone/Soil/soil_heat_parameterizations.jl")
const WORKFLOW_PATH =
    joinpath(ROOT, "experiments/integrated/casa_clm5bgc_relaxation/workflow.py")
const VALIDATOR_PATH = joinpath(
    ROOT,
    "experiments/integrated/casa_clm5bgc_relaxation/validate_precipitation_sign_replay.py",
)
const PRIOR_MATRIX_REPORT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_local_be_constrained_matrix/constrained_local_be_matrix.json"
const PRIOR_MATRIX_LOG = "/work/yinonmb/climaland-casa-clm5bgc/logs/issue93-local-be-constrained-matrix.log"
const PRIOR_BUDGET_REPORT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_nonphase_water_budget_replay/nonphase_water_budget_replay.json"
const PRIOR_BUDGET_LOG = "/work/yinonmb/climaland-casa-clm5bgc/logs/issue93-nonphase-water-budget-replay.log"

include(RUNNER_PATH)
const Runner = CASACLM5BGCNativeYearRunner
const ClimaLand = Runner.ClimaLand

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end
artifact(path) = Dict("path" => abspath(path), "sha256" => sha256sum(path))
values(field) = vec(Float64.(Array(parent(field))))

function digest(parts...)
    data = reduce(vcat, (values(field) for field in parts))
    return bytes2hex(SHA.sha256(reinterpret(UInt8, data)))
end

state_digest(Y) = digest(Y.soil.ρe_int, Y.soil.ϑ_l, Y.soil.θ_i)

function cache_digest(cache)
    fields = Any[]
    for (tendency, weights) in (
        (cache.T_exp, cache.tableau.b_exp.coeffs),
        (cache.T_imp, cache.tableau.b_imp.coeffs),
    )
        for stage in eachindex(weights)
            iszero(weights[stage]) && continue
            append!(
                fields,
                (
                    tendency[stage].soil.ρe_int,
                    tendency[stage].soil.ϑ_l,
                    tendency[stage].soil.θ_i,
                ),
            )
        end
    end
    return digest(fields...)
end

function phase_counters(record)
    names = (
        "completed_step_count",
        "layer_solve_count",
        "phase_active_count",
        "bound_active_count",
        "variational_inequality_bound_count",
        "upper_bound_variational_inequality_count",
        "lower_bound_variational_inequality_count",
        "representability_limited_count",
    )
    result = Dict{String, Any}(name => record[name] for name in names)
    for name in (
        "maximum_absolute_water_equivalent_error",
        "maximum_water_equivalent_tolerance",
        "maximum_water_equivalent_error_to_tolerance_ratio",
        "maximum_absolute_internal_energy_error_J_m3",
    )
        result[name] = record[name]
    end
    return result
end

function counter_delta(before, after)
    names = (
        "completed_step_count",
        "layer_solve_count",
        "phase_active_count",
        "bound_active_count",
        "variational_inequality_bound_count",
        "upper_bound_variational_inequality_count",
        "lower_bound_variational_inequality_count",
        "representability_limited_count",
    )
    result =
        Dict{String, Any}(name => after[name] - before[name] for name in names)
    result["failure_before"] = before["failure"]
    result["failure_after"] = after["failure"]
    return result
end

function top_state(model, Y)
    layer = length(values(Y.soil.ϑ_l))
    parameters = Runner.local_phase_change_parameters(model, layer)
    liquid = values(Y.soil.ϑ_l)[layer]
    ice = values(Y.soil.θ_i)[layer]
    ratio = Float64(parameters.ρ_i / parameters.ρ_l)
    residual = Float64(parameters.θ_r)
    return Dict(
        "augmented_liquid_fraction" => liquid,
        "ice_fraction" => ice,
        "density_ratio_ice_to_liquid" => ratio,
        "residual_liquid_fraction" => residual,
        "water_equivalent_fraction" => liquid + ratio * ice,
        "physical_transfer_lower" => -ratio * ice,
        "physical_transfer_upper" => liquid - residual,
        "internal_energy_J_m3" => values(Y.soil.ρe_int)[layer],
    )
end

function preflight()
    ispath(OUTPUT) &&
        error("refusing to reuse corrected precipitation replay output")
    paths = (
        forcing = joinpath(INPUT, "native_forcing_cycle_manifest.json"),
        bundle = joinpath(INPUT, "initial_restart/native_restart_bundle.json"),
        config = joinpath(
            INPUT,
            "relaxation_config.precipitation-sign-held.json",
        ),
        workflow = WORKFLOW_PATH,
        runner = RUNNER_PATH,
        solver = SOLVER_PATH,
        prior_matrix_report = PRIOR_MATRIX_REPORT,
        prior_matrix_log = PRIOR_MATRIX_LOG,
        prior_budget_report = PRIOR_BUDGET_REPORT,
        prior_budget_log = PRIOR_BUDGET_LOG,
    )
    for name in keys(paths)
        sha256sum(getproperty(paths, name)) == EXPECTED[String(name)] ||
            error("corrected replay artifact changed: $name")
    end
    config = JSON.parsefile(paths.config)
    config["production_timestep_selected"] === false ||
        error("production timestep selected")
    config["bounded_experiment_scope"]["production_run_enabled"] === false ||
        error("production enabled")
    run(
        `$(ENV["CLIMALAND_REPLAY_PYTHON"]) $WORKFLOW_PATH validate-config $(paths.config)`,
    )
    provider_path, provider_sha = Runner.checked_site_provider(
        paths.forcing;
        expected_schema = Runner.VERSIONED_FORCING_SCHEMA,
        expected_precipitation_receipt = config["precipitation_sign_conversion"],
    )
    provider_sha == EXPECTED["provider"] ||
        error("corrected replay provider receipt changed")
    bundle, restart_paths = Runner.validate_restart_bundle(
        paths.bundle,
        EXPECTED["bundle"],
        0;
        expected_schema = Runner.VERSIONED_RESTART_SCHEMA,
    )
    restart = restart_paths[SITE]
    sha256sum(restart) == EXPECTED["restart"] ||
        error("corrected replay restart changed")
    bundle["forcing_manifest"]["sha256"] == EXPECTED["forcing"] ||
        error("restart forcing cross-link changed")
    return merge(paths, (; provider_path, restart))
end

function artifacts(paths)
    return Dict(
        "forcing_manifest" => artifact(paths.forcing),
        "restart_bundle" => artifact(paths.bundle),
        "site_restart" => artifact(paths.restart),
        "provider" => artifact(paths.provider_path),
        "held_config" => artifact(paths.config),
        "workflow" => artifact(paths.workflow),
        "runner" => artifact(paths.runner),
        "phase_solver" => artifact(paths.solver),
        "prior_matrix_report" => artifact(paths.prior_matrix_report),
        "prior_matrix_log" => artifact(paths.prior_matrix_log),
        "prior_budget_report" => artifact(paths.prior_budget_report),
        "prior_budget_log" => artifact(paths.prior_budget_log),
        "harness" => artifact(@__FILE__),
        "validator" => artifact(VALIDATOR_PATH),
    )
end

function write_report(paths, body)
    mkpath(OUTPUT)
    report = merge(
        Dict(
            "schema" => "climaland-casa-clm5bgc-precipitation-sign-replay-v1",
            "diagnostic_only" => true,
            "site" => SITE,
            "integration_timestep_seconds" => DT,
            "production_timestep_selected" => false,
            "artifact" => artifacts(paths),
        ),
        body,
    )
    Runner.write_json(REPORT, report)
    return report
end

function rejected_failure(
    stage,
    completed_step,
    completed_time,
    observer_count,
    phase_record,
    invariant,
    exception,
)
    attempted_step =
        stage == "post_loop_validation" ? completed_step : completed_step + 1
    attempted_time =
        stage == "post_loop_validation" ? completed_time : attempted_step * DT
    return Dict(
        "stage" => stage,
        "last_accepted_step" => completed_step,
        "last_accepted_time_seconds" => completed_time,
        "attempted_step" => attempted_step,
        "attempted_time_seconds" => attempted_time,
        "observer_call_count" => observer_count,
        "exception_type" => String(nameof(typeof(exception))),
        "exception_message" => sprint(showerror, exception),
        "phase_counters" => phase_record,
        "state_invariants" => invariant,
    )
end

function run_replay(provider, paths)
    setup = nothing
    phase_record = nothing
    invariant = nothing
    observer_count = Ref(0)
    completed_step = 0
    completed_time = 0.0
    failure_written = false
    stage = "setup"
    targets = Dict{Int, Dict{String, Any}}()
    try
        setup = provider(Symbol(SITE), paths.forcing, paths.config)
        model, _ = Runner.validate_setup(setup, SITE, 1800.0)
        layer_count = length(model.clm5bgc_soil.geometry)
        layer_count == 20 || error("corrected replay layer count changed")
        phase_record = Runner.new_local_phase_change_record(DT, layer_count)
        pre_liquid = Ref{Float64}(NaN)
        pre_ice = Ref{Float64}(NaN)
        pre_time = Ref(0.0)
        observer = function (integrator, observed_model)
            observer_count[] += 1
            observer_count[] <= TARGET_STEPS[end] ||
                error("callback after corrected replay target")
            if observer_count[] in TARGET_STEPS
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
                    error("corrected replay observer mutated state")
                cache_before == cache_after ||
                    error("corrected replay observer mutated cache")
                before = phase_counters(phase_record)
                before["failure"] = phase_record["failure"]
                targets[observer_count[]] = Dict(
                    "attempted_step" => observer_count[],
                    "attempted_time_seconds" =>
                        Float64(Runner.seconds(integrator.t)),
                    "nonphase_water_budget" => budget,
                    "top_layer_post_nonphase" =>
                        top_state(observed_model, integrator.u),
                    "observer_nonmutation" => Dict(
                        "state_before" => state_before,
                        "state_after" => state_after,
                        "cache_before" => cache_before,
                        "cache_after" => cache_after,
                    ),
                    "phase_counters_before" => before,
                )
            end
            return nothing
        end
        simulation = Runner.native_simulation(
            model,
            paths.restart,
            0,
            DT,
            phase_record;
            pre_phase_observer = observer,
        )
        update_cache! = ClimaLand.make_update_cache(model)
        invariant = Runner.new_state_invariant_record(DT)
        stage = "initial_invariant"
        Runner.update_state_invariant!(
            invariant,
            model,
            simulation._integrator.u,
        )
        top_layer = layer_count
        pre_liquid[] = values(simulation._integrator.u.soil.ϑ_l)[top_layer]
        pre_ice[] = values(simulation._integrator.u.soil.θ_i)[top_layer]
        for step in 1:TARGET_STEPS[end]
            stage = "integration_step"
            try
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
                ClimaLand.Simulations.step!(simulation)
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
            catch exception
                attempted_time = step * DT
                write_report(
                    paths,
                    Dict(
                        "accepted" => false,
                        "failure" => merge(
                            rejected_failure(
                                stage,
                                completed_step,
                                completed_time,
                                observer_count[],
                                phase_record,
                                invariant,
                                exception,
                            ),
                            Dict(
                                "attempted_step" => step,
                                "attempted_time_seconds" => attempted_time,
                            ),
                        ),
                    ),
                )
                failure_written = true
                rethrow()
            end
            completed_step = step
            completed_time = Float64(Runner.seconds(simulation._integrator.t))
            if step in TARGET_STEPS
                after = phase_counters(phase_record)
                after["failure"] = phase_record["failure"]
                before = targets[step]["phase_counters_before"]
                targets[step]["phase_counters_after"] = after
                targets[step]["phase_counter_delta"] =
                    counter_delta(before, after)
                targets[step]["local_phase_succeeded"] =
                    phase_record["failure"] === nothing
                targets[step]["top_layer_endpoint"] =
                    top_state(model, simulation._integrator.u)
            end
            pre_liquid[] = values(simulation._integrator.u.soil.ϑ_l)[top_layer]
            pre_ice[] = values(simulation._integrator.u.soil.θ_i)[top_layer]
            pre_time[] = completed_time
            step % round(Int, 86400 / DT) == 0 && begin
                println(
                    "PRECIPITATION_SIGN_REPLAY_PROGRESS day=",
                    completed_time / 86400,
                )
                flush(stdout)
            end
        end
        stage = "post_loop_validation"
        get(
            ENV,
            "CLIMALAND_PRECIPITATION_SIGN_REPLAY_INJECT_POST_LOOP_FAILURE",
            "0",
        ) == "1" && error("injected corrected replay post-loop failure")
        completed_time == FINAL_TIME ||
            error("corrected replay final time changed")
        observer_count[] == TARGET_STEPS[end] ||
            error("corrected replay observer coverage changed")
        phase_record["failure"] === nothing ||
            error("corrected replay contains phase failure")
        phase_record["completed_step_count"] == TARGET_STEPS[end] ||
            error("corrected replay phase step coverage changed")
        phase_record["layer_solve_count"] == layer_count * TARGET_STEPS[end] ||
            error("corrected replay phase layer coverage changed")
        phase_record["accepted"] = true
        invariant["expected_state_count"] = TARGET_STEPS[end] + 1
        invariant["checked_state_count"] == invariant["expected_state_count"] ||
            error("corrected replay invariant coverage changed")
        invariant["accepted"] = true
        return write_report(
            paths,
            Dict(
                "accepted" => true,
                "completed_step_count" => completed_step,
                "completed_time_seconds" => completed_time,
                "observer_call_count" => observer_count[],
                "no_callback_after_target" => true,
                "target" => [targets[step] for step in TARGET_STEPS],
                "state_invariants" => invariant,
                "local_phase_change" => phase_record,
                "failure" => nothing,
            ),
        )
    catch exception
        if !failure_written
            write_report(
                paths,
                Dict(
                    "accepted" => false,
                    "failure" => rejected_failure(
                        stage,
                        completed_step,
                        completed_time,
                        observer_count[],
                        phase_record,
                        invariant,
                        exception,
                    ),
                ),
            )
        end
        rethrow()
    finally
        !isnothing(setup) &&
            hasproperty(setup, :close!) &&
            Base.invokelatest(setup.close!)
    end
end

function main()
    paths = preflight()
    get(ENV, "CLIMALAND_PRECIPITATION_SIGN_REPLAY_PREFLIGHT_ONLY", "0") ==
    "1" && begin
        println("corrected precipitation-sign replay preflight accepted")
        return
    end
    provider = Runner.load_provider(paths.provider_path)
    Base.invokelatest(run_replay, provider, paths)
    println(REPORT)
end

abspath(PROGRAM_FILE) == abspath(@__FILE__) && main()
