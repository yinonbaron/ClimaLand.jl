module StageD1RawEvidenceValidator

import SHA
import TOML

export validate_d1_raw_evidence

const ZERO_FIELDS = Set((
    "forcing.fertilizer_nitrogen",
    "forcing.deposition_nitrogen",
    "audit.appl_fert",
    "audit.ndep_nh4",
    "audit.ndep_no3",
))

function evidence_error(message)
    error("invalid Stage D1 raw evidence: $message")
end

function checked_schema(schema_path, expected_fields)
    schema = TOML.parsefile(schema_path)
    haskey(schema, "field") || evidence_error("schema has no field inventory")
    fields = schema["field"]
    length(fields) == expected_fields || evidence_error(
        "schema contains $(length(fields)) fields; expected $expected_fields",
    )
    names = String[field["name"] for field in fields]
    length(unique(names)) == length(names) || evidence_error("schema field names are not unique")
    for field in fields
        field["dtype"] in ("float64", "int32") ||
            evidence_error("unsupported dtype for $(field["name"]): $(field["dtype"])")
        shape = Int.(field["shape"])
        all(>(0), shape) || evidence_error("non-positive shape for $(field["name"])")
    end
    for name in ZERO_FIELDS
        name in names || evidence_error("schema is missing required zero field $name")
    end
    "forcing.day_of_year" in names ||
        evidence_error("schema is missing forcing.day_of_year")
    return fields
end

event_name(index) = "event_$(lpad(index, 8, '0')).raw"

function checked_ledger(daily, expected_events)
    ledger_path = joinpath(daily, "event_ledger.raw")
    isfile(ledger_path) || evidence_error("event ledger is missing")
    lines = readlines(ledger_path)
    length(lines) == expected_events + 2 || evidence_error("event ledger length is incomplete")
    lines[1] ==
    "schema_version=1 capture_mode=all_daily max_events=$expected_events" ||
        evidence_error("event ledger header does not match the sealed contract")
    for index in 1:expected_events
        relative = "daily/$(event_name(index))"
        lines[index + 1] == "$index $index $relative" ||
            evidence_error("event ledger chronology differs at event $index")
    end
    lines[end] == "capture_complete events=$expected_events max_events=$expected_events" ||
        evidence_error("event ledger has no matching completion record")
    return ledger_path
end

function expected_event_entries(fields)
    entries = String[]
    for field in fields
        push!(entries, field["name"] * ".bin")
        push!(entries, field["name"] * ".shape")
    end
    return sort!(entries)
end

function checked_shape(path, expected_shape, field_name)
    isfile(path) || evidence_error("missing shape file for $field_name")
    text = read(path, String)
    observed = isempty(strip(text)) ? Int[] : parse.(Int, split(text))
    observed == expected_shape || evidence_error(
        "shape mismatch for $field_name: observed $observed, expected $expected_shape",
    )
    return nothing
end

function little_endian_int32(bytes)
    length(bytes) == 4 || evidence_error("day-of-year field is not one Int32")
    word = UInt32(bytes[1]) |
           UInt32(bytes[2]) << 8 |
           UInt32(bytes[3]) << 16 |
           UInt32(bytes[4]) << 24
    return reinterpret(Int32, word)
end

function event_digest(event)
    payload = IOBuffer()
    for name in sort(readdir(event))
        path = joinpath(event, name)
        isfile(path) || evidence_error("terminal event contains a non-file entry: $name")
        println(payload, ncodeunits(name), ":", name)
        bytes = read(path)
        println(payload, length(bytes))
        write(payload, bytes)
    end
    return bytes2hex(SHA.sha256(take!(payload)))
end

function checked_event(event, event_index, fields, expected_entries)
    isdir(event) || evidence_error("missing event directory $(event_name(event_index))")
    islink(event) && evidence_error("event directory is a symbolic link")
    entries = sort(readdir(event))
    entries == expected_entries || evidence_error(
        "event $(event_name(event_index)) has missing, extra, or partial fields",
    )
    zero_word_count = 0
    for field in fields
        name = field["name"]
        shape = Int.(field["shape"])
        elements = isempty(shape) ? 1 : prod(shape)
        bytes_per_element = field["dtype"] == "float64" ? 8 : 4
        bin_path = joinpath(event, name * ".bin")
        shape_path = joinpath(event, name * ".shape")
        isfile(bin_path) || evidence_error("missing binary file for $name")
        checked_shape(shape_path, shape, name)
        bytes = read(bin_path)
        length(bytes) == elements * bytes_per_element || evidence_error(
            "byte-size mismatch for $name in event $event_index",
        )
        if name in ZERO_FIELDS
            all(iszero, bytes) || evidence_error(
                "$name contains a value other than Float64 positive zero in event $event_index",
            )
            zero_word_count += elements
        elseif name == "forcing.day_of_year"
            field["dtype"] == "int32" ||
                evidence_error("forcing.day_of_year must use int32")
            shape == [1] || evidence_error("forcing.day_of_year must have shape [1]")
            little_endian_int32(bytes) == event_index || evidence_error(
                "binary day-of-year chronology differs at event $event_index",
            )
        end
    end
    return zero_word_count
end

"""
    validate_d1_raw_evidence(capture_root, schema_path; kwargs...)

Validate a sealed Stage D1 all-daily raw capture. Production defaults require
366 chronological events and the canonical 332-field schema. The returned
terminal digest can be persisted and supplied as `expected_terminal_sha256` on
a later validation to detect post-validation replacement of event 366.
"""
function validate_d1_raw_evidence(
    capture_root,
    schema_path;
    expected_events = 366,
    expected_fields = 332,
    expected_terminal_sha256 = nothing,
)
    expected_events > 0 || evidence_error("expected event count must be positive")
    expected_fields > 0 || evidence_error("expected field count must be positive")
    fields = checked_schema(schema_path, expected_fields)
    daily = joinpath(capture_root, "daily")
    isdir(daily) || evidence_error("daily capture directory is missing")
    checked_ledger(daily, expected_events)

    expected_directories = [event_name(index) for index in 1:expected_events]
    expected_daily_entries = sort(["event_ledger.raw"; expected_directories])
    sort(readdir(daily)) == expected_daily_entries || evidence_error(
        "daily capture contains missing, extra, or partial event entries",
    )

    terminal_event = joinpath(daily, event_name(expected_events))
    terminal_before = event_digest(terminal_event)
    expected_entries = expected_event_entries(fields)
    zero_word_count = 0
    for event_index in 1:expected_events
        event = joinpath(daily, event_name(event_index))
        zero_word_count += checked_event(event, event_index, fields, expected_entries)
    end
    terminal_after = event_digest(terminal_event)
    terminal_before == terminal_after ||
        evidence_error("terminal event changed during validation")
    if !isnothing(expected_terminal_sha256)
        terminal_after == expected_terminal_sha256 ||
            evidence_error("terminal event differs from its sealed digest")
    end
    return (
        event_count = expected_events,
        field_count = expected_fields,
        zero_word_count = zero_word_count,
        terminal_sha256 = terminal_after,
    )
end

end
