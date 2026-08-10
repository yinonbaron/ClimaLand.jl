module StageCRealCampaignTests

using Test

include("run_real_campaign.jl")

function stage_c_git(args...)
    return readchomp(Cmd(["git", String.(args)...]))
end

function stage_c_git_fixture(root)
    repository = joinpath(root, "repository")
    mkpath(repository)
    stage_c_git("-C", repository, "init", "--quiet")
    stage_c_git("-C", repository, "config", "user.email", "test@example.com")
    stage_c_git("-C", repository, "config", "user.name", "Stage C Test")
    tracked = joinpath(repository, "tracked.txt")
    write(tracked, "first\n")
    stage_c_git("-C", repository, "add", "tracked.txt")
    stage_c_git("-C", repository, "commit", "--quiet", "-m", "first")
    first = stage_c_git("-C", repository, "rev-parse", "HEAD")
    write(tracked, "second\n")
    stage_c_git("-C", repository, "commit", "--quiet", "-am", "second")
    head = stage_c_git("-C", repository, "rev-parse", "HEAD")
    return (; repository, tracked, first, head)
end

@testset "Stage C campaign CLI is isolated and fail closed" begin
    @test isdefined(Main.StageCRealCampaignTests, :stage_c_campaign_main)
    @test_throws ErrorException stage_c_campaign_main(String[])
    @test_throws ArgumentError stage_c_required_string(Dict(), "plan_path")
    @test Main.ClassicSiteExecution.stage_c_execution_contract().contract_version ==
          "stage_c_v1"
end

@testset "Stage C producer checkout is exact and completely clean" begin
    mktempdir() do root
        fixture = stage_c_git_fixture(root)
        config = Dict(
            "repository_root" => fixture.repository,
            "repository_commit" => fixture.head,
        )
        @test stage_c_verify_producer_checkout(config) == fixture.head

        stale = copy(config)
        stale["repository_commit"] = fixture.first
        @test_throws ArgumentError stage_c_verify_producer_checkout(stale)

        write(fixture.tracked, "dirty tracked\n")
        @test_throws ArgumentError stage_c_verify_producer_checkout(config)
        stage_c_git("-C", fixture.repository, "restore", "tracked.txt")

        write(
            joinpath(fixture.repository, "untracked.txt"),
            "dirty untracked\n",
        )
        @test_throws ArgumentError stage_c_verify_producer_checkout(config)
    end
end

end
