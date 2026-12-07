using Test
import TOML

if !isdefined(Main, :ClassicTrajectoryBundle)
    include(
        joinpath(@__DIR__, "..", "trajectory_bundle", "trajectory_bundle.jl"),
    )
end

const D1_PREFIX_STAGE_C_SCHEMA =
    joinpath(@__DIR__, "..", "stage_c_trajectory_bundle", "schema.toml")
const D1_PREFIX_TRAJECTORY_SCHEMA = joinpath(@__DIR__, "schema.toml")
const D1_INHERITED_METADATA = (
    "name",
    "section",
    "role",
    "units",
    "dtype",
    "dimensions",
    "sampling",
    "application_phase",
)

@testset "Stage D1 preserves the frozen Stage C trajectory prefix" begin
    stage_c = TOML.parsefile(D1_PREFIX_STAGE_C_SCHEMA)
    stage_d1 = TOML.parsefile(D1_PREFIX_TRAJECTORY_SCHEMA)
    @test length(stage_c["field"]) == 105
    @test length(stage_d1["field"]) == 342
    for index in 1:101
        inherited = stage_c["field"][index]
        extended = stage_d1["field"][index]
        @test Dict(key => extended[key] for key in D1_INHERITED_METADATA) ==
              Dict(key => inherited[key] for key in D1_INHERITED_METADATA)
    end
    loaded = ClassicTrajectoryBundle.load_bundle_schema(
        D1_PREFIX_TRAJECTORY_SCHEMA,
    )
    @test length(loaded["field"]) == 342
    @test loaded["field"][48]["name"] == "initial.delzw"
    @test loaded["field"][48]["section"] == "drivers"
    @test loaded["field"][48]["role"] == "external_forcing"
end

