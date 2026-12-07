function _require_finite_stage_d1_denitrification(values, label)
    all(isfinite, values) ||
        throw(ArgumentError("$label must contain only finite values"))
    return nothing
end

function _apply_stage_d1_denitrification!(
    cache::CLASSICStageD1EnvironmentalCache{FT},
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    cache.nitrification_ready || throw(
        ArgumentError(
            "denitrification requires a completed nitrification phase",
        ),
    )
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 denitrification currently supports the no-moss acceptance configuration",
        ),
    )
    only(parameters.stage_c.peatland_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 denitrification currently supports the upland acceptance configuration",
        ),
    )

    stage_b = parameters.stage_c.stage_b
    scalar = parameters.scalar
    liquid = forcing.stage_c.stage_b.thliq
    field_capacity = forcing.environment.field_capacity
    wilting_point = forcing.environment.wilting_point
    nitrate = state.soil_nitrogen.nitrate
    temperature_average = only(cache.soil_temperature_average)
    process_depth = scalar.nitrification_denitrification_depth
    maximum_rate = scalar.maximum_denitrification_rate
    optimal_temperature = scalar.optimal_denitrification_temperature
    no_rate = scalar.denitrification_no_rate
    n2o_rate = scalar.denitrification_n2o_rate
    water_threshold = scalar.denitrification_soil_water_threshold
    tolerance = scalar.nitrogen_tolerance

    _require_finite_stage_d1_denitrification(
        (
            temperature_average,
            process_depth,
            maximum_rate,
            optimal_temperature,
            no_rate,
            n2o_rate,
            water_threshold,
            tolerance,
        ),
        "denitrification parameters and cache",
    )
    _require_finite_stage_d1_denitrification(
        stage_b.zbotw,
        "denitrification depths",
    )
    _require_finite_stage_d1_denitrification(
        liquid,
        "denitrification liquid moisture",
    )
    _require_finite_stage_d1_denitrification(
        field_capacity,
        "denitrification field capacity",
    )
    _require_finite_stage_d1_denitrification(
        wilting_point,
        "denitrification wilting point",
    )
    _require_finite_stage_d1_denitrification(nitrate, "denitrification nitrate")
    _require_finite_stage_d1_denitrification(
        stage_b.tanhq10,
        "denitrification Q10",
    )
    tolerance >= zero(FT) ||
        throw(ArgumentError("nitrogen tolerance must be nonnegative"))
    all(value -> value >= zero(FT), nitrate) ||
        throw(ArgumentError("denitrification nitrate must be nonnegative"))

    active_layers = 0
    for layer in 1:(N_SOIL_LAYERS - 1)
        if process_depth > stage_b.zbotw[1, layer] &&
           process_depth <= stage_b.zbotw[1, layer + 1]
            active_layers = layer
        end
    end
    active_layers > 0 || throw(
        ArgumentError("denitrification depth is not bracketed by soil layers"),
    )
    layer_denominator = FT(active_layers)

    temperature_celsius = temperature_average - FT(273.16)
    q10 =
        stage_b.tanhq10[1] +
        stage_b.tanhq10[2] *
        tanh(stage_b.tanhq10[3] * (stage_b.tanhq10[4] - temperature_celsius))
    temperature_response =
        q10^((temperature_average - FT(273.16) - optimal_temperature) / FT(10))

    wetness_sum = zero(FT)
    for layer in 1:active_layers
        wetness = zero(FT)
        if stage_b.isand[1, layer] != Int32(-4) &&
           stage_b.isand[1, layer] != Int32(-3)
            denominator = field_capacity[1, layer] - wilting_point[1, layer]
            denominator != zero(FT) || throw(
                ArgumentError("denitrification wetness denominator is zero"),
            )
            wetness = (liquid[1, layer] - wilting_point[1, layer]) / denominator
            wetness = max(zero(FT), min(one(FT), wetness))
        end
        wetness_sum += wetness
    end
    wetness_average = wetness_sum / layer_denominator
    response_denominator = one(FT) - water_threshold
    response_denominator != zero(FT) ||
        throw(ArgumentError("denitrification threshold denominator is zero"))
    moisture_response =
        one(FT) -
        tanh(FT(2.5) * ((one(FT) - wetness_average) / response_denominator)^2)
    _require_finite_stage_d1_denitrification(
        (q10, temperature_response, wetness_average, moisture_response),
        "denitrification environmental response",
    )

    fluxes = ntuple(Val(N_CATEGORIES)) do category
        gross =
            maximum_rate *
            temperature_response *
            moisture_response *
            nitrate[1, category]
        gross >= zero(FT) ||
            throw(ArgumentError("denitrification gross flux is negative"))
        no = no_rate * gross
        n2o = n2o_rate * gross
        n2 = gross - no - n2o
        nitrate_candidate = nitrate[1, category] - gross
        if nitrate_candidate < zero(FT)
            gross != zero(FT) || throw(
                ArgumentError("denitrification overdraw denominator is zero"),
            )
            gross = gross - gross * abs(nitrate_candidate / gross)
            nitrate_candidate = zero(FT)
        end
        _require_finite_stage_d1_denitrification(
            (gross, no, n2o, n2, nitrate_candidate),
            "denitrification candidate",
        )
        nitrate_candidate >= zero(FT) || throw(
            ArgumentError("denitrification produced negative nitrate"),
        )
        imbalance = nitrate[1, category] - nitrate_candidate - gross
        imbalance > tolerance && throw(
            ArgumentError("denitrification nitrate conservation check failed"),
        )
        (; gross, no, n2o, n2, nitrate_candidate)
    end

    pft_and_bare = audit.pft_and_bare
    for category in 1:N_CATEGORIES
        category_fluxes = fluxes[category]
        pft_and_bare.denitrification[1, category] = category_fluxes.gross
        pft_and_bare.denitrification_no[1, category] = category_fluxes.no
        pft_and_bare.denitrification_n2o[1, category] = category_fluxes.n2o
        pft_and_bare.denitrification_n2[1, category] = category_fluxes.n2
        nitrate[1, category] = category_fluxes.nitrate_candidate
    end
    return nothing
end
