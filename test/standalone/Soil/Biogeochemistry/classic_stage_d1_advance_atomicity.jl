using Test

include("classic_stage_d1_advance_zero_day.jl")

function d1_atomic_soil_snapshot(state)
    return ntuple(
        index -> copy(getfield(state.soil_nitrogen, index)),
        Val(fieldcount(typeof(state.soil_nitrogen))),
    )
end

function d1_transition_snapshot(transition)
    arrays = Vector{Any}()
    function visit(value)
        if value isa AbstractArray
            push!(arrays, copy(value))
        elseif isstructtype(typeof(value)) && !(value isa Number)
            for field in fieldnames(typeof(value))
                visit(getfield(value, field))
            end
        end
        return nothing
    end
    visit(transition)
    return arrays
end

function d1_transition_matches_snapshot(transition, snapshot)
    arrays = Any[]
    function visit(value)
        if value isa AbstractArray
            push!(arrays, value)
        elseif isstructtype(typeof(value)) && !(value isa Number)
            for field in fieldnames(typeof(value))
                visit(getfield(value, field))
            end
        end
        return nothing
    end
    visit(transition)
    return length(arrays) == length(snapshot) &&
           all(index -> isequal(arrays[index], snapshot[index]), eachindex(arrays))
end

@testset "CLASSIC Stage D1 late failure preserves caller and publication" begin
    for FT in (Float32, Float64)
        parameters = d1_zero_parameters(FT)
        forcing = d1_environmental_forcing(FT)
        state = d1_zero_state(FT)
        cache = CLASSIC._stage_d1_cache(FT)
        published = CLASSIC._advance_stage_d1_cached!(
            cache,
            state,
            parameters,
            forcing,
        )
        published_snapshot = d1_transition_snapshot(published)
        state_snapshot = d1_atomic_soil_snapshot(published.state)
        active_slot = cache.active_slot
        candidate_slot = active_slot == Int32(1) ? Int32(2) : Int32(1)
        cache.phase_s.ammonium_residual =
            cache.transitions[candidate_slot].audit.budgets.ammonium_nitrogen_residual

        @test_throws ArgumentError CLASSIC._advance_stage_d1_cached!(
            cache,
            published.state,
            parameters,
            forcing,
        )
        @test cache.active_slot == active_slot
        @test cache.ready
        @test d1_transition_matches_snapshot(published, published_snapshot)
        for index in eachindex(state_snapshot)
            @test getfield(published.state.soil_nitrogen, index) ==
                  state_snapshot[index]
        end
    end
end
