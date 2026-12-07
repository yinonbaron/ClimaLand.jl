mutable struct CLASSICStageD1PhasePBalanceCache{FT <: AbstractFloat}
    green_leaf::Vector{FT}
    green_leaf_nonstructural::Vector{FT}
    green_leaf_structural::Vector{FT}
    brown_leaf::Vector{FT}
    stem::Vector{FT}
    stem_nonstructural::Vector{FT}
    stem_structural::Vector{FT}
    root::Vector{FT}
    root_nonstructural::Vector{FT}
    root_structural::Vector{FT}
    ammonium_uptake::Vector{FT}
    nitrate_uptake::Vector{FT}
    leaf_net_change::Vector{FT}
    stem_net_change::Vector{FT}
    root_net_change::Vector{FT}
    leaf_litterfall::Vector{FT}
    stem_litterfall::Vector{FT}
    root_litterfall::Vector{FT}
    green_to_brown_leaf::Vector{FT}
    volatilization::Vector{FT}
    nitrification::Vector{FT}
    nitrification_no::Vector{FT}
    nitrification_n2o::Vector{FT}
    denitrification::Vector{FT}
    leaching::Vector{FT}
    humification::Vector{FT}
    litter_mineralization::Vector{FT}
    humus_mineralization::Vector{FT}
    ammonium_immobilization::Vector{FT}
    nitrate_immobilization::Vector{FT}
    free_living_bnf::Vector{FT}
    candidates::StaticArrays.MVector{31, FT}
    balance_ready::Bool
end

function _stage_d1_phase_p_balance_cache(::Type{FT}) where {FT <: AbstractFloat}
    return CLASSICStageD1PhasePBalanceCache(
        ntuple(_ -> zeros(FT, 1), 31)...,
        zero(StaticArrays.MVector{31, FT}),
        false,
    )
end

function _require_finite_stage_d1_phase_p_balance(values)
    for (index, value) in enumerate(values)
        isfinite(value) ||
            throw(ArgumentError("Phase P balance candidate $index must be finite"))
    end
    return nothing
end

"""
    _aggregate_stage_d1_phase_p_balance!(cache, grid_soil, uptake, post_allocation,
                                         plant, audit, forcing, parameters)

Compute the exact no-moss Phase P grid quantities consumed by source Phase S
after the four soil pools owned by the P2a cache. PFT-only quantities and the
PFT-plus-bare flux quantities preserve their distinct source weighting domains.

# Arguments
- `cache`: Private output buffers committed after all scalar candidates validate.
- `grid_soil`: Ready P2a cache binding the source-order bare fraction.
- `uptake`: Ready Phase J cache providing corrected ammonium and nitrate uptake.
- `post_allocation`: Ready Phase K3 cache providing corrected final net changes.
- `plant`: Post-Phase-O plant snapshot; it remains unchanged.
- `audit`: D1 component audits; they remain unchanged.
- `forcing`: D1 forcing providing canopy fractions; it remains unchanged.
- `parameters`: D1 parameters providing the no-moss switch.

# Returns
The cache containing 19 PFT-weighted and 12 PFT-plus-bare weighted quantities.

# See also
[`_aggregate_stage_d1_phase_p_grid_soil!`](@ref),
[`_derive_stage_d1_phase_p_diagnostics!`](@ref)
"""
function _aggregate_stage_d1_phase_p_balance!(
    cache::CLASSICStageD1PhasePBalanceCache{FT},
    grid_soil::CLASSICStageD1PhasePGridSoilCache{FT},
    uptake::CLASSICStageD1PlantExchangeCache{FT},
    post_allocation::CLASSICStageD1PostAllocationCache{FT},
    plant::CLASSICPlantNitrogenState{FT},
    audit::CLASSICStageD1Audit{FT},
    forcing::CLASSICStageD1Forcing{FT},
    parameters::CLASSICStageD1Parameters{FT},
) where {FT}
    cache.balance_ready = false
    grid_soil.grid_soil_ready ||
        throw(ArgumentError("Phase P balance requires completed P2a aggregation"))
    uptake.uptake_ready ||
        throw(ArgumentError("Phase P balance requires completed Phase J uptake"))
    post_allocation.allocation_applied_ready ||
        throw(ArgumentError("Phase P balance requires completed Phase K3 allocation"))
    only(parameters.stage_c.moss_type) == Int32(0) ||
        throw(ArgumentError("Phase P balance currently supports no moss only"))
    cover = forcing.stage_c.stage_b.fcancmx
    _require_finite_stage_d1_phase_p(cover, "canopy fraction")
    bare_fraction = one(FT)
    for pft in 1:N_PFTS
        bare_fraction = bare_fraction - cover[1, pft]
    end
    isfinite(bare_fraction) ||
        throw(ArgumentError("Phase P balance bare fraction must be finite"))
    bare_fraction === grid_soil.bare_fraction[1] ||
        throw(ArgumentError("Phase P balance P2a cache is stale"))

    plant_audit = audit.plant
    pft_audit = audit.pft_and_bare
    pft_only_values = (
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
        uptake.total_ammonium_uptake,
        uptake.total_nitrate_uptake,
        post_allocation.leaf_net_change,
        post_allocation.stem_net_change,
        post_allocation.root_net_change,
        plant_audit.leaf_nitrogen_litterfall,
        plant_audit.stem_nitrogen_litterfall,
        plant_audit.root_nitrogen_litterfall,
        plant_audit.grass_green_to_brown_leaf_nitrogen,
    )
    category_values = (
        pft_audit.volatilization,
        pft_audit.nitrification,
        pft_audit.nitrification_no,
        pft_audit.nitrification_n2o,
        pft_audit.denitrification,
        pft_audit.leaching,
        pft_audit.humification,
        pft_audit.litter_mineralization,
        pft_audit.humus_mineralization,
        pft_audit.ammonium_immobilization,
        pft_audit.nitrate_immobilization,
        pft_audit.free_living_bnf,
    )
    for values in pft_only_values
        _require_finite_stage_d1_phase_p(values, "PFT balance input")
    end
    for values in category_values
        _require_finite_stage_d1_phase_p(values, "category balance input")
    end

    candidates = cache.candidates
    fill!(candidates, zero(FT))
    for pft in 1:N_PFTS
        fraction = cover[1, pft]
        for index in 1:19
            candidates[index] =
                candidates[index] + pft_only_values[index][1, pft] * fraction
        end
        for index in 1:12
            candidates[index + 19] =
                candidates[index + 19] + category_values[index][1, pft] * fraction
        end
    end
    bare = N_CATEGORIES
    for index in 1:12
        candidates[index + 19] =
            candidates[index + 19] +
            category_values[index][1, bare] * bare_fraction
    end
    _require_finite_stage_d1_phase_p_balance(candidates)

    destinations = ntuple(index -> getfield(cache, index), Val(31))
    for index in 1:31
        destinations[index][1] = candidates[index]
    end
    cache.balance_ready = true
    return cache
end
