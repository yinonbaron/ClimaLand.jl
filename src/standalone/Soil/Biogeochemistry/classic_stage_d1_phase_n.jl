mutable struct CLASSICStageD1MineralizationCache{FT <: AbstractFloat}
    litter_mineralization::Matrix{FT}
    humus_mineralization::Matrix{FT}
    ammonium_immobilization::Matrix{FT}
    nitrate_immobilization::Matrix{FT}
    organic_litter_candidate::Matrix{FT}
    organic_soil_candidate::Matrix{FT}
    ammonium_candidate::Matrix{FT}
    nitrate_candidate::Matrix{FT}
end

function _stage_d1_mineralization_cache(::Type{FT}) where {FT <: AbstractFloat}
    values = ntuple(_ -> zeros(FT, 1, N_CATEGORIES), 8)
    return CLASSICStageD1MineralizationCache(values...)
end

function _require_finite_stage_d1_mineralization(values, label)
    all(isfinite, values) ||
        throw(ArgumentError("mineralization $label must be finite"))
    return nothing
end

function _require_nonnegative_stage_d1_mineralization(values, label)
    all(value -> value >= zero(eltype(values)), values) ||
        throw(ArgumentError("mineralization $label must be nonnegative"))
    return nothing
end

function _apply_stage_d1_mineralization_immobilization!(
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    checkpoint::CLASSICStageD1OrganicTransformationCheckpoint{FT},
    parameters::CLASSICStageD1Parameters{FT},
) where {FT}
    return _apply_stage_d1_mineralization_immobilization!(
        _stage_d1_mineralization_cache(FT),
        state,
        audit,
        checkpoint,
        parameters,
    )
end

"""
    _apply_stage_d1_mineralization_immobilization!(
        cache, state, audit, checkpoint, parameters,
    )

Apply source Phase N litter and humus mineralization followed by ammonium and
nitrate immobilization. Carbon respiration rates are summed in layer order and
converted to the current step with `deltat / rate_to_step`. All four soil-pool
candidates and four audits validate before state, audit, and the six-pool
checkpoint are committed. Net mineralization is owned by the later Phase P.
"""
function _apply_stage_d1_mineralization_immobilization!(
    cache::CLASSICStageD1MineralizationCache{FT},
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    checkpoint::CLASSICStageD1OrganicTransformationCheckpoint{FT},
    parameters::CLASSICStageD1Parameters{FT},
) where {FT}
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 mineralization currently supports the no-moss acceptance configuration",
        ),
    )
    stage_b = parameters.stage_c.stage_b
    spinfast = stage_b.spinfast
    spinfast > Int32(0) ||
        throw(ArgumentError("mineralization spinfast must be positive"))
    tolerance = parameters.scalar.nitrogen_tolerance
    constant_humus_ratio = parameters.scalar.humus_carbon_to_nitrogen_ratio
    all(
        isfinite,
        (stage_b.deltat, stage_b.rate_to_step, tolerance, constant_humus_ratio),
    ) || throw(ArgumentError("mineralization scalar inputs must be finite"))
    stage_b.rate_to_step > zero(FT) ||
        throw(ArgumentError("mineralization rate conversion must be positive"))
    tolerance >= zero(FT) ||
        throw(ArgumentError("mineralization tolerance must be nonnegative"))
    constant_humus_ratio > zero(FT) || throw(
        ArgumentError(
            "constant humus carbon-to-nitrogen ratio must be positive",
        ),
    )

    carbon = state.stage_c.shared_pools
    respiration = audit.stage_c.shared
    nitrogen = state.soil_nitrogen
    litter = nitrogen.organic_litter
    soil = nitrogen.organic_soil
    ammonium = nitrogen.ammonium
    nitrate = nitrogen.nitrate
    _require_finite_stage_d1_mineralization(carbon.litrmass, "litter carbon")
    _require_finite_stage_d1_mineralization(carbon.soilcmas, "soil carbon")
    _require_finite_stage_d1_mineralization(
        respiration.ltresveg,
        "litter respiration",
    )
    _require_finite_stage_d1_mineralization(
        respiration.scresveg,
        "soil respiration",
    )
    _require_finite_stage_d1_mineralization(litter, "litter nitrogen")
    _require_finite_stage_d1_mineralization(soil, "soil nitrogen")
    _require_finite_stage_d1_mineralization(ammonium, "ammonium")
    _require_finite_stage_d1_mineralization(nitrate, "nitrate")
    _require_finite_stage_d1_mineralization(
        nitrogen.moss_litter,
        "moss litter nitrogen",
    )
    _require_finite_stage_d1_mineralization(
        nitrogen.upland_moss_soil,
        "upland moss soil nitrogen",
    )
    _require_nonnegative_stage_d1_mineralization(
        carbon.litrmass,
        "litter carbon",
    )
    _require_nonnegative_stage_d1_mineralization(carbon.soilcmas, "soil carbon")
    _require_nonnegative_stage_d1_mineralization(
        respiration.ltresveg,
        "litter respiration",
    )
    _require_nonnegative_stage_d1_mineralization(
        respiration.scresveg,
        "soil respiration",
    )
    _require_nonnegative_stage_d1_mineralization(litter, "litter nitrogen")
    _require_nonnegative_stage_d1_mineralization(soil, "soil nitrogen")
    _require_nonnegative_stage_d1_mineralization(ammonium, "ammonium")
    _require_nonnegative_stage_d1_mineralization(nitrate, "nitrate")
    _require_nonnegative_stage_d1_mineralization(
        nitrogen.moss_litter,
        "moss litter nitrogen",
    )
    _require_nonnegative_stage_d1_mineralization(
        nitrogen.upland_moss_soil,
        "upland moss soil nitrogen",
    )

    litter_mineralization = cache.litter_mineralization
    humus_mineralization = cache.humus_mineralization
    ammonium_immobilization = cache.ammonium_immobilization
    nitrate_immobilization = cache.nitrate_immobilization
    litter_candidates = cache.organic_litter_candidate
    soil_candidates = cache.organic_soil_candidate
    ammonium_candidates = cache.ammonium_candidate
    nitrate_candidates = cache.nitrate_candidate
    conversion = stage_b.deltat / stage_b.rate_to_step
    spinfast_ft = FT(spinfast)

    for category in 1:N_CATEGORIES
        litter_carbon = zero(FT)
        soil_carbon = zero(FT)
        litter_respiration = zero(FT)
        soil_respiration = zero(FT)
        for layer in 1:N_SOIL_LAYERS
            litter_carbon += carbon.litrmass[1, category, layer]
            soil_carbon += carbon.soilcmas[1, category, layer]
            litter_respiration += respiration.ltresveg[1, category, layer]
            soil_respiration += respiration.scresveg[1, category, layer]
        end
        litter_step = litter_respiration * conversion
        soil_step = soil_respiration * conversion

        litter_flux = zero(FT)
        if litter[1, category] > zero(FT) && litter_carbon > zero(FT)
            litter_flux = litter_step / (litter_carbon / litter[1, category])
        end
        litter_flux = min(litter_flux, litter[1, category])

        humus_flux = zero(FT)
        if soil[1, category] > zero(FT) && soil_carbon > zero(FT)
            humus_flux = soil_step / (soil_carbon / soil[1, category])
        end
        humus_flux = min(humus_flux, soil[1, category] / spinfast_ft)
        litter_flux >= zero(FT) ||
            throw(ArgumentError("litter mineralization became negative"))
        humus_flux >= zero(FT) ||
            throw(ArgumentError("humus mineralization became negative"))

        ammonium_flux = zero(FT)
        nitrate_flux = zero(FT)
        inorganic_nitrogen = ammonium[1, category] + nitrate[1, category]
        if inorganic_nitrogen > zero(FT)
            ammonium_fraction = ammonium[1, category] / inorganic_nitrogen
            nitrate_fraction = nitrate[1, category] / inorganic_nitrogen
            deficit =
                FT(1000) * soil_carbon / constant_humus_ratio -
                soil[1, category]
            ammonium_flux = max(deficit * ammonium_fraction, zero(FT))
            nitrate_flux = max(deficit * nitrate_fraction, zero(FT))
            if ammonium_flux > litter_flux + humus_flux
                ammonium_flux =
                    min(ammonium_flux, ammonium[1, category] / spinfast_ft)
            end
            nitrate_flux = min(nitrate_flux, nitrate[1, category] / spinfast_ft)
        end

        ammonium_candidate =
            ammonium[1, category] + litter_flux + humus_flux - ammonium_flux
        if ammonium_candidate < zero(FT)
            ammonium_flux != zero(FT) ||
                throw(ArgumentError("ammonium correction denominator is zero"))
            ammonium_flux =
                ammonium_flux -
                ammonium_flux * abs(ammonium_candidate / ammonium_flux)
            ammonium_candidate = zero(FT)
        end
        abs(
            ammonium[1, category] + litter_flux + humus_flux - ammonium_flux -
            ammonium_candidate,
        ) <= tolerance || throw(ArgumentError("ammonium conservation failed"))

        nitrate_candidate = nitrate[1, category] - nitrate_flux
        if nitrate_candidate < zero(FT)
            nitrate_flux != zero(FT) ||
                throw(ArgumentError("nitrate correction denominator is zero"))
            nitrate_flux =
                nitrate_flux -
                nitrate_flux * abs(nitrate_candidate / nitrate_flux)
            nitrate_candidate = zero(FT)
        end
        abs(nitrate[1, category] - nitrate_flux - nitrate_candidate) <=
        tolerance || throw(ArgumentError("nitrate conservation failed"))

        litter_candidate = litter[1, category] - litter_flux
        if litter_candidate < zero(FT)
            litter_flux != zero(FT) || throw(
                ArgumentError(
                    "litter mineralization correction denominator is zero",
                ),
            )
            litter_flux =
                litter_flux - litter_flux * abs(litter_candidate / litter_flux)
            litter_candidate = zero(FT)
        end
        abs(litter[1, category] - litter_flux - litter_candidate) <=
        tolerance || throw(ArgumentError("litter conservation failed"))

        soil_candidate =
            soil[1, category] +
            spinfast_ft * (-humus_flux + ammonium_flux + nitrate_flux)
        if spinfast > Int32(1) &&
           soil_candidate < zero(FT) &&
           abs(soil_candidate) < FT(1e-15)
            soil_candidate = zero(FT)
        end
        if soil_candidate < zero(FT)
            denominator = spinfast_ft * humus_flux
            denominator != zero(FT) || throw(
                ArgumentError(
                    "humus mineralization correction denominator is zero",
                ),
            )
            humus_flux =
                humus_flux - humus_flux * abs(soil_candidate / denominator)
            soil_candidate = zero(FT)
        end

        all(
            isfinite,
            (
                litter_flux,
                humus_flux,
                ammonium_flux,
                nitrate_flux,
                litter_candidate,
                soil_candidate,
                ammonium_candidate,
                nitrate_candidate,
            ),
        ) || throw(ArgumentError("mineralization candidate is invalid"))
        all(
            value -> value >= zero(FT),
            (
                litter_candidate,
                soil_candidate,
                ammonium_candidate,
                nitrate_candidate,
            ),
        ) || throw(ArgumentError("mineralization candidate became negative"))

        if spinfast == Int32(1)
            abs(
                soil[1, category] +
                spinfast_ft * (-humus_flux + ammonium_flux + nitrate_flux) -
                soil_candidate,
            ) <= tolerance || throw(ArgumentError("soil conservation failed"))
        end

        litter_mineralization[1, category] = litter_flux
        humus_mineralization[1, category] = humus_flux
        ammonium_immobilization[1, category] = ammonium_flux
        nitrate_immobilization[1, category] = nitrate_flux
        litter_candidates[1, category] = litter_candidate
        soil_candidates[1, category] = soil_candidate
        ammonium_candidates[1, category] = ammonium_candidate
        nitrate_candidates[1, category] = nitrate_candidate
    end

    copyto!(litter, litter_candidates)
    copyto!(soil, soil_candidates)
    copyto!(ammonium, ammonium_candidates)
    copyto!(nitrate, nitrate_candidates)
    copyto!(audit.pft_and_bare.litter_mineralization, litter_mineralization)
    copyto!(audit.pft_and_bare.humus_mineralization, humus_mineralization)
    copyto!(audit.pft_and_bare.ammonium_immobilization, ammonium_immobilization)
    copyto!(audit.pft_and_bare.nitrate_immobilization, nitrate_immobilization)
    checkpoint_soil = checkpoint.soil_nitrogen
    copyto!(checkpoint_soil.organic_litter, litter)
    copyto!(checkpoint_soil.organic_soil, soil)
    copyto!(checkpoint_soil.ammonium, ammonium)
    copyto!(checkpoint_soil.nitrate, nitrate)
    copyto!(checkpoint_soil.moss_litter, nitrogen.moss_litter)
    copyto!(checkpoint_soil.upland_moss_soil, nitrogen.upland_moss_soil)
    return nothing
end
