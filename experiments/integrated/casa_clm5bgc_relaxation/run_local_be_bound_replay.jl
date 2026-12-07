#!/usr/bin/env julia

import JSON
import SHA

const ROOT = "/gpfs01/home/yinonmb/git/ClimaLand.jl"
const INPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_native_inputs"
const OUTPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_local_be_bound_replay"
const REPORT = joinpath(OUTPUT, "local_be_bound_replay.json")
const SITE = "temperate_freezethaw"
const TIMESTEP = 225.0
const FORCING_INTERVAL_SECONDS = 1800
const CAPTURED_LAYER = 20
const CAPTURED_LIQUID = 0.07704443782483218
const CAPTURED_ICE = 0.0008163241124606116
const CAPTURED_ENERGY = 2107194.7126961597
const EXPECTED_RESIDUAL_LIQUID = 0.07724496722221375
const EXPECTED_LOWER = -0.0007483243138926426
const EXPECTED_UPPER = -0.00020052939738156306
const EXPECTED_LOWER_RESIDUAL = -0.0007483243138926426
const EXPECTED_UPPER_RESIDUAL = -0.0001735015064185531
const EXPECTED_FORCING_SHA = "08d8c640e224e2734539e23f28273c464e8e88d190c188099a569a744d541f3c"
const EXPECTED_RESTART_BUNDLE_SHA = "6ae017ab1f588938c8419999a9478b245d192e2e78e879376a289be71be2cc50"
const EXPECTED_SITE_RESTART_SHA = "2eca9175808ecb6aa6449da337e98f6a31aac3b50b027e039793b50e58c89ded"
const EXPECTED_PROVIDER_SHA = "b61cd7482a358bca5abfa199dd4fa6aa870cb296e9d5e75cd3eb5aea7a245f99"
const EXPECTED_RUNNER_SHA = "920c402388fc08c55e29ad2ea86f88ce33a0d59508abda803f4bdf0701b056cd"
const EXPECTED_SOLVER_SHA = "c0c9cc91c29739d7b2031fae4e3fba5fc028240f767270d419bc2f6ee8abe03b"
const EXPECTED_CONFIG_SHA = "f5c481633b7de91be2a7b82b192b9a94e3181fb4330928131bfc6e2da5f0ac88"
const EXPECTED_FAILURE_REPORT_SHA = "0577eb263b8e0a2a2a74650f4eede53e9925c20097beb5096dbd79b91706be2c"
const EXPECTED_FAILURE_LOG_SHA = "fb0dea2cc662b5879d7e37fc06339d806574d27ebfd6e18d35bf69851c57d862"
const EXPECTED_PHASE_POLICY = Dict(
    "enabled" => true,
    "method" => "local_conservative_backward_euler",
    "splitting" => "first_order_lie_after_accepted_nonphase_ars111_step",
    "execution" => "cpu_only_scalar_bound_constrained_bisection",
    "phase_source" => "ClimaLand.Soil.phase_change_source",
    "water_policy" => "fixed_water_equivalent_storage",
    "energy_policy" => "fixed_internal_energy",
    "root_solver" => "deterministic_bisection_for_interior_roots",
    "tolerance_policy" => "16eps_scale_aware_transfer_and_residual",
    "iteration_limit_policy" => "twice_floating_point_precision_bits",
    "representability_policy" => "adjacent_finite_opposite_sign_bracket_minimum_residual_endpoint",
    "bound_constraint_policy" => "finite_endpoint_variational_inequality",
    "complementarity_policy" => "exact_bound_equality_and_oriented_nonnegative_multiplier",
)
const EXPECTED_RESIDUAL_ACCEPTANCE = "residual_tolerance_or_adjacent_sign_change_or_finite_endpoint_variational_inequality_certificate"

const RUNNER_PATH = joinpath(
    ROOT,
    "experiments/integrated/casa_clm5bgc_relaxation/native_year_runner.jl",
)
const SOLVER_PATH =
    joinpath(ROOT, "src/standalone/Soil/soil_heat_parameterizations.jl")
const VALIDATOR_PATH = joinpath(
    ROOT,
    "experiments/integrated/casa_clm5bgc_relaxation/validate_local_be_bound_replay.py",
)
const FAILURE_REPORT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_local_be_failure_diagnostic/local_be_failure_diagnostic.json"
const FAILURE_LOG = "/work/yinonmb/climaland-casa-clm5bgc/logs/issue93-local-be-failure-diagnostic.log"

include(RUNNER_PATH)

const Runner = CASACLM5BGCNativeYearRunner
const ClimaLand = Runner.ClimaLand
const Soil = Runner.Soil

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

artifact(path) = Dict("path" => abspath(path), "sha256" => sha256sum(path))

function preflight()
    ispath(OUTPUT) && error("refusing to reuse local-BE bound replay output")
    forcing = joinpath(INPUT, "native_forcing_cycle_manifest.json")
    bundle_path = joinpath(INPUT, "initial_restart/native_restart_bundle.json")
    config_path = joinpath(INPUT, "relaxation_config.held.json")
    sha256sum(forcing) == EXPECTED_FORCING_SHA ||
        error("bound replay forcing manifest changed")
    sha256sum(bundle_path) == EXPECTED_RESTART_BUNDLE_SHA ||
        error("bound replay restart bundle changed")
    sha256sum(config_path) == EXPECTED_CONFIG_SHA ||
        error("bound replay held config changed")
    sha256sum(RUNNER_PATH) == EXPECTED_RUNNER_SHA ||
        error("bound replay native runner changed")
    sha256sum(SOLVER_PATH) == EXPECTED_SOLVER_SHA ||
        error("bound replay phase solver changed")
    sha256sum(FAILURE_REPORT) == EXPECTED_FAILURE_REPORT_SHA ||
        error("source failure diagnostic report changed")
    sha256sum(FAILURE_LOG) == EXPECTED_FAILURE_LOG_SHA ||
        error("source failure diagnostic log changed")

    config = JSON.parsefile(config_path)
    config["production_timestep_selected"] === false ||
        error("production timestep must remain unselected")
    provider_path, provider_sha = Runner.checked_site_provider(forcing)
    provider_sha == EXPECTED_PROVIDER_SHA ||
        error("bound replay forcing/provider receipt changed")
    sha256sum(provider_path) == EXPECTED_PROVIDER_SHA ||
        error("bound replay provider changed")
    bundle, restart_paths = Runner.validate_restart_bundle(
        bundle_path,
        EXPECTED_RESTART_BUNDLE_SHA,
        0,
    )
    bundle["initialization_receipt"]["forcing_manifest_sha256"] ==
    EXPECTED_FORCING_SHA || error("restart/forcing receipt cross-link changed")
    restart = restart_paths[SITE]
    sha256sum(restart) == EXPECTED_SITE_RESTART_SHA ||
        error("bound replay temperate restart changed")
    return (; forcing, bundle_path, config_path, provider_path, restart)
end

function result_record(result)
    return Dict(
        "solver" => String(result.solver),
        "converged" => result.converged,
        "bound_active" => result.bound_active,
        "variational_inequality_limited" =>
            result.variational_inequality_limited,
        "variational_inequality_satisfied" =>
            result.variational_inequality_satisfied,
        "variational_inequality_bound" =>
            String(result.variational_inequality_bound),
        "phase_transfer_liquid_fraction" =>
            result.phase_transfer_liquid_fraction,
        "residual" => result.residual,
        "residual_tolerance" => result.residual_tolerance,
        "signed_complementarity_reaction" =>
            result.signed_complementarity_reaction,
        "absolute_complementarity_reaction" =>
            result.absolute_complementarity_reaction,
        "complementarity_multiplier" => result.complementarity_multiplier,
        "complementarity_slack" => result.complementarity_slack,
        "complementarity_violation" => result.complementarity_violation,
        "complementarity_product" => result.complementarity_product,
    )
end

function validate_phase_record!(record, result, certificate, layer_count)
    record["policy"] == EXPECTED_PHASE_POLICY ||
        error("bound replay phase policy changed")
    record["residual_acceptance_policy"] == EXPECTED_RESIDUAL_ACCEPTANCE ||
        error("bound replay residual acceptance policy changed")
    record["completed_step_count"] == 1 ||
        error("bound replay operator count changed")
    record["layer_solve_count"] == layer_count ||
        error("bound replay layer solve count changed")
    record["variational_inequality_bound_count"] == 1 ||
        error("bound replay variational-inequality count changed")
    record["upper_bound_variational_inequality_count"] == 1 ||
        error("bound replay upper-bound count changed")
    record["lower_bound_variational_inequality_count"] == 0 ||
        error("bound replay lower-bound count changed")

    transfer = abs(result.phase_transfer_liquid_fraction)
    reaction = result.signed_complementarity_reaction
    record["cumulative_absolute_bound_active_phase_transfer_liquid_fraction"] ===
    transfer || error("bound replay cumulative transfer changed")
    record["maximum_absolute_bound_active_phase_transfer_liquid_fraction"] ===
    transfer || error("bound replay maximum transfer changed")
    record["cumulative_signed_complementarity_reaction"] === reaction ||
        error("bound replay cumulative signed reaction changed")
    record["cumulative_absolute_complementarity_reaction"] === abs(reaction) ||
        error("bound replay cumulative reaction changed")
    record["maximum_absolute_complementarity_reaction"] === abs(reaction) ||
        error("bound replay maximum reaction changed")
    record["maximum_variational_inequality_certificate"] == certificate ||
        error("bound replay maximum certificate identity changed")

    total_exceeded = record["residual_tolerance_exceeded_count"]
    representability_exceeded =
        record["certified_representability_residual_tolerance_exceeded_count"]
    variational_exceeded =
        record["certified_variational_inequality_residual_tolerance_exceeded_count"]
    uncertified_exceeded =
        record["uncertified_residual_tolerance_exceeded_count"]
    uncertified_exceeded == 0 ||
        error("bound replay has an uncertified residual exceedance")
    total_exceeded ==
    representability_exceeded + variational_exceeded + uncertified_exceeded ||
        error("bound replay residual-count decomposition changed")
    variational_exceeded == 1 ||
        error("bound replay certified variational residual count changed")
    record["maximum_water_equivalent_error_to_tolerance_ratio"] <= 1 ||
        error("bound replay water conservation exceeds roundoff")
    record["maximum_absolute_internal_energy_error_J_m3"] === 0.0 ||
        error("bound replay internal energy changed")
    record["internal_energy_tolerance_J_m3"] === 0.0 ||
        error("bound replay internal energy tolerance changed")
    record["accepted"] = true
    return nothing
end

function replay_captured_bound(provider, paths)
    setup = provider(Symbol(SITE), paths.forcing, paths.config_path)
    try
        model, _ = Runner.validate_setup(setup, SITE, 1800.0)
        layer_count = length(model.clm5bgc_soil.geometry)
        layer_count == 20 || error("bound replay soil layer count changed")
        Y, restart_time = ClimaLand.read_checkpoint(paths.restart; model)
        Float64(restart_time) == 0.0 ||
            error("bound replay restart time changed")
        liquid = vec(parent(Y.soil.ϑ_l))
        ice = vec(parent(Y.soil.θ_i))
        energy = vec(parent(Y.soil.ρe_int))
        liquid[CAPTURED_LAYER] = CAPTURED_LIQUID
        ice[CAPTURED_LAYER] = CAPTURED_ICE
        energy[CAPTURED_LAYER] = CAPTURED_ENERGY

        parameters = Runner.local_phase_change_parameters(model, CAPTURED_LAYER)
        parameters.θ_r === EXPECTED_RESIDUAL_LIQUID ||
            error("bound replay residual-liquid parameter changed")
        density_ratio = parameters.ρ_i / parameters.ρ_l
        initial_water = CAPTURED_LIQUID + density_ratio * CAPTURED_ICE
        phase_record =
            Runner.new_local_phase_change_record(TIMESTEP, layer_count)
        results = Base.invokelatest(
            Runner.apply_local_phase_change!,
            phase_record,
            model,
            Y,
            TIMESTEP;
            attempted_step = 1,
            attempted_time_seconds = TIMESTEP,
        )
        result = results[CAPTURED_LAYER]
        result.convergence_reason == :upper_bound_variational_inequality ||
            error("captured bound convergence reason changed")
        result.initial_bracket_lower === EXPECTED_LOWER ||
            error("captured lower transfer bound changed")
        result.initial_bracket_upper === EXPECTED_UPPER ||
            error("captured upper transfer bound changed")
        result.initial_lower_residual === EXPECTED_LOWER_RESIDUAL ||
            error("captured lower endpoint residual changed")
        result.initial_upper_residual === EXPECTED_UPPER_RESIDUAL ||
            error("captured upper endpoint residual changed")
        Runner.valid_local_phase_result(result) ||
            error("captured bound result lacks a valid certificate")
        final_liquid = liquid[CAPTURED_LAYER]
        final_ice = ice[CAPTURED_LAYER]
        final_energy = energy[CAPTURED_LAYER]
        final_water = final_liquid + density_ratio * final_ice
        certificate = Runner.local_phase_variational_inequality_certificate(
            result,
            1,
            CAPTURED_LAYER,
        )
        validate_phase_record!(phase_record, result, certificate, layer_count)
        return (;
            density_ratio,
            initial_water,
            final_liquid,
            final_ice,
            final_energy,
            final_water,
            result,
            certificate,
            phase_record,
        )
    finally
        hasproperty(setup, :close!) && Base.invokelatest(setup.close!)
    end
end

function write_report(paths, replay)
    report = Dict(
        "schema" => "climaland-casa-clm5bgc-local-be-bound-replay-v1",
        "accepted" => true,
        "diagnostic_only" => true,
        "site" => SITE,
        "integration_timestep_seconds" => TIMESTEP,
        "forcing_interval_seconds" => FORCING_INTERVAL_SECONDS,
        "operator_call_count" => 1,
        "captured_bottom_up_layer" => CAPTURED_LAYER,
        "captured_top_down_layer" => 20 - CAPTURED_LAYER + 1,
        "initial_state" => Dict(
            "augmented_liquid_fraction" => CAPTURED_LIQUID,
            "ice_fraction" => CAPTURED_ICE,
            "internal_energy_J_m3" => CAPTURED_ENERGY,
            "residual_liquid_fraction" => EXPECTED_RESIDUAL_LIQUID,
            "density_ratio_ice_to_liquid" => replay.density_ratio,
            "water_equivalent_fraction" => replay.initial_water,
        ),
        "final_state" => Dict(
            "augmented_liquid_fraction" => replay.final_liquid,
            "ice_fraction" => replay.final_ice,
            "internal_energy_J_m3" => replay.final_energy,
            "water_equivalent_fraction" => replay.final_water,
        ),
        "result" => result_record(replay.result),
        "certificate" => replay.certificate,
        "water_equivalent_error" =>
            abs(replay.final_water - replay.initial_water),
        "internal_energy_bitwise_unchanged" =>
            replay.final_energy === CAPTURED_ENERGY,
        "local_phase_change" => replay.phase_record,
        "production_timestep_selected" => false,
        "artifact" => Dict(
            "forcing_manifest" => artifact(paths.forcing),
            "restart_bundle" => artifact(paths.bundle_path),
            "site_restart" => artifact(paths.restart),
            "provider" => artifact(paths.provider_path),
            "runner" => artifact(RUNNER_PATH),
            "phase_solver" => artifact(SOLVER_PATH),
            "held_config" => artifact(paths.config_path),
            "source_failure_report" => artifact(FAILURE_REPORT),
            "source_failure_log" => artifact(FAILURE_LOG),
            "harness" => artifact(@__FILE__),
            "validator" => artifact(VALIDATOR_PATH),
        ),
    )
    Runner.write_json(REPORT, report)
    return report
end

function main()
    paths = preflight()
    get(ENV, "CLIMALAND_LOCAL_BE_BOUND_PREFLIGHT_ONLY", "0") == "1" && begin
        println("local-BE captured bound replay preflight accepted")
        return nothing
    end
    provider = Runner.load_provider(paths.provider_path)
    replay = Base.invokelatest(replay_captured_bound, provider, paths)
    write_report(paths, replay)
    println(REPORT)
    return nothing
end

main()
