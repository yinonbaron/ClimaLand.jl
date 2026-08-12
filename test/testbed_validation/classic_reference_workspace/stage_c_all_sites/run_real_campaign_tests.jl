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

function stage_c_write_toml(path, table)
    open(path, "w") do io
        TOML.print(io, table; sorted = true)
    end
    return path
end

function stage_c_policy_preflight_fixture(root)
    fixture = stage_c_git_fixture(root)
    policy_path = joinpath(fixture.repository, "site_policy_inventory.toml")
    cp(joinpath(ALL_SITES_DIRECTORY, "site_policy_inventory.toml"), policy_path)
    stage_c_git("-C", fixture.repository, "add", "site_policy_inventory.toml")
    stage_c_git("-C", fixture.repository, "commit", "--quiet", "-m", "policy")
    head = stage_c_git("-C", fixture.repository, "rev-parse", "HEAD")
    policy = TOML.parsefile(policy_path)
    plan_path = stage_c_write_toml(
        joinpath(root, "plan.toml"),
        Dict(
            "schema_version" => 1,
            "real_acceptance" => true,
            "policy_inventory_sha256" => stage_c_campaign_sha(policy_path),
            "site" => [
                merge(copy(site), Dict("artifact_policy" => "external_only")) for site in policy["site"]
            ],
        ),
    )
    work_root = joinpath(root, "work")
    archive_root = joinpath(root, "archives")
    config = Dict{String, Any}(
        "schema_version" => 1,
        "contract_version" => "stage_c_v1",
        "stop_on_failure" => true,
        "repository_root" => fixture.repository,
        "repository_commit" => head,
        "plan_path" => plan_path,
        "work_root" => work_root,
        "archive_root" => archive_root,
        "policy_inventory_path" => policy_path,
    )
    config_path = joinpath(root, "campaign-config.toml")
    return (;
        config,
        config_path,
        plan_path,
        policy_path,
        work_root,
        archive_root,
    )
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

@testset "Stage C producer requires an explicit policy inventory" begin
    mktempdir() do root
        fixture = stage_c_policy_preflight_fixture(root)
        config = copy(fixture.config)
        delete!(config, "policy_inventory_path")
        stage_c_write_toml(fixture.config_path, config)

        error = try
            stage_c_campaign_main([fixture.config_path])
            nothing
        catch caught
            caught
        end
        @test error isa ArgumentError
        @test occursin("policy_inventory_path", sprint(showerror, error))
        @test !ispath(fixture.work_root)
        @test !ispath(fixture.archive_root)
    end
end

@testset "Stage C producer requires real-acceptance controls" begin
    mktempdir() do root
        fixture = stage_c_policy_preflight_fixture(root)
        for value in (false, nothing)
            plan = TOML.parsefile(fixture.plan_path)
            if value === nothing
                delete!(plan, "real_acceptance")
            else
                plan["real_acceptance"] = value
            end
            stage_c_write_toml(fixture.plan_path, plan)
            stage_c_write_toml(fixture.config_path, fixture.config)

            error = try
                stage_c_campaign_main([fixture.config_path])
                nothing
            catch caught
                caught
            end
            @test error isa ArgumentError
            @test occursin(
                "real acceptance",
                lowercase(sprint(showerror, error)),
            )
            @test !ispath(fixture.work_root)
            @test !ispath(fixture.archive_root)
        end
    end
end

@testset "Stage C producer rejects stale plan policy hashes" begin
    mktempdir() do root
        fixture = stage_c_policy_preflight_fixture(root)
        plan = TOML.parsefile(fixture.plan_path)
        plan["policy_inventory_sha256"] = repeat("f", 64)
        stage_c_write_toml(fixture.plan_path, plan)
        stage_c_write_toml(fixture.config_path, fixture.config)

        error = try
            stage_c_campaign_main([fixture.config_path])
            nothing
        catch caught
            caught
        end
        @test error isa ArgumentError
        @test occursin(
            "policy inventory SHA-256 differs",
            sprint(showerror, error),
        )
        @test !ispath(fixture.work_root)
        @test !ispath(fixture.archive_root)
    end
end

@testset "Stage C producer rejects a symlinked policy inventory" begin
    mktempdir() do root
        fixture = stage_c_policy_preflight_fixture(root)
        policy_link = joinpath(root, "policy-link.toml")
        symlink(fixture.policy_path, policy_link)
        config = copy(fixture.config)
        config["policy_inventory_path"] = policy_link
        stage_c_write_toml(fixture.config_path, config)

        error = try
            stage_c_campaign_main([fixture.config_path])
            nothing
        catch caught
            caught
        end
        @test error isa ArgumentError
        @test occursin("policy inventory is unsafe", sprint(showerror, error))
        @test !ispath(fixture.work_root)
        @test !ispath(fixture.archive_root)
    end
end

@testset "Stage C producer rejects changed plan policy metadata" begin
    mktempdir() do root
        fixture = stage_c_policy_preflight_fixture(root)
        plan = TOML.parsefile(fixture.plan_path)
        plan["site"][1]["full_name"] = "Changed after plan construction"
        plan["policy_inventory_sha256"] =
            stage_c_campaign_sha(fixture.policy_path)
        stage_c_write_toml(fixture.plan_path, plan)
        stage_c_write_toml(fixture.config_path, fixture.config)

        error = try
            stage_c_campaign_main([fixture.config_path])
            nothing
        catch caught
            caught
        end
        @test error isa ArgumentError
        @test occursin("plan policy metadata differs", sprint(showerror, error))
        @test !ispath(fixture.work_root)
        @test !ispath(fixture.archive_root)
    end
end

@testset "Stage C producer requires the policy from its clean checkout" begin
    mktempdir() do root
        fixture = stage_c_policy_preflight_fixture(root)
        external_policy = joinpath(root, "external-policy.toml")
        cp(fixture.policy_path, external_policy)
        plan = TOML.parsefile(fixture.plan_path)
        plan["policy_inventory_sha256"] = stage_c_campaign_sha(external_policy)
        stage_c_write_toml(fixture.plan_path, plan)
        config = copy(fixture.config)
        config["policy_inventory_path"] = external_policy
        stage_c_write_toml(fixture.config_path, config)

        error = try
            stage_c_campaign_main([fixture.config_path])
            nothing
        catch caught
            caught
        end
        @test error isa ArgumentError
        @test occursin(
            "policy inventory is not tracked",
            sprint(showerror, error),
        )
        @test !ispath(fixture.work_root)
        @test !ispath(fixture.archive_root)
    end
end

@testset "Stage C producer accepts an exact checked policy binding" begin
    mktempdir() do root
        fixture = stage_c_policy_preflight_fixture(root)
        binding = stage_c_verify_policy_binding(fixture.config)
        @test binding.sha256 == stage_c_campaign_sha(fixture.policy_path)
        @test binding.report.site_count == 59

        plan = TOML.parsefile(fixture.plan_path)
        plan["execution_order"] = "sequential"
        stage_c_write_toml(fixture.plan_path, plan)
        config = copy(fixture.config)
        config["work_root"] =
            joinpath(config["repository_root"], "must-not-be-created")
        stage_c_write_toml(fixture.config_path, config)
        error = try
            stage_c_campaign_main([fixture.config_path])
            nothing
        catch caught
            caught
        end
        @test error isa ArgumentError
        @test occursin(
            "work root must remain outside the Git repository",
            sprint(showerror, error),
        )
        @test !ispath(config["work_root"])
        @test !ispath(fixture.archive_root)
    end
end

end
