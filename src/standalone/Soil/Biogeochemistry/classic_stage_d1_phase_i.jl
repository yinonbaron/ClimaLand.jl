function _apply_stage_d1_leaching!(
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 leaching currently supports the no-moss acceptance configuration",
        ),
    )
    coefficient = parameters.scalar.leaching_coefficient
    tolerance = parameters.scalar.nitrogen_tolerance
    baseflow = only(forcing.environment.baseflow)
    nitrate = state.soil_nitrogen.nitrate
    all(isfinite, (coefficient, tolerance, baseflow)) ||
        throw(ArgumentError("leaching parameters and forcing must be finite"))
    all(isfinite, nitrate) ||
        throw(ArgumentError("leaching nitrate must be finite"))
    tolerance >= zero(FT) ||
        throw(ArgumentError("nitrogen tolerance must be nonnegative"))
    all(value -> value >= zero(FT), nitrate) ||
        throw(ArgumentError("leaching nitrate must be nonnegative"))

    candidates = ntuple(Val(N_CATEGORIES)) do category
        flux = coefficient * baseflow * FT(86400) * nitrate[1, category]
        isfinite(flux) || throw(ArgumentError("leaching flux is invalid"))
        flux >= zero(FT) ||
            throw(ArgumentError("leaching flux must be nonnegative"))
        nitrate_candidate = nitrate[1, category] - flux
        if nitrate_candidate < zero(FT)
            flux != zero(FT) || throw(
                ArgumentError("leaching overdraw denominator is zero"),
            )
            flux = flux - flux * abs(nitrate_candidate / flux)
            nitrate_candidate = zero(FT)
        end
        all(isfinite, (flux, nitrate_candidate)) ||
            throw(ArgumentError("leaching candidate is invalid"))
        nitrate_candidate >= zero(FT) ||
            throw(ArgumentError("leaching produced negative nitrate"))
        imbalance = nitrate[1, category] - nitrate_candidate - flux
        imbalance > tolerance && throw(
            ArgumentError("leaching nitrate conservation check failed"),
        )
        (; flux, nitrate_candidate)
    end

    audit_flux = audit.pft_and_bare.leaching
    for category in 1:N_CATEGORIES
        audit_flux[1, category] = candidates[category].flux
        nitrate[1, category] = candidates[category].nitrate_candidate
    end
    return nothing
end
