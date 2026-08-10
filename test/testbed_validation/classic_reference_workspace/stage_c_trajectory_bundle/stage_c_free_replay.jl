module ClassicStageCFreeReplay

using Main.ClassicStageCCallbackAdapter
import TOML

export stage_c_free_replay, write_stage_c_replay_receipt

const Adapter = ClassicStageCCallbackAdapter
include(joinpath(@__DIR__, "..", "trajectory_bundle", "compensated_drift.jl"))

array_error(actual, expected) = maximum(abs.(actual .- expected); init = 0.0)

function expected_state(step)
    reference = step.reference_state
    audit = step.audit_diagnostics
    return Dict(
        "post.litrmass" => reference["post.litrmass"],
        "post.soilcmas" => reference["post.soilcmas"],
        "post.moss_litter" =>
            reference["intermediate.after_pool_update_moss_litter"],
        "post.upland_moss_soil_carbon" =>
            reference["intermediate.after_pool_update_upland_moss_soil_carbon"],
        "post.moss_biomass" =>
            reference["intermediate.after_moss_update_biomass"],
        "post.peat_soil_carbon" =>
            reference["intermediate.after_pool_update_peat_soil_carbon"] .+
            audit["audit.static_peat_reset_correction"],
        "post.peat_depth" => reference["post.peat_depth"],
        "post.delzw" => reference["post.delzw"],
        "post.soil_depth" => reference["post.soil_depth"],
    )
end

function carbon_stock(state)
    return sum(state["litrmass"]) +
           sum(state["soilcmas"]) +
           sum(state["moss_litter"]) +
           sum(state["upland_moss_soil_carbon"]) +
           sum(state["moss_biomass"]) +
           sum(state["peat_soil_carbon"])
end

function result_carbon_stock(state)
    return sum(state["post.litrmass"]) +
           sum(state["post.soilcmas"]) +
           sum(state["post.moss_litter"]) +
           sum(state["post.upland_moss_soil_carbon"]) +
           sum(state["post.moss_biomass"]) +
           sum(state["post.peat_soil_carbon"])
end

function external_carbon(drivers, audits)
    transfers = sum(
        sum(values) for (name, values) in drivers if
        occursin("_delta_litter", name) || occursin("_delta_soil", name);
        init = 0.0,
    )
    return transfers +
           sum(drivers["forcing.moss_npp"]) +
           sum(audits["audit.static_peat_reset_correction"])
end

function process_carbon_loss(audits, static)
    conversion = only(static["static.deltat"]) / 963.62
    return conversion * (
               sum(audits["audit.ltresveg"]) +
               sum(audits["audit.scresveg"]) +
               sum(audits["audit.peat_soil_respiration"])
           ) +
           sum(audits["audit.moss_litter_respired_step"]) +
           sum(audits["audit.upland_moss_soil_respiration"])
end

function clamp_correction(audits)
    return sum(audits["audit.litter_clamp_correction"]) +
           sum(audits["audit.soil_clamp_correction"])
end

function add_stage_c_ledger!(seasonal, recurrent, result, drivers, static)
    daily = NeumaierAccumulator()
    for name in (
        "post.litrmass",
        "post.soilcmas",
        "post.moss_litter",
        "post.upland_moss_soil_carbon",
        "post.moss_biomass",
        "post.peat_soil_carbon",
    )
        for value in result.state[name]
            add_to_ledgers!(daily, seasonal, value)
        end
    end
    for name in (
        "litrmass",
        "soilcmas",
        "moss_litter",
        "upland_moss_soil_carbon",
        "moss_biomass",
        "peat_soil_carbon",
    )
        for value in recurrent[name]
            add_to_ledgers!(daily, seasonal, -value)
        end
    end
    for (name, values) in drivers
        if occursin("_delta_litter", name) || occursin("_delta_soil", name)
            for value in values
                add_to_ledgers!(daily, seasonal, -value)
            end
        end
    end
    for value in drivers["forcing.moss_npp"]
        add_to_ledgers!(daily, seasonal, -value)
    end
    for value in result.audits["audit.static_peat_reset_correction"]
        add_to_ledgers!(daily, seasonal, -value)
    end
    conversion = only(static["static.deltat"]) / 963.62
    for name in
        ("audit.ltresveg", "audit.scresveg", "audit.peat_soil_respiration")
        for value in result.audits[name]
            add_to_ledgers!(daily, seasonal, value * conversion)
        end
    end
    for name in (
        "audit.moss_litter_respired_step",
        "audit.upland_moss_soil_respiration",
    )
        for value in result.audits[name]
            add_to_ledgers!(daily, seasonal, value)
        end
    end
    for name in ("audit.litter_clamp_correction", "audit.soil_clamp_correction")
        for value in result.audits[name]
            add_to_ledgers!(daily, seasonal, -value)
        end
    end
    return (;
        residual = neumaier_value(daily),
        term_count = daily.term_count,
        term_scale = daily.term_scale,
    )
end

function checkpoint_errors(result, step)
    return Dict(
        name => array_error(result.checkpoints[name], expected) for
        (name, expected) in step.reference_state if
        startswith(name, "intermediate.")
    )
end

"""
    stage_c_free_replay(replay, transition; state_atol, flux_atol, budget_atol)

Advance one initialized Stage C callback across a portable trajectory and
compare all nine state fields, eight checkpoints, 25 diagnostics, and the
complete-carbon ledger without replacing recurrent state.
"""
function stage_c_free_replay(
    replay,
    transition;
    state_atol = 0.0,
    flux_atol = 0.0,
    budget_atol = 0.0,
)
    initial = Adapter.initial_state(replay)
    recurrent = Adapter.recurrent_state(initial)
    reports = NamedTuple[]
    max_state_errors = Dict{String, Float64}()
    max_flux_errors = Dict{String, Float64}()
    max_checkpoint_errors = Dict{String, Float64}()
    naive_accumulated_drift = 0.0
    drift_ledger = NeumaierAccumulator()
    for step in replay.steps
        pre_recurrent =
            Dict(name => copy(values) for (name, values) in recurrent)
        stock_before = carbon_stock(pre_recurrent)
        result = transition(
            pre_recurrent,
            replay.static_data,
            step.drivers,
            step.time_start,
            step.time_end,
        )
        expected = expected_state(step)
        state_errors = Dict(
            name => array_error(result.state[name], values) for
            (name, values) in expected
        )
        flux_errors = Dict(
            name => array_error(result.audits[name], values) for
            (name, values) in step.audit_diagnostics
        )
        intermediate_errors = checkpoint_errors(result, step)
        state_error = maximum(values(state_errors); init = 0.0)
        flux_error = maximum(values(flux_errors); init = 0.0)
        checkpoint_error = maximum(values(intermediate_errors); init = 0.0)
        closure =
            result_carbon_stock(result.state) - stock_before -
            external_carbon(step.drivers, result.audits) +
            process_carbon_loss(result.audits, replay.static_data) -
            clamp_correction(result.audits)
        naive_accumulated_drift += closure
        daily_ledger = add_stage_c_ledger!(
            drift_ledger,
            pre_recurrent,
            result,
            step.drivers,
            replay.static_data,
        )
        daily_roundoff = compensated_roundoff_evidence(
            daily_ledger.term_count,
            daily_ledger.term_scale,
        )
        compensated_closure = daily_ledger.residual
        accumulated_drift = neumaier_value(drift_ledger)
        for (name, error) in state_errors
            max_state_errors[name] =
                max(get(max_state_errors, name, 0.0), error)
        end
        for (name, error) in flux_errors
            max_flux_errors[name] = max(get(max_flux_errors, name, 0.0), error)
        end
        for (name, error) in intermediate_errors
            max_checkpoint_errors[name] =
                max(get(max_checkpoint_errors, name, 0.0), error)
        end
        push!(
            reports,
            (;
                index = step.index,
                time_start = step.time_start,
                time_end = step.time_end,
                state_error,
                flux_error,
                checkpoint_error,
                state_errors,
                flux_errors,
                checkpoint_errors = intermediate_errors,
                carbon_closure = closure,
                compensated_carbon_closure = compensated_closure,
                accumulated_drift,
                roundoff_term_count = daily_ledger.term_count,
                roundoff_term_scale = daily_roundoff.raw_scale,
                roundoff_bound = daily_roundoff.bound,
                roundoff_ratio = roundoff_ratio(
                    compensated_closure,
                    daily_roundoff.bound,
                ),
                roundoff_ok = within_compensated_roundoff_bound(
                    compensated_closure,
                    daily_ledger.term_count,
                    daily_ledger.term_scale,
                    budget_atol,
                ),
            ),
        )
        recurrent = result.recurrent_state
    end
    max_state_error = maximum(values(max_state_errors); init = 0.0)
    max_flux_error = maximum(values(max_flux_errors); init = 0.0)
    max_checkpoint_error = maximum(values(max_checkpoint_errors); init = 0.0)
    max_carbon_closure =
        maximum((abs(report.carbon_closure) for report in reports); init = 0.0)
    max_compensated_carbon_closure = maximum(
        (abs(report.compensated_carbon_closure) for report in reports);
        init = 0.0,
    )
    accumulated_drift = neumaier_value(drift_ledger)
    seasonal_roundoff = compensated_roundoff_evidence(
        drift_ledger.term_count,
        drift_ledger.term_scale,
    )
    state_ok = max_state_error <= state_atol
    flux_ok = max_flux_error <= flux_atol
    checkpoint_ok = max_checkpoint_error <= state_atol
    budget_ok =
        all(report.roundoff_ok for report in reports) &&
        within_compensated_roundoff_bound(
            accumulated_drift,
            drift_ledger.term_count,
            drift_ledger.term_scale,
            budget_atol,
        )
    return (;
        ok = state_ok && flux_ok && checkpoint_ok && budget_ok,
        initialization_count = 1,
        recurrent_state_replacements = 0,
        step_count = length(reports),
        steps = reports,
        day_one_state_exact = first(reports).state_error == 0.0,
        day_one_flux_exact = first(reports).flux_error == 0.0,
        state_ok,
        flux_ok,
        checkpoint_ok,
        budget_ok,
        max_state_error,
        max_flux_error,
        max_checkpoint_error,
        max_state_errors,
        max_flux_errors,
        max_checkpoint_errors,
        max_carbon_closure,
        max_compensated_carbon_closure,
        naive_accumulated_drift,
        accumulated_drift,
        drift_term_count = drift_ledger.term_count,
        drift_term_scale = seasonal_roundoff.raw_scale,
        drift_roundoff_bound = seasonal_roundoff.bound,
        drift_roundoff_ratio = roundoff_ratio(
            accumulated_drift,
            seasonal_roundoff.bound,
        ),
        roundoff_bound_formula = COMPENSATED_ROUNDOFF_BOUND_FORMULA,
        roundoff_bound_assumptions = COMPENSATED_ROUNDOFF_BOUND_ASSUMPTIONS,
        state_atol,
        flux_atol,
        budget_atol,
    )
end

function write_stage_c_replay_receipt(
    path,
    report,
    bundle_manifest_sha256,
    trajectory_schema_sha256;
    site,
    measurement = false,
    evaluation = nothing,
    tolerances = nothing,
)
    ispath(path) &&
        throw(ArgumentError("Stage C replay receipt already exists"))
    isnothing(evaluation) == isnothing(tolerances) || throw(
        ArgumentError(
            "Stage C acceptance evaluation and tolerances must be provided together",
        ),
    )
    measurement &&
        !isnothing(evaluation) &&
        throw(
            ArgumentError(
                "measurement receipts must not claim checked acceptance",
            ),
        )
    accepted = isnothing(evaluation) ? report : evaluation
    steps = [
        Dict(
            "index" => step.index,
            "state_error" => step.state_error,
            "checkpoint_error" => step.checkpoint_error,
            "flux_error" => step.flux_error,
            "carbon_closure" => step.carbon_closure,
            "compensated_carbon_closure" => step.compensated_carbon_closure,
            "accumulated_drift" => step.accumulated_drift,
            "roundoff_bound" => step.roundoff_bound,
            "roundoff_ratio" => step.roundoff_ratio,
            "roundoff_ok" => step.roundoff_ok,
        ) for step in report.steps
    ]
    table = Dict(
        "schema_version" => 1,
        "contract_version" => "stage_c_v1",
        "site" => site,
        "status" =>
            measurement ? "measurement_complete" :
            accepted.ok ? "pass" : "fail",
        "measurement_only" => measurement,
        "bundle_manifest_sha256" => bundle_manifest_sha256,
        "trajectory_schema_sha256" => trajectory_schema_sha256,
        "initialization_count" => report.initialization_count,
        "recurrent_state_replacements" =>
            report.recurrent_state_replacements,
        "step_count" => report.step_count,
        "day_one_state_exact" => report.day_one_state_exact,
        "day_one_flux_exact" => report.day_one_flux_exact,
        "state_ok" => accepted.state_ok,
        "checkpoint_ok" => accepted.checkpoint_ok,
        "flux_ok" => accepted.flux_ok,
        "budget_ok" => accepted.budget_ok,
        "max_state_error" => report.max_state_error,
        "max_checkpoint_error" => report.max_checkpoint_error,
        "max_flux_error" => report.max_flux_error,
        "max_state_errors" => report.max_state_errors,
        "max_checkpoint_errors" => report.max_checkpoint_errors,
        "max_flux_errors" => report.max_flux_errors,
        "max_naive_carbon_closure" => report.max_carbon_closure,
        "max_compensated_carbon_closure" =>
            report.max_compensated_carbon_closure,
        "naive_accumulated_drift" => report.naive_accumulated_drift,
        "accumulated_drift" => report.accumulated_drift,
        "drift_term_count" => report.drift_term_count,
        "drift_term_scale" => report.drift_term_scale,
        "drift_roundoff_bound" => report.drift_roundoff_bound,
        "drift_roundoff_ratio" => report.drift_roundoff_ratio,
        "roundoff_bound_formula" => report.roundoff_bound_formula,
        "roundoff_bound_assumptions" => report.roundoff_bound_assumptions,
        "state_atol" => report.state_atol,
        "flux_atol" => report.flux_atol,
        "budget_atol" => report.budget_atol,
        "step" => steps,
    )
    if !isnothing(evaluation)
        merge!(
            table,
            Dict(
                "lifecycle_ok" => evaluation.lifecycle_ok,
                "tolerance_contract_sha256" => tolerances.sha256,
                "tolerance_rationale" => tolerances.rationale,
                "state_tolerances" => tolerances.state,
                "checkpoint_tolerances" => tolerances.checkpoint,
                "flux_tolerances" => tolerances.flux,
                "budget_policy" => tolerances.budget_policy,
                "failure_localization" => evaluation.failure_localization,
            ),
        )
    end
    mkpath(dirname(path))
    open(path, "w") do io
        TOML.print(io, table; sorted = true)
    end
    return path
end

end
