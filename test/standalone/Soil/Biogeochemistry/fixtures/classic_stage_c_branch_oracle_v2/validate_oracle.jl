using SHA
using TOML

manifest_path, output_paths... = ARGS
manifest = TOML.parsefile(manifest_path)
@assert manifest["schema_version"] == 1
fields = manifest["fields"]
@assert length(fields) == 20
field_names = Set(String(field["source"]) for field in fields)
@assert length(field_names) == 20
for field in fields
    @assert prod(Int.(field["shape"])) == field["count"]
    @assert !isempty(field["julia"])
    @assert !isempty(field["units"])
end

function parse_case(path)
    lines = readlines(path)
    @assert length(lines) == 4792
    @assert lines[1] == "schema classic_stage_c_branch_oracle_v2"
    case_name = split(lines[2])[2]
    records = Dict{Tuple{String, Int, Int, Int}, Any}()
    counts = Dict{String, Int}()
    for line in lines[12:end]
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
            @assert name in ("input.isand", "input.sort", "input.ipeatland", "input.imoss", "input.useStaticPeatDep")
            records[key] = parse(Int, columns[5])
        end
        counts[name] = get(counts, name, 0) + 1
    end
    @assert length(records) == 4781
    return case_name, records, counts
end

all_values(records, name) = [value for ((field, _, _, _), value) in records if field == name]

function validate_common(case_name, records, counts)
    observed_audits = Set(name for name in keys(counts) if startswith(name, "respiration.") || startswith(name, "pool_flux.") || startswith(name, "turbation_delta."))
    @assert observed_audits == field_names
    for field in fields
        @assert counts[String(field["source"])] == field["count"]
    end
    expectation = manifest["case_expectations"][case_name]
    active = Set(String.(expectation["active_fields"]))
    inactive = Set(String.(expectation["zero_fields"]))
    @assert isempty(intersect(active, inactive))
    @assert union(active, inactive) == field_names
    for field in active
        @assert any(!iszero, all_values(records, field)) (case_name, field)
    end
    for field in inactive
        @assert all(iszero, all_values(records, field)) (case_name, field)
    end
    for j in 1:14, k in 1:20
        @assert records[("before_turbation.litrmass", 1, j, k)] == records[("after_pool.litrmass", 1, j, k)]
        @assert records[("before_turbation.soilcmas", 1, j, k)] == records[("after_pool.soilcmas", 1, j, k)]
        @assert records[("after_turbation.litrmass", 1, j, k)] - records[("before_turbation.litrmass", 1, j, k)] == records[("turbation_delta.litrmass", 1, j, k)]
        @assert records[("after_turbation.soilcmas", 1, j, k)] - records[("before_turbation.soilcmas", 1, j, k)] == records[("turbation_delta.soilcmas", 1, j, k)]
    end
end

paths = Dict(splitext(basename(path))[1] => path for path in output_paths)
expected_cases = Set(("dynamic_bog_sphagnum", "fen_sphagnum", "feather_upland", "no_moss_mineral"))
@assert Set(keys(paths)) == expected_cases
parsed = Dict(name => parse_case(path) for (name, path) in paths)
for (name, (_, records, counts)) in parsed
    validate_common(name, records, counts)
    println("case.$name.records=$(length(records))")
    println("case.$name.sha256=$(bytes2hex(sha256(read(paths[name]))))")
end

_, dynamic, _ = parsed["dynamic_bog_sphagnum"]
@assert dynamic[("input.ipeatland", 1, 0, 0)] == 1
@assert dynamic[("input.imoss", 1, 0, 0)] == 1
@assert dynamic[("input.useStaticPeatDep", 1, 0, 0)] == 0
pre_peat = dynamic[("pre.peatSoilC", 1, 0, 0)]
post_pool_peat = dynamic[("after_pool.peatSoilC", 1, 0, 0)]
@assert post_pool_peat != pre_peat
@assert dynamic[("final_reset.correction", 1, 0, 0)] == 0
@assert dynamic[("final_reset.peatSoilC_before", 1, 0, 0)] == post_pool_peat
@assert dynamic[("final_reset.peatSoilC_after", 1, 0, 0)] == post_pool_peat
depth = (-72067.0 + sqrt(72067.0^2 - 4.0 * 4056.6 * (-post_pool_peat * 1000 / 0.487))) / (2.0 * 4056.6)
@assert dynamic[("final_geometry.peatdep", 1, 0, 0)] == depth
@assert dynamic[("final_geometry.soildpth", 1, 0, 0)] == depth
@assert depth != dynamic[("static.peatdep", 1, 0, 0)]
@assert dynamic[("final_geometry.delzw", 1, 0, 15)] == depth - dynamic[("static.zbot", 0, 0, 14)]
@assert dynamic[("final_geometry.delzw", 1, 0, 15)] != dynamic[("static.delzw", 1, 0, 15)]

_, feather, _ = parsed["feather_upland"]
for k in 1:20
    before = feather[("pre.upMossSoilC", 1, 0, k)]
    after = feather[("after_pool.upMossSoilC", 1, 0, k)]
    humified = feather[("pool_flux.humstepmoss", 1, 0, k)]
    source_native_loss = feather[("respiration.socres_moss", 1, 0, k)]
    @assert after == before + (humified - source_native_loss)
end

println("audit_field_count=$(length(field_names))")
println("status=pass")
