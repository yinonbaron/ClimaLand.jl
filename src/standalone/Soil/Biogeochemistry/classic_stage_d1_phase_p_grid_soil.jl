mutable struct CLASSICStageD1PhasePGridSoilCache{FT <: AbstractFloat}
    bare_fraction::Vector{FT}
    ammonium::Vector{FT}
    nitrate::Vector{FT}
    organic_litter::Vector{FT}
    organic_soil::Vector{FT}
    grid_soil_ready::Bool
end

function _stage_d1_phase_p_grid_soil_cache(::Type{FT}) where {FT <: AbstractFloat}
    return CLASSICStageD1PhasePGridSoilCache(ntuple(_ -> zeros(FT, 1), 5)..., false)
end

"""
    _aggregate_stage_d1_phase_p_grid_soil!(cache, state, forcing, parameters)

Compute the source Phase P bare fraction and the four no-moss grid-average soil
nitrogen pools. PFTs accumulate in source order before the bare contribution.

# Arguments
- `cache`: Private output buffers committed only after candidate validation.
- `state`: Post-Phase-O D1 state; it remains unchanged.
- `forcing`: D1 forcing providing canopy fractions; it remains unchanged.
- `parameters`: D1 parameters providing the no-moss acceptance switch.

# Returns
The cache containing bare fraction and grid-average ammonium, nitrate, organic
litter nitrogen, and organic soil nitrogen.

# See also
[`_derive_stage_d1_phase_p_diagnostics!`](@ref), [`CLASSICStageD1State`](@ref)
"""
function _aggregate_stage_d1_phase_p_grid_soil!(
    cache::CLASSICStageD1PhasePGridSoilCache{FT},
    state::CLASSICStageD1State{FT},
    forcing::CLASSICStageD1Forcing{FT},
    parameters::CLASSICStageD1Parameters{FT},
) where {FT}
    cache.grid_soil_ready = false
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 Phase P grid aggregation currently supports no moss only",
        ),
    )
    cover = forcing.stage_c.stage_b.fcancmx
    _require_finite_stage_d1_phase_p(cover, "canopy fraction")
    soil = state.soil_nitrogen
    _require_finite_stage_d1_phase_p(soil.ammonium, :ammonium)
    _require_finite_stage_d1_phase_p(soil.nitrate, :nitrate)
    _require_finite_stage_d1_phase_p(soil.organic_litter, :organic_litter)
    _require_finite_stage_d1_phase_p(soil.organic_soil, :organic_soil)

    bare_fraction = one(FT)
    ammonium = zero(FT)
    nitrate = zero(FT)
    organic_litter = zero(FT)
    organic_soil = zero(FT)
    for pft in 1:N_PFTS
        fraction = cover[1, pft]
        ammonium = ammonium + soil.ammonium[1, pft] * fraction
        nitrate = nitrate + soil.nitrate[1, pft] * fraction
        organic_litter = organic_litter + soil.organic_litter[1, pft] * fraction
        organic_soil = organic_soil + soil.organic_soil[1, pft] * fraction
        bare_fraction = bare_fraction - fraction
    end
    isfinite(bare_fraction) ||
        throw(ArgumentError("Phase P bare fraction candidate must be finite"))
    bare = N_CATEGORIES
    ammonium = ammonium + soil.ammonium[1, bare] * bare_fraction
    nitrate = nitrate + soil.nitrate[1, bare] * bare_fraction
    organic_litter =
        organic_litter + soil.organic_litter[1, bare] * bare_fraction
    organic_soil = organic_soil + soil.organic_soil[1, bare] * bare_fraction
    all(isfinite, (ammonium, nitrate, organic_litter, organic_soil)) ||
        throw(ArgumentError("Phase P grid-soil candidates must be finite"))

    cache.bare_fraction[1] = bare_fraction
    cache.ammonium[1] = ammonium
    cache.nitrate[1] = nitrate
    cache.organic_litter[1] = organic_litter
    cache.organic_soil[1] = organic_soil
    cache.grid_soil_ready = true
    return cache
end
