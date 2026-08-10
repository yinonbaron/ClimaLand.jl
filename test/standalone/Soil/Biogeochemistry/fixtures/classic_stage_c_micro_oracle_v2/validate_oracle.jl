using SHA

path = only(ARGS)
lines = readlines(path)
@assert lines[1] == "schema classic_stage_c_micro_oracle_v2"
@assert lines[2] == "fixture one_tile_twenty_layer_bog_sphagnum_one_day"
@assert length(lines) == 3102

records = Dict{Tuple{String, Int, Int, Int}, Any}()
field_counts = Dict{String, Int}()
for line in lines[6:end]
    columns = split(line)
    @assert length(columns) in (5, 6)
    name = columns[1]
    key = (name, parse(Int, columns[2]), parse(Int, columns[3]), parse(Int, columns[4]))
    @assert !haskey(records, key)
    if length(columns) == 6
        value = parse(Float64, columns[5])
        @assert reinterpret(UInt64, value) == parse(UInt64, columns[6], base = 16)
        records[key] = value
    else
        @assert name in ("input.isand", "input.sort")
        records[key] = parse(Int, columns[5])
    end
    field_counts[name] = get(field_counts, name, 0) + 1
end

@assert length(records) == 3097
expected_prefix_counts = Dict(
    "pre." => 602,
    "forcing." => 2,
    "static." => 62,
    "input." => 178,
    "parameter." => 80,
    "respiration." => 603,
    "after_pool." => 602,
    "pool_flux." => 340,
    "after_moss." => 1,
    "final_reset." => 3,
    "final_geometry." => 22,
    "final." => 602,
)
for (prefix, expected) in expected_prefix_counts
    observed = count(key -> startswith(first(key), prefix), keys(records))
    @assert observed == expected (prefix, observed, expected)
end

@assert field_counts["respiration.ltresveg"] == 280
@assert field_counts["respiration.scresveg"] == 280
@assert field_counts["respiration.litresmoss"] == 20
@assert field_counts["respiration.socres_moss"] == 20
@assert field_counts["pool_flux.humtrsvg"] == 280
@assert field_counts["final.litrmass"] == 280
@assert field_counts["final.soilcmas"] == 280
@assert records[("forcing.wtable", 1, 0, 0)] == 0.25
@assert records[("forcing.nppmosstep", 1, 0, 0)] == 0.00125
@assert records[("input.sort", 0, 1, 0)] == 1
@assert records[("input.sort", 0, 12, 0)] == 14
@assert records[("after_moss.Cmossmas", 1, 0, 0)] == records[("final.Cmossmas", 1, 0, 0)]
@assert records[("final_reset.peatSoilC_after", 1, 0, 0)] == records[("final.peatSoilC", 1, 0, 0)]
for j in 1:14, k in 1:20
    @assert records[("after_pool.litrmass", 1, j, k)] == records[("final.litrmass", 1, j, k)]
    @assert records[("after_pool.soilcmas", 1, j, k)] == records[("final.soilcmas", 1, j, k)]
end

println("status=pass")
println("sha256=$(bytes2hex(sha256(read(path))))")
println("record_count=$(length(records))")
for (name, count) in sort!(collect(field_counts); by = first)
    println("field.$name=$count")
end
