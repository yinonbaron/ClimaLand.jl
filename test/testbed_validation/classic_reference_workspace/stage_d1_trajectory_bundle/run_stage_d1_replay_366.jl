import TOML

include(joinpath(@__DIR__, "..", "trajectory_bundle", "trajectory_bundle.jl"))
include("stage_d1_replay_adapter.jl")

const Adapter = Main.ClassicStageD1ReplayAdapter
const Bundle = Main.ClassicTrajectoryBundle
const ROOT =
    "/gpfs01/work/yinonmb/classic-v2-reference/replaceable/runs/issue-111-stage-d1-de-hai-trajectory-v1"
const SCHEMA_PATH = joinpath(@__DIR__, "schema.toml")

array_error(actual, expected) =
    maximum(abs.(actual .- expected); init = 0.0)

function run_stage_d1_replay_366()
schema = Bundle.load_bundle_schema(SCHEMA_PATH)
fields = schema["field"]
initial_replay = Adapter.open_streaming_replay(ROOT, SCHEMA_PATH)
adapter = Adapter.stage_d1_replay_transition(initial_replay)
max_state_error = 0.0
max_checkpoint_error = 0.0
max_audit_error = 0.0
first_nonzero = nothing

for index in 1:366
    step = Adapter.streaming_step(ROOT, fields, index)
    before = Dict(
        name => copy(values) for
        (name, values) in Adapter.recurrent_state(adapter.state)
    )
    result = adapter(
        before,
        initial_replay.static_data,
        step.drivers,
        step.time_start,
        step.time_end,
    )
    state_errors = Float64[]
    checkpoint_errors = Float64[]
    audit_errors = Float64[]
    for (name, expected) in step.reference_state
        if haskey(result.state, name)
            push!(state_errors, array_error(result.state[name], expected))
        elseif haskey(result.checkpoints, name)
            push!(
                checkpoint_errors,
                array_error(result.checkpoints[name], expected),
            )
        else
            error("unmapped D1 reference field $name")
        end
    end
    for (name, expected) in step.audit_diagnostics
        haskey(result.audits, name) || error("unmapped D1 audit field $name")
        push!(audit_errors, array_error(result.audits[name], expected))
    end
    state_error = maximum(state_errors; init = 0.0)
    checkpoint_error = maximum(checkpoint_errors; init = 0.0)
    audit_error = maximum(audit_errors; init = 0.0)
    max_state_error = max(max_state_error, state_error)
    max_checkpoint_error = max(max_checkpoint_error, checkpoint_error)
    max_audit_error = max(max_audit_error, audit_error)
    if isnothing(first_nonzero) &&
       (state_error != 0.0 || checkpoint_error != 0.0 || audit_error != 0.0)
        first_nonzero = (; index, state_error, checkpoint_error, audit_error)
    end
    index % 1 == 0 && begin
        println(
            "D1 replay progress $index/366 state=$max_state_error checkpoint=$max_checkpoint_error audit=$max_audit_error",
        )
        flush(stdout)
    end
end

println(
    "D1 replay complete state=$max_state_error checkpoint=$max_checkpoint_error audit=$max_audit_error first_nonzero=$first_nonzero",
)
(max_state_error == 0.0 &&
 max_checkpoint_error == 0.0 &&
 max_audit_error == 0.0) || error("D1 sealed replay is not bit-exact")
return nothing
end
run_stage_d1_replay_366()
