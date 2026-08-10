using Test
import SHA
import TOML

if !isdefined(Main, :ClassicTrajectoryBundle)
    include(
        joinpath(@__DIR__, "..", "trajectory_bundle", "trajectory_bundle.jl"),
    )
end
include("trajectory_generator.jl")
using .ClassicStageCTrajectoryGenerator

stage_c_test_sha(path) = bytes2hex(open(SHA.sha256, path))

function write_stage_c_test_toml(path, table)
    open(path, "w") do io
        TOML.print(io, table; sorted = true)
    end
end

function write_stage_c_raw_event(directory, schema)
    mkpath(directory)
    for field in schema["field"]
        name = field["name"]
        shape = field["shape"]
        write(joinpath(directory, name * ".shape"), join(shape, " "))
        type = field["dtype"] == "int32" ? Int32 : Float64
        values = zeros(type, prod(shape))
        name == "static.sort" && (values .= Int32.(1:length(values)))
        name == "static.deltat" && (values .= 1.0)
        write(joinpath(directory, name * ".bin"), values)
    end
end

@testset "Stage C trajectory generator seals a schema-valid bundle" begin
    mktempdir() do directory
        capture_root = joinpath(directory, "capture")
        daily = joinpath(capture_root, "daily")
        first_event = joinpath(daily, "event_00000001.raw")
        second_event = joinpath(daily, "event_00000002.raw")
        snapshot_schema_path =
            joinpath(@__DIR__, "..", "stage_c_snapshots", "schema.toml")
        trajectory_schema_path = joinpath(@__DIR__, "schema.toml")
        snapshot_schema = TOML.parsefile(snapshot_schema_path)
        write_stage_c_raw_event(first_event, snapshot_schema)
        write_stage_c_raw_event(second_event, snapshot_schema)
        first_post_delzw = zeros(Float64, 20)
        first_post_delzw[15] = 2.0429784445780848
        write(joinpath(first_event, "post.delzw.bin"), first_post_delzw)
        ledger_path = joinpath(daily, "event_ledger.raw")
        write(
            ledger_path,
            "schema_version=1 capture_mode=all_daily max_events=2\n" *
            "1 1 daily/event_00000001.raw\n" *
            "2 2 daily/event_00000002.raw\n" *
            "capture_complete events=2 max_events=2\n",
        )

        evidence_root = joinpath(capture_root, "trajectory_evidence_v1")
        mkpath(evidence_root)
        execution_path = joinpath(evidence_root, "execution_receipt.toml")
        comparison_path =
            joinpath(evidence_root, "nonperturbation_receipt.toml")
        netcdf_path = joinpath(evidence_root, "netcdf_daily_time_receipt.toml")
        write_stage_c_test_toml(
            execution_path,
            Dict("schema_version" => 1, "status" => "pass"),
        )
        write_stage_c_test_toml(
            comparison_path,
            Dict(
                "schema_version" => 1,
                "status" => "pass",
                "result" => "pass",
                "criteria" => "exact values, coordinates, masks, dimensions, types, and units",
                "compared_files" => 57,
                "failed_files" => 0,
                "record_count_per_daily_file" => 2,
            ),
        )
        write_stage_c_test_toml(
            netcdf_path,
            Dict("schema_version" => 1, "status" => "pass"),
        )
        time_index_path = joinpath(capture_root, "daily_time_index.toml")
        write_stage_c_test_toml(
            time_index_path,
            Dict(
                "schema_version" => 1,
                "site" => "CA-Mer",
                "source" => "netcdf_daily_time",
                "source_calendar" => "standard",
                "normalized_calendar" => "proleptic_gregorian",
                "calendar" => "proleptic_gregorian",
                "time_standard" => "UTC",
                "complete_seasonal_cycle" => false,
                "completion_ledger_sha256" => stage_c_test_sha(ledger_path),
                "netcdf_time_receipt_sha256" => stage_c_test_sha(netcdf_path),
                "event" => [
                    Dict(
                        "index" => 1,
                        "iday" => 1,
                        "path" => "daily/event_00000001.raw",
                        "time_start" => "2001-01-01T00:00:00",
                        "time_end" => "2001-01-02T00:00:00",
                        "duration_days" => 1.0,
                    ),
                    Dict(
                        "index" => 2,
                        "iday" => 2,
                        "path" => "daily/event_00000002.raw",
                        "time_start" => "2001-01-02T00:00:00",
                        "time_end" => "2001-01-03T00:00:00",
                        "duration_days" => 1.0,
                    ),
                ],
            ),
        )
        capture_receipt_path = joinpath(capture_root, "capture_receipt.toml")
        provenance = Dict(
            "source_archive_sha256" => repeat("1", 64),
            "source_tree_sha256" => repeat("2", 64),
            "source_commit" => repeat("3", 40),
            "executable_sha256" => repeat("4", 64),
            "parameter_namelist_sha256" => repeat("5", 64),
            "job_options_sha256" => repeat("6", 64),
            "initial_condition_sha256" => repeat("7", 64),
            "instrumentation_patch_sha256" => repeat("8", 64),
            "snapshot_schema_sha256" =>
                stage_c_test_sha(snapshot_schema_path),
            "time_index_sha256" => stage_c_test_sha(time_index_path),
            "completion_ledger_path" => "daily/event_ledger.raw",
            "completion_ledger_sha256" => stage_c_test_sha(ledger_path),
            "execution_receipt_path" => "trajectory_evidence_v1/execution_receipt.toml",
            "execution_receipt_sha256" => stage_c_test_sha(execution_path),
            "nonperturbation_receipt_path" => "trajectory_evidence_v1/nonperturbation_receipt.toml",
            "nonperturbation_receipt_sha256" =>
                stage_c_test_sha(comparison_path),
            "netcdf_time_receipt_path" => "trajectory_evidence_v1/netcdf_daily_time_receipt.toml",
            "netcdf_time_receipt_sha256" => stage_c_test_sha(netcdf_path),
        )
        write_stage_c_test_toml(
            capture_receipt_path,
            Dict(
                "schema_version" => 1,
                "contract_version" => "stage_c_v1",
                "status" => "partial",
                "site" => "CA-Mer",
                "capture_mode" => "all_daily",
                "event_count" => 2,
                "provenance" => provenance,
            ),
        )

        output = joinpath(directory, "bundle")
        generate_stage_c_trajectory_bundle(
            output,
            capture_root,
            trajectory_schema_path,
            snapshot_schema_path,
            time_index_path,
            capture_receipt_path,
        )
        report = ClassicTrajectoryBundle.validate_bundle(
            output,
            trajectory_schema_path,
        )
        @test report.ok
        replay =
            ClassicTrajectoryBundle.open_replay(output, trajectory_schema_path)
        @test length(replay.steps) == 2
        @test replay.steps[1].drivers["initial.delzw"][1, 15] == 0.0
        @test replay.steps[1].reference_state["post.delzw"][1, 15] ==
              2.0429784445780848
        @test haskey(replay.initial_state, "initial.moss_biomass")
        @test haskey(replay.steps[1].drivers, "forcing.moss_npp")
        @test haskey(
            replay.steps[1].audit_diagnostics,
            "audit.static_peat_reset_correction",
        )
        @test haskey(
            replay.steps[1].audit_diagnostics,
            "audit.turbation_soil_column_residual",
        )

        write(joinpath(second_event, "initial.delzw.bin"), ones(Float64, 20))
        @test_throws ArgumentError generate_stage_c_trajectory_bundle(
            joinpath(directory, "changed-delzw-bundle"),
            capture_root,
            trajectory_schema_path,
            snapshot_schema_path,
            time_index_path,
            capture_receipt_path,
        )
    end
end
