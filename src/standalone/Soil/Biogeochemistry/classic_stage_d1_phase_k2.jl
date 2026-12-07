mutable struct CLASSICStageD1AllocationFluxCache{FT <: AbstractFloat}
    leaf_allocation::Matrix{FT}
    stem_allocation::Matrix{FT}
    root_allocation::Matrix{FT}
    stem_resorption::Matrix{FT}
    root_resorption::Matrix{FT}
    stem_to_leaf_reallocation::Matrix{FT}
    root_to_leaf_reallocation::Matrix{FT}
    leaf_net_change::Matrix{FT}
    stem_net_change::Matrix{FT}
    root_net_change::Matrix{FT}
    allocation_fluxes_ready::Bool
end

function _stage_d1_allocation_flux_cache(::Type{FT}) where {FT <: AbstractFloat}
    values = ntuple(_ -> zeros(FT, 1, N_PFTS), 10)
    return CLASSICStageD1AllocationFluxCache(values..., false)
end

function _calculate_stage_d1_allocation_fluxes!(
    flux_cache::CLASSICStageD1AllocationFluxCache{FT},
    uptake::CLASSICStageD1PlantExchangeCache{FT},
    symbiotic::CLASSICStageD1AllocationCache{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    uptake.uptake_ready || throw(
        ArgumentError("nitrogen allocation requires completed plant uptake"),
    )
    symbiotic.symbiotic_bnf_ready || throw(
        ArgumentError("nitrogen allocation requires completed symbiotic BNF"),
    )
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 nitrogen allocation currently supports the no-moss acceptance configuration",
        ),
    )

    stage_b = parameters.stage_c.stage_b
    pft_parameters = parameters.pft
    stage_b_forcing = forcing.stage_c.stage_b
    environment = forcing.environment
    transfer = forcing.plant_transfer
    plant_carbon = forcing.plant_carbon
    plant_nitrogen = forcing.plant_nitrogen
    finite_inputs = (
        uptake.leaf_npp_demand,
        uptake.stem_npp_demand,
        uptake.root_npp_demand,
        uptake.whole_plant_npp_demand,
        uptake.total_ammonium_uptake,
        uptake.total_nitrate_uptake,
        symbiotic.natural_bnf,
        symbiotic.anthropogenic_bnf,
        stage_b_forcing.fcancmx,
        environment.latitude_radians,
        transfer.leaf_carbon_litterfall,
        transfer.stem_root_to_leaf_carbon_reallocation,
        plant_carbon.green_leaf,
        plant_nitrogen.green_leaf,
        plant_nitrogen.stem,
        plant_nitrogen.stem_nonstructural,
        plant_nitrogen.root,
        plant_nitrogen.root_nonstructural,
        pft_parameters.minimum_leaf_carbon_to_nitrogen_ratio,
        pft_parameters.minimum_stem_carbon_to_nitrogen_ratio,
        pft_parameters.minimum_root_carbon_to_nitrogen_ratio,
        pft_parameters.minimum_stem_nonstructural_fraction,
        pft_parameters.minimum_root_nonstructural_fraction,
        pft_parameters.nitrogen_resorption_coefficient,
    )
    for (index, values) in enumerate(finite_inputs)
        all(isfinite, values) || throw(
            ArgumentError(
                "nitrogen allocation input $index must contain only finite values",
            ),
        )
    end
    isfinite(stage_b.deltat) ||
        throw(ArgumentError("nitrogen allocation time step must be finite"))
    nonnegative_inputs = (
        uptake.leaf_npp_demand,
        uptake.stem_npp_demand,
        uptake.root_npp_demand,
        uptake.whole_plant_npp_demand,
        uptake.total_ammonium_uptake,
        uptake.total_nitrate_uptake,
        symbiotic.natural_bnf,
        symbiotic.anthropogenic_bnf,
        stage_b_forcing.fcancmx,
        plant_nitrogen.green_leaf,
        plant_nitrogen.stem,
        plant_nitrogen.stem_nonstructural,
        plant_nitrogen.root,
        plant_nitrogen.root_nonstructural,
    )
    for values in nonnegative_inputs
        all(value -> value >= zero(FT), values) ||
            throw(ArgumentError("nitrogen allocation input is negative"))
    end
    for pft in 1:N_PFTS
        parameter_index = stage_b.sort[pft]
        pft_code = parameters.classification.pft_kind_code[pft]
        pft_parameters.minimum_leaf_carbon_to_nitrogen_ratio[parameter_index] >
        zero(FT) || throw(
            ArgumentError(
                "nitrogen allocation carbon-to-nitrogen ratios must be positive",
            ),
        )
        if !(Int32(8) <= pft_code <= Int32(10))
            pft_parameters.minimum_stem_carbon_to_nitrogen_ratio[parameter_index] >
            zero(FT) || throw(
                ArgumentError(
                    "nitrogen allocation carbon-to-nitrogen ratios must be positive",
                ),
            )
        end
        pft_parameters.minimum_root_carbon_to_nitrogen_ratio[parameter_index] >
        zero(FT) || throw(
            ArgumentError(
                "nitrogen allocation carbon-to-nitrogen ratios must be positive",
            ),
        )
    end

    leaf_allocation = zeros(FT, 1, N_PFTS)
    stem_allocation = zeros(FT, 1, N_PFTS)
    root_allocation = zeros(FT, 1, N_PFTS)
    stem_resorption = zeros(FT, 1, N_PFTS)
    root_resorption = zeros(FT, 1, N_PFTS)
    stem_to_leaf = zeros(FT, 1, N_PFTS)
    root_to_leaf = zeros(FT, 1, N_PFTS)
    for pft in 1:N_PFTS
        parameter_index = stage_b.sort[pft]
        pft_code = parameters.classification.pft_kind_code[pft]
        total_nitrogen =
            uptake.total_ammonium_uptake[1, pft] +
            uptake.total_nitrate_uptake[1, pft] +
            symbiotic.natural_bnf[1, pft] +
            symbiotic.anthropogenic_bnf[1, pft]
        if stage_b_forcing.fcancmx[1, pft] > zero(FT)
            if uptake.whole_plant_npp_demand[1, pft] > zero(FT)
                if pft_code in Int32[2, 4, 5, 12] &&
                   environment.leaf_status[1, pft] in Int32[3, 4]
                    allocation_demand =
                        uptake.stem_npp_demand[1, pft] +
                        uptake.root_npp_demand[1, pft]
                    if allocation_demand > zero(FT)
                        stem_allocation[1, pft] =
                            total_nitrogen * uptake.stem_npp_demand[1, pft] /
                            allocation_demand
                        root_allocation[1, pft] =
                            total_nitrogen * uptake.root_npp_demand[1, pft] /
                            allocation_demand
                    end
                else
                    leaf_allocation[1, pft] =
                        total_nitrogen * (
                            uptake.leaf_npp_demand[1, pft] /
                            uptake.whole_plant_npp_demand[1, pft]
                        )
                    if !(Int32(8) <= pft_code <= Int32(10))
                        stem_allocation[1, pft] =
                            total_nitrogen * (
                                uptake.stem_npp_demand[1, pft] /
                                uptake.whole_plant_npp_demand[1, pft]
                            )
                    end
                    root_allocation[1, pft] =
                        total_nitrogen * (
                            uptake.root_npp_demand[1, pft] /
                            uptake.whole_plant_npp_demand[1, pft]
                        )
                end
            elseif Int32(8) <= pft_code <= Int32(10)
                ratio_denominator =
                    one(FT) /
                    pft_parameters.minimum_leaf_carbon_to_nitrogen_ratio[parameter_index] +
                    one(FT) /
                    pft_parameters.minimum_root_carbon_to_nitrogen_ratio[parameter_index]
                if plant_carbon.green_leaf[1, pft] < stage_b.zero ||
                   environment.leaf_status[1, pft] in Int32[3, 4]
                    root_allocation[1, pft] = total_nitrogen
                else
                    leaf_allocation[1, pft] =
                        total_nitrogen * (
                            one(FT) /
                            pft_parameters.minimum_leaf_carbon_to_nitrogen_ratio[parameter_index]
                        ) / ratio_denominator
                    root_allocation[1, pft] =
                        total_nitrogen * (
                            one(FT) /
                            pft_parameters.minimum_root_carbon_to_nitrogen_ratio[parameter_index]
                        ) / ratio_denominator
                end
            else
                if plant_carbon.green_leaf[1, pft] < stage_b.zero ||
                   environment.leaf_status[1, pft] in Int32[3, 4]
                    ratio_denominator =
                        one(FT) /
                        pft_parameters.minimum_stem_carbon_to_nitrogen_ratio[parameter_index] +
                        one(FT) /
                        pft_parameters.minimum_root_carbon_to_nitrogen_ratio[parameter_index]
                    stem_allocation[1, pft] =
                        total_nitrogen * (
                            one(FT) /
                            pft_parameters.minimum_stem_carbon_to_nitrogen_ratio[parameter_index]
                        ) / ratio_denominator
                    root_allocation[1, pft] =
                        total_nitrogen * (
                            one(FT) /
                            pft_parameters.minimum_root_carbon_to_nitrogen_ratio[parameter_index]
                        ) / ratio_denominator
                else
                    ratio_denominator =
                        one(FT) /
                        pft_parameters.minimum_leaf_carbon_to_nitrogen_ratio[parameter_index] +
                        one(FT) /
                        pft_parameters.minimum_stem_carbon_to_nitrogen_ratio[parameter_index] +
                        one(FT) /
                        pft_parameters.minimum_root_carbon_to_nitrogen_ratio[parameter_index]
                    leaf_allocation[1, pft] =
                        total_nitrogen * (
                            one(FT) /
                            pft_parameters.minimum_leaf_carbon_to_nitrogen_ratio[parameter_index]
                        ) / ratio_denominator
                    stem_allocation[1, pft] =
                        total_nitrogen * (
                            one(FT) /
                            pft_parameters.minimum_stem_carbon_to_nitrogen_ratio[parameter_index]
                        ) / ratio_denominator
                    root_allocation[1, pft] =
                        total_nitrogen * (
                            one(FT) /
                            pft_parameters.minimum_root_carbon_to_nitrogen_ratio[parameter_index]
                        ) / ratio_denominator
                end
            end
        end

        if transfer.leaf_carbon_litterfall[1, pft] > zero(FT) &&
           plant_carbon.green_leaf[1, pft] > zero(FT) &&
           plant_nitrogen.green_leaf[1, pft] > zero(FT) &&
           pft_code in Int32[2, 4, 5, 12]
            litter_step =
                (stage_b.deltat / FT(963.62)) *
                transfer.leaf_carbon_litterfall[1, pft]
            litter_fraction = min(
                litter_step / (litter_step + plant_carbon.green_leaf[1, pft]),
                one(FT),
            )
            resorbed =
                pft_parameters.nitrogen_resorption_coefficient[parameter_index] *
                litter_fraction *
                plant_nitrogen.green_leaf[1, pft]
            latitude = only(environment.latitude_radians)
            day = environment.day_of_year
            active_season =
                (latitude > zero(FT) && day >= Int32(172)) || (
                    latitude < zero(FT) &&
                    (day >= Int32(356) || day <= Int32(172))
                )
            if active_season
                offset_denominator =
                    plant_nitrogen.stem_nonstructural[1, pft] +
                    plant_nitrogen.root_nonstructural[1, pft]
                if offset_denominator > zero(FT)
                    stem_resorption[1, pft] =
                        resorbed * plant_nitrogen.stem_nonstructural[1, pft] /
                        offset_denominator
                    root_resorption[1, pft] =
                        resorbed * plant_nitrogen.root_nonstructural[1, pft] /
                        offset_denominator
                elseif offset_denominator == zero(FT)
                    stem_resorption[1, pft] = resorbed * FT(0.75)
                    root_resorption[1, pft] = resorbed * FT(0.25)
                end
            end
        end
    end

    for pft in 1:N_PFTS
        parameter_index = stage_b.sort[pft]
        pft_code = parameters.classification.pft_kind_code[pft]
        if transfer.stem_root_to_leaf_carbon_reallocation[1, pft] >
           stage_b.zero && plant_carbon.green_leaf[1, pft] > stage_b.zero
            requested =
                transfer.stem_root_to_leaf_carbon_reallocation[1, pft] /
                pft_parameters.minimum_leaf_carbon_to_nitrogen_ratio[parameter_index]
            if pft_code in Int32[2, 4, 5, 12]
                if plant_nitrogen.stem[1, pft] > zero(FT) &&
                   plant_nitrogen.root[1, pft] > zero(FT)
                    stem_fraction =
                        plant_nitrogen.stem_nonstructural[1, pft] /
                        plant_nitrogen.stem[1, pft]
                    root_fraction =
                        plant_nitrogen.root_nonstructural[1, pft] /
                        plant_nitrogen.root[1, pft]
                    denominator =
                        plant_nitrogen.stem_nonstructural[1, pft] +
                        plant_nitrogen.root_nonstructural[1, pft]
                    if denominator > zero(FT)
                        stem_share =
                            plant_nitrogen.stem_nonstructural[1, pft] /
                            denominator
                        root_share =
                            plant_nitrogen.root_nonstructural[1, pft] /
                            denominator
                    else
                        stem_share = FT(1e20)
                        root_share = FT(1e20)
                    end
                    if stem_fraction >
                       pft_parameters.minimum_stem_nonstructural_fraction[parameter_index] &&
                       root_fraction >
                       pft_parameters.minimum_root_nonstructural_fraction[parameter_index] &&
                       requested * stem_share <=
                       plant_nitrogen.stem_nonstructural[1, pft] &&
                       requested * root_share <=
                       plant_nitrogen.root_nonstructural[1, pft]
                        stem_to_leaf[1, pft] = requested * stem_share
                        root_to_leaf[1, pft] = requested * root_share
                    elseif stem_fraction >
                           pft_parameters.minimum_stem_nonstructural_fraction[parameter_index] &&
                           root_fraction <=
                           pft_parameters.minimum_root_nonstructural_fraction[parameter_index] &&
                           requested <=
                           plant_nitrogen.stem_nonstructural[1, pft]
                        stem_to_leaf[1, pft] = requested
                    elseif stem_fraction <=
                           pft_parameters.minimum_stem_nonstructural_fraction[parameter_index] &&
                           root_fraction >
                           pft_parameters.minimum_root_nonstructural_fraction[parameter_index] &&
                           requested <=
                           plant_nitrogen.root_nonstructural[1, pft]
                        root_to_leaf[1, pft] = requested
                    end
                end
            elseif Int32(8) <= pft_code <= Int32(10)
                if plant_nitrogen.root[1, pft] > zero(FT)
                    root_fraction =
                        plant_nitrogen.root_nonstructural[1, pft] /
                        plant_nitrogen.root[1, pft]
                    if root_fraction >
                       pft_parameters.minimum_root_nonstructural_fraction[parameter_index] &&
                       requested < plant_nitrogen.root_nonstructural[1, pft]
                        root_to_leaf[1, pft] = requested
                    end
                end
            end
        end
    end

    leaf_net_change = zeros(FT, 1, N_PFTS)
    stem_net_change = zeros(FT, 1, N_PFTS)
    root_net_change = zeros(FT, 1, N_PFTS)
    for pft in 1:N_PFTS
        leaf_net_change[1, pft] =
            leaf_allocation[1, pft] +
            stem_to_leaf[1, pft] +
            root_to_leaf[1, pft] - stem_resorption[1, pft] -
            root_resorption[1, pft]
        stem_net_change[1, pft] =
            stem_allocation[1, pft] - stem_to_leaf[1, pft] +
            stem_resorption[1, pft]
        root_net_change[1, pft] =
            root_allocation[1, pft] - root_to_leaf[1, pft] +
            root_resorption[1, pft]
    end
    candidates = (
        leaf_allocation,
        stem_allocation,
        root_allocation,
        stem_resorption,
        root_resorption,
        stem_to_leaf,
        root_to_leaf,
        leaf_net_change,
        stem_net_change,
        root_net_change,
    )
    for values in candidates
        all(isfinite, values) ||
            throw(ArgumentError("nitrogen allocation candidate is invalid"))
    end
    for values in candidates[1:7]
        all(value -> value >= zero(FT), values) ||
            throw(ArgumentError("nitrogen allocation flux is negative"))
    end

    for (destination, source) in zip(
        (
            flux_cache.leaf_allocation,
            flux_cache.stem_allocation,
            flux_cache.root_allocation,
            flux_cache.stem_resorption,
            flux_cache.root_resorption,
            flux_cache.stem_to_leaf_reallocation,
            flux_cache.root_to_leaf_reallocation,
            flux_cache.leaf_net_change,
            flux_cache.stem_net_change,
            flux_cache.root_net_change,
        ),
        candidates,
    )
        copyto!(destination, source)
    end
    flux_cache.allocation_fluxes_ready = true
    return nothing
end
