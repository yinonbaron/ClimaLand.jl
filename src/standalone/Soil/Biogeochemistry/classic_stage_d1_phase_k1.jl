mutable struct CLASSICStageD1AllocationCache{FT <: AbstractFloat}
    nitrogen_stress::Matrix{FT}
    natural_bnf::Matrix{FT}
    anthropogenic_bnf::Matrix{FT}
    symbiotic_bnf_ready::Bool
end

function _stage_d1_allocation_cache(::Type{FT}) where {FT <: AbstractFloat}
    values = ntuple(_ -> zeros(FT, 1, N_PFTS), 3)
    return CLASSICStageD1AllocationCache(values..., false)
end

function _calculate_stage_d1_symbiotic_bnf!(
    allocation::CLASSICStageD1AllocationCache{FT},
    uptake::CLASSICStageD1PlantExchangeCache{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    uptake.uptake_ready || throw(
        ArgumentError("symbiotic BNF requires a completed plant uptake phase"),
    )
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 symbiotic BNF currently supports the no-moss acceptance configuration",
        ),
    )

    stage_b = parameters.stage_c.stage_b
    pft_parameters = parameters.pft
    scalar = parameters.scalar
    root_allocation = forcing.plant_transfer.root_carbon_allocation
    root_nonstructural_carbon = forcing.plant_carbon.root_nonstructural
    soil_temperature = forcing.stage_c.stage_b.tbar
    demand = uptake.whole_plant_npp_demand
    ammonium_uptake = uptake.total_ammonium_uptake
    nitrate_uptake = uptake.total_nitrate_uptake
    finite_inputs = (
        root_allocation,
        root_nonstructural_carbon,
        soil_temperature,
        demand,
        ammonium_uptake,
        nitrate_uptake,
        pft_parameters.symbiotic_bnf_rate,
        pft_parameters.maximum_bnf_fraction,
        pft_parameters.bnf_response_shape,
    )
    for (index, values) in enumerate(finite_inputs)
        all(isfinite, values) || throw(
            ArgumentError(
                "symbiotic BNF input $index must contain only finite values",
            ),
        )
    end
    isfinite(scalar.symbiotic_bnf_carbon_cost) ||
        throw(ArgumentError("symbiotic BNF carbon cost must be finite"))
    all(value -> value >= zero(FT), demand) ||
        throw(ArgumentError("symbiotic BNF demand must be nonnegative"))
    all(value -> value >= zero(FT), ammonium_uptake) || throw(
        ArgumentError("symbiotic BNF ammonium uptake must be nonnegative"),
    )
    all(value -> value >= zero(FT), nitrate_uptake) ||
        throw(ArgumentError("symbiotic BNF nitrate uptake must be nonnegative"))
    all(value -> value >= zero(FT), root_nonstructural_carbon) || throw(
        ArgumentError(
            "symbiotic BNF root nonstructural carbon must be nonnegative",
        ),
    )
    all(value -> value >= zero(FT), pft_parameters.symbiotic_bnf_rate) ||
        throw(ArgumentError("symbiotic BNF rate must be nonnegative"))
    all(value -> value >= zero(FT), pft_parameters.maximum_bnf_fraction) ||
        throw(
            ArgumentError("maximum symbiotic BNF fraction must be nonnegative"),
        )
    scalar.symbiotic_bnf_carbon_cost >= zero(FT) ||
        throw(ArgumentError("symbiotic BNF carbon cost must be nonnegative"))

    stress = zeros(FT, 1, N_PFTS)
    natural_bnf = zeros(FT, 1, N_PFTS)
    anthropogenic_bnf = zeros(FT, 1, N_PFTS)
    temperature_celsius = soil_temperature[1, 1] - FT(273.16)
    for pft in 1:N_PFTS
        parameter_index = stage_b.sort[pft]
        if demand[1, pft] > zero(FT)
            stress[1, pft] = max(
                zero(FT),
                min(
                    (
                        demand[1, pft] -
                        (ammonium_uptake[1, pft] + nitrate_uptake[1, pft])
                    ) / demand[1, pft],
                    one(FT),
                ),
            )
        end

        if root_allocation[1, pft] > zero(FT) &&
           stage_b.isand[1, 1] != Int32(-4) &&
           stage_b.isand[1, 1] != Int32(-3)
            if FT(1.41) < temperature_celsius < FT(44.83)
                if parameters.classification.pft_kind_code[pft] in
                   Int32(6):Int32(7)
                    anthropogenic_bnf[1, pft] = max(
                        zero(FT),
                        pft_parameters.symbiotic_bnf_rate[parameter_index] *
                        stress[1, pft] +
                        pft_parameters.bnf_response_shape[parameter_index],
                    )
                else
                    temperature_response = max(
                        zero(FT),
                        (FT(44.83) - temperature_celsius) /
                        (FT(44.83) - FT(32.71)) *
                        (
                            (temperature_celsius - FT(1.41)) /
                            (FT(32.71) - FT(1.41))
                        )^(
                            (FT(32.71) - FT(1.41)) / (FT(44.83) - FT(32.71))
                        ),
                    )
                    natural_bnf[1, pft] = max(
                        zero(FT),
                        pft_parameters.symbiotic_bnf_rate[parameter_index] *
                        (
                            stress[1, pft] +
                            pft_parameters.bnf_response_shape[parameter_index]
                        ) *
                        temperature_response,
                    )
                end
            end
            if scalar.symbiotic_bnf_carbon_cost > zero(FT)
                carbon_cap =
                    pft_parameters.maximum_bnf_fraction[parameter_index] *
                    FT(1000) *
                    root_nonstructural_carbon[1, pft] /
                    scalar.symbiotic_bnf_carbon_cost
                natural_bnf[1, pft] = min(natural_bnf[1, pft], carbon_cap)
                anthropogenic_bnf[1, pft] =
                    min(anthropogenic_bnf[1, pft], carbon_cap)
            end
        end
    end
    for values in (stress, natural_bnf, anthropogenic_bnf)
        all(isfinite, values) ||
            throw(ArgumentError("symbiotic BNF candidate is invalid"))
        all(value -> value >= zero(FT), values) ||
            throw(ArgumentError("symbiotic BNF candidate is negative"))
    end

    copyto!(allocation.nitrogen_stress, stress)
    copyto!(allocation.natural_bnf, natural_bnf)
    copyto!(allocation.anthropogenic_bnf, anthropogenic_bnf)
    allocation.symbiotic_bnf_ready = true
    return nothing
end
