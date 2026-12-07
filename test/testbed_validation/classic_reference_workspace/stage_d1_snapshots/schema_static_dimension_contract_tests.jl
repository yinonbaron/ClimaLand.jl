using Test
import TOML

const D1_RAW_SCHEMA = TOML.parsefile(joinpath(@__DIR__, "schema.toml"))
const STAGE_C_RAW_SCHEMA =
    TOML.parsefile(joinpath(@__DIR__, "..", "stage_c_snapshots", "schema.toml"))

fields_by_name(schema) = Dict(field["name"] => field for field in schema["field"])

@testset "D1 globals retain the frozen Stage C non-tile dimension convention" begin
    d1 = fields_by_name(D1_RAW_SCHEMA)
    stage_c = fields_by_name(STAGE_C_RAW_SCHEMA)

    @test d1["static.fertstd"]["dimensions"] == String[]
    @test d1["static.c2n_lmax"]["dimensions"] == ["parameter_class"]
    @test d1["static.c2n_Mossmax"]["dimensions"] == ["moss_type"]
    @test d1["static.ctem_pft_kind_code"]["dimensions"] == ["pft"]
    @test d1["static.class_to_ctem_range"]["dimensions"] ==
          ["class_pft", "range_bound"]

    @test stage_c["static.deltat"]["dimensions"] == ["scalar"]
    @test stage_c["static.bsratelt"]["dimensions"] == ["parameter_class"]
    @test stage_c["static.sort"]["dimensions"] == ["pft"]
    @test all(
        field -> isempty(field["dimensions"]) || first(field["dimensions"]) != "tile",
        filter(
            field -> field["source_phase"] == "classicParams",
            D1_RAW_SCHEMA["field"][102:end],
        ),
    )
    @test all(
        field -> !isempty(field["dimensions"]) && first(field["dimensions"]) == "tile",
        filter(
            field -> field["source_phase"] != "classicParams",
            D1_RAW_SCHEMA["field"][102:end],
        ),
    )
end
