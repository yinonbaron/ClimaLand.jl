using Test
import TOML

if !isdefined(Main, :StageD1RawEvidenceValidator)
    include("raw_evidence_validator.jl")
end
using .StageD1RawEvidenceValidator

const ZERO_FIELDS = (
    "forcing.fertilizer_nitrogen",
    "forcing.deposition_nitrogen",
    "audit.appl_fert",
    "audit.ndep_nh4",
    "audit.ndep_no3",
)

function synthetic_schema(path)
    fields = [
        Dict(
            "name" => "forcing.day_of_year",
            "dtype" => "int32",
            "shape" => [1],
        ),
        Dict(
            "name" => "forcing.fertilizer_nitrogen",
            "dtype" => "float64",
            "shape" => [1],
        ),
        Dict(
            "name" => "forcing.deposition_nitrogen",
            "dtype" => "float64",
            "shape" => [1],
        ),
        Dict("name" => "audit.appl_fert", "dtype" => "float64", "shape" => [1, 2]),
        Dict("name" => "audit.ndep_nh4", "dtype" => "float64", "shape" => [1, 2]),
        Dict("name" => "audit.ndep_no3", "dtype" => "float64", "shape" => [1, 2]),
        Dict("name" => "audit.unconstrained", "dtype" => "float64", "shape" => [1]),
    ]
    open(path, "w") do io
        TOML.print(io, Dict("field" => fields))
    end
    return fields
end

function write_field(event, field, event_index)
    shape = field["shape"]
    count = isempty(shape) ? 1 : prod(shape)
    bin_path = joinpath(event, field["name"] * ".bin")
    shape_path = joinpath(event, field["name"] * ".shape")
    if field["name"] == "forcing.day_of_year"
        write(bin_path, fill(Int32(event_index), count))
    elseif field["name"] in ZERO_FIELDS
        write(bin_path, fill(reinterpret(Float64, 0x0000000000000000), count))
    else
        write(bin_path, fill(Float64(event_index), count))
    end
    write(shape_path, isempty(shape) ? "" : join(shape, " ") * "\n")
end

function synthetic_capture(root, fields; events = 3)
    daily = joinpath(root, "daily")
    mkpath(daily)
    ledger = String["schema_version=1 capture_mode=all_daily max_events=$events"]
    for event_index in 1:events
        relative = "daily/event_$(lpad(event_index, 8, '0')).raw"
        event = joinpath(root, relative)
        mkdir(event)
        foreach(field -> write_field(event, field, event_index), fields)
        push!(ledger, "$event_index $event_index $relative")
    end
    push!(ledger, "capture_complete events=$events max_events=$events")
    write(joinpath(daily, "event_ledger.raw"), join(ledger, "\n") * "\n")
    return root
end

function with_bytes(check, path, replacement)
    original = read(path)
    try
        write(path, replacement)
        check()
    finally
        write(path, original)
    end
end

@testset "Stage D1 raw evidence validator accepts a complete sealed capture" begin
    mktempdir() do directory
        schema_path = joinpath(directory, "schema.toml")
        fields = synthetic_schema(schema_path)
        capture = synthetic_capture(joinpath(directory, "capture"), fields)
        result = validate_d1_raw_evidence(
            capture,
            schema_path;
            expected_events = 3,
            expected_fields = length(fields),
        )
        @test result.event_count == 3
        @test result.field_count == length(fields)
        @test result.zero_word_count == 3 * (1 + 1 + 2 + 2 + 2)
        @test length(result.terminal_sha256) == 64
        repeated = validate_d1_raw_evidence(
            capture,
            schema_path;
            expected_events = 3,
            expected_fields = length(fields),
            expected_terminal_sha256 = result.terminal_sha256,
        )
        @test repeated == result
    end
end

@testset "Stage D1 raw evidence validator fails closed on mutations" begin
    mktempdir() do directory
        schema_path = joinpath(directory, "schema.toml")
        fields = synthetic_schema(schema_path)
        capture = synthetic_capture(joinpath(directory, "capture"), fields)
        daily = joinpath(capture, "daily")
        event1 = joinpath(daily, "event_00000001.raw")
        event3 = joinpath(daily, "event_00000003.raw")

        missing = joinpath(event1, "audit.unconstrained.bin")
        with_bytes(missing, UInt8[]) do
            @test_throws ErrorException validate_d1_raw_evidence(
                capture,
                schema_path;
                expected_events = 3,
                expected_fields = length(fields),
            )
        end

        extra = joinpath(event1, "unexpected.bin")
        write(extra, UInt8[0x00])
        @test_throws ErrorException validate_d1_raw_evidence(
            capture,
            schema_path;
            expected_events = 3,
            expected_fields = length(fields),
        )
        rm(extra)

        partial = joinpath(daily, "event_00000004.raw.partial")
        mkdir(partial)
        @test_throws ErrorException validate_d1_raw_evidence(
            capture,
            schema_path;
            expected_events = 3,
            expected_fields = length(fields),
        )
        rm(partial)

        shape = joinpath(event1, "audit.appl_fert.shape")
        with_bytes(shape, codeunits("2 1\n")) do
            @test_throws ErrorException validate_d1_raw_evidence(
                capture,
                schema_path;
                expected_events = 3,
                expected_fields = length(fields),
            )
        end

        nonzero = reinterpret(UInt8, [1.0])
        zero_field = joinpath(event1, "forcing.fertilizer_nitrogen.bin")
        with_bytes(zero_field, nonzero) do
            @test_throws ErrorException validate_d1_raw_evidence(
                capture,
                schema_path;
                expected_events = 3,
                expected_fields = length(fields),
            )
        end

        ledger = joinpath(daily, "event_ledger.raw")
        with_bytes(ledger, codeunits(replace(read(ledger, String), "2 2" => "2 3"))) do
            @test_throws ErrorException validate_d1_raw_evidence(
                capture,
                schema_path;
                expected_events = 3,
                expected_fields = length(fields),
            )
        end

        day2 = read(joinpath(daily, "event_00000002.raw", "forcing.day_of_year.bin"))
        terminal_day = joinpath(event3, "forcing.day_of_year.bin")
        with_bytes(terminal_day, day2) do
            @test_throws ErrorException validate_d1_raw_evidence(
                capture,
                schema_path;
                expected_events = 3,
                expected_fields = length(fields),
            )
        end

        sealed = validate_d1_raw_evidence(
            capture,
            schema_path;
            expected_events = 3,
            expected_fields = length(fields),
        )
        terminal_value = joinpath(event3, "audit.unconstrained.bin")
        with_bytes(terminal_value, reinterpret(UInt8, [99.0])) do
            @test_throws ErrorException validate_d1_raw_evidence(
                capture,
                schema_path;
                expected_events = 3,
                expected_fields = length(fields),
                expected_terminal_sha256 = sealed.terminal_sha256,
            )
        end
    end
end
