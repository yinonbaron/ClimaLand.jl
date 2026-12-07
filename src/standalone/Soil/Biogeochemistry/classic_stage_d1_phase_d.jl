function _require_finite_stage_d1_bnf(values, label)
    all(isfinite, values) ||
        throw(ArgumentError("$label must contain only finite values"))
    return nothing
end

function _apply_stage_d1_free_living_bnf!(
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 free-living BNF currently supports the no-moss acceptance configuration",
        ),
    )
    stage_b_parameters = parameters.stage_c.stage_b
    scalar_parameters = parameters.scalar
    depth = scalar_parameters.free_living_bnf_depth
    rate = scalar_parameters.free_living_bnf_rate
    tolerance = scalar_parameters.nitrogen_tolerance
    depths = stage_b_parameters.zbotw
    temperature = forcing.stage_c.stage_b.tbar
    soil_carbon = state.stage_c.shared_pools.soilcmas
    organic_soil = state.soil_nitrogen.organic_soil

    _require_finite_stage_d1_bnf((depth, rate, tolerance), "BNF parameters")
    _require_finite_stage_d1_bnf(depths, "BNF layer depths")
    _require_finite_stage_d1_bnf(temperature, "BNF soil temperature")
    _require_finite_stage_d1_bnf(soil_carbon, "BNF soil carbon")
    _require_finite_stage_d1_bnf(organic_soil, "BNF organic soil nitrogen")

    active_layers = 0
    for layer in 1:(N_SOIL_LAYERS - 1)
        if depth > depths[1, layer] && depth <= depths[1, layer + 1]
            active_layers = layer
        end
    end
    active_layers > 0 || throw(
        ArgumentError("free-living BNF depth is not bracketed by soil layers"),
    )
    denominator = FT(active_layers)
    isfinite(denominator) && !iszero(denominator) ||
        throw(ArgumentError("free-living BNF layer denominator is invalid"))

    temperature_sum = zero(FT)
    for layer in 1:active_layers
        sand_code = stage_b_parameters.isand[1, layer]
        response = zero(FT)
        if sand_code != Int32(-4) && sand_code != Int32(-3)
            offset = temperature[1, layer] - FT(273.16)
            response = exp(
                FT(-2.6) +
                FT(0.21) * offset * (one(FT) - FT(0.5) * offset / FT(24.4)),
            )
        end
        isfinite(response) || throw(
            ArgumentError("free-living BNF temperature response is invalid"),
        )
        temperature_sum += response
    end
    temperature_average = temperature_sum / denominator
    isfinite(temperature_average) ||
        throw(ArgumentError("free-living BNF temperature average is invalid"))

    fixation = ntuple(Val(N_CATEGORIES)) do category
        bulk_carbon = zero(FT)
        for layer in 1:N_SOIL_LAYERS
            bulk_carbon += soil_carbon[1, category, layer]
        end
        rate * temperature_average * one(FT) * bulk_carbon
    end
    spinfast = stage_b_parameters.spinfast
    updated_organic_soil = ntuple(Val(N_CATEGORIES)) do category
        organic_soil[1, category] + FT(spinfast) * fixation[category]
    end
    for category in 1:N_CATEGORIES
        isfinite(fixation[category]) ||
            throw(ArgumentError("free-living BNF flux is invalid"))
        candidate = updated_organic_soil[category]
        isfinite(candidate) || throw(
            ArgumentError("free-living BNF organic soil candidate is invalid"),
        )
        candidate >= zero(FT) || throw(
            ArgumentError(
                "free-living BNF produced negative organic soil nitrogen",
            ),
        )
        imbalance = organic_soil[1, category] - candidate + fixation[category]
        if spinfast == Int32(1) && imbalance > tolerance
            throw(ArgumentError("free-living BNF conservation check failed"))
        end
    end

    free_living_bnf = audit.pft_and_bare.free_living_bnf
    for category in 1:N_CATEGORIES
        free_living_bnf[1, category] = fixation[category]
        organic_soil[1, category] = updated_organic_soil[category]
    end
    return nothing
end
