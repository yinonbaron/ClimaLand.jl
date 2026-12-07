mutable struct CLASSICStageD1PhaseQCache{FT <: AbstractFloat}
    leaf_ratio::Matrix{FT}
    stem_ratio::Matrix{FT}
    root_ratio::Matrix{FT}
    whole_plant_ratio::Matrix{FT}
    litter_ratio::Matrix{FT}
    humus_ratio::Matrix{FT}
    candidates::StaticArrays.MVector{74, FT}
    ratios_ready::Bool
end

function _stage_d1_phase_q_cache(::Type{FT}) where {FT <: AbstractFloat}
    return CLASSICStageD1PhaseQCache(
        ntuple(_ -> zeros(FT, 1, N_PFTS), 4)...,
        zeros(FT, 1, N_CATEGORIES),
        zeros(FT, 1, N_CATEGORIES),
        zero(StaticArrays.MVector{74, FT}),
        false,
    )
end

function _stage_d1_phase_q_nonowned_alias_guard(
    cache_outputs,
    destinations,
    group,
    owned_fields,
)
    for field in propertynames(group)
        if field ∉ owned_fields
            value = getproperty(group, field)
            for destination in destinations
                size(value) == size(destination) && value === destination && throw(
                    ArgumentError(
                        "Phase Q audit ratios must not alias nonowned audits",
                    ),
                )
            end
            for output in cache_outputs
                size(value) == size(output) && value === output && throw(
                    ArgumentError(
                        "Phase Q cache outputs must not alias nonowned audits",
                    ),
                )
            end
        end
    end
    return nothing
end

function _stage_d1_phase_q_alias_guard(cache_outputs, destinations, inputs, audit)
    for left in eachindex(destinations)
        for right in (left + 1):length(destinations)
            destinations[left] === destinations[right] && throw(
                ArgumentError("Phase Q audit ratio destinations must not alias"),
            )
        end
        for input in inputs
            destinations[left] === input && throw(
                ArgumentError("Phase Q audit ratios must not alias pool inputs"),
            )
        end
    end
    for left in eachindex(cache_outputs)
        for right in (left + 1):length(cache_outputs)
            cache_outputs[left] === cache_outputs[right] && throw(
                ArgumentError("Phase Q cache ratio outputs must not alias"),
            )
        end
        for destination in destinations
            cache_outputs[left] === destination && throw(
                ArgumentError("Phase Q cache outputs must not alias audit ratios"),
            )
        end
        for input in inputs
            cache_outputs[left] === input && throw(
                ArgumentError("Phase Q cache outputs must not alias pool inputs"),
            )
        end
    end
    _stage_d1_phase_q_nonowned_alias_guard(
        cache_outputs,
        destinations,
        audit.pft_and_bare,
        (:litter_carbon_to_nitrogen_ratio, :humus_carbon_to_nitrogen_ratio),
    )
    _stage_d1_phase_q_nonowned_alias_guard(
        cache_outputs,
        destinations,
        audit.plant,
        (
            :leaf_carbon_to_nitrogen_ratio,
            :stem_carbon_to_nitrogen_ratio,
            :root_carbon_to_nitrogen_ratio,
            :whole_plant_carbon_to_nitrogen_ratio,
        ),
    )
    _stage_d1_phase_q_nonowned_alias_guard(
        cache_outputs,
        destinations,
        audit.budgets,
        (),
    )
    return nothing
end

function _stage_d1_phase_q_require_finite(values, label)
    all(isfinite, values) || throw(ArgumentError("Phase Q $label must be finite"))
    return nothing
end

"""
    _update_stage_d1_carbon_nitrogen_ratios!(cache, audit, state, phase_o,
                                              forcing, parameters)

Update the six source Phase Q carbon-to-nitrogen ratio arrays after a completed
Phase O finalization. Failed calls leave the six audit destinations and the six
cache outputs unchanged and invalidate `cache.ratios_ready`.
Callers run this seam after Phase O and before Phase R. Ratios use [g C g N⁻¹].
Leaf, stem, and root updates use `1000C/N`; leaf includes green plus brown
pools. Whole-plant uses the source-order green, brown, stem, and root sums.
Litter and humus sum the 20 Stage C layers in order before applying `1000C/N`.

Each ratio retains its audit input unless the strict source gates `N > 1e-3`
and `1000C > 1e-3` pass. Leaf additionally requires leaf status other than
four; stem updates only PFT codes 1:7 and 11:12. PFTs 1:12 precede bare litter
and humus. Negative checks use one `else if` chain in leaf, stem, root,
PFT-litter, PFT-humus order; whole-plant and bare ratios are not checked.

The cache owns six output arrays and a fixed 74-scalar candidate scratch. All
candidates validate before the cache outputs and the six audit ratios commit.
No state, finalized plant, forcing, parameter, or nonowned audit array mutates.
Success sets `ratios_ready` last; every call invalidates it before validation.

# Arguments
- `cache`: Private output and 74-scalar candidate buffers.
- `audit`: D1 audit whose six ratio arrays are replaced atomically.
- `state`: Post-Phase-O soil nitrogen and Stage C carbon pools; unchanged.
- `phase_o`: Completed Phase O cache providing the finalized plant snapshot.
- `forcing`: Plant carbon and leaf-status inputs; unchanged.
- `parameters`: Classification and no-moss configuration; unchanged.

# Returns
The ready private Phase Q cache.

# See also
[`_finalize_stage_d1_phase_o!`](@ref), [`_stage_d1_phase_q_cache`](@ref)
"""
function _update_stage_d1_carbon_nitrogen_ratios!(
    cache::CLASSICStageD1PhaseQCache{FT},
    audit::CLASSICStageD1Audit{FT},
    state::CLASSICStageD1State{FT},
    phase_o::CLASSICStageD1PhaseOCache{FT},
    forcing::CLASSICStageD1Forcing{FT},
    parameters::CLASSICStageD1Parameters{FT},
) where {FT}
    cache.ratios_ready = false
    phase_o.finalization_ready ||
        throw(ArgumentError("Phase Q requires completed Phase O finalization"))
    only(parameters.stage_c.moss_type) == Int32(0) ||
        throw(ArgumentError("Phase Q currently supports no moss only"))

    plant_audit = audit.plant
    category_audit = audit.pft_and_bare
    destinations = (
        plant_audit.leaf_carbon_to_nitrogen_ratio,
        plant_audit.stem_carbon_to_nitrogen_ratio,
        plant_audit.root_carbon_to_nitrogen_ratio,
        plant_audit.whole_plant_carbon_to_nitrogen_ratio,
        category_audit.litter_carbon_to_nitrogen_ratio,
        category_audit.humus_carbon_to_nitrogen_ratio,
    )
    cache_outputs = (
        cache.leaf_ratio,
        cache.stem_ratio,
        cache.root_ratio,
        cache.whole_plant_ratio,
        cache.litter_ratio,
        cache.humus_ratio,
    )
    plant = phase_o.plant
    carbon = forcing.plant_carbon
    soil_nitrogen = state.soil_nitrogen
    soil_carbon = state.stage_c.shared_pools
    inputs = (
        plant.green_leaf,
        plant.green_leaf_nonstructural,
        plant.green_leaf_structural,
        plant.brown_leaf,
        plant.stem,
        plant.stem_nonstructural,
        plant.stem_structural,
        plant.root,
        plant.root_nonstructural,
        plant.root_structural,
        plant.moss_biomass,
        carbon.green_leaf,
        carbon.green_leaf_nonstructural,
        carbon.green_leaf_structural,
        carbon.brown_leaf,
        carbon.stem,
        carbon.stem_nonstructural,
        carbon.stem_structural,
        carbon.root,
        carbon.root_nonstructural,
        carbon.root_structural,
        soil_nitrogen.organic_litter,
        soil_nitrogen.organic_soil,
        soil_carbon.litrmass,
        soil_carbon.soilcmas,
    )
    _stage_d1_phase_q_alias_guard(cache_outputs, destinations, inputs, audit)
    for values in destinations
        _stage_d1_phase_q_require_finite(values, "retained audit ratio")
    end
    for values in inputs
        _stage_d1_phase_q_require_finite(values, "pool input")
    end

    leaf_status = forcing.environment.leaf_status
    kinds = parameters.classification.pft_kind_code
    all(status -> status isa Int32, leaf_status) ||
        throw(ArgumentError("Phase Q leaf status must be Int32"))
    for pft in 1:N_PFTS
        kinds[pft] == Int32(pft) ||
            throw(ArgumentError("Phase Q PFT codebook was mutated"))
    end

    candidate = cache.candidates
    for pft in 1:N_PFTS
        candidate[pft] = destinations[1][1, pft]
        candidate[12 + pft] = destinations[2][1, pft]
        candidate[24 + pft] = destinations[3][1, pft]
        candidate[36 + pft] = destinations[4][1, pft]
    end
    for category in 1:N_CATEGORIES
        candidate[48 + category] = destinations[5][1, category]
        candidate[61 + category] = destinations[6][1, category]
    end

    threshold = FT(1e-3)
    carbon_scale = FT(1000)
    for pft in 1:N_PFTS
        green_n = plant.green_leaf[1, pft]
        green_c = carbon.green_leaf[1, pft]
        if green_n > threshold &&
           carbon_scale * green_c > threshold &&
           leaf_status[1, pft] != Int32(4)
            candidate[pft] =
                (green_c + carbon.brown_leaf[1, pft]) * carbon_scale /
                (green_n + plant.brown_leaf[1, pft])
        end

        kind = kinds[pft]
        if kind <= Int32(7) || kind >= Int32(11)
            stem_n = plant.stem[1, pft]
            stem_c = carbon.stem[1, pft]
            if stem_n > threshold && carbon_scale * stem_c > threshold
                candidate[12 + pft] = stem_c * carbon_scale / stem_n
            end
        end

        root_n = plant.root[1, pft]
        root_c = carbon.root[1, pft]
        if root_n > threshold && carbon_scale * root_c > threshold
            candidate[24 + pft] = root_c * carbon_scale / root_n
        end

        total_n =
            plant.green_leaf[1, pft] + plant.brown_leaf[1, pft] +
            plant.stem[1, pft] + plant.root[1, pft]
        total_c =
            carbon_scale *
            (carbon.green_leaf[1, pft] + carbon.brown_leaf[1, pft] +
             carbon.stem[1, pft] + carbon.root[1, pft])
        if total_n > threshold && total_c > threshold
            candidate[36 + pft] = total_c / total_n
        end

        litter_c = zero(FT)
        humus_c = zero(FT)
        for layer in 1:N_SOIL_LAYERS
            litter_c = litter_c + soil_carbon.litrmass[1, pft, layer]
            humus_c = humus_c + soil_carbon.soilcmas[1, pft, layer]
        end
        litter_n = soil_nitrogen.organic_litter[1, pft]
        humus_n = soil_nitrogen.organic_soil[1, pft]
        if litter_n > threshold && carbon_scale * litter_c > threshold
            candidate[48 + pft] = litter_c * carbon_scale / litter_n
        end
        if humus_n > threshold && carbon_scale * humus_c > threshold
            candidate[61 + pft] = humus_c * carbon_scale / humus_n
        end

        if candidate[pft] < zero(FT)
            throw(ArgumentError("Phase Q leaf ratio became negative"))
        elseif candidate[12 + pft] < zero(FT)
            throw(ArgumentError("Phase Q stem ratio became negative"))
        elseif candidate[24 + pft] < zero(FT)
            throw(ArgumentError("Phase Q root ratio became negative"))
        elseif candidate[48 + pft] < zero(FT)
            throw(ArgumentError("Phase Q litter ratio became negative"))
        elseif candidate[61 + pft] < zero(FT)
            throw(ArgumentError("Phase Q humus ratio became negative"))
        end
    end

    bare = N_CATEGORIES
    litter_c = zero(FT)
    humus_c = zero(FT)
    for layer in 1:N_SOIL_LAYERS
        litter_c = litter_c + soil_carbon.litrmass[1, bare, layer]
        humus_c = humus_c + soil_carbon.soilcmas[1, bare, layer]
    end
    litter_n = soil_nitrogen.organic_litter[1, bare]
    humus_n = soil_nitrogen.organic_soil[1, bare]
    if litter_n > threshold && carbon_scale * litter_c > threshold
        candidate[48 + bare] = litter_c * carbon_scale / litter_n
    end
    if humus_n > threshold && carbon_scale * humus_c > threshold
        candidate[61 + bare] = humus_c * carbon_scale / humus_n
    end
    _stage_d1_phase_q_require_finite(candidate, "ratio candidate")

    for pft in 1:N_PFTS
        cache.leaf_ratio[1, pft] = candidate[pft]
        cache.stem_ratio[1, pft] = candidate[12 + pft]
        cache.root_ratio[1, pft] = candidate[24 + pft]
        cache.whole_plant_ratio[1, pft] = candidate[36 + pft]
    end
    for category in 1:N_CATEGORIES
        cache.litter_ratio[1, category] = candidate[48 + category]
        cache.humus_ratio[1, category] = candidate[61 + category]
    end
    for index in eachindex(destinations)
        copyto!(destinations[index], getfield(cache, index))
    end
    cache.ratios_ready = true
    return cache
end
