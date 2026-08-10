using Test
import TOML

include("capture_evidence.jl")
using .StageCCaptureEvidence

@testset "Stage C capture payload validation is exact and fail closed" begin
    mktempdir() do directory
        raw_root = joinpath(directory, "stage_c_snapshots")
        daily = joinpath(raw_root, "daily")
        event = joinpath(daily, "event_00000001.raw")
        mkpath(event)
        schema_path = joinpath(@__DIR__, "schema.toml")
        schema = TOML.parsefile(schema_path)
        for field in schema["field"]
            name = field["name"]
            write(joinpath(event, name * ".shape"), join(field["shape"], " "))
            bytes_per_value = field["dtype"] == "int32" ? 4 : 8
            write(
                joinpath(event, name * ".bin"),
                zeros(UInt8, prod(field["shape"]) * bytes_per_value),
            )
        end
        ledger = joinpath(daily, "event_ledger.raw")
        write(
            ledger,
            "schema_version=1 capture_mode=all_daily max_events=1\n" *
            "1 1 daily/event_00000001.raw\n" *
            "capture_complete events=1 max_events=1\n",
        )
        report = validate_raw_capture(raw_root, schema_path, 1)
        @test report.event_count == 1
        @test report.field_count == 101
        @test report.ledger_path == ledger

        missing = joinpath(event, "forcing.water_table.bin")
        mv(missing, missing * ".missing")
        @test_throws ArgumentError validate_raw_capture(
            raw_root,
            schema_path,
            1,
        )
    end
end
