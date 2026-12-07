using Test

include("run_precipitation_sign_extension.jl")

@testset "112.5 s extension design contract" begin
    @test TIMESTEP_SECONDS == 112.5
    @test REQUESTED_STEPS == 26112
    @test ENDPOINT_SECONDS == 2_937_600
    @test PRODUCTION_TIMESTEP_SELECTED === false
    @test ANNUAL_RUN_ENABLED === false
    @test MULTISITE_RUN_ENABLED === false
    @test PRODUCTION_RUN_ENABLED === false

    mktempdir() do directory
        policy = joinpath(directory, "asymptotic-policy.json")
        budget = joinpath(directory, "accuracy-budget.json")
        write(policy, "{}\n")
        write(budget, "{}\n")
        sources = wrapper_source_paths(policy, budget)
        @test policy in sources
        @test budget in sources
        @test ACCEPTED_MATRIX_REPORT in sources
        @test VALIDATOR_PATH in sources
        @test RUNNER_PATH in sources
        @test SOLVER_PATH in sources
        @test WORKFLOW_PATH in sources
    end

    @test_throws ErrorException wrapper_source_paths(nothing, nothing)
    @test_throws ErrorException wrapper_source_paths("missing.json", "missing.json")
end
