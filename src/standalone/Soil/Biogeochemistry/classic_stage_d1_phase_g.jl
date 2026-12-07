mutable struct CLASSICStageD1EnvironmentalCache{FT <: AbstractFloat}
    soil_temperature_average::Vector{FT}
    nitrification_ready::Bool
end

function _stage_d1_environmental_cache(::Type{FT}) where {FT <: AbstractFloat}
    return CLASSICStageD1EnvironmentalCache(zeros(FT, 1), false)
end

function _require_finite_stage_d1_nitrification(values, label)
    all(isfinite, values) ||
        throw(ArgumentError("$label must contain only finite values"))
    return nothing
end

function _stage_d1_nitrification_moisture_response(
    ::Type{FT},
    layer,
    parameters,
    forcing,
) where {FT}
    stage_b = parameters.stage_c.stage_b
    if stage_b.isand[1, layer] == Int32(-3) ||
       stage_b.isand[1, layer] == Int32(-4)
        return FT(0.2)
    end

    porosity = stage_b.thpor[1, layer]
    ice = forcing.stage_c.stage_b.thice[1, layer]
    matric_potential = FT(10000)
    if ice < porosity
        denominator = porosity + FT(0.005) - ice
        denominator > zero(FT) || throw(
            ArgumentError(
                "nitrification moisture denominator must be positive",
            ),
        )
        ratio = forcing.stage_c.stage_b.thliq[1, layer] / denominator
        ratio > zero(FT) || throw(
            ArgumentError(
                "nitrification liquid moisture ratio must be positive",
            ),
        )
        matric_potential =
            stage_b.psisat[1, layer] * ratio^(-stage_b.bi[1, layer])
    end
    isfinite(matric_potential) && matric_potential > zero(FT) ||
        throw(ArgumentError("nitrification matric potential is invalid"))

    saturated_potential = stage_b.psisat[1, layer]
    response = zero(FT)
    if matric_potential >= FT(10000)
        response = FT(0.2)
    elseif matric_potential < FT(10000) && matric_potential > FT(6)
        response =
            one(FT) -
            FT(0.8) * (
                (log10(matric_potential) - log10(FT(6))) /
                (log10(FT(10000)) - log10(FT(6)))
            )
    elseif matric_potential <= FT(6) && matric_potential >= FT(4)
        response = one(FT)
    elseif matric_potential < FT(4) && matric_potential > saturated_potential
        saturated_potential > zero(FT) || throw(
            ArgumentError(
                "nitrification saturation potential must be positive",
            ),
        )
        response =
            one(FT) -
            FT(0.5) * (
                (log10(FT(4)) - log10(matric_potential)) /
                (log10(FT(4)) - log10(saturated_potential))
            )
    elseif matric_potential <= saturated_potential
        response = FT(0.5)
    end
    response = max(FT(0.2), min(one(FT), response))
    isfinite(response) ||
        throw(ArgumentError("nitrification moisture response is invalid"))
    return response
end

function _apply_stage_d1_nitrification!(
    cache::CLASSICStageD1EnvironmentalCache{FT},
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 nitrification currently supports the no-moss acceptance configuration",
        ),
    )
    only(parameters.stage_c.peatland_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 nitrification currently supports the upland acceptance configuration",
        ),
    )

    stage_b = parameters.stage_c.stage_b
    scalar = parameters.scalar
    temperature = forcing.stage_c.stage_b.tbar
    liquid = forcing.stage_c.stage_b.thliq
    ice = forcing.stage_c.stage_b.thice
    ammonium = state.soil_nitrogen.ammonium
    nitrate = state.soil_nitrogen.nitrate
    process_depth = scalar.nitrification_denitrification_depth
    maximum_rate = scalar.maximum_nitrification_rate
    optimal_temperature = scalar.optimal_nitrification_temperature
    no_rate = scalar.nitrification_no_rate
    n2o_rate = scalar.nitrification_n2o_rate
    tolerance = scalar.nitrogen_tolerance

    _require_finite_stage_d1_nitrification(
        (
            process_depth,
            maximum_rate,
            optimal_temperature,
            no_rate,
            n2o_rate,
            tolerance,
        ),
        "nitrification parameters",
    )
    _require_finite_stage_d1_nitrification(
        stage_b.zbotw,
        "nitrification depths",
    )
    _require_finite_stage_d1_nitrification(
        temperature,
        "nitrification temperature",
    )
    _require_finite_stage_d1_nitrification(
        liquid,
        "nitrification liquid moisture",
    )
    _require_finite_stage_d1_nitrification(ice, "nitrification ice moisture")
    _require_finite_stage_d1_nitrification(
        stage_b.thpor,
        "nitrification porosity",
    )
    _require_finite_stage_d1_nitrification(
        stage_b.psisat,
        "nitrification saturation potential",
    )
    _require_finite_stage_d1_nitrification(
        stage_b.bi,
        "nitrification soil exponent",
    )
    _require_finite_stage_d1_nitrification(ammonium, "nitrification ammonium")
    _require_finite_stage_d1_nitrification(nitrate, "nitrification nitrate")
    _require_finite_stage_d1_nitrification(stage_b.tanhq10, "nitrification Q10")
    tolerance >= zero(FT) ||
        throw(ArgumentError("nitrogen tolerance must be nonnegative"))
    all(value -> value >= zero(FT), ammonium) ||
        throw(ArgumentError("nitrification ammonium must be nonnegative"))
    all(value -> value >= zero(FT), nitrate) ||
        throw(ArgumentError("nitrification nitrate must be nonnegative"))

    active_layers = 0
    for layer in 1:(N_SOIL_LAYERS - 1)
        if process_depth > stage_b.zbotw[1, layer] &&
           process_depth <= stage_b.zbotw[1, layer + 1]
            active_layers = layer
        end
    end
    active_layers > 0 || throw(
        ArgumentError("nitrification depth is not bracketed by soil layers"),
    )
    denominator = FT(active_layers)

    temperature_sum = zero(FT)
    moisture_sum = zero(FT)
    for layer in 1:active_layers
        temperature_sum += temperature[1, layer]
        moisture_sum += _stage_d1_nitrification_moisture_response(
            FT,
            layer,
            parameters,
            forcing,
        )
    end
    temperature_average = temperature_sum / denominator
    moisture_average = moisture_sum / denominator
    temperature_celsius = temperature_average - FT(273.16)
    q10 =
        stage_b.tanhq10[1] +
        stage_b.tanhq10[2] *
        tanh(stage_b.tanhq10[3] * (stage_b.tanhq10[4] - temperature_celsius))
    temperature_response =
        q10^((temperature_celsius - optimal_temperature) / FT(10))
    _require_finite_stage_d1_nitrification(
        (temperature_average, moisture_average, q10, temperature_response),
        "nitrification environmental response",
    )

    original_net = ntuple(Val(N_CATEGORIES)) do category
        gross =
            maximum_rate *
            temperature_response *
            moisture_average *
            ammonium[1, category]
        if category == N_CATEGORIES
            gross = min(max(gross, zero(FT)), ammonium[1, category])
        elseif gross < zero(FT)
            throw(ArgumentError("nitrification gross flux is negative"))
        end
        no = no_rate * gross
        n2o = n2o_rate * gross
        gross - no - n2o
    end
    original_no = ntuple(Val(N_CATEGORIES)) do category
        gross =
            maximum_rate *
            temperature_response *
            moisture_average *
            ammonium[1, category]
        category == N_CATEGORIES &&
            (gross = min(max(gross, zero(FT)), ammonium[1, category]))
        no_rate * gross
    end
    original_n2o = ntuple(Val(N_CATEGORIES)) do category
        gross =
            maximum_rate *
            temperature_response *
            moisture_average *
            ammonium[1, category]
        category == N_CATEGORIES &&
            (gross = min(max(gross, zero(FT)), ammonium[1, category]))
        n2o_rate * gross
    end

    final_fluxes = ntuple(Val(N_CATEGORIES)) do category
        net = original_net[category]
        no = original_no[category]
        n2o = original_n2o[category]
        total = net + no + n2o
        ammonium_candidate = ammonium[1, category] - total
        nitrate_candidate = nitrate[1, category] + net
        if ammonium_candidate < zero(FT)
            total != zero(FT) || throw(
                ArgumentError("nitrification overdraw denominator is zero"),
            )
            correction = abs(ammonium_candidate / total)
            net = net - net * correction
            no = no - no * correction
            n2o = n2o - n2o * correction
            ammonium_candidate = zero(FT)
        end
        _require_finite_stage_d1_nitrification(
            (net, no, n2o, ammonium_candidate, nitrate_candidate),
            "nitrification candidate",
        )
        ammonium_candidate >= zero(FT) ||
            throw(ArgumentError("nitrification produced negative ammonium"))
        nitrate_candidate >= zero(FT) ||
            throw(ArgumentError("nitrification produced negative nitrate"))
        ammonium_imbalance =
            ammonium[1, category] - ammonium_candidate - (net + no + n2o)
        ammonium_imbalance > tolerance && throw(
            ArgumentError("nitrification ammonium conservation check failed"),
        )
        nitrate_imbalance = nitrate[1, category] - nitrate_candidate + net
        nitrate_imbalance > tolerance && throw(
            ArgumentError("nitrification nitrate conservation check failed"),
        )
        (; net, no, n2o, ammonium_candidate, nitrate_candidate)
    end

    pft_and_bare = audit.pft_and_bare
    for category in 1:N_CATEGORIES
        fluxes = final_fluxes[category]
        pft_and_bare.nitrification[1, category] = fluxes.net
        pft_and_bare.nitrification_no[1, category] = fluxes.no
        pft_and_bare.nitrification_n2o[1, category] = fluxes.n2o
        ammonium[1, category] = fluxes.ammonium_candidate
        nitrate[1, category] = fluxes.nitrate_candidate
    end
    cache.soil_temperature_average[1] = temperature_average
    cache.nitrification_ready = true
    return nothing
end
