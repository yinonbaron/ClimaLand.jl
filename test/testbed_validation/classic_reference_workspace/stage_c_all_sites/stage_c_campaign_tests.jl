using Dates
using Test
import TOML

include("stage_c_real_capture.jl")
using .ClassicStageCRealSiteCapture

const STAGE_C_SCHEMA =
    joinpath(@__DIR__, "..", "stage_c_trajectory_bundle", "schema.toml")

function valid_stage_c_receipt(path; site = "CA-Mer")
    schema_sha = ClassicStageCRealSiteCapture.file_sha256(STAGE_C_SCHEMA)
    receipt = Dict(
        "schema_version" => 1,
        "contract_version" => "stage_c_v1",
        "site" => site,
        "status" => "complete",
        "reference_kind" => "fresh_local_fortran",
        "oracle_contract" => "stage_c_v1",
        "synthetic_data_used" => false,
        "complete_seasonal_cycle" => true,
        "step_count" => 365,
        "capture_year" => 1998,
        "capture_event_count" => 365,
        "capture_source_calendar" => "standard",
        "capture_first_time" => "1998-01-01T00:00:00",
        "capture_last_time" => "1998-12-31T00:00:00",
        "capture_next_year_start" => "1999-01-01T00:00:00",
        "trajectory_schema_sha256" => schema_sha,
        "nonperturbation_result" => "pass",
        "stage_c_status" => "applicable",
        "replay_claimed" => true,
        "replay_status" => "pass",
        "state_ok" => true,
        "checkpoint_ok" => true,
        "flux_ok" => true,
        "budget_ok" => true,
        "lifecycle_ok" => true,
        "tolerance_contract_sha256" => repeat("a", 64),
        "provenance" => Dict(
            "replay_receipt_sha256" => repeat("b", 64),
            "bundle_manifest_sha256" => repeat("c", 64),
        ),
    )
    open(path, "w") do io
        TOML.print(io, receipt; sorted = true)
    end
    return (; receipt, schema_sha)
end

@testset "Stage C capture adapter validates its canonical package root" begin
    mktempdir() do workspace
        observed = Ref{Any}()
        site_runner = function (site, root, fields, config)
            observed[] = (; site, root, fields, config)
            capture = joinpath(root, "capture")
            mkpath.(joinpath.(Ref(capture), ("evidence", "payloads")))
            for name in (
                "manifest.toml",
                "capture_receipt.toml",
                "field_activity.toml",
            )
                write(joinpath(capture, name), "fixture")
            end
            return (; status = "complete")
        end
        result = capture_real_stage_c_site!(
            "CA-Mer",
            workspace,
            ["forcing.water_table"],
            (; site_runner),
        )
        @test result.status == "complete"
        @test observed[].site == "CA-Mer"
        @test observed[].fields == ["forcing.water_table"]
        @test ClassicStageCRealSiteCapture.validate_capture_root(
            joinpath(workspace, "capture"),
        )
        write(joinpath(workspace, "capture", "unexpected"), "bad")
        @test_throws ArgumentError ClassicStageCRealSiteCapture.validate_capture_root(
            joinpath(workspace, "capture"),
        )
    end
end

@testset "Stage C capture receipt is fail closed and Stage-B free" begin
    mktempdir() do directory
        path = joinpath(directory, "capture_receipt.toml")
        fixture = valid_stage_c_receipt(path)
        receipt =
            validate_stage_c_capture_receipt(path, "CA-Mer", fixture.schema_sha)
        projected = project_stage_c_capture_receipt(receipt)
        @test projected["contract_version"] == "stage_c_v1"
        @test projected["stage_c_status"] == "applicable"
        @test projected["replay_status"] == "pass"
        @test projected["tolerance_contract_sha256"] == repeat("a", 64)
        @test all(
            projected[key] === true for key in (
                "state_ok",
                "checkpoint_ok",
                "flux_ok",
                "budget_ok",
                "lifecycle_ok",
            )
        )
        @test !haskey(projected, "stage_b_status")
        @test !haskey(projected, "stage_c_semantics_excluded")

        for (key, value) in (
            "oracle_contract" => "stage_b_v5",
            "replay_claimed" => false,
            "replay_status" => "fail",
            "capture_event_count" => 364,
        )
            tampered = deepcopy(fixture.receipt)
            tampered[key] = value
            tampered_path = joinpath(directory, "tampered-$key.toml")
            open(tampered_path, "w") do io
                TOML.print(io, tampered; sorted = true)
            end
            @test_throws ArgumentError validate_stage_c_capture_receipt(
                tampered_path,
                "CA-Mer",
                fixture.schema_sha,
            )
        end
    end
end
