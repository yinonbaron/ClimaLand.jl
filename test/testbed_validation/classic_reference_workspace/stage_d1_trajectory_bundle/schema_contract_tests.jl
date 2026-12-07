using Test
import SHA
import TOML

include(joinpath(@__DIR__, "..", "stage_d1_snapshots", "schema_contract.jl"))
using .ClassicStageD1SchemaContract

const STAGE_D1_RAW_PATH =
    joinpath(@__DIR__, "..", "stage_d1_snapshots", "schema.toml")
const STAGE_D1_TRAJECTORY_PATH = joinpath(@__DIR__, "schema.toml")
const STAGE_C_RAW_PATH =
    joinpath(@__DIR__, "..", "stage_c_snapshots", "schema.toml")
const STAGE_C_TRAJECTORY_PATH =
    joinpath(@__DIR__, "..", "stage_c_trajectory_bundle", "schema.toml")

names(schema) = [field["name"] for field in schema["field"]]

@testset "Stage D1 freezes the exact approved raw and trajectory contracts" begin
    raw = TOML.parsefile(STAGE_D1_RAW_PATH)
    trajectory = TOML.parsefile(STAGE_D1_TRAJECTORY_PATH)
    stage_c_raw = TOML.parsefile(STAGE_C_RAW_PATH)
    stage_c_trajectory = TOML.parsefile(STAGE_C_TRAJECTORY_PATH)

    raw_names = names(raw)
    trajectory_names = names(trajectory)
    @test raw["contract_version"] == "stage_d1_v1"
    @test raw["scope"] == "CLASSIC Stage D1 coupled nitrogen transition"
    @test raw["acceptance_configuration"] == "spinfast=1; mineral soil; no moss"
    @test raw["deferred_budget"] == "moss whole-system conservation"
    @test length(raw_names) == 332
    @test length(unique(raw_names)) == 332
    @test raw_names[1:101] == names(stage_c_raw)
    @test raw_names[102:end] == stage_d1_raw_names()
    @test "static.spinfast" in raw_names[1:101]
    @test "static.sort" in raw_names[1:101]
    @test isempty(intersect(Set(names(stage_c_raw)), Set(stage_d1_raw_names())))

    @test trajectory["contract_version"] == "stage_d1_v1"
    @test trajectory["scope"] == "CLASSIC Stage D1 coupled nitrogen trajectory"
    @test trajectory["acceptance_configuration"] ==
          "spinfast=1; mineral soil; no moss"
    @test trajectory["deferred_budget"] == "moss whole-system conservation"
    @test length(trajectory_names) == 342
    @test length(unique(trajectory_names)) == 342
    @test trajectory_names[1:332] == raw_names
    @test trajectory_names[333] == stage_d1_intercall_name()
    @test trajectory_names[334:337] == names(stage_c_trajectory)[102:105]
    @test trajectory_names[338:342] == stage_d1_derived_names()
    @test !any(
        occursin("moss_nitrogen_budget", name) for name in trajectory_names
    )

    dimensions = raw["dimensions"]
    for field in raw["field"]
        @test field["shape"] ==
              [dimensions[dimension] for dimension in field["dimensions"]]
        @test field["phase"] in (
            "pre_state",
            "forcing",
            "intermediate_state",
            "post_state",
            "audit",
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
    for field in raw["field"][102:end]
        @test !isempty(field["fortran_name"])
        @test !isempty(field["source_phase"])
    end
    for field in trajectory["field"]
        @test field["shape"] == [
            trajectory["dimensions"][dimension] for
            dimension in field["dimensions"]
        ]
        @test field["section"] in (
            "static_data",
            "initial_state",
            "drivers",
            "reference_state",
            "audit_diagnostics",
        )
        @test field["sampling"] in
              (
                  "constant",
                  "beginning",
                  "instantaneous",
                  "interval_mean",
                  "interval_sum",
                  "end",
              )
        @test !isempty(field["application_phase"])
    end
end

@testset "Stage D1 schema generation is deterministic and fail closed" begin
    mktempdir() do directory
        raw_a = joinpath(directory, "raw-a.toml")
        trajectory_a = joinpath(directory, "trajectory-a.toml")
        raw_b = joinpath(directory, "raw-b.toml")
        trajectory_b = joinpath(directory, "trajectory-b.toml")
        write_stage_d1_schemas(raw_a, trajectory_a)
        write_stage_d1_schemas(raw_b, trajectory_b)
        @test SHA.sha256(read(raw_a)) == SHA.sha256(read(raw_b))
        @test SHA.sha256(read(trajectory_a)) == SHA.sha256(read(trajectory_b))

        changed_parent = joinpath(directory, "changed-stage-c.toml")
        parent = TOML.parsefile(STAGE_C_RAW_PATH)
        pop!(parent["field"])
        open(changed_parent, "w") do io
            TOML.print(io, parent; sorted = true)
        end
        @test_throws ArgumentError write_stage_d1_schemas(
            joinpath(directory, "bad-raw.toml"),
            joinpath(directory, "bad-trajectory.toml");
            stage_c_raw_path = changed_parent,
        )
        @test_throws ArgumentError write_stage_d1_schemas(
            raw_a,
            joinpath(directory, "new-trajectory.toml"),
        )
    end
end


