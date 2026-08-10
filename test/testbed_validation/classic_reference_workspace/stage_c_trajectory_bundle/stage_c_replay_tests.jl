using Test
using Dates
import TOML

@testset "Stage C replay uses the public callback seam" begin
    adapter_path = joinpath(@__DIR__, "stage_c_callback_adapter.jl")
    replay_path = joinpath(@__DIR__, "stage_c_free_replay.jl")
    @test isfile(adapter_path)
    @test isfile(replay_path)
    if isfile(adapter_path) && isfile(replay_path)
        include(adapter_path)
        include(replay_path)
        include(joinpath(@__DIR__, "stage_c_tolerance_contract.jl"))
        @test isdefined(Main, :ClassicStageCCallbackAdapter)
        @test isdefined(Main, :ClassicStageCFreeReplay)
        @test isdefined(Main, :ClassicStageCToleranceContract)
    end
end

@testset "Stage C replay preserves chronology for failure localization" begin
    if isdefined(Main, :ClassicStageCFreeReplay) &&
       isdefined(Main, :ClassicStageCToleranceContract)
        replay_module = Main.ClassicStageCFreeReplay
        tolerance_module = Main.ClassicStageCToleranceContract
        classic = Main.ClassicStageCCallbackAdapter.CLASSIC
        pool_shape = (1, classic.N_CATEGORIES, classic.N_SOIL_LAYERS)
        layer_shape = (1, classic.N_SOIL_LAYERS)
        pool = zeros(Float64, pool_shape)
        layer = zeros(Float64, layer_shape)
        tile = zeros(Float64, 1)
        time_start = DateTime(2001, 1, 1)
        time_end = time_start + Day(1)
        reference_state = Dict(
            "post.litrmass" => copy(pool),
            "post.soilcmas" => copy(pool),
            "intermediate.after_pool_update_moss_litter" => copy(layer),
            "intermediate.after_pool_update_upland_moss_soil_carbon" =>
                copy(layer),
            "intermediate.after_moss_update_biomass" => copy(tile),
            "intermediate.after_pool_update_peat_soil_carbon" => copy(tile),
            "post.peat_depth" => copy(tile),
            "post.delzw" => copy(layer),
            "post.soil_depth" => copy(tile),
        )
        audits = Dict(
            "audit.static_peat_reset_correction" => copy(tile),
            "audit.ltresveg" => copy(pool),
            "audit.scresveg" => copy(pool),
            "audit.peat_soil_respiration" => copy(tile),
            "audit.moss_litter_respired_step" => copy(layer),
            "audit.upland_moss_soil_respiration" => copy(layer),
            "audit.litter_clamp_correction" => copy(pool),
            "audit.soil_clamp_correction" => copy(pool),
        )
        drivers = Dict(
            "initial.delzw" => copy(layer),
            "forcing.moss_npp" => copy(tile),
        )
        replay = (;
            static_data = Dict("static.deltat" => [1.0]),
            initial_state = Dict(
                "pre.litrmass" => copy(pool),
                "pre.soilcmas" => copy(pool),
                "initial.moss_litter" => copy(layer),
                "initial.upland_moss_soil_carbon" => copy(layer),
                "initial.moss_biomass" => copy(tile),
                "initial.peat_soil_carbon" => copy(tile),
                "initial.peat_depth" => copy(tile),
                "initial.soil_depth" => copy(tile),
            ),
            steps = [(;
                index = 1,
                time_start,
                time_end,
                drivers,
                reference_state,
                audit_diagnostics = audits,
            )],
        )
        transition = function (_, _, _, _, _)
            actual_litter = copy(pool)
            actual_litter[1] = 1.0
            return (;
                state = Dict(
                    "post.litrmass" => actual_litter,
                    "post.soilcmas" => copy(pool),
                    "post.moss_litter" => copy(layer),
                    "post.upland_moss_soil_carbon" => copy(layer),
                    "post.moss_biomass" => copy(tile),
                    "post.peat_soil_carbon" => copy(tile),
                    "post.peat_depth" => copy(tile),
                    "post.delzw" => copy(layer),
                    "post.soil_depth" => copy(tile),
                ),
                recurrent_state = Dict(
                    "litrmass" => copy(pool),
                    "soilcmas" => copy(pool),
                    "moss_litter" => copy(layer),
                    "upland_moss_soil_carbon" => copy(layer),
                    "moss_biomass" => copy(tile),
                    "peat_soil_carbon" => copy(tile),
                    "peat_depth" => copy(tile),
                    "soil_depth" => copy(tile),
                ),
                checkpoints = Dict(
                    name => copy(values) for
                    (name, values) in reference_state if
                    startswith(name, "intermediate.")
                ),
                audits = deepcopy(audits),
            )
        end
        report = replay_module.stage_c_free_replay(
            replay,
            transition;
            budget_atol = 2.0,
        )
        tolerances = (;
            state = Dict(name => 0.0 for name in keys(report.max_state_errors)),
            checkpoint = Dict(
                name => 0.0 for name in keys(report.max_checkpoint_errors)
            ),
            flux = Dict(name => 0.0 for name in keys(report.max_flux_errors)),
            sha256 = repeat("a", 64),
        )
        evaluation =
            tolerance_module.evaluate_stage_c_replay(report, tolerances)
        failure = only(evaluation.failure_localization)
        @test failure["field"] == "post.litrmass"
        @test failure["time_start"] == string(time_start)
        @test failure["time_end"] == string(time_end)
    end
end

@testset "Stage C acceptance receipt records the checked contract" begin
    if isdefined(Main, :ClassicStageCFreeReplay)
        writer = Main.ClassicStageCFreeReplay.write_stage_c_replay_receipt
        step = (;
            index = 1,
            state_error = 1.0e-15,
            checkpoint_error = 2.0e-15,
            flux_error = 3.0e-15,
            carbon_closure = 4.0e-15,
            compensated_carbon_closure = 5.0e-15,
            accumulated_drift = 5.0e-15,
            roundoff_bound = 1.0e-12,
            roundoff_ratio = 0.005,
            roundoff_ok = true,
        )
        report = (;
            ok = false,
            steps = [step],
            initialization_count = 1,
            recurrent_state_replacements = 0,
            step_count = 1,
            day_one_state_exact = false,
            day_one_flux_exact = false,
            state_ok = false,
            checkpoint_ok = false,
            flux_ok = false,
            budget_ok = true,
            max_state_error = step.state_error,
            max_checkpoint_error = step.checkpoint_error,
            max_flux_error = step.flux_error,
            max_state_errors = Dict("post.litrmass" => step.state_error),
            max_checkpoint_errors = Dict(
                "intermediate.after_pool_update_litrmass" =>
                    step.checkpoint_error,
            ),
            max_flux_errors = Dict("audit.ltresveg" => step.flux_error),
            max_carbon_closure = step.carbon_closure,
            max_compensated_carbon_closure = step.compensated_carbon_closure,
            naive_accumulated_drift = step.carbon_closure,
            accumulated_drift = step.accumulated_drift,
            drift_term_count = 10,
            drift_term_scale = 1.0,
            drift_roundoff_bound = step.roundoff_bound,
            drift_roundoff_ratio = step.roundoff_ratio,
            roundoff_bound_formula = "up((2u + gamma_(4n+1)^2) * S_upper)",
            roundoff_bound_assumptions = "binary64 test assumptions",
            state_atol = 0.0,
            flux_atol = 0.0,
            budget_atol = 0.0,
        )
        tolerances = (;
            state = Dict("post.litrmass" => 1.0e-14),
            checkpoint = Dict(
                "intermediate.after_pool_update_litrmass" => 2.0e-14,
            ),
            flux = Dict("audit.ltresveg" => 3.0e-14),
            sha256 = repeat("a", 64),
            rationale = "synthetic checked tolerance contract",
            budget_policy = "compensated_roundoff_bound",
        )
        evaluation = (;
            ok = true,
            state_ok = true,
            checkpoint_ok = true,
            flux_ok = true,
            budget_ok = true,
            lifecycle_ok = true,
            failure_localization = Dict{String, Any}[],
            tolerance_contract_sha256 = tolerances.sha256,
        )
        mktempdir() do directory
            path = joinpath(directory, "acceptance.toml")
            writer(
                path,
                report,
                repeat("b", 64),
                repeat("c", 64);
                site = "CA-Mer",
                evaluation,
                tolerances,
            )
            receipt = TOML.parsefile(path)
            @test receipt["status"] == "pass"
            @test receipt["tolerance_contract_sha256"] == tolerances.sha256
            @test receipt["state_tolerances"] == tolerances.state
            @test receipt["checkpoint_tolerances"] == tolerances.checkpoint
            @test receipt["flux_tolerances"] == tolerances.flux
            @test receipt["budget_policy"] == tolerances.budget_policy
            @test receipt["failure_localization"] == Any[]
        end
    end
end

@testset "Stage C real acceptance has a fail-closed entry point" begin
    runner_path = joinpath(@__DIR__, "run_stage_c_acceptance.jl")
    @test isfile(runner_path)
    if isfile(runner_path)
        include(runner_path)
        @test isdefined(Main, :run_stage_c_acceptance)
        @test isdefined(Main, :stage_c_acceptance_main)
        @test isdefined(Main, :stage_c_season_length)
        @test stage_c_acceptance_site(
            Dict("trajectory" => Dict("site" => "CA-Mer")),
        ) == "CA-Mer"
        @test stage_c_season_length((;
            steps = [
                (; time_start = DateTime(2004, 1, 1) + Day(index - 1)) for
                index in 1:366
            ],
        ),) == 366
        @test_throws ArgumentError stage_c_season_length((;
            steps = [
                (; time_start = DateTime(2004, 1, 1) + Day(index - 1)) for
                index in 1:365
            ],
        ),)
    end
end
