using Test
import TOML

function write_fresh_control_toml(path, table)
    open(path, "w") do io
        TOML.print(io, table; sorted = true)
    end
    return path
end

function fresh_control_fixture(root; site_count = 1, real_acceptance = true)
    policy = TOML.parsefile(EXTRACTION_POLICY)
    policy["site"] = policy["site"][1:site_count]
    policy["expected_site_count"] = site_count
    policy_path =
        write_fresh_control_toml(joinpath(root, "policy.toml"), policy)
    plan_path = joinpath(root, "plan.toml")
    build_extraction_plan(
        plan_path,
        policy_path,
        TRAJECTORY_SCHEMA;
        expected_site_count = site_count,
        real_acceptance,
    )
    repository = joinpath(root, "repository")
    work = joinpath(root, "work")
    archives = joinpath(root, "archives")
    mkpath(repository)
    config_path = write_fresh_control_toml(
        joinpath(root, "campaign-config.toml"),
        Dict(
            "schema_version" => 1,
            "plan_path" => plan_path,
            "work_root" => work,
            "archive_root" => archives,
            "stop_on_failure" => true,
            "repository_commit" => repeat("a", 40),
        ),
    )
    return (; plan_path, config_path, repository, work, archives)
end

function fresh_complete_capture!(site, workspace, required_fields)
    synthetic_capture!(site, workspace, required_fields)
    receipt_path = joinpath(workspace, "capture_receipt.toml")
    receipt = TOML.parsefile(receipt_path)
    receipt["status"] = "complete"
    write_fresh_control_toml(receipt_path, receipt)
    return nothing
end

fresh_control_validate_receipt(path, site, schema_sha256) = TOML.parsefile(path)
fresh_control_project_receipt(receipt) = Dict{String, Any}()

function run_fresh_control_fixture(
    fixture,
    capture! = fresh_complete_capture!;
    bind_config = true,
    expected_config_sha256 = nothing,
    producer_repository_commit = repeat("a", 40),
)
    keywords = (;
        repository_root = fixture.repository,
        stop_on_failure = true,
        validate_site_receipt = fresh_control_validate_receipt,
        project_site_receipt = fresh_control_project_receipt,
    )
    if bind_config
        return run_extraction_plan(
            fixture.plan_path,
            fixture.work,
            fixture.archives,
            capture!;
            keywords...,
            config_path = fixture.config_path,
            expected_config_sha256,
            producer_repository_commit,
        )
    end
    return run_extraction_plan(
        fixture.plan_path,
        fixture.work,
        fixture.archives,
        capture!;
        keywords...,
    )
end

@testset "fresh real acceptance requires immutable control binding" begin
    mktempdir() do root
        fixture = fresh_control_fixture(root)
        called = Ref(false)
        capture! = function (args...)
            called[] = true
            return fresh_complete_capture!(args...)
        end
        @test_throws ArgumentError run_fresh_control_fixture(
            fixture,
            capture!;
            bind_config = false,
        )
        @test !called[]
        @test !ispath(fixture.archives)
    end
end

@testset "fresh real acceptance rejects a symlinked plan control" begin
    mktempdir() do root
        fixture = fresh_control_fixture(root)
        target = joinpath(root, "plan-target.toml")
        mv(fixture.plan_path, target)
        symlink(target, fixture.plan_path)
        @test_throws ArgumentError run_fresh_control_fixture(fixture)
        @test !ispath(fixture.archives)
    end
end

@testset "fresh all-site summary binds controls and complete package inventory" begin
    mktempdir() do root
        fixture = fresh_control_fixture(root; site_count = 59)
        report = run_fresh_control_fixture(
            fixture;
            expected_config_sha256 = sha256_path(fixture.config_path),
        )
        summary = TOML.parsefile(report.summary_path)
        @test summary["status"] == "complete"
        @test summary["full_coverage"] === true
        @test summary["real_acceptance"] === true
        @test summary["plan_sha256"] == sha256_path(fixture.plan_path)
        @test summary["campaign_config_sha256"] ==
              sha256_path(fixture.config_path)
        @test summary["producer_repository_commit"] == repeat("a", 40)
        @test summary["package_count"] == 59
        @test length(summary["package"]) == 59
        @test all(
            package["archive_sha256"] ==
            sha256_path(joinpath(fixture.archives, package["site"] * ".tar")) &&
            package["receipt_sha256"] == sha256_path(
                joinpath(fixture.archives, package["site"] * ".receipt.toml"),
            ) for package in summary["package"]
        )
        inventory_path = summary["package_inventory_path"]
        @test isfile(inventory_path)
        @test summary["package_inventory_sha256"] == sha256_path(inventory_path)
        inventory = TOML.parsefile(inventory_path)
        @test inventory["status"] == "complete"
        @test inventory["full_coverage"] === true
        @test inventory["plan_sha256"] == sha256_path(fixture.plan_path)
        @test inventory["campaign_config_sha256"] ==
              sha256_path(fixture.config_path)
        @test inventory["producer_repository_commit"] == repeat("a", 40)
        @test inventory["package"] == summary["package"]
    end
end

@testset "fresh callback config is bound to the caller's captured bytes" begin
    mktempdir() do root
        fixture = fresh_control_fixture(root)
        captured_sha256 = sha256_path(fixture.config_path)
        open(fixture.config_path, "a") do io
            write(io, "\n# changed after caller capture\n")
        end
        @test_throws ArgumentError run_fresh_control_fixture(
            fixture;
            expected_config_sha256 = captured_sha256,
        )
        @test !ispath(fixture.archives)
    end
end

@testset "fresh control mutation prevents a terminal summary" begin
    for changed in (:plan, :config)
        mktempdir() do root
            fixture = fresh_control_fixture(root)
            capture! = function (site, workspace, required_fields)
                fresh_complete_capture!(site, workspace, required_fields)
                path =
                    changed == :plan ? fixture.plan_path : fixture.config_path
                open(path, "a") do io
                    write(io, "\n")
                end
            end
            @test_throws ArgumentError run_fresh_control_fixture(
                fixture,
                capture!,
            )
            @test !isfile(
                joinpath(fixture.archives, "campaign_extraction_receipt.toml"),
            )
        end
    end
end

@testset "fresh failed summary cannot claim real acceptance" begin
    mktempdir() do root
        fixture = fresh_control_fixture(root)
        report = run_fresh_control_fixture(
            fixture,
            (args...) -> error("capture failed"),
        )
        summary = TOML.parsefile(report.summary_path)
        @test summary["status"] == "failed"
        @test summary["full_coverage"] === false
        @test summary["real_acceptance"] === false
        @test summary["plan_sha256"] == sha256_path(fixture.plan_path)
        @test summary["campaign_config_sha256"] ==
              sha256_path(fixture.config_path)
        @test summary["producer_repository_commit"] == repeat("a", 40)
        @test summary["package_count"] == 0
        @test isempty(summary["package"])
        @test summary["package_inventory_path"] == ""
        @test summary["package_inventory_sha256"] == ""
    end
end
