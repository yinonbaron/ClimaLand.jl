function _require_finite_stage_d1_fertilizer_deposition(values, label)
    all(isfinite, values) ||
        throw(ArgumentError("$label must contain only finite values"))
    return nothing
end

function _apply_stage_d1_fertilizer_and_deposition!(
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 fertilizer and deposition currently supports the no-moss acceptance configuration",
        ),
    )

    scalar = parameters.scalar
    environment = forcing.environment
    ammonium = state.soil_nitrogen.ammonium
    nitrate = state.soil_nitrogen.nitrate
    latitude = only(environment.latitude_radians)
    annual_fertilizer = only(environment.fertilizer_nitrogen)
    annual_deposition = only(environment.deposition_nitrogen)
    tolerance = scalar.nitrogen_tolerance
    start_day = scalar.fertilizer_start_day
    end_day = scalar.fertilizer_end_day
    day = environment.day_of_year
    last_day = forcing.stage_c.leap_year == Int32(1) ? FT(366) : FT(365)

    _require_finite_stage_d1_fertilizer_deposition(
        (latitude, annual_fertilizer, annual_deposition, tolerance, last_day),
        "fertilizer and deposition inputs",
    )
    _require_finite_stage_d1_fertilizer_deposition(
        ammonium,
        "fertilizer and deposition ammonium",
    )
    _require_finite_stage_d1_fertilizer_deposition(
        nitrate,
        "fertilizer and deposition nitrate",
    )
    tolerance >= zero(FT) ||
        throw(ArgumentError("nitrogen tolerance must be nonnegative"))

    deposition_ammonium = FT(0.5) * annual_deposition / last_day
    deposition_nitrate = FT(0.5) * annual_deposition / last_day
    _require_finite_stage_d1_fertilizer_deposition(
        (deposition_ammonium, deposition_nitrate),
        "fertilizer and deposition fluxes",
    )

    fertilizer, fertilizer_grid =
        _stage_d1_phase_e_fertilizer_fluxes(parameters, forcing)

    ammonium_candidate = ntuple(Val(N_CATEGORIES)) do category
        candidate = ammonium[1, category] + fertilizer[category]
        candidate = candidate + deposition_ammonium
        isfinite(candidate) ||
            throw(ArgumentError("fertilizer ammonium candidate is invalid"))
        candidate >= zero(FT) || throw(
            ArgumentError("fertilizer produced negative ammonium nitrogen"),
        )
        imbalance =
            ammonium[1, category] - candidate +
            (fertilizer[category] + deposition_ammonium)
        imbalance > tolerance && throw(
            ArgumentError("fertilizer ammonium conservation check failed"),
        )
        candidate
    end
    nitrate_candidate = ntuple(Val(N_CATEGORIES)) do category
        candidate = nitrate[1, category] + deposition_nitrate
        isfinite(candidate) ||
            throw(ArgumentError("deposition nitrate candidate is invalid"))
        candidate >= zero(FT) || throw(
            ArgumentError("deposition produced negative nitrate nitrogen"),
        )
        imbalance = nitrate[1, category] - candidate + deposition_nitrate
        imbalance > tolerance && throw(
            ArgumentError("deposition nitrate conservation check failed"),
        )
        candidate
    end

    pft_and_bare = audit.pft_and_bare
    for category in 1:N_CATEGORIES
        pft_and_bare.applied_fertilizer[1, category] = fertilizer[category]
        pft_and_bare.ammonium_deposition[1, category] = deposition_ammonium
        pft_and_bare.nitrate_deposition[1, category] = deposition_nitrate
        ammonium[1, category] = ammonium_candidate[category]
        nitrate[1, category] = nitrate_candidate[category]
    end
    return fertilizer_grid
end
