"""
    CLASSICStageD1PhaseSCache{FT}

Store Phase S budget candidates, published residuals, and completion state.
The five residual groups reproduce the frozen trajectory definitions and are
independent of the source `balnit` acceptance differences. The fixed 52-value
scratch permits validation before any residual is published.

# Fields
- `ammonium_residual`: Absolute mineral-ammonium residual by PFT and bare
  category, with shape `[1, 13]` [g N m⁻²].
- `nitrate_residual`: Absolute mineral-nitrate residual by PFT and bare
  category, with shape `[1, 13]` [g N m⁻²].
- `plant_residual`: Absolute vegetation residual by PFT, with shape `[1, 12]`
  [g N m⁻²].
- `organic_residual`: Absolute combined litter-and-soil residual by PFT and
  bare category, with shape `[1, 13]` [g N m⁻²].
- `coupled_residual`: Absolute tile-weighted coupled residual, with shape `[1]`
  [g N m⁻²].
- `candidates`: Fixed scratch containing the 52 residual candidates before
  atomic publication [g N m⁻²].
- `balance_ready`: Indicate that source checks and residual publication
  completed successfully [-].

See also [`_stage_d1_phase_s_cache`](@ref),
[`_apply_stage_d1_phase_s!`](@ref).
"""
mutable struct CLASSICStageD1PhaseSCache{FT <: AbstractFloat}
    ammonium_residual::Matrix{FT}
    nitrate_residual::Matrix{FT}
    plant_residual::Matrix{FT}
    organic_residual::Matrix{FT}
    coupled_residual::Vector{FT}
    candidates::StaticArrays.MVector{52, FT}
    balance_ready::Bool
end

function _stage_d1_phase_s_cache(::Type{FT}) where {FT <: AbstractFloat}
    return CLASSICStageD1PhaseSCache(
        zeros(FT, 1, N_CATEGORIES),
        zeros(FT, 1, N_CATEGORIES),
        zeros(FT, 1, N_PFTS),
        zeros(FT, 1, N_CATEGORIES),
        zeros(FT, 1),
        zero(StaticArrays.MVector{52, FT}),
        false,
    )
end

function _require_finite_stage_d1_phase_s(values, label)
    for value in values
        isfinite(value) || throw(ArgumentError("Phase S $label must be finite"))
    end
    return nothing
end

function _compute_stage_d1_phase_s_budgets!(
    candidates::StaticArrays.MVector{52, FT},
    phase_o::CLASSICStageD1PhaseOCache{FT},
    baseline::CLASSICStageD1NitrogenInitializationCheckpoint{FT},
    audit::CLASSICStageD1Audit{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    soil = phase_o.soil
    plant = phase_o.plant
    baseline_soil = baseline.soil_nitrogen
    baseline_plant = baseline.plant_nitrogen
    pft_audit = audit.pft_and_bare
    plant_audit = audit.plant

    for category in 1:N_CATEGORIES
        expected_ammonium =
            baseline_soil.ammonium[1, category] +
            pft_audit.applied_fertilizer[1, category] +
            pft_audit.ammonium_deposition[1, category] -
            pft_audit.volatilization[1, category] -
            pft_audit.nitrification[1, category] -
            pft_audit.nitrification_no[1, category] -
            pft_audit.nitrification_n2o[1, category] +
            pft_audit.litter_mineralization[1, category] +
            pft_audit.humus_mineralization[1, category] -
            pft_audit.ammonium_immobilization[1, category]
        if category <= N_PFTS
            expected_ammonium -=
                plant_audit.potential_ammonium_uptake[1, category] +
                plant_audit.actual_ammonium_uptake[1, category]
        end
        candidates[category] =
            abs(soil.ammonium[1, category] - expected_ammonium)

        expected_nitrate =
            baseline_soil.nitrate[1, category] +
            pft_audit.nitrate_deposition[1, category] +
            pft_audit.nitrification[1, category] -
            pft_audit.denitrification[1, category] -
            pft_audit.leaching[1, category] -
            pft_audit.nitrate_immobilization[1, category]
        if category <= N_PFTS
            expected_nitrate -=
                plant_audit.potential_nitrate_uptake[1, category] +
                plant_audit.actual_nitrate_uptake[1, category]
        end
        candidates[N_CATEGORIES + category] =
            abs(soil.nitrate[1, category] - expected_nitrate)

        post_organic =
            soil.organic_litter[1, category] + soil.organic_soil[1, category]
        baseline_organic =
            baseline_soil.organic_litter[1, category] +
            baseline_soil.organic_soil[1, category]
        expected_organic =
            baseline_organic +
            pft_audit.free_living_bnf[1, category] -
            pft_audit.litter_mineralization[1, category] -
            pft_audit.humus_mineralization[1, category] +
            pft_audit.ammonium_immobilization[1, category] +
            pft_audit.nitrate_immobilization[1, category]
        if category <= N_PFTS
            expected_organic +=
                plant_audit.leaf_nitrogen_litterfall[1, category] +
                plant_audit.stem_nitrogen_litterfall[1, category] +
                plant_audit.root_nitrogen_litterfall[1, category]
        end
        candidates[2 * N_CATEGORIES + N_PFTS + category] =
            abs(post_organic - expected_organic)
    end

    for pft in 1:N_PFTS
        post_plant =
            plant.green_leaf[1, pft] +
            plant.brown_leaf[1, pft] +
            plant.stem[1, pft] +
            plant.root[1, pft]
        baseline_plant_total =
            baseline_plant.green_leaf[1, pft] +
            baseline_plant.brown_leaf[1, pft] +
            baseline_plant.stem[1, pft] +
            baseline_plant.root[1, pft]
        ammonium_uptake =
            plant_audit.potential_ammonium_uptake[1, pft] +
            plant_audit.actual_ammonium_uptake[1, pft]
        nitrate_uptake =
            plant_audit.potential_nitrate_uptake[1, pft] +
            plant_audit.actual_nitrate_uptake[1, pft]
        uptake = ammonium_uptake + nitrate_uptake
        expected_plant =
            baseline_plant_total +
            uptake +
            plant_audit.natural_bnf[1, pft] +
            plant_audit.anthropogenic_bnf[1, pft] -
            plant_audit.leaf_nitrogen_litterfall[1, pft] -
            plant_audit.stem_nitrogen_litterfall[1, pft] -
            plant_audit.root_nitrogen_litterfall[1, pft]
        candidates[2 * N_CATEGORIES + pft] = abs(post_plant - expected_plant)
    end

    cover = forcing.stage_c.stage_b.fcancmx
    bare_fraction = one(FT) - sum(cover)
    post_soil_total = sum(1:N_PFTS) do pft
        (
            soil.ammonium[1, pft] +
            soil.nitrate[1, pft] +
            soil.organic_litter[1, pft] +
            soil.organic_soil[1, pft]
        ) * cover[1, pft]
    end
    post_soil_total +=
        (
            soil.ammonium[1, N_CATEGORIES] +
            soil.nitrate[1, N_CATEGORIES] +
            soil.organic_litter[1, N_CATEGORIES] +
            soil.organic_soil[1, N_CATEGORIES]
        ) * bare_fraction
    baseline_soil_total = sum(1:N_PFTS) do pft
        (
            baseline_soil.ammonium[1, pft] +
            baseline_soil.nitrate[1, pft] +
            baseline_soil.organic_litter[1, pft] +
            baseline_soil.organic_soil[1, pft]
        ) * cover[1, pft]
    end
    baseline_soil_total +=
        (
            baseline_soil.ammonium[1, N_CATEGORIES] +
            baseline_soil.nitrate[1, N_CATEGORIES] +
            baseline_soil.organic_litter[1, N_CATEGORIES] +
            baseline_soil.organic_soil[1, N_CATEGORIES]
        ) * bare_fraction
    post_plant_total = sum(1:N_PFTS) do pft
        (
            plant.green_leaf[1, pft] +
            plant.brown_leaf[1, pft] +
            plant.stem[1, pft] +
            plant.root[1, pft]
        ) * cover[1, pft]
    end
    baseline_plant_total = sum(1:N_PFTS) do pft
        (
            baseline_plant.green_leaf[1, pft] +
            baseline_plant.brown_leaf[1, pft] +
            baseline_plant.stem[1, pft] +
            baseline_plant.root[1, pft]
        ) * cover[1, pft]
    end
    external_total = sum(1:N_PFTS) do pft
        (
            pft_audit.total_bnf[1, pft] +
            pft_audit.applied_fertilizer[1, pft] +
            pft_audit.ammonium_deposition[1, pft] +
            pft_audit.nitrate_deposition[1, pft] -
            pft_audit.volatilization[1, pft] -
            pft_audit.leaching[1, pft] -
            pft_audit.nitrification_no[1, pft] -
            pft_audit.nitrification_n2o[1, pft] -
            pft_audit.denitrification[1, pft]
        ) * cover[1, pft]
    end
    external_total +=
        (
            pft_audit.total_bnf[1, N_CATEGORIES] +
            pft_audit.applied_fertilizer[1, N_CATEGORIES] +
            pft_audit.ammonium_deposition[1, N_CATEGORIES] +
            pft_audit.nitrate_deposition[1, N_CATEGORIES] -
            pft_audit.volatilization[1, N_CATEGORIES] -
            pft_audit.leaching[1, N_CATEGORIES] -
            pft_audit.nitrification_no[1, N_CATEGORIES] -
            pft_audit.nitrification_n2o[1, N_CATEGORIES] -
            pft_audit.denitrification[1, N_CATEGORIES]
        ) * bare_fraction
    post_total = post_soil_total + post_plant_total
    baseline_total = baseline_soil_total + baseline_plant_total
    candidates[52] = abs(post_total - (baseline_total + external_total))
    return nothing
end

function _prepare_stage_d1_phase_s_budgets!(
    cache::CLASSICStageD1PhaseSCache{FT},
    phase_o::CLASSICStageD1PhaseOCache{FT},
    baseline::CLASSICStageD1NitrogenInitializationCheckpoint{FT},
    audit::CLASSICStageD1Audit{FT},
    forcing::CLASSICStageD1Forcing{FT},
    parameters::CLASSICStageD1Parameters{FT},
) where {FT}
    cache.balance_ready = false
    phase_o.finalization_ready ||
        throw(ArgumentError("Phase S requires completed Phase O finalization"))
    only(parameters.stage_c.moss_type) == Int32(0) ||
        throw(ArgumentError("Phase S currently supports no moss only"))

    soil = phase_o.soil
    plant = phase_o.plant
    baseline_soil = baseline.soil_nitrogen
    baseline_plant = baseline.plant_nitrogen
    pft_audit = audit.pft_and_bare
    plant_audit = audit.plant
    for (values, label) in (
        (soil.ammonium, "post ammonium"),
        (soil.nitrate, "post nitrate"),
        (soil.organic_litter, "post organic litter"),
        (soil.organic_soil, "post organic soil"),
        (plant.green_leaf, "post green leaf"),
        (plant.brown_leaf, "post brown leaf"),
        (plant.stem, "post stem"),
        (plant.root, "post root"),
        (baseline_soil.ammonium, "baseline ammonium"),
        (baseline_soil.nitrate, "baseline nitrate"),
        (baseline_soil.organic_litter, "baseline organic litter"),
        (baseline_soil.organic_soil, "baseline organic soil"),
        (baseline_plant.green_leaf, "baseline green leaf"),
        (baseline_plant.brown_leaf, "baseline brown leaf"),
        (baseline_plant.stem, "baseline stem"),
        (baseline_plant.root, "baseline root"),
        (pft_audit.total_bnf, "total BNF"),
        (pft_audit.free_living_bnf, "free-living BNF"),
        (pft_audit.applied_fertilizer, "fertilizer"),
        (pft_audit.ammonium_deposition, "ammonium deposition"),
        (pft_audit.nitrate_deposition, "nitrate deposition"),
        (pft_audit.volatilization, "volatilization"),
        (pft_audit.nitrification, "nitrification"),
        (pft_audit.nitrification_no, "nitrification NO"),
        (pft_audit.nitrification_n2o, "nitrification N2O"),
        (pft_audit.denitrification, "denitrification"),
        (pft_audit.leaching, "leaching"),
        (pft_audit.litter_mineralization, "litter mineralization"),
        (pft_audit.humus_mineralization, "humus mineralization"),
        (pft_audit.ammonium_immobilization, "ammonium immobilization"),
        (pft_audit.nitrate_immobilization, "nitrate immobilization"),
        (plant_audit.potential_ammonium_uptake, "passive ammonium uptake"),
        (plant_audit.actual_ammonium_uptake, "active ammonium uptake"),
        (plant_audit.potential_nitrate_uptake, "passive nitrate uptake"),
        (plant_audit.actual_nitrate_uptake, "active nitrate uptake"),
        (plant_audit.natural_bnf, "natural BNF"),
        (plant_audit.anthropogenic_bnf, "anthropogenic BNF"),
        (plant_audit.leaf_nitrogen_litterfall, "leaf litterfall"),
        (plant_audit.stem_nitrogen_litterfall, "stem litterfall"),
        (plant_audit.root_nitrogen_litterfall, "root litterfall"),
        (forcing.stage_c.stage_b.fcancmx, "canopy fraction"),
    )
        _require_finite_stage_d1_phase_s(values, label)
    end

    _compute_stage_d1_phase_s_budgets!(
        cache.candidates,
        phase_o,
        baseline,
        audit,
        forcing,
    )
    _require_finite_stage_d1_phase_s(cache.candidates, "budget candidates")
    return nothing
end
