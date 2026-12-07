struct CLASSICStageD1PhasePCache{FT <: AbstractFloat}
    total_no::Matrix{FT}
    total_n2o::Matrix{FT}
    net_mineralization::Matrix{FT}
    total_uptake::Matrix{FT}
    total_litterfall::Matrix{FT}
end

function _stage_d1_phase_p_cache(::Type{FT}) where {FT <: AbstractFloat}
    return CLASSICStageD1PhasePCache(
        zeros(FT, 1, N_CATEGORIES),
        zeros(FT, 1, N_CATEGORIES),
        zeros(FT, 1, N_CATEGORIES),
        zeros(FT, 1, N_PFTS),
        zeros(FT, 1, N_PFTS),
    )
end

function _require_finite_stage_d1_phase_p(values, label)
    all(isfinite, values) ||
        throw(ArgumentError("Phase P $label must be finite"))
    return nothing
end

"""
    _derive_stage_d1_phase_p_diagnostics!(cache, audit)

Derive the five source Phase P diagnostics represented by the frozen D1 audit
contract. PFT categories are evaluated in source order before the bare category;
unrepresented grid-average calculations remain outside this seam.

# Arguments
- `cache`: Private candidate arrays owned by the caller.
- `audit`: D1 audit providing component fluxes and receiving the five derived
  diagnostics after all candidates validate.

# Returns
`nothing`. Only total NO, total N2O, net mineralization, total plant uptake, and
total plant litterfall are mutated.

# See also
[`CLASSICStageD1PFTAndBareAudit`](@ref), [`CLASSICStageD1PlantAudit`](@ref)
"""
function _derive_stage_d1_phase_p_diagnostics!(
    cache::CLASSICStageD1PhasePCache{FT},
    audit::CLASSICStageD1Audit{FT},
) where {FT}
    pft_audit = audit.pft_and_bare
    plant_audit = audit.plant
    _require_finite_stage_d1_phase_p(pft_audit.nitrification_no, :nitrification_no)
    _require_finite_stage_d1_phase_p(pft_audit.denitrification_no, :denitrification_no)
    _require_finite_stage_d1_phase_p(pft_audit.nitrification_n2o, :nitrification_n2o)
    _require_finite_stage_d1_phase_p(pft_audit.denitrification_n2o, :denitrification_n2o)
    _require_finite_stage_d1_phase_p(
        pft_audit.litter_mineralization,
        :litter_mineralization,
    )
    _require_finite_stage_d1_phase_p(
        pft_audit.humus_mineralization,
        :humus_mineralization,
    )
    _require_finite_stage_d1_phase_p(
        pft_audit.ammonium_immobilization,
        :ammonium_immobilization,
    )
    _require_finite_stage_d1_phase_p(
        pft_audit.nitrate_immobilization,
        :nitrate_immobilization,
    )
    _require_finite_stage_d1_phase_p(
        plant_audit.potential_ammonium_uptake,
        :potential_ammonium_uptake,
    )
    _require_finite_stage_d1_phase_p(
        plant_audit.potential_nitrate_uptake,
        :potential_nitrate_uptake,
    )
    _require_finite_stage_d1_phase_p(
        plant_audit.actual_ammonium_uptake,
        :actual_ammonium_uptake,
    )
    _require_finite_stage_d1_phase_p(
        plant_audit.actual_nitrate_uptake,
        :actual_nitrate_uptake,
    )
    _require_finite_stage_d1_phase_p(
        plant_audit.leaf_nitrogen_litterfall,
        :leaf_nitrogen_litterfall,
    )
    _require_finite_stage_d1_phase_p(
        plant_audit.stem_nitrogen_litterfall,
        :stem_nitrogen_litterfall,
    )
    _require_finite_stage_d1_phase_p(
        plant_audit.root_nitrogen_litterfall,
        :root_nitrogen_litterfall,
    )

    for pft in 1:N_PFTS
        cache.total_no[1, pft] =
            pft_audit.nitrification_no[1, pft] +
            pft_audit.denitrification_no[1, pft]
        cache.total_n2o[1, pft] =
            pft_audit.nitrification_n2o[1, pft] +
            pft_audit.denitrification_n2o[1, pft]
        cache.total_uptake[1, pft] =
            plant_audit.potential_ammonium_uptake[1, pft] +
            plant_audit.potential_nitrate_uptake[1, pft] +
            plant_audit.actual_ammonium_uptake[1, pft] +
            plant_audit.actual_nitrate_uptake[1, pft]
        cache.total_litterfall[1, pft] =
            plant_audit.leaf_nitrogen_litterfall[1, pft] +
            plant_audit.stem_nitrogen_litterfall[1, pft] +
            plant_audit.root_nitrogen_litterfall[1, pft]
        cache.net_mineralization[1, pft] =
            pft_audit.litter_mineralization[1, pft] +
            pft_audit.humus_mineralization[1, pft] -
            pft_audit.ammonium_immobilization[1, pft] -
            pft_audit.nitrate_immobilization[1, pft]
    end
    bare = N_CATEGORIES
    cache.total_no[1, bare] =
        pft_audit.nitrification_no[1, bare] +
        pft_audit.denitrification_no[1, bare]
    cache.total_n2o[1, bare] =
        pft_audit.nitrification_n2o[1, bare] +
        pft_audit.denitrification_n2o[1, bare]
    cache.net_mineralization[1, bare] =
        pft_audit.litter_mineralization[1, bare] +
        pft_audit.humus_mineralization[1, bare] -
        pft_audit.ammonium_immobilization[1, bare] -
        pft_audit.nitrate_immobilization[1, bare]

    _require_finite_stage_d1_phase_p(cache.total_no, "total NO candidate")
    _require_finite_stage_d1_phase_p(cache.total_n2o, "total N2O candidate")
    _require_finite_stage_d1_phase_p(
        cache.net_mineralization,
        "net mineralization candidate",
    )
    _require_finite_stage_d1_phase_p(cache.total_uptake, "total uptake candidate")
    _require_finite_stage_d1_phase_p(
        cache.total_litterfall,
        "total litterfall candidate",
    )

    copyto!(pft_audit.total_no, cache.total_no)
    copyto!(pft_audit.total_n2o, cache.total_n2o)
    copyto!(pft_audit.net_mineralization, cache.net_mineralization)
    copyto!(plant_audit.total_nitrogen_uptake, cache.total_uptake)
    copyto!(plant_audit.total_nitrogen_litterfall, cache.total_litterfall)
    return nothing
end
