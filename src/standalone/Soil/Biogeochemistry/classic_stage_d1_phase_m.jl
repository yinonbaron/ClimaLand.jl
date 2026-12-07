mutable struct CLASSICStageD1HumificationCache{FT <: AbstractFloat}
    flux::Matrix{FT}
    litter_candidate::Matrix{FT}
    soil_candidate::Matrix{FT}
end

function _stage_d1_humification_cache(::Type{FT}) where {FT <: AbstractFloat}
    values = ntuple(_ -> zeros(FT, 1, N_CATEGORIES), 3)
    return CLASSICStageD1HumificationCache(values...)
end

function _require_finite_stage_d1_humification(values, label)
    all(isfinite, values) ||
        throw(ArgumentError("humification $label must be finite"))
    return nothing
end

function _apply_stage_d1_humification!(
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    return _apply_stage_d1_humification!(
        _stage_d1_humification_cache(FT),
        state,
        audit,
        parameters,
        forcing,
    )
end

"""
    _apply_stage_d1_humification!(cache, state, audit, parameters, forcing)

Transfer litter nitrogen into soil nitrogen using the carbon humification flux.
The `963.62` factor converts the upstream carbon flux to this timestep before
the `1000` carbon-unit conversion. The function commits state and audit only
after every category validates; any error leaves them unchanged.
"""
function _apply_stage_d1_humification!(
    cache::CLASSICStageD1HumificationCache{FT},
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 humification currently supports the no-moss acceptance configuration",
        ),
    )
    stage_b = parameters.stage_c.stage_b
    carbon_humification = audit.stage_c.shared.humtrsvg
    carbon_to_nitrogen = audit.pft_and_bare.litter_carbon_to_nitrogen_ratio
    canopy_fraction = forcing.stage_c.stage_b.fcancmx
    litter = state.soil_nitrogen.organic_litter
    soil = state.soil_nitrogen.organic_soil
    tolerance = parameters.scalar.nitrogen_tolerance
    _require_finite_stage_d1_humification(
        carbon_humification,
        "carbon humification",
    )
    _require_finite_stage_d1_humification(
        carbon_to_nitrogen,
        "litter carbon-to-nitrogen ratio",
    )
    _require_finite_stage_d1_humification(canopy_fraction, "canopy fraction")
    _require_finite_stage_d1_humification(litter, "litter nitrogen")
    _require_finite_stage_d1_humification(soil, "soil nitrogen")
    isfinite(stage_b.deltat) && isfinite(tolerance) ||
        throw(ArgumentError("humification scalar inputs must be finite"))
    tolerance >= zero(FT) ||
        throw(ArgumentError("humification tolerance must be nonnegative"))
    all(value -> value >= zero(FT), litter) ||
        throw(ArgumentError("humification litter must be nonnegative"))
    all(value -> value >= zero(FT), soil) ||
        throw(ArgumentError("humification soil must be nonnegative"))
    all(value -> value >= zero(FT), canopy_fraction) ||
        throw(ArgumentError("humification canopy fraction must be nonnegative"))

    fluxes = cache.flux
    litter_candidates = cache.litter_candidate
    soil_candidates = cache.soil_candidate
    for category in 1:N_CATEGORIES
        ratio = carbon_to_nitrogen[1, category]
        flux = zero(FT)
        if litter[1, category] > zero(FT) &&
           ratio > zero(FT) &&
           (category == N_CATEGORIES || canopy_fraction[1, category] > zero(FT))
            bulk_carbon = zero(FT)
            for layer in 1:N_SOIL_LAYERS
                bulk_carbon += carbon_humification[1, category, layer]
            end
            flux =
                bulk_carbon * (stage_b.deltat / FT(963.62)) * FT(1000) / ratio
            flux = max(zero(FT), min(flux, litter[1, category]))
        end
        litter_candidate = litter[1, category] - flux
        soil_candidate = soil[1, category] + FT(stage_b.spinfast) * flux
        fluxes[1, category] = flux
        litter_candidates[1, category] = litter_candidate
        soil_candidates[1, category] = soil_candidate
        all(isfinite, (flux, litter_candidate, soil_candidate)) ||
            throw(ArgumentError("humification candidate is invalid"))
        litter_candidate >= zero(FT) ||
            throw(ArgumentError("humification litter became negative"))
        soil_candidate >= zero(FT) ||
            throw(ArgumentError("humification soil became negative"))
        litter[1, category] - litter_candidate - flux > tolerance &&
            throw(ArgumentError("humification litter conservation failed"))
        if stage_b.spinfast == Int32(1)
            soil[1, category] - soil_candidate + flux > tolerance &&
                throw(ArgumentError("humification soil conservation failed"))
        end
    end

    for category in 1:N_CATEGORIES
        litter[1, category] = litter_candidates[1, category]
        soil[1, category] = soil_candidates[1, category]
        audit.pft_and_bare.humification[1, category] = fluxes[1, category]
    end
    return nothing
end
