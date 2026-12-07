mutable struct CLASSICStageD1PhaseRCache{FT <: AbstractFloat}
    vcmax_reduction::Matrix{FT}
    candidates::StaticArrays.MVector{12, FT}
    reduction_ready::Bool
end

function _stage_d1_phase_r_cache(::Type{FT}) where {FT <: AbstractFloat}
    return CLASSICStageD1PhaseRCache(
        zeros(FT, 1, N_PFTS),
        zero(StaticArrays.MVector{12, FT}),
        false,
    )
end

function _stage_d1_phase_r_nonowned_alias_guard(
    output,
    destination,
    group,
    owned_fields,
)
    for field in propertynames(group)
        if field ∉ owned_fields
            value = getproperty(group, field)
            if size(value) == size(destination)
                destination === value && throw(
                    ArgumentError(
                        "Phase R audit must not alias nonowned audits",
                    ),
                )
                output === value && throw(
                    ArgumentError(
                        "Phase R cache output must not alias nonowned audits",
                    ),
                )
            end
        end
    end
    return nothing
end

function _stage_d1_phase_r_alias_guard(output, destination, ratios, audit)
    output === destination &&
        throw(ArgumentError("Phase R cache output must not alias its audit"))
    for ratio in ratios
        destination === ratio &&
            throw(ArgumentError("Phase R audit must not alias Phase Q ratios"))
        output === ratio &&
            throw(ArgumentError("Phase R cache output must not alias Phase Q ratios"))
    end
    _stage_d1_phase_r_nonowned_alias_guard(
        output,
        destination,
        audit.pft_and_bare,
        (),
    )
    _stage_d1_phase_r_nonowned_alias_guard(
        output,
        destination,
        audit.plant,
        (:vcmax_reduction_coefficient,),
    )
    _stage_d1_phase_r_nonowned_alias_guard(
        output,
        destination,
        audit.budgets,
        (),
    )
    return nothing
end

"""
    _derive_stage_d1_vcmax_reduction!(cache, audit, phase_q, parameters)

Derive the vascular Phase R Vcmax reduction coefficient after a ready Phase Q
and before Phase S. The output is dimensionless. Ratios below 2000 and strictly
above their class maximum contribute an excess; all other excesses are +0.
Non-grass codes 1:7 and 11:12 use leaf, stem, and root inverse-maximum
weights. Grass codes 8:10 use leaf and root only. Each coefficient preserves
the source order `max(0, min(1, exp(-k * weighted_excess)))`.
This follows equations 31–33 in Asaadi and Arora (2021),
https://doi.org/10.5194/bg-2020-147.

The cache owns one `[tile,pft]` output and a fixed 12-scalar candidate scratch.
Every candidate validates before the cache and the sole audit destination
commit. A call invalidates readiness first and sets it last; Phase Q ratios,
parameters, and every nonowned audit remain unchanged.

# Arguments
- `cache`: Private coefficient output, candidate scratch, and readiness marker.
- `audit`: D1 audit; only `plant.vcmax_reduction_coefficient` mutates on success.
- `phase_q`: Ready, read-only Phase Q ratio cache [g C g N⁻¹].
- `parameters`: Read-only maxima, class mapping, and exponential coefficient.

# Returns
The ready private Phase R cache.

# See also
[`_update_stage_d1_carbon_nitrogen_ratios!`](@ref), [`_stage_d1_phase_r_cache`](@ref)
"""
function _derive_stage_d1_vcmax_reduction!(
    cache::CLASSICStageD1PhaseRCache{FT},
    audit::CLASSICStageD1Audit{FT},
    phase_q::CLASSICStageD1PhaseQCache{FT},
    parameters::CLASSICStageD1Parameters{FT},
) where {FT}
    cache.reduction_ready = false
    phase_q.ratios_ready ||
        throw(ArgumentError("Phase R requires completed Phase Q ratios"))
    only(parameters.stage_c.moss_type) == Int32(0) ||
        throw(ArgumentError("Phase R currently supports no moss only"))

    destination = audit.plant.vcmax_reduction_coefficient
    consumed_ratios = (phase_q.leaf_ratio, phase_q.stem_ratio, phase_q.root_ratio)
    phase_q_outputs = (
        phase_q.leaf_ratio,
        phase_q.stem_ratio,
        phase_q.root_ratio,
        phase_q.whole_plant_ratio,
        phase_q.litter_ratio,
        phase_q.humus_ratio,
    )
    _stage_d1_phase_r_alias_guard(
        cache.vcmax_reduction,
        destination,
        phase_q_outputs,
        audit,
    )
    for ratio in consumed_ratios
        all(isfinite, ratio) ||
            throw(ArgumentError("Phase R ratios must be finite"))
    end

    maxima = (
        parameters.pft.maximum_leaf_carbon_to_nitrogen_ratio,
        parameters.pft.maximum_stem_carbon_to_nitrogen_ratio,
        parameters.pft.maximum_root_carbon_to_nitrogen_ratio,
    )
    for values in maxima
        all(isfinite, values) ||
            throw(ArgumentError("Phase R maximum ratios must be finite"))
    end
    coefficient = parameters.scalar.vcmax_reduction_coefficient
    isfinite(coefficient) ||
        throw(ArgumentError("Phase R reduction coefficient must be finite"))
    sort = parameters.stage_c.stage_b.sort
    for pft in 1:N_PFTS
        Int32(1) <= sort[pft] <= Int32(N_PARAMETER_PFTS) ||
            throw(ArgumentError("Phase R sort mapping is out of bounds"))
        parameters.classification.pft_kind_code[pft] == Int32(pft) ||
            throw(ArgumentError("Phase R PFT codebook was mutated"))
    end

    candidates = cache.candidates
    fill!(candidates, zero(FT))
    for pft in 1:N_PFTS
        parameter_index = sort[pft]
        leaf_maximum = maxima[1][parameter_index]
        stem_maximum = maxima[2][parameter_index]
        root_maximum = maxima[3][parameter_index]
        leaf_excess = zero(FT)
        stem_excess = zero(FT)
        root_excess = zero(FT)
        leaf_ratio = phase_q.leaf_ratio[1, pft]
        stem_ratio = phase_q.stem_ratio[1, pft]
        root_ratio = phase_q.root_ratio[1, pft]
        if leaf_ratio < FT(2000) && leaf_ratio > leaf_maximum
            leaf_excess = leaf_ratio - leaf_maximum
        end

        kind = parameters.classification.pft_kind_code[pft]
        weighted_excess = zero(FT)
        if kind <= Int32(7) || kind >= Int32(11)
            if stem_ratio < FT(2000) && stem_ratio > stem_maximum
                stem_excess = stem_ratio - stem_maximum
            end
            if root_ratio < FT(2000) && root_ratio > root_maximum
                root_excess = root_ratio - root_maximum
            end
            weight_sum =
                inv(leaf_maximum) + inv(stem_maximum) + inv(root_maximum)
            leaf_weight = zero(FT)
            stem_weight = zero(FT)
            root_weight = zero(FT)
            if weight_sum > zero(FT)
                leaf_weight = inv(leaf_maximum) / weight_sum
                stem_weight = inv(stem_maximum) / weight_sum
                root_weight = inv(root_maximum) / weight_sum
            end
            weighted_excess =
                leaf_excess * leaf_weight + stem_excess * stem_weight +
                root_excess * root_weight
        else
            if root_ratio < FT(2000) && root_ratio > root_maximum
                root_excess = root_ratio - root_maximum
            end
            weight_sum = inv(leaf_maximum) + inv(root_maximum)
            leaf_weight = zero(FT)
            root_weight = zero(FT)
            if weight_sum > zero(FT)
                leaf_weight = inv(leaf_maximum) / weight_sum
                root_weight = inv(root_maximum) / weight_sum
            end
            weighted_excess =
                leaf_excess * leaf_weight + root_excess * root_weight
        end
        candidates[pft] = max(
            zero(FT),
            min(one(FT), exp(-coefficient * weighted_excess)),
        )
    end
    all(isfinite, candidates) ||
        throw(ArgumentError("Phase R coefficient candidate must be finite"))

    for pft in 1:N_PFTS
        cache.vcmax_reduction[1, pft] = candidates[pft]
    end
    copyto!(destination, cache.vcmax_reduction)
    cache.reduction_ready = true
    return cache
end
