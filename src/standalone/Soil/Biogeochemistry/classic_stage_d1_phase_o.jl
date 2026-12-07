mutable struct CLASSICStageD1PhaseOCache{FT <: AbstractFloat}
    soil::CLASSICSoilNitrogenState{FT}
    plant::CLASSICPlantNitrogenState{FT}
    vegetation_biomass::Matrix{FT}
    total_bnf::Matrix{FT}
    net_land_flux::Matrix{FT}
    finalization_ready::Bool
end

function _stage_d1_phase_o_cache(::Type{FT}) where {FT <: AbstractFloat}
    soil = CLASSICSoilNitrogenState(
        ntuple(_ -> zeros(FT, 1, N_CATEGORIES), 4)...,
        zeros(FT, 1),
        zeros(FT, 1),
    )
    plant = CLASSICPlantNitrogenState(
        ntuple(_ -> zeros(FT, 1, N_PFTS), 10)...,
        zeros(FT, 1),
    )
    return CLASSICStageD1PhaseOCache(
        soil,
        plant,
        zeros(FT, 1, N_PFTS),
        zeros(FT, 1, N_CATEGORIES),
        zeros(FT, 1, N_CATEGORIES),
        false,
    )
end

function _require_finite_stage_d1_phase_o(values, label)
    all(isfinite, values) ||
        throw(ArgumentError("Phase O $label must be finite"))
    return nothing
end

_stage_d1_positive_zero(value, threshold) =
    abs(value) < threshold ? zero(value) : value

function _sanitize_stage_d1_phase_o!(destination, source, threshold)
    for index in eachindex(source)
        destination[index] = _stage_d1_positive_zero(source[index], threshold)
    end
    return nothing
end

"""
    _finalize_stage_d1_phase_o!(cache, state, audit, plant, parameters)

Finalize source Phase O for one tile. Pool and flux units are inherited from the
D1 state and audit contracts. Audits preserve the source expression order and
values before small-pool sanitation; the terrestrial-N audit retains its source
signed-flux convention.

The caller must supply a plant snapshot that shares neither the cache's plant
object nor any of its component arrays. Soil pools and the three Phase O-owned
audits are mutated only after every candidate validates; the input plant remains
unchanged. The returned plant snapshot is owned by `cache`, may be overwritten by
the next call, and must not be passed back with the same cache. Callers that retain
or advance that snapshot must copy it or alternate caches.

# Arguments
- `cache`: Private Phase O work buffers owned by the caller.
- `state`: Recurrent D1 state whose six soil-N pools are sanitized in place.
- `audit`: D1 audit whose vegetation biomass, total BNF, and signed land flux are
  replaced in place.
- `plant`: Post-litterfall plant-N snapshot; it remains bitwise unchanged and must
  not alias any plant buffer in `cache`.
- `parameters`: D1 parameters providing the no-moss configuration and strict
  small-pool threshold.

# Returns
A cache-owned `CLASSICPlantNitrogenState` containing the sanitized plant pools.

# See also
[`_stage_d1_phase_o_cache`](@ref), [`CLASSICStageD1OrganicTransformationCheckpoint`](@ref)
"""
function _finalize_stage_d1_phase_o!(
    cache::CLASSICStageD1PhaseOCache{FT},
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    plant::CLASSICPlantNitrogenState{FT},
    parameters::CLASSICStageD1Parameters{FT},
) where {FT}
    cache.finalization_ready = false
    plant === cache.plant && throw(
        ArgumentError("Phase O input plant must not be the cache-owned result"),
    )
    plant_components = (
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
    )
    cache_components = (
        cache.plant.green_leaf,
        cache.plant.green_leaf_nonstructural,
        cache.plant.green_leaf_structural,
        cache.plant.brown_leaf,
        cache.plant.stem,
        cache.plant.stem_nonstructural,
        cache.plant.stem_structural,
        cache.plant.root,
        cache.plant.root_nonstructural,
        cache.plant.root_structural,
        cache.plant.moss_biomass,
    )
    for input_component in plant_components
        for cache_component in cache_components
            input_component === cache_component && throw(
                ArgumentError(
                    "Phase O input plant components must not alias the cache",
                ),
            )
        end
    end
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 Phase O currently supports the no-moss acceptance configuration",
        ),
    )
    threshold = parameters.stage_c.stage_b.zero
    isfinite(threshold) && threshold >= zero(FT) || throw(
        ArgumentError(
            "Phase O small-pool threshold must be finite and nonnegative",
        ),
    )

    soil = state.soil_nitrogen
    _require_finite_stage_d1_phase_o(soil.organic_litter, :organic_litter)
    _require_finite_stage_d1_phase_o(soil.organic_soil, :organic_soil)
    _require_finite_stage_d1_phase_o(soil.ammonium, :ammonium)
    _require_finite_stage_d1_phase_o(soil.nitrate, :nitrate)
    _require_finite_stage_d1_phase_o(soil.moss_litter, :moss_litter)
    _require_finite_stage_d1_phase_o(soil.upland_moss_soil, :upland_moss_soil)
    _require_finite_stage_d1_phase_o(plant.green_leaf, :green_leaf)
    _require_finite_stage_d1_phase_o(
        plant.green_leaf_nonstructural,
        :green_leaf_nonstructural,
    )
    _require_finite_stage_d1_phase_o(
        plant.green_leaf_structural,
        :green_leaf_structural,
    )
    _require_finite_stage_d1_phase_o(plant.brown_leaf, :brown_leaf)
    _require_finite_stage_d1_phase_o(plant.stem, :stem)
    _require_finite_stage_d1_phase_o(
        plant.stem_nonstructural,
        :stem_nonstructural,
    )
    _require_finite_stage_d1_phase_o(plant.stem_structural, :stem_structural)
    _require_finite_stage_d1_phase_o(plant.root, :root)
    _require_finite_stage_d1_phase_o(
        plant.root_nonstructural,
        :root_nonstructural,
    )
    _require_finite_stage_d1_phase_o(plant.root_structural, :root_structural)
    _require_finite_stage_d1_phase_o(plant.moss_biomass, :moss_biomass)
    pft_audit = audit.pft_and_bare
    plant_audit = audit.plant
    for field in (
        :free_living_bnf,
        :applied_fertilizer,
        :ammonium_deposition,
        :nitrate_deposition,
        :volatilization,
        :leaching,
        :nitrification_no,
        :nitrification_n2o,
        :denitrification_no,
        :denitrification_n2o,
        :denitrification_n2,
    )
        _require_finite_stage_d1_phase_o(getproperty(pft_audit, field), field)
    end
    _require_finite_stage_d1_phase_o(plant_audit.natural_bnf, "natural BNF")
    _require_finite_stage_d1_phase_o(
        plant_audit.anthropogenic_bnf,
        "anthropogenic BNF",
    )

    biomass = cache.vegetation_biomass
    total_bnf = cache.total_bnf
    net_land = cache.net_land_flux
    for pft in 1:N_PFTS
        biomass[1, pft] =
            plant.green_leaf[1, pft] +
            plant.brown_leaf[1, pft] +
            plant.stem[1, pft] +
            plant.root[1, pft]
        total_bnf[1, pft] =
            pft_audit.free_living_bnf[1, pft] +
            plant_audit.natural_bnf[1, pft] +
            plant_audit.anthropogenic_bnf[1, pft]
    end
    total_bnf[1, N_CATEGORIES] = pft_audit.free_living_bnf[1, N_CATEGORIES]
    for category in 1:N_CATEGORIES
        net_land[1, category] =
            total_bnf[1, category] +
            pft_audit.applied_fertilizer[1, category] +
            pft_audit.ammonium_deposition[1, category] +
            pft_audit.nitrate_deposition[1, category] -
            pft_audit.volatilization[1, category] -
            pft_audit.leaching[1, category] -
            pft_audit.nitrification_no[1, category] -
            pft_audit.nitrification_n2o[1, category] -
            pft_audit.denitrification_no[1, category] -
            pft_audit.denitrification_n2o[1, category] -
            pft_audit.denitrification_n2[1, category]
    end
    _require_finite_stage_d1_phase_o(biomass, "vegetation biomass candidate")
    _require_finite_stage_d1_phase_o(total_bnf, "total BNF candidate")
    _require_finite_stage_d1_phase_o(net_land, "net land flux candidate")

    soil_candidate = cache.soil
    _sanitize_stage_d1_phase_o!(
        soil_candidate.organic_litter,
        soil.organic_litter,
        threshold,
    )
    _sanitize_stage_d1_phase_o!(
        soil_candidate.organic_soil,
        soil.organic_soil,
        threshold,
    )
    _sanitize_stage_d1_phase_o!(
        soil_candidate.ammonium,
        soil.ammonium,
        threshold,
    )
    _sanitize_stage_d1_phase_o!(soil_candidate.nitrate, soil.nitrate, threshold)
    _sanitize_stage_d1_phase_o!(
        soil_candidate.moss_litter,
        soil.moss_litter,
        threshold,
    )
    _sanitize_stage_d1_phase_o!(
        soil_candidate.upland_moss_soil,
        soil.upland_moss_soil,
        threshold,
    )
    plant_candidate = cache.plant
    copyto!(plant_candidate.green_leaf, plant.green_leaf)
    copyto!(
        plant_candidate.green_leaf_nonstructural,
        plant.green_leaf_nonstructural,
    )
    copyto!(plant_candidate.green_leaf_structural, plant.green_leaf_structural)
    copyto!(plant_candidate.brown_leaf, plant.brown_leaf)
    copyto!(plant_candidate.stem, plant.stem)
    copyto!(plant_candidate.stem_nonstructural, plant.stem_nonstructural)
    copyto!(plant_candidate.stem_structural, plant.stem_structural)
    copyto!(plant_candidate.root, plant.root)
    copyto!(plant_candidate.root_nonstructural, plant.root_nonstructural)
    copyto!(plant_candidate.root_structural, plant.root_structural)
    copyto!(plant_candidate.moss_biomass, plant.moss_biomass)
    _sanitize_stage_d1_phase_o!(
        plant_candidate.green_leaf,
        plant.green_leaf,
        threshold,
    )
    _sanitize_stage_d1_phase_o!(plant_candidate.stem, plant.stem, threshold)
    _sanitize_stage_d1_phase_o!(plant_candidate.root, plant.root, threshold)
    _sanitize_stage_d1_phase_o!(
        plant_candidate.moss_biomass,
        plant.moss_biomass,
        threshold,
    )

    copyto!(soil.organic_litter, soil_candidate.organic_litter)
    copyto!(soil.organic_soil, soil_candidate.organic_soil)
    copyto!(soil.ammonium, soil_candidate.ammonium)
    copyto!(soil.nitrate, soil_candidate.nitrate)
    copyto!(soil.moss_litter, soil_candidate.moss_litter)
    copyto!(soil.upland_moss_soil, soil_candidate.upland_moss_soil)
    copyto!(plant_audit.vegetation_nitrogen_biomass, biomass)
    copyto!(pft_audit.total_bnf, total_bnf)
    copyto!(pft_audit.land_nitrogen_limitation_factor, net_land)
    cache.finalization_ready = true
    return plant_candidate
end
