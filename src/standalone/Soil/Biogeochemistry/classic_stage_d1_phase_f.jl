function _require_finite_stage_d1_volatilization(values, label)
    all(isfinite, values) ||
        throw(ArgumentError("$label must contain only finite values"))
    return nothing
end

function _apply_stage_d1_volatilization!(
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 volatilization currently supports the no-moss acceptance configuration",
        ),
    )

    scalar = parameters.scalar
    environment = forcing.environment
    temperature = forcing.stage_c.stage_b.tbar[1, 1]
    soil_ph = only(environment.soil_ph)
    aerodynamic_conductance = only(environment.aerodynamic_conductance)
    friction_velocity = only(environment.friction_velocity)
    atmospheric_ammonia = scalar.atmospheric_ammonia
    coefficient = scalar.volatilization_coefficient
    tolerance = scalar.nitrogen_tolerance
    ammonium = state.soil_nitrogen.ammonium

    _require_finite_stage_d1_volatilization(
        (
            temperature,
            soil_ph,
            aerodynamic_conductance,
            friction_velocity,
            atmospheric_ammonia,
            coefficient,
            tolerance,
        ),
        "volatilization inputs",
    )
    _require_finite_stage_d1_volatilization(ammonium, "volatilization ammonium")
    temperature > zero(FT) ||
        throw(ArgumentError("volatilization temperature must be positive"))
    aerodynamic_conductance >= zero(FT) || throw(
        ArgumentError(
            "volatilization aerodynamic conductance must be nonnegative",
        ),
    )
    friction_velocity >= zero(FT) || throw(
        ArgumentError("volatilization friction velocity must be nonnegative"),
    )
    tolerance >= zero(FT) ||
        throw(ArgumentError("nitrogen tolerance must be nonnegative"))
    all(value -> value >= zero(FT), ammonium) ||
        throw(ArgumentError("volatilization ammonium must be nonnegative"))

    inverse_temperature = one(FT) / temperature
    inverse_reference_temperature = one(FT) / FT(298.15)
    henry =
        FT(4.59) *
        temperature *
        exp(FT(4092) * (inverse_temperature - inverse_reference_temperature))
    dissociation =
        FT(5.67) *
        FT(1e-10) *
        exp(FT(-6286) * (inverse_temperature - inverse_reference_temperature))
    denominator = one(FT) + henry + FT(10)^(-soil_ph) * (henry / dissociation)
    _require_finite_stage_d1_volatilization(
        (henry, dissociation, denominator),
        "volatilization equilibrium",
    )
    dissociation != zero(FT) ||
        throw(ArgumentError("volatilization dissociation constant is zero"))
    denominator > zero(FT) ||
        throw(ArgumentError("volatilization denominator must be positive"))

    boundary_resistance = FT(6.2) * friction_velocity^FT(-0.67)
    aerodynamic_resistance = aerodynamic_conductance^FT(-1)
    resistance_sum = aerodynamic_resistance + boundary_resistance
    isnan(resistance_sum) &&
        throw(ArgumentError("volatilization resistance is invalid"))

    volatilization = ntuple(Val(N_CATEGORIES)) do category
        interface_ammonia = FT(0.259) * ammonium[1, category] / denominator
        flux = zero(FT)
        if resistance_sum > zero(FT)
            flux =
                (interface_ammonia - atmospheric_ammonia) *
                (one(FT) / resistance_sum) *
                FT(86400)
            flux = coefficient * (one(FT) - FT(0.7)) * flux
            flux = min(max(flux, zero(FT)), ammonium[1, category])
        end
        isfinite(flux) ||
            throw(ArgumentError("volatilization flux is invalid"))
        flux
    end
    ammonium_candidate = ntuple(Val(N_CATEGORIES)) do category
        candidate = ammonium[1, category] - volatilization[category]
        isfinite(candidate) || throw(
            ArgumentError("volatilization ammonium candidate is invalid"),
        )
        candidate >= zero(FT) || throw(
            ArgumentError("volatilization produced negative ammonium"),
        )
        imbalance =
            ammonium[1, category] - candidate - volatilization[category]
        imbalance > tolerance && throw(
            ArgumentError("volatilization ammonium conservation check failed"),
        )
        candidate
    end

    audit_flux = audit.pft_and_bare.volatilization
    for category in 1:N_CATEGORIES
        audit_flux[1, category] = volatilization[category]
        ammonium[1, category] = ammonium_candidate[category]
    end
    return nothing
end
