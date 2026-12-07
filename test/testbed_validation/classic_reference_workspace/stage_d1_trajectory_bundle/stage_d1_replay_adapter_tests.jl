using Test
import ClimaLand

if !isdefined(Main, :ClassicTrajectoryBundle)
    include(joinpath(@__DIR__, "..", "trajectory_bundle", "trajectory_bundle.jl"))
end
if !isdefined(Main, :ClassicStageD1ReplayAdapter)
    include("stage_d1_replay_adapter.jl")
end

const D1Adapter = Main.ClassicStageD1ReplayAdapter
const D1Bundle = Main.ClassicTrajectoryBundle
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
const ACCEPTED_D1_BUNDLE =
    "/gpfs01/work/yinonmb/classic-v2-reference/replaceable/runs/issue-111-stage-d1-de-hai-trajectory-v1"
const D1_SCHEMA = joinpath(@__DIR__, "schema.toml")

exact_array_equal(actual, expected) =
    size(actual) == size(expected) &&
    reinterpret(UInt8, vec(actual)) == reinterpret(UInt8, vec(expected))

@testset "CLASSIC Stage D1 adapter maps the frozen 342-field contract" begin
    replay = D1Adapter.open_streaming_replay(ACCEPTED_D1_BUNDLE, D1_SCHEMA)
    @test length(replay.steps) == 1
    @test replay.evidence_status == "complete"
    parameters = D1Adapter.parameters_from_replay(replay)
    forcing = D1Adapter.forcing_from_drivers(first(replay.steps).drivers)
    state = D1Adapter.initial_state(replay)
    @test parameters isa CLASSIC.CLASSICStageD1Parameters{Float64}
    @test forcing isa CLASSIC.CLASSICStageD1Forcing{Float64}
    @test state isa CLASSIC.CLASSICStageD1State{Float64}
    @test forcing.plant_carbon.green_leaf ===
          first(replay.steps).drivers["forcing.plant_green_leaf_carbon"]
    @test forcing.plant_nitrogen.green_leaf ===
          first(replay.steps).drivers["forcing.plant_green_leaf_nitrogen"]
    @test D1Adapter.recurrent_state(state)["nlitr_nitrogen"] ===
          state.soil_nitrogen.organic_litter
end

@testset "CLASSIC Stage D1 adapter replays the sealed first event" begin
    replay = D1Adapter.open_streaming_replay(ACCEPTED_D1_BUNDLE, D1_SCHEMA)
    adapter = D1Adapter.stage_d1_replay_transition(replay)
    step = first(replay.steps)
    before = Dict(
        name => copy(values) for
        (name, values) in D1Adapter.recurrent_state(adapter.state)
    )
    result = adapter(
        before,
        replay.static_data,
        step.drivers,
        step.time_start,
        step.time_end,
    )
    reference_names = Set(keys(step.reference_state))
    mapped_reference_names = union(
        intersect(reference_names, Set(keys(result.state))),
        intersect(reference_names, Set(keys(result.checkpoints))),
    )
    audit_names = Set(keys(step.audit_diagnostics))
    mapped_audit_names = intersect(audit_names, Set(keys(result.audits)))

    @test adapter.next_index == 2
    @test length(reference_names) == 71
    @test length(audit_names) == 94
    @test mapped_reference_names == reference_names
    @test mapped_audit_names == audit_names
    @test Set(keys(result.state)) ==
          Set(filter(name -> startswith(name, "post."), reference_names))
    @test Set(keys(result.checkpoints)) == Set(
        filter(
            name -> startswith(name, "intermediate."),
            reference_names,
        ),
    )
    @test Set(keys(result.audits)) == audit_names
    @test all(
        exact_array_equal(result.state[name], expected) for
        (name, expected) in step.reference_state if haskey(result.state, name)
    )
    @test all(
        exact_array_equal(result.checkpoints[name], expected) for
        (name, expected) in step.reference_state if
        haskey(result.checkpoints, name)
    )
    @test all(
        exact_array_equal(result.audits[name], expected) for
        (name, expected) in step.audit_diagnostics if
        haskey(result.audits, name)
    )
    @test all(
        exact_array_equal(values, before[name]) for
        (name, values) in before
    )
    @test all(
        iszero,
        step.drivers["forcing.intercall_nlitr_nitrogen_delta"],
    )
end
