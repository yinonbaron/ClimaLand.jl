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
        @test isdefined(Main, :ClassicStageCCallbackAdapter)
        @test isdefined(Main, :ClassicStageCFreeReplay)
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
