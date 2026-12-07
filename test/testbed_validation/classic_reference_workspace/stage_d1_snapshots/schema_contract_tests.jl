using Test
import TOML

include("schema_contract.jl")
using .ClassicStageD1SchemaContract

@testset "Stage D1 schema generator writes the approved contracts" begin
    mktempdir() do directory
        raw_path = joinpath(directory, "raw.toml")
        trajectory_path = joinpath(directory, "trajectory.toml")
        write_stage_d1_schemas(raw_path, trajectory_path)

        raw = TOML.parsefile(raw_path)
        trajectory = TOML.parsefile(trajectory_path)
        @test raw["contract_version"] == "stage_d1_v1"
        @test trajectory["contract_version"] == "stage_d1_v1"
        @test length(raw["field"]) == 332
        @test length(trajectory["field"]) == 342
    end
end
