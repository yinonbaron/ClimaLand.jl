#!/usr/bin/env julia

import ClimaTimeSteppers as CTS
import JSON
import SHA
using LinearAlgebra

const ROOT = "/gpfs01/home/yinonmb/git/ClimaLand.jl"
const INPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_native_inputs"
const OUTPUT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_local_be_constrained_matrix"
const REPORT = joinpath(OUTPUT, "constrained_local_be_matrix.json")
const SITE = "temperate_freezethaw"
const DAYS = 34
const ENDPOINT_SECONDS = DAYS * 86400
const FORCING_INTERVAL_SECONDS = 1800
const TIMESTEPS = (900.0, 450.0, 225.0)
const DEPTH_WEIGHTED_VI_FAMILIES = (
    "cumulative_signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
    "cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
    "cumulative_signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
    "cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
)
const EXPECTED_FORCING_SHA = "08d8c640e224e2734539e23f28273c464e8e88d190c188099a569a744d541f3c"
const EXPECTED_RESTART_BUNDLE_SHA = "6ae017ab1f588938c8419999a9478b245d192e2e78e879376a289be71be2cc50"
const EXPECTED_SITE_RESTART_SHA = "2eca9175808ecb6aa6449da337e98f6a31aac3b50b027e039793b50e58c89ded"
const EXPECTED_PROVIDER_SHA = "b61cd7482a358bca5abfa199dd4fa6aa870cb296e9d5e75cd3eb5aea7a245f99"
const EXPECTED_RUNNER_SHA = "72be7e124e67b166136a5fcb1f091671d03690ce4bd994d55b024c47ac1cfb95"
const EXPECTED_CONFIG_SHA = "966ae077a8be3eff581b233335df63a163c8479f3e39fe10546a5db6bb5dd2c1"
const EXPECTED_PREDECESSOR_CONFIG_SHA = "f5c481633b7de91be2a7b82b192b9a94e3181fb4330928131bfc6e2da5f0ac88"
const EXPECTED_ANNUAL_REPORT_SHA = "3994e5280e0dcca3fb8fbc9c3735afc6cf203a14d79a24af24deef1c9c7870cb"
const EXPECTED_SOLVER_SHA = "c0c9cc91c29739d7b2031fae4e3fba5fc028240f767270d419bc2f6ee8abe03b"
const EXPECTED_PRIOR_MATRIX_REPORT_SHA = "10f4cd62e10d2698512ffae71bb73afaedc9d446a6d6469490cf80db88840b68"
const EXPECTED_PRIOR_MATRIX_LOG_SHA = "65ff9d3083add0dec9fb1b3f91686de83b8e98c3b31f72b704b95d4b62c8a437"
const EXPECTED_PRIOR_HARNESS_SHA = "75755355452665d6c637dfb853bfa62fe575506d9a432265a654e64e0b122b72"
const EXPECTED_PRIOR_VALIDATOR_SHA = "ff14984eb49f44db9b351324d547e87c9185627d5245813931af472dcd2bdc2f"
const EXPECTED_FAILURE_REPORT_SHA = "0577eb263b8e0a2a2a74650f4eede53e9925c20097beb5096dbd79b91706be2c"
const EXPECTED_FAILURE_LOG_SHA = "fb0dea2cc662b5879d7e37fc06339d806574d27ebfd6e18d35bf69851c57d862"
const EXPECTED_REPLAY_REPORT_SHA = "92a2a9e9d0426cb19114b2dc5c5ba99eea658172c70c55cb747342b6d4c18487"
const EXPECTED_REPLAY_LOG_SHA = "b02818e35867deaa797743c00357596df8160b1ce2030dcff3a8faa1a7ea1923"
const EXPECTED_VALIDATOR_SHA = "1fc6a1a545363535296161f7649d1d4256880d16c31a48ba497dbeadf59337b0"
const EXPECTED_CONFIG_STAGER_SHA = "4c3b804bd7b7ac16e0978392749f0543767cb5ebc5417a9452bdfe9e817971b1"
const EXPECTED_WORKFLOW_SHA = "ffcf4f632409eb952e2f3343d8ee00ba6f6125c8903a45ba4b0afcbb7fb08306"
const BOUNDED_EXPERIMENT_SCOPE = Dict(
    "experiment" => "bounded_local_be_matrix",
    "site" => SITE,
    "day_count" => DAYS,
    "integration_timestep_seconds" => collect(TIMESTEPS),
    "serialized" => true,
    "production_timestep_selected" => false,
    "annual_run_enabled" => false,
    "multisite_run_enabled" => false,
    "production_run_enabled" => false,
)

const RUNNER_PATH = joinpath(
    ROOT,
    "experiments/integrated/casa_clm5bgc_relaxation/native_year_runner.jl",
)
const VALIDATOR_PATH = joinpath(
    ROOT,
    "experiments/integrated/casa_clm5bgc_relaxation/validate_constrained_local_be_matrix.py",
)
const SOLVER_PATH =
    joinpath(ROOT, "src/standalone/Soil/soil_heat_parameterizations.jl")
const PRIOR_CONFIG = joinpath(INPUT, "relaxation_config.held.json")
const PRIOR_MATRIX_REPORT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_local_be_matrix/local_be_matrix.json"
const PRIOR_MATRIX_LOG = "/work/yinonmb/climaland-casa-clm5bgc/logs/issue93-local-be-matrix.log"
const PRIOR_HARNESS = joinpath(@__DIR__, "run_local_be_matrix.jl")
const PRIOR_VALIDATOR = joinpath(@__DIR__, "validate_local_be_matrix.py")
const FAILURE_REPORT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_local_be_failure_diagnostic/local_be_failure_diagnostic.json"
const FAILURE_LOG = "/work/yinonmb/climaland-casa-clm5bgc/logs/issue93-local-be-failure-diagnostic.log"
const REPLAY_REPORT = "/work/yinonmb/climaland-casa-clm5bgc/issue93_local_be_bound_replay/local_be_bound_replay.json"
const REPLAY_LOG = "/work/yinonmb/climaland-casa-clm5bgc/logs/issue93-local-be-bound-replay.log"
const CONFIG_STAGER_PATH =
    joinpath(@__DIR__, "stage_constrained_matrix_config.py")
const WORKFLOW_PATH = joinpath(@__DIR__, "workflow.py")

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
    config_path = joinpath(INPUT, "relaxation_config.constrained-held.json")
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
    config["bounded_experiment_scope"] == BOUNDED_EXPERIMENT_SCOPE ||
        error("bounded experiment scope changed")
    config["predecessor_held_config"] == artifact(PRIOR_CONFIG) ||
        error("constrained/predecessor config receipt changed")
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
    for (path, expected_sha, label) in (
        (SOLVER_PATH, EXPECTED_SOLVER_SHA, "phase solver"),
        (PRIOR_CONFIG, EXPECTED_PREDECESSOR_CONFIG_SHA, "predecessor config"),
        (
            PRIOR_MATRIX_REPORT,
            EXPECTED_PRIOR_MATRIX_REPORT_SHA,
            "prior matrix report",
        ),
        (PRIOR_MATRIX_LOG, EXPECTED_PRIOR_MATRIX_LOG_SHA, "prior matrix log"),
        (PRIOR_HARNESS, EXPECTED_PRIOR_HARNESS_SHA, "prior matrix harness"),
        (
            PRIOR_VALIDATOR,
            EXPECTED_PRIOR_VALIDATOR_SHA,
            "prior matrix validator",
        ),
        (
            FAILURE_REPORT,
            EXPECTED_FAILURE_REPORT_SHA,
            "failure diagnostic report",
        ),
        (FAILURE_LOG, EXPECTED_FAILURE_LOG_SHA, "failure diagnostic log"),
        (REPLAY_REPORT, EXPECTED_REPLAY_REPORT_SHA, "bound replay report"),
        (REPLAY_LOG, EXPECTED_REPLAY_LOG_SHA, "bound replay log"),
        (
            VALIDATOR_PATH,
            EXPECTED_VALIDATOR_SHA,
            "constrained matrix validator",
        ),
        (
            CONFIG_STAGER_PATH,
            EXPECTED_CONFIG_STAGER_SHA,
            "constrained config stager",
        ),
        (WORKFLOW_PATH, EXPECTED_WORKFLOW_SHA, "workflow policy validator"),
    )
        sha256sum(path) == expected_sha || error("$label changed")
    end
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
        archive_sources = (
            PRIOR_CONFIG,
            PRIOR_MATRIX_REPORT,
            PRIOR_MATRIX_LOG,
            PRIOR_HARNESS,
            PRIOR_VALIDATOR,
            FAILURE_REPORT,
            FAILURE_LOG,
            REPLAY_REPORT,
            REPLAY_LOG,
        ),
    )
end

function validate_phase_record!(record, steps, layer_count, dt)
    record["completed_step_count"] == steps ||
        error("local phase step coverage changed")
    record["layer_solve_count"] == steps * layer_count ||
        error("local phase layer solve coverage changed")
    record["last_callback_timestep_seconds"] == dt ||
        error("local phase callback timestep changed")
    representability_count = record["representability_limited_count"]
    record["representability_certificate_checked_count"] ==
    representability_count ||
        error("local phase representability certificate coverage changed")
    record["representability_certificate_invalid_count"] == 0 ||
        error("local phase representability certificate is invalid")
    variational_count = record["variational_inequality_bound_count"]
    record["upper_bound_variational_inequality_count"] +
    record["lower_bound_variational_inequality_count"] == variational_count ||
        error("local phase variational bound count changed")
    record["bound_active_count"] >= variational_count ||
        error("local phase bound-active count is smaller than the variational count")
    exceeded_count = record["residual_tolerance_exceeded_count"]
    representability_exceeded =
        record["certified_representability_residual_tolerance_exceeded_count"]
    variational_exceeded =
        record["certified_variational_inequality_residual_tolerance_exceeded_count"]
    uncertified_exceeded =
        record["uncertified_residual_tolerance_exceeded_count"]
    uncertified_exceeded == 0 ||
        error("local phase has an uncertified residual exceedance")
    exceeded_count ==
    representability_exceeded + variational_exceeded + uncertified_exceeded ||
        error("local phase residual decomposition changed")
    representability_exceeded <= representability_count ||
        error("local phase representability residual count changed")
    variational_exceeded <= variational_count ||
        error("local phase variational residual count changed")
    isnothing(record["maximum_representability_certificate"]) ==
    iszero(representability_count) ||
        error("local phase representability certificate presence changed")
    raw_certificate = record["maximum_variational_inequality_certificate"]
    weighted_certificate =
        record["maximum_depth_weighted_variational_inequality_certificate"]
    isnothing(raw_certificate) == iszero(variational_count) ||
        error("local phase raw variational certificate presence changed")
    isnothing(weighted_certificate) == iszero(variational_count) ||
        error("local phase weighted variational certificate presence changed")

    nonnegative_diagnostics = (
        "maximum_absolute_residual",
        "maximum_residual_tolerance",
        "maximum_residual_to_tolerance_ratio",
        "maximum_absolute_water_equivalent_error",
        "maximum_water_equivalent_tolerance",
        "maximum_water_equivalent_error_to_tolerance_ratio",
        "maximum_absolute_internal_energy_error_J_m3",
        "cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
        "maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
        "cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
        "maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
    )
    all(
        isfinite(record[name]) && record[name] >= 0 for
        name in nonnegative_diagnostics
    ) || error("local phase diagnostic is invalid")
    record["maximum_water_equivalent_error_to_tolerance_ratio"] <= 1 ||
        error("local phase water conservation ratio changed")
    record["maximum_absolute_water_equivalent_error"] <=
    record["maximum_water_equivalent_tolerance"] ||
        error("local phase water conservation tolerance changed")
    record["internal_energy_tolerance_J_m3"] == 0.0 ||
        error("local phase internal energy tolerance changed")
    record["maximum_absolute_internal_energy_error_J_m3"] == 0.0 ||
        error("local phase internal energy changed")

    signed_transfer =
        record["cumulative_signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"]
    signed_reaction =
        record["cumulative_signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"]
    all(isfinite, (signed_transfer, signed_reaction)) ||
        error("local phase signed depth-weighted diagnostic is invalid")
    abs(signed_transfer) <=
    record["cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] ||
        error("local phase depth-weighted transfer aggregate changed")
    abs(signed_reaction) <=
    record["cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] ||
        error("local phase depth-weighted reaction aggregate changed")
    record["maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] <=
    record["cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] ||
        error("local phase maximum depth-weighted transfer changed")
    record["maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] <=
    record["cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] ||
        error("local phase maximum depth-weighted reaction changed")
    if iszero(variational_count)
        all(
            iszero,
            (
                signed_transfer,
                signed_reaction,
                record["cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"],
                record["maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"],
                record["cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"],
                record["maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"],
            ),
        ) || error("local phase zero-event depth-weighted evidence changed")
    else
        raw_certificate["absolute_complementarity_reaction"] ==
        record["maximum_absolute_complementarity_reaction"] ||
            error("local phase raw variational maximum changed")
        weighted_certificate["absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] ==
        record["maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] ||
            error("local phase weighted variational maximum changed")
        density = weighted_certificate["liquid_water_density_kg_m3"]
        thickness = weighted_certificate["layer_thickness_m"]
        all(isfinite, (density, thickness)) && density > 0 && thickness > 0 ||
            error("local phase weighted certificate scale changed")
        scale = density * thickness
        weighted_certificate["signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] ==
        scale * weighted_certificate["phase_transfer_liquid_fraction"] ||
            error("local phase weighted transfer formula changed")
        weighted_certificate["signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] ==
        scale * weighted_certificate["residual"] ||
            error("local phase weighted reaction formula changed")
    end
    record["accepted"] = true
    return nothing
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
            validate_phase_record!(phase_record, steps, layer_count, dt)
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
    norms = Dict(
        name =>
            norm_record(coarse["endpoint"][name], fine["endpoint"][name])
        for name in (
            "stock_kgC_m2",
            "cumulative_flux_kgC_m2",
            "temperature_K",
            "augmented_liquid_fraction",
            "ice_fraction",
        )
    )
    for name in DEPTH_WEIGHTED_VI_FAMILIES
        norms[name] = norm_record(
            [coarse["local_phase_change"][name]],
            [fine["local_phase_change"][name]],
        )
    end
    return Dict(
        "coarse_timestep_seconds" => coarse["integration_timestep_seconds"],
        "fine_timestep_seconds" => fine["integration_timestep_seconds"],
        "norm" => norms,
    )
end

function refinement_record(coarse_error, fine_error)
    all(isfinite, (coarse_error, fine_error)) ||
        error("refinement error is not finite")
    coarse_error >= 0 && fine_error >= 0 ||
        error("refinement error is negative")
    if iszero(coarse_error) && iszero(fine_error)
        status = "exact_agreement"
        passes = true
        ratio = nothing
    elseif coarse_error > 0 && iszero(fine_error)
        status = "refined_to_exact"
        passes = true
        ratio = nothing
    else
        passes = fine_error < coarse_error
        status = passes ? "decreasing" : "nondecreasing"
        ratio = coarse_error / fine_error
    end
    return Dict(
        "coarse_absolute_error" => coarse_error,
        "fine_absolute_error" => fine_error,
        "status" => status,
        "passes" => passes,
        "ratio" => ratio,
    )
end

function archive_prior_evidence(paths)
    archive_root = joinpath(OUTPUT, "archived_prior_evidence")
    mkpath(archive_root)
    archived = Dict{String, Any}()
    for source in paths.archive_sources
        destination = joinpath(archive_root, basename(source))
        ispath(destination) &&
            error("refusing to reuse archived prior evidence")
        cp(source, destination)
        sha256sum(destination) == sha256sum(source) ||
            error("archived prior evidence checksum changed")
        archived[basename(source)] = artifact(destination)
    end
    return archived
end

function write_report(paths, results, archived_prior_evidence)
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
            name => refinement_record(
                comparisons[1]["norm"][name]["absolute_l2"],
                comparisons[2]["norm"][name]["absolute_l2"],
            ) for name in keys(comparisons[1]["norm"])
        ) : Dict{String, Any}()
    all_family_l2_decrease =
        all_levels_complete &&
        all(value["passes"] for value in values(reduction))
    report = Dict(
        "schema" => "climaland-casa-clm5bgc-constrained-local-be-matrix-v2",
        "accepted" => all_levels_complete && all_family_l2_decrease,
        "site" => SITE,
        "day_count" => DAYS,
        "forcing_interval_seconds" => FORCING_INTERVAL_SECONDS,
        "integration_timestep_seconds" => collect(TIMESTEPS),
        "bounded_experiment_scope" => BOUNDED_EXPERIMENT_SCOPE,
        "serialized_execution" => true,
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
            "phase_solver" => artifact(SOLVER_PATH),
            "config_stager" => artifact(CONFIG_STAGER_PATH),
            "workflow_policy_validator" => artifact(WORKFLOW_PATH),
            "held_config" => artifact(paths.config_path),
            "predecessor_held_config" => artifact(PRIOR_CONFIG),
            "accepted_annual_report" => artifact(paths.annual_report),
            "harness" => artifact(@__FILE__),
            "validator" => artifact(VALIDATOR_PATH),
        ),
        "archived_prior_evidence" => archived_prior_evidence,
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
    archived_prior_evidence = archive_prior_evidence(paths)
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
    report = write_report(paths, results, archived_prior_evidence)
    println(REPORT)
    report["accepted"] ||
        error("local-BE matrix failed closed; structured evidence: $REPORT")
    return nothing
end

main()
