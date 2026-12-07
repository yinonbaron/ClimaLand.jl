function _empty_stage_d1_soil(::Type{FT}) where {FT <: AbstractFloat}
    return CLASSICSoilNitrogenState(
        ntuple(_ -> zeros(FT, 1, N_CATEGORIES), 4)...,
        zeros(FT, 1),
        zeros(FT, 1),
    )
end

function _empty_stage_d1_plant(::Type{FT}) where {FT <: AbstractFloat}
    return CLASSICPlantNitrogenState(
        ntuple(_ -> zeros(FT, 1, N_PFTS), 10)...,
        zeros(FT, 1),
    )
end

function _empty_stage_d1_audit(
    stage_c::CLASSICStageCAudit{FT},
) where {FT <: AbstractFloat}
    return CLASSICStageD1Audit(
        stage_c,
        CLASSICStageD1PFTAndBareAudit(
            ntuple(_ -> zeros(FT, 1, N_CATEGORIES), 25)...,
        ),
        CLASSICStageD1PlantAudit(
            ntuple(_ -> zeros(FT, 1, N_PFTS), 30)...,
        ),
        CLASSICStageD1MossAudit(ntuple(_ -> zeros(FT, 1), 9)...),
        CLASSICStageD1BudgetAudit(
            zeros(FT, 1, N_CATEGORIES),
            zeros(FT, 1, N_CATEGORIES),
            zeros(FT, 1, N_PFTS),
            zeros(FT, 1, N_CATEGORIES),
            zeros(FT, 1),
        ),
    )
end

function _empty_stage_d1_transition(::Type{FT}) where {FT <: AbstractFloat}
    stage_c = _empty_stage_c_transition(FT)
    baseline = CLASSICStageD1NitrogenInitializationCheckpoint(
        _empty_stage_d1_soil(FT),
        _empty_stage_d1_plant(FT),
    )
    phases = CLASSICStageD1Phases(
        stage_c.phases,
        baseline,
        CLASSICStageD1EnvironmentalCheckpoint(
            zeros(FT, 1, N_CATEGORIES),
            zeros(FT, 1, N_CATEGORIES),
            zeros(FT, 1, N_CATEGORIES),
        ),
        CLASSICStageD1PlantExchangeCheckpoint(
            _empty_stage_d1_plant(FT),
            zeros(FT, 1, N_CATEGORIES),
            zeros(FT, 1, N_CATEGORIES),
            zeros(FT, 1, N_CATEGORIES),
            zeros(FT, 1),
        ),
        CLASSICStageD1OrganicTransformationCheckpoint(
            _empty_stage_d1_soil(FT),
        ),
    )
    return CLASSICStageD1Transition(
        CLASSICStageD1State(stage_c.state, _empty_stage_d1_soil(FT)),
        CLASSICStageD1PlantResult(_empty_stage_d1_plant(FT)),
        _empty_stage_d1_audit(stage_c.audit),
        phases,
    )
end

function _copy_stage_d1_tree!(destination::AbstractArray, source::AbstractArray)
    size(destination) == size(source) || throw(
        ArgumentError(
            "D1 cache copy shape $(size(destination)) does not match $(size(source))",
        ),
    )
    copyto!(destination, source)
    return nothing
end

function _copy_stage_d1_tree!(destination, source)
    typeof(destination) === typeof(source) || throw(
        ArgumentError(
            "D1 cache copy type $(typeof(destination)) does not match $(typeof(source))",
        ),
    )
    for field in fieldnames(typeof(destination))
        destination_value = getfield(destination, field)
        source_value = getfield(source, field)
        if destination_value isa AbstractArray
            _copy_stage_d1_tree!(destination_value, source_value)
        elseif fieldcount(typeof(destination_value)) > 0
            _copy_stage_d1_tree!(destination_value, source_value)
        elseif !isequal(destination_value, source_value)
            throw(ArgumentError("D1 cache copy encountered incompatible scalar field"))
        end
    end
    return nothing
end

"""
    CLASSICStageD1Cache{FT}

Own all private work buffers and two alternating publication slots for repeated
carbon-then-nitrogen D1 transitions. Stage C and phases A through S execute on
cache-owned state; a publication slot becomes active only after Phase S passes.

The cache is private implementation state. Results from a cached call remain
stable across a failed call and across the next successful call. A later
successful call may reuse an older inactive publication slot.

# Fields
- `stage_c`: Private Stage C cache executed before nitrogen Phase A.
- `transitions`: Alternating final state, audit, and checkpoint publications.
- `working_plant`: Sanitized post-B plant snapshot kept separate from the frozen
  B checkpoint and caller forcing [g N m⁻²].
- `phase_o`: Alternating post-N finalization buffers paired with publications.
- `environmental` through `phase_s`: Reusable private phase work caches.
- `active_slot`: One-based last successfully published transition index.
- `ready`: Indicate that at least one full D1 transition completed successfully.

See also [`advance_stage_d1`](@ref), [`advance_stage_d1!`](@ref).
"""
mutable struct CLASSICStageD1Cache{FT <: AbstractFloat}
    stage_c::CLASSICStageCCache{FT}
    transitions::NTuple{2, CLASSICStageD1Transition{FT}}
    working_plant::CLASSICPlantNitrogenState{FT}
    phase_o::NTuple{2, CLASSICStageD1PhaseOCache{FT}}
    fertilizer::CLASSICStageD1FertilizerBalanceCache{FT}
    environmental::CLASSICStageD1EnvironmentalCache{FT}
    uptake::CLASSICStageD1PlantExchangeCache{FT}
    allocation::CLASSICStageD1AllocationCache{FT}
    allocation_fluxes::CLASSICStageD1AllocationFluxCache{FT}
    post_allocation::CLASSICStageD1PostAllocationCache{FT}
    humification::CLASSICStageD1HumificationCache{FT}
    mineralization::CLASSICStageD1MineralizationCache{FT}
    phase_p::CLASSICStageD1PhasePCache{FT}
    grid_soil::CLASSICStageD1PhasePGridSoilCache{FT}
    grid_balance::CLASSICStageD1PhasePBalanceCache{FT}
    phase_q::CLASSICStageD1PhaseQCache{FT}
    phase_r::CLASSICStageD1PhaseRCache{FT}
    phase_s::CLASSICStageD1PhaseSCache{FT}
    active_slot::Int32
    ready::Bool
end

function _stage_d1_cache(::Type{FT}) where {FT <: AbstractFloat}
    return CLASSICStageD1Cache(
        _stage_c_cache(FT),
        (_empty_stage_d1_transition(FT), _empty_stage_d1_transition(FT)),
        _empty_stage_d1_plant(FT),
        (_stage_d1_phase_o_cache(FT), _stage_d1_phase_o_cache(FT)),
        _stage_d1_fertilizer_balance_cache(FT),
        _stage_d1_environmental_cache(FT),
        _stage_d1_plant_exchange_cache(FT),
        _stage_d1_allocation_cache(FT),
        _stage_d1_allocation_flux_cache(FT),
        _stage_d1_post_allocation_cache(FT),
        _stage_d1_humification_cache(FT),
        _stage_d1_mineralization_cache(FT),
        _stage_d1_phase_p_cache(FT),
        _stage_d1_phase_p_grid_soil_cache(FT),
        _stage_d1_phase_p_balance_cache(FT),
        _stage_d1_phase_q_cache(FT),
        _stage_d1_phase_r_cache(FT),
        _stage_d1_phase_s_cache(FT),
        Int32(1),
        false,
    )
end

function _stage_d1_working_forcing(
    forcing::CLASSICStageD1Forcing{FT},
    plant::CLASSICPlantNitrogenState{FT},
) where {FT}
    return CLASSICStageD1Forcing(
        forcing.stage_c,
        forcing.environment,
        forcing.plant_carbon,
        plant,
        forcing.plant_transfer,
    )
end

function _copy_stage_d1_environmental_checkpoint!(checkpoint, soil)
    copyto!(checkpoint.organic_soil, soil.organic_soil)
    copyto!(checkpoint.ammonium, soil.ammonium)
    copyto!(checkpoint.nitrate, soil.nitrate)
    return nothing
end

function _copy_stage_d1_plant_exchange_checkpoint!(checkpoint, plant, soil)
    _copy_stage_d1_tree!(checkpoint.plant_nitrogen, plant)
    copyto!(checkpoint.ammonium, soil.ammonium)
    copyto!(checkpoint.nitrate, soil.nitrate)
    copyto!(checkpoint.organic_litter, soil.organic_litter)
    copyto!(checkpoint.moss_litter, soil.moss_litter)
    return nothing
end

@generated function _stage_d1_delta_alias_guard(delta, group::T) where {T}
    checks = Expr[]
    for index in 1:fieldcount(T)
        field_type = fieldtype(T, index)
        if field_type <: AbstractArray
            push!(checks, quote
                delta === getfield(group, $index) && throw(
                    ArgumentError(
                        "intercall delta must not alias D1 inputs or cache storage",
                    ),
                )
            end)
        elseif isstructtype(field_type) && !(field_type <: Number)
            push!(checks, quote
                _stage_d1_delta_alias_guard(delta, getfield(group, $index))
            end)
        end
    end
    return quote
        $(checks...)
        nothing
    end
end

@generated function _stage_d1_array_alias_guard(array, group::T) where {T}
    checks = Expr[]
    for index in 1:fieldcount(T)
        field_type = fieldtype(T, index)
        if field_type <: AbstractArray
            push!(checks, quote
                array === getfield(group, $index) && throw(
                    ArgumentError(
                        "mutating D1 state must not alias parameters or forcing",
                    ),
                )
            end)
        elseif isstructtype(field_type) && !(field_type <: Number)
            push!(checks, quote
                _stage_d1_array_alias_guard(array, getfield(group, $index))
            end)
        end
    end
    return quote
        $(checks...)
        nothing
    end
end

@generated function _stage_d1_mutating_alias_guard(state::T, group) where {T}
    checks = Expr[]
    for index in 1:fieldcount(T)
        field_type = fieldtype(T, index)
        if field_type <: AbstractArray
            push!(checks, quote
                _stage_d1_array_alias_guard(getfield(state, $index), group)
            end)
        elseif isstructtype(field_type) && !(field_type <: Number)
            push!(checks, quote
                _stage_d1_mutating_alias_guard(getfield(state, $index), group)
            end)
        end
    end
    return quote
        $(checks...)
        nothing
    end
end

function _prepare_stage_d1_working_state!(
    transition::CLASSICStageD1Transition{FT},
    stage_c::CLASSICStageCTransition{FT},
    input::CLASSICStageD1State{FT},
    delta::Union{Nothing, Matrix{FT}},
) where {FT}
    _copy_stage_d1_tree!(transition.state.stage_c, stage_c.state)
    _copy_stage_d1_tree!(transition.audit.stage_c, stage_c.audit)
    _copy_stage_d1_tree!(transition.phases.stage_c, stage_c.phases)
    _copy_stage_d1_tree!(transition.state.soil_nitrogen, input.soil_nitrogen)
    if delta !== nothing
        destination = transition.state.soil_nitrogen.organic_litter
        for category in 1:N_CATEGORIES
            value = destination[1, category] + delta[1, category]
            isfinite(value) || throw(
                ArgumentError("intercall organic-litter nitrogen sum is invalid"),
            )
            destination[1, category] = value
        end
    end
    return nothing
end

function _run_stage_d1_phases!(
    cache::CLASSICStageD1Cache{FT},
    transition::CLASSICStageD1Transition{FT},
    phase_o::CLASSICStageD1PhaseOCache{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    state = transition.state
    audit = transition.audit
    phases = transition.phases

    _initialize_stage_d1_phase_a!(audit, state, parameters, forcing)
    baseline = phases.after_nitrogen_initialization
    _initialize_stage_d1_nitrogen!(baseline, state, parameters, forcing)
    _copy_stage_d1_tree!(state.soil_nitrogen, baseline.soil_nitrogen)
    _copy_stage_d1_tree!(cache.working_plant, baseline.plant_nitrogen)
    working_forcing = _stage_d1_working_forcing(forcing, cache.working_plant)

    _apply_stage_d1_free_living_bnf!(state, audit, parameters, working_forcing)
    _apply_stage_d1_fertilizer_and_deposition!(
        cache.fertilizer,
        state,
        audit,
        parameters,
        working_forcing,
    )
    _apply_stage_d1_volatilization!(state, audit, parameters, working_forcing)
    _apply_stage_d1_nitrification!(
        cache.environmental,
        state,
        audit,
        parameters,
        working_forcing,
    )
    _apply_stage_d1_denitrification!(
        cache.environmental,
        state,
        audit,
        parameters,
        working_forcing,
    )
    _apply_stage_d1_leaching!(state, audit, parameters, working_forcing)
    _copy_stage_d1_environmental_checkpoint!(
        phases.after_environmental_processes,
        state.soil_nitrogen,
    )

    _apply_stage_d1_plant_uptake!(
        cache.uptake,
        state,
        audit,
        parameters,
        working_forcing,
    )
    _calculate_stage_d1_symbiotic_bnf!(
        cache.allocation,
        cache.uptake,
        parameters,
        working_forcing,
    )
    _calculate_stage_d1_allocation_fluxes!(
        cache.allocation_fluxes,
        cache.uptake,
        cache.allocation,
        parameters,
        working_forcing,
    )
    plant_after_allocation = _apply_stage_d1_plant_allocation!(
        cache.allocation_fluxes,
        cache.allocation,
        audit,
        parameters,
        working_forcing,
        cache.post_allocation,
    )
    plant_after_litterfall = _apply_stage_d1_litterfall!(
        state,
        audit,
        parameters,
        working_forcing,
        plant_after_allocation,
    )
    _copy_stage_d1_plant_exchange_checkpoint!(
        phases.after_plant_exchange,
        plant_after_litterfall,
        state.soil_nitrogen,
    )

    _apply_stage_d1_humification!(
        cache.humification,
        state,
        audit,
        parameters,
        working_forcing,
    )
    _apply_stage_d1_mineralization_immobilization!(
        cache.mineralization,
        state,
        audit,
        phases.after_organic_transformations,
        parameters,
    )
    final_plant = _finalize_stage_d1_phase_o!(
        phase_o,
        state,
        audit,
        plant_after_litterfall,
        parameters,
    )
    _derive_stage_d1_phase_p_diagnostics!(cache.phase_p, audit)
    _aggregate_stage_d1_phase_p_grid_soil!(
        cache.grid_soil,
        state,
        working_forcing,
        parameters,
    )
    _aggregate_stage_d1_phase_p_balance!(
        cache.grid_balance,
        cache.grid_soil,
        cache.uptake,
        cache.post_allocation,
        final_plant,
        audit,
        working_forcing,
        parameters,
    )
    _update_stage_d1_carbon_nitrogen_ratios!(
        cache.phase_q,
        audit,
        state,
        phase_o,
        working_forcing,
        parameters,
    )
    _derive_stage_d1_vcmax_reduction!(
        cache.phase_r,
        audit,
        cache.phase_q,
        parameters,
    )
    _apply_stage_d1_phase_s!(
        cache.phase_s,
        cache.grid_soil,
        cache.grid_balance,
        cache.uptake,
        cache.post_allocation,
        cache.fertilizer,
        phase_o,
        baseline,
        audit,
        working_forcing,
        parameters,
    )
    _copy_stage_d1_tree!(transition.plant_result.nitrogen, final_plant)
    return nothing
end

function _advance_stage_d1_cached_impl!(
    cache::CLASSICStageD1Cache{FT},
    state::CLASSICStageD1State{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
    delta::Union{Nothing, Matrix{FT}},
) where {FT}
    if delta !== nothing
        size(delta) == (1, N_CATEGORIES) || throw(
            ArgumentError(
                "intercall organic-litter nitrogen delta has shape " *
                "$(size(delta)); expected (1, $N_CATEGORIES)",
            ),
        )
        all(isfinite, delta) || throw(
            ArgumentError("intercall organic-litter nitrogen delta must be finite"),
        )
        _stage_d1_delta_alias_guard(delta, state)
        _stage_d1_delta_alias_guard(delta, parameters)
        _stage_d1_delta_alias_guard(delta, forcing)
        _stage_d1_delta_alias_guard(delta, cache)
    end
    candidate_slot = cache.active_slot == Int32(1) ? Int32(2) : Int32(1)
    transition = cache.transitions[candidate_slot]
    phase_o = cache.phase_o[candidate_slot]

    stage_c = _advance_stage_c_cached!(
        cache.stage_c,
        state.stage_c,
        parameters.stage_c,
        forcing.stage_c,
    )
    _prepare_stage_d1_working_state!(transition, stage_c, state, delta)
    _run_stage_d1_phases!(cache, transition, phase_o, parameters, forcing)

    cache.active_slot = candidate_slot
    cache.ready = true
    return transition
end

function _advance_stage_d1_cached!(
    cache::CLASSICStageD1Cache{FT},
    state::CLASSICStageD1State{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    return _advance_stage_d1_cached_impl!(
        cache,
        state,
        parameters,
        forcing,
        nothing,
    )
end

function _advance_stage_d1_replay_cached!(
    cache::CLASSICStageD1Cache{FT},
    state::CLASSICStageD1State{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
    delta::Matrix{FT},
) where {FT}
    return _advance_stage_d1_cached_impl!(
        cache,
        state,
        parameters,
        forcing,
        delta,
    )
end

"""
    advance_stage_d1(state, parameters, forcing)

Advance one complete CLASSIC carbon-then-nitrogen day and return a new D1
transition. Stage C runs first; nitrogen phases A through S consume that same
call's post-carbon state and audit in pinned source order.

`forcing.plant_carbon` must be the post-carbon-day plant snapshot supplied by
the outer vegetation driver. Upstream nitrogen transfers must already be added
to `state`; the trajectory-only intercall delta is intentionally private to the
acceptance replay adapter.

# Arguments
- `state`: Input recurrent carbon and soil-N state [kg C m⁻², g N m⁻²].
- `parameters`: Frozen Stage C and D1 scientific parameters.
- `forcing`: Same-day carbon, environment, plant-C, plant-N, and transfer data.

# Returns
A newly cache-owned `CLASSICStageD1Transition`. Inputs remain unchanged.

See also [`advance_stage_d1!`](@ref), [`CLASSICStageD1Transition`](@ref).
"""
function advance_stage_d1(
    state::CLASSICStageD1State{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    return _advance_stage_d1_cached!(_stage_d1_cache(FT), state, parameters, forcing)
end

"""
    advance_stage_d1!(state, parameters, forcing)

Advance one complete CLASSIC carbon-then-nitrogen day, then copy the final
recurrent state into `state`. All scientific work occurs on private cache-owned
storage. If any Stage C or D1 phase fails, `state`, `parameters`, and `forcing`
remain unchanged.

# Arguments
- `state`: Recurrent carbon and soil-N state updated only after success.
- `parameters`: Frozen Stage C and D1 scientific parameters.
- `forcing`: Same-day post-carbon-aligned forcing; it remains unchanged.

# Returns
The successful `CLASSICStageD1Transition` whose recurrent state was copied into
`state`.

See also [`advance_stage_d1`](@ref), [`CLASSICStageD1Cache`](@ref).
"""
function advance_stage_d1!(
    state::CLASSICStageD1State{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    _stage_d1_mutating_alias_guard(state, parameters)
    _stage_d1_mutating_alias_guard(state, forcing)
    transition = advance_stage_d1(state, parameters, forcing)
    _copy_stage_d1_tree!(state, transition.state)
    return transition
end
