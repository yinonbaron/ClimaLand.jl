using Test
import TOML

include(joinpath(@__DIR__, "..", "trajectory_bundle", "trajectory_bundle.jl"))

const STAGE_B_SCHEMA_PATH =
    joinpath(@__DIR__, "..", "stage_b_snapshots", "schema.toml")
const STAGE_C_RAW_SCHEMA_PATH = joinpath(@__DIR__, "schema.toml")
const STAGE_C_TRAJECTORY_SCHEMA_PATH =
    joinpath(@__DIR__, "..", "stage_c_trajectory_bundle", "schema.toml")

const STAGE_C_FIXED_FIELDS = Set((
    "static.peat_base_soil_rate",
    "static.moss_litter_rate",
    "static.moss_soil_rate",
    "static.moss_humification",
    "static.moss_mortality",
    "static.minimum_decomposition_temperature",
    "static.static_peat_depth",
    "static.peatland_type",
    "static.moss_type",
    "initial.moss_biomass",
    "initial.moss_litter",
    "initial.peat_soil_carbon",
    "initial.upland_moss_soil_carbon",
    "initial.peat_depth",
    "initial.soil_depth",
))

const STAGE_C_CHRONOLOGICAL_FIELDS = Set((
    "forcing.water_table",
    "forcing.moss_npp",
    "forcing.leap_year",
    "audit.moss_litter_respiration",
    "audit.peat_soil_respiration",
    "audit.upland_moss_soil_respiration",
    "audit.oxic_peat_respiration",
    "audit.anoxic_peat_respiration",
    "audit.moss_litterfall",
    "audit.moss_litter_respired_step",
    "audit.moss_humified_step",
    "audit.total_soil_respired_step",
    "intermediate.after_pool_update_moss_litter",
    "intermediate.after_pool_update_peat_soil_carbon",
    "intermediate.after_pool_update_upland_moss_soil_carbon",
    "intermediate.after_moss_update_biomass",
    "audit.static_peat_reset_correction",
    "post.peat_depth",
    "post.delzw",
    "post.soil_depth",
))

const STAGE_C_DERIVED_AUDITS = Set((
    "audit.litter_clamp_correction",
    "audit.soil_clamp_correction",
    "audit.turbation_litter_column_residual",
    "audit.turbation_soil_column_residual",
))

field_names(schema) = [field["name"] for field in schema["field"]]

function validate_field_metadata(schema)
    dimensions = schema["dimensions"]
    for field in schema["field"]
        @test field["shape"] ==
              [dimensions[name] for name in field["dimensions"]]
        @test field["phase"] in (
            "pre_state",
            "forcing",
            "audit",
            "intermediate_state",
            "post_state",
        )
        @test field["role"] in (
            "owned_state",
            "external_forcing",
            "parameter",
            "reference_state",
            "audit_diagnostic",
        )
        @test !isempty(field["units"])
    end
end

@testset "Stage C raw schema is the exact approved 101-field contract" begin
    stage_b = TOML.parsefile(STAGE_B_SCHEMA_PATH)
    raw = TOML.parsefile(STAGE_C_RAW_SCHEMA_PATH)
    @test raw["contract_version"] == "stage_c_v1"
    @test raw["scope"] == "CLASSIC Stage C complete soil-carbon transition"
    @test raw["site"] == "runtime_bound"
    @test length(STAGE_C_FIXED_FIELDS) == 15
    @test length(STAGE_C_CHRONOLOGICAL_FIELDS) == 20
    @test isempty(intersect(STAGE_C_FIXED_FIELDS, STAGE_C_CHRONOLOGICAL_FIELDS))

    stage_b_names = Set(field_names(stage_b))
    raw_names = field_names(raw)
    expected = setdiff(stage_b_names, Set(("static.delzw",)))
    union!(expected, Set(("initial.delzw",)))
    union!(expected, STAGE_C_FIXED_FIELDS)
    union!(expected, STAGE_C_CHRONOLOGICAL_FIELDS)
    @test length(raw_names) == 101
    @test length(unique(raw_names)) == 101
    @test Set(raw_names) == expected
    @test "initial.delzw" in raw_names
    @test !("static.delzw" in raw_names)
    raw_delzw =
        only(filter(field -> field["name"] == "initial.delzw", raw["field"]))
    @test raw_delzw["role"] == "external_forcing"
    validate_field_metadata(raw)
end

@testset "Stage C trajectory adds exactly four derived audits" begin
    raw = TOML.parsefile(STAGE_C_RAW_SCHEMA_PATH)
    trajectory = TOML.parsefile(STAGE_C_TRAJECTORY_SCHEMA_PATH)
    @test trajectory["contract_version"] == "stage_c_v1"
    @test trajectory["scope"] ==
          "CLASSIC Stage C complete soil-carbon trajectory"
    raw_names = field_names(raw)
    trajectory_names = field_names(trajectory)
    @test length(trajectory_names) == 105
    @test length(unique(trajectory_names)) == 105
    @test trajectory_names[1:101] == raw_names
    @test Set(trajectory_names[102:105]) == STAGE_C_DERIVED_AUDITS
    trajectory_delzw = only(
        filter(field -> field["name"] == "initial.delzw", trajectory["field"]),
    )
    @test trajectory_delzw["section"] == "drivers"
    @test trajectory_delzw["role"] == "external_forcing"
    validate_field_metadata(trajectory)
    loaded = ClassicTrajectoryBundle.load_bundle_schema(
        STAGE_C_TRAJECTORY_SCHEMA_PATH,
    )
    @test length(loaded["field"]) == 105
end
