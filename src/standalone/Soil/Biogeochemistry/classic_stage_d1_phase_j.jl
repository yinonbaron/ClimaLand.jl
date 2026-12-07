mutable struct CLASSICStageD1PlantExchangeCache{FT <: AbstractFloat}
    leaf_npp_demand::Matrix{FT}
    stem_npp_demand::Matrix{FT}
    root_npp_demand::Matrix{FT}
    whole_plant_npp_demand::Matrix{FT}
    total_ammonium_uptake::Matrix{FT}
    total_nitrate_uptake::Matrix{FT}
    uptake_ready::Bool
end

function _stage_d1_plant_exchange_cache(::Type{FT}) where {FT <: AbstractFloat}
    values = ntuple(_ -> zeros(FT, 1, N_PFTS), 6)
    return CLASSICStageD1PlantExchangeCache(values..., false)
end

function _require_finite_stage_d1_plant_uptake(values, label)
    all(isfinite, values) ||
        throw(ArgumentError("$label must contain only finite values"))
    return nothing
end

function _apply_stage_d1_plant_uptake!(
    cache::CLASSICStageD1PlantExchangeCache{FT},
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 plant uptake currently supports the no-moss acceptance configuration",
        ),
    )

    stage_b_parameters = parameters.stage_c.stage_b
    stage_b_forcing = forcing.stage_c.stage_b
    scalar = parameters.scalar
    pft_parameters = parameters.pft
    environment = forcing.environment
    transfer = forcing.plant_transfer
    plant_carbon = forcing.plant_carbon
    plant_nitrogen = forcing.plant_nitrogen
    ammonium = state.soil_nitrogen.ammonium
    nitrate = state.soil_nitrogen.nitrate

    floating_inputs = (
        stage_b_parameters.zbotw,
        stage_b_parameters.delzw,
        stage_b_forcing.thliq,
        stage_b_forcing.fcancmx,
        environment.transpiration_water_flux,
        environment.root_depth,
        transfer.leaf_carbon_allocation,
        transfer.stem_carbon_allocation,
        transfer.root_carbon_allocation,
        plant_carbon.green_leaf,
        plant_carbon.stem,
        plant_carbon.root,
        plant_nitrogen.green_leaf,
        plant_nitrogen.stem,
        plant_nitrogen.root,
        ammonium,
        nitrate,
        pft_parameters.minimum_leaf_carbon_to_nitrogen_ratio,
        pft_parameters.minimum_stem_carbon_to_nitrogen_ratio,
        pft_parameters.minimum_root_carbon_to_nitrogen_ratio,
        pft_parameters.nitrogen_demand_coefficient,
    )
    for (index, values) in enumerate(floating_inputs)
        _require_finite_stage_d1_plant_uptake(
            values,
            "plant uptake input $index",
        )
    end
    scalar_inputs = (
        stage_b_parameters.deltat,
        scalar.nitrogen_tolerance,
        scalar.ammonium_partition_coefficient,
        scalar.nitrate_partition_coefficient,
        scalar.ammonium_uptake_shape,
        scalar.nitrate_uptake_shape,
        scalar.plant_half_saturation_nitrogen,
    )
    _require_finite_stage_d1_plant_uptake(
        scalar_inputs,
        "plant uptake scalar inputs",
    )
    scalar.nitrogen_tolerance >= zero(FT) ||
        throw(ArgumentError("plant uptake tolerance must be nonnegative"))
    scalar.ammonium_uptake_shape > zero(FT) ||
        throw(ArgumentError("ammonium uptake shape must be positive"))
    scalar.nitrate_uptake_shape > zero(FT) ||
        throw(ArgumentError("nitrate uptake shape must be positive"))
    all(value -> value >= zero(FT), stage_b_parameters.delzw) ||
        throw(ArgumentError("plant uptake layer thickness must be nonnegative"))
    all(value -> value >= zero(FT), stage_b_forcing.thliq) ||
        throw(ArgumentError("plant uptake liquid water must be nonnegative"))
    all(value -> value >= zero(FT), stage_b_forcing.fcancmx) ||
        throw(ArgumentError("plant uptake cover must be nonnegative"))
    all(value -> value >= zero(FT), environment.root_depth) ||
        throw(ArgumentError("plant uptake root depth must be nonnegative"))
    all(value -> value >= zero(FT), ammonium) ||
        throw(ArgumentError("plant uptake ammonium must be nonnegative"))
    all(value -> value >= zero(FT), nitrate) ||
        throw(ArgumentError("plant uptake nitrate must be nonnegative"))
    for pft in 1:N_PFTS
        parameter_index = stage_b_parameters.sort[pft]
        pft_parameters.minimum_leaf_carbon_to_nitrogen_ratio[parameter_index] >
        zero(FT) || throw(
            ArgumentError(
                "minimum leaf carbon-to-nitrogen ratio must be positive",
            ),
        )
        kind = parameters.classification.pft_kind_code[pft]
        if kind < Int32(8) || kind > Int32(10)
            pft_parameters.minimum_stem_carbon_to_nitrogen_ratio[parameter_index] >
            zero(FT) || throw(
                ArgumentError(
                    "minimum stem carbon-to-nitrogen ratio must be positive",
                ),
            )
        end
        pft_parameters.minimum_root_carbon_to_nitrogen_ratio[parameter_index] >
        zero(FT) || throw(
            ArgumentError(
                "minimum root carbon-to-nitrogen ratio must be positive",
            ),
        )
    end

    leaf_demand = zeros(FT, 1, N_PFTS)
    stem_demand = zeros(FT, 1, N_PFTS)
    root_demand = zeros(FT, 1, N_PFTS)
    whole_demand = zeros(FT, 1, N_PFTS)
    for pft in 1:N_PFTS
        if stage_b_forcing.fcancmx[1, pft] > zero(FT)
            parameter_index = stage_b_parameters.sort[pft]
            if transfer.leaf_carbon_allocation[1, pft] > zero(FT)
                leaf_demand[1, pft] =
                    transfer.leaf_carbon_allocation[1, pft] *
                    (stage_b_parameters.deltat / FT(963.62)) *
                    FT(1000) /
                    pft_parameters.minimum_leaf_carbon_to_nitrogen_ratio[parameter_index]
            end
            if transfer.stem_carbon_allocation[1, pft] > zero(FT) && !(
                Int32(8) <=
                parameters.classification.pft_kind_code[pft] <=
                Int32(10)
            )
                stem_demand[1, pft] =
                    transfer.stem_carbon_allocation[1, pft] *
                    (stage_b_parameters.deltat / FT(963.62)) *
                    FT(1000) /
                    pft_parameters.minimum_stem_carbon_to_nitrogen_ratio[parameter_index]
            end
            if transfer.root_carbon_allocation[1, pft] > zero(FT)
                root_demand[1, pft] =
                    transfer.root_carbon_allocation[1, pft] *
                    (stage_b_parameters.deltat / FT(963.62)) *
                    FT(1000) /
                    pft_parameters.minimum_root_carbon_to_nitrogen_ratio[parameter_index]
            end
            whole_demand[1, pft] =
                leaf_demand[1, pft] + stem_demand[1, pft] + root_demand[1, pft]
        end
    end

    for pft in 1:N_PFTS
        stage_b_forcing.fcancmx[1, pft] > zero(FT) || continue
        parameter_index = stage_b_parameters.sort[pft]
        leaf_pool_demand = zero(FT)
        stem_pool_demand = zero(FT)
        root_pool_demand = zero(FT)
        leaf_status = environment.leaf_status[1, pft]
        if plant_carbon.green_leaf[1, pft] > zero(FT) &&
           leaf_status != Int32(3) &&
           leaf_status != Int32(4)
            leaf_pool_demand =
                plant_carbon.green_leaf[1, pft] * FT(1000) /
                pft_parameters.minimum_leaf_carbon_to_nitrogen_ratio[parameter_index]
            leaf_pool_demand = max(
                zero(FT),
                leaf_pool_demand - plant_nitrogen.green_leaf[1, pft],
            )
        end
        if plant_carbon.stem[1, pft] > zero(FT) &&
           transfer.stem_carbon_allocation[1, pft] > zero(FT)
            stem_pool_demand =
                plant_carbon.stem[1, pft] * FT(1000) /
                pft_parameters.minimum_stem_carbon_to_nitrogen_ratio[parameter_index]
            stem_pool_demand =
                max(zero(FT), stem_pool_demand - plant_nitrogen.stem[1, pft])
        end
        if plant_carbon.root[1, pft] > zero(FT) &&
           transfer.root_carbon_allocation[1, pft] > zero(FT)
            root_pool_demand =
                plant_carbon.root[1, pft] * FT(1000) /
                pft_parameters.minimum_root_carbon_to_nitrogen_ratio[parameter_index]
            root_pool_demand =
                max(zero(FT), root_pool_demand - plant_nitrogen.root[1, pft])
        end
        unused_whole_pool_demand =
            leaf_pool_demand + stem_pool_demand + root_pool_demand
        isfinite(unused_whole_pool_demand) ||
            throw(ArgumentError("plant pool nitrogen demand is invalid"))
    end

    root_water = zeros(FT, 1, N_PFTS)
    root_transpiration = zeros(FT, 1, N_PFTS)
    ammonium_concentration = zeros(FT, 1, N_PFTS)
    nitrate_concentration = zeros(FT, 1, N_PFTS)
    for pft in 1:N_PFTS
        for layer in 1:N_SOIL_LAYERS
            if stage_b_parameters.zbotw[1, layer] <=
               environment.root_depth[1, pft]
                root_water[1, pft] +=
                    FT(1000) *
                    FT(1000) *
                    stage_b_forcing.thliq[1, layer] *
                    stage_b_parameters.delzw[1, layer]
                root_transpiration[1, pft] +=
                    FT(1000) *
                    FT(86400) *
                    environment.transpiration_water_flux[1, layer]
            end
        end
        if root_water[1, pft] > zero(FT)
            ammonium_concentration[1, pft] =
                ammonium[1, pft] / scalar.ammonium_uptake_shape /
                root_water[1, pft]
            nitrate_concentration[1, pft] =
                nitrate[1, pft] / scalar.nitrate_uptake_shape /
                root_water[1, pft]
        end
    end

    passive_ammonium = zeros(FT, 1, N_PFTS)
    passive_nitrate = zeros(FT, 1, N_PFTS)
    for pft in 1:N_PFTS
        if stage_b_forcing.fcancmx[1, pft] > zero(FT)
            passive_ammonium[1, pft] =
                one(FT) *
                root_transpiration[1, pft] *
                scalar.ammonium_partition_coefficient *
                ammonium_concentration[1, pft]
            passive_nitrate[1, pft] =
                one(FT) *
                root_transpiration[1, pft] *
                scalar.nitrate_partition_coefficient *
                nitrate_concentration[1, pft]
            passive_ammonium[1, pft] >= zero(FT) ||
                throw(ArgumentError("passive ammonium uptake is negative"))
            passive_nitrate[1, pft] >= zero(FT) ||
                throw(ArgumentError("passive nitrate uptake is negative"))
        end
    end

    fine_root_fraction = fill(FT(0.16), 1, N_PFTS)
    for class_index in 1:size(parameters.classification.class_to_ctem_range, 1)
        first_pft =
            parameters.classification.class_to_ctem_range[class_index, 1]
        last_pft = parameters.classification.class_to_ctem_range[class_index, 2]
        if class_index == 4
            for pft in first_pft:last_pft
                fine_root_fraction[1, pft] = one(FT)
            end
        end
    end

    potential_active_ammonium = zeros(FT, 1, N_PFTS)
    potential_active_nitrate = zeros(FT, 1, N_PFTS)
    for pft in 1:N_PFTS
        if stage_b_forcing.fcancmx[1, pft] > zero(FT)
            parameter_index = stage_b_parameters.sort[pft]
            mineral_denominator =
                scalar.plant_half_saturation_nitrogen +
                ammonium[1, pft] / scalar.ammonium_uptake_shape +
                nitrate[1, pft] / scalar.nitrate_uptake_shape
            if mineral_denominator > zero(FT)
                root_capacity =
                    pft_parameters.nitrogen_demand_coefficient[parameter_index] *
                    (fine_root_fraction[1, pft] * plant_carbon.root[1, pft])
                potential_active_ammonium[1, pft] =
                    ammonium[1, pft] / scalar.ammonium_uptake_shape *
                    root_capacity / mineral_denominator
                potential_active_nitrate[1, pft] =
                    nitrate[1, pft] / scalar.nitrate_uptake_shape *
                    root_capacity / mineral_denominator
            end
            potential_active_ammonium[1, pft] >= zero(FT) || throw(
                ArgumentError("potential active ammonium uptake is negative"),
            )
            potential_active_nitrate[1, pft] >= zero(FT) || throw(
                ArgumentError("potential active nitrate uptake is negative"),
            )
        end
    end

    actual_active_ammonium = zeros(FT, 1, N_PFTS)
    actual_active_nitrate = zeros(FT, 1, N_PFTS)
    total_ammonium = zeros(FT, 1, N_PFTS)
    total_nitrate = zeros(FT, 1, N_PFTS)
    audit_total = zeros(FT, 1, N_PFTS)
    for pft in 1:N_PFTS
        if stage_b_forcing.fcancmx[1, pft] > zero(FT)
            total_passive = passive_ammonium[1, pft] + passive_nitrate[1, pft]
            total_potential_active =
                potential_active_ammonium[1, pft] +
                potential_active_nitrate[1, pft]
            if whole_demand[1, pft] >= total_passive + total_potential_active
                actual_active_ammonium[1, pft] =
                    potential_active_ammonium[1, pft]
                actual_active_nitrate[1, pft] = potential_active_nitrate[1, pft]
            elseif whole_demand[1, pft] >= total_passive &&
                   whole_demand[1, pft] < total_passive + total_potential_active
                actual_active_ammonium[1, pft] =
                    (whole_demand[1, pft] - total_passive) *
                    (potential_active_ammonium[1, pft] / total_potential_active)
                actual_active_nitrate[1, pft] =
                    (whole_demand[1, pft] - total_passive) *
                    (potential_active_nitrate[1, pft] / total_potential_active)
            elseif whole_demand[1, pft] < total_passive
                actual_active_ammonium[1, pft] = zero(FT)
                actual_active_nitrate[1, pft] = zero(FT)
            end
            total_ammonium[1, pft] =
                passive_ammonium[1, pft] + actual_active_ammonium[1, pft]
            total_nitrate[1, pft] =
                passive_nitrate[1, pft] + actual_active_nitrate[1, pft]
            audit_total[1, pft] =
                passive_ammonium[1, pft] +
                passive_nitrate[1, pft] +
                actual_active_ammonium[1, pft] +
                actual_active_nitrate[1, pft]
        end
    end

    ammonium_candidates = copy(ammonium)
    nitrate_candidates = copy(nitrate)
    for pft in 1:N_PFTS
        ammonium_candidates[1, pft] = ammonium[1, pft] - total_ammonium[1, pft]
        nitrate_candidates[1, pft] = nitrate[1, pft] - total_nitrate[1, pft]
        if ammonium_candidates[1, pft] < zero(FT)
            uptake = total_ammonium[1, pft]
            uptake != zero(FT) || throw(
                ArgumentError("plant ammonium overdraw denominator is zero"),
            )
            total_ammonium[1, pft] =
                uptake - uptake * abs(ammonium_candidates[1, pft] / uptake)
            ammonium_candidates[1, pft] = zero(FT)
        end
        if nitrate_candidates[1, pft] < zero(FT)
            uptake = total_nitrate[1, pft]
            uptake != zero(FT) || throw(
                ArgumentError("plant nitrate overdraw denominator is zero"),
            )
            total_nitrate[1, pft] =
                uptake - uptake * abs(nitrate_candidates[1, pft] / uptake)
            nitrate_candidates[1, pft] = zero(FT)
        end
        ammonium_imbalance =
            ammonium[1, pft] - ammonium_candidates[1, pft] -
            total_ammonium[1, pft]
        nitrate_imbalance =
            nitrate[1, pft] - nitrate_candidates[1, pft] - total_nitrate[1, pft]
        ammonium_imbalance > scalar.nitrogen_tolerance && throw(
            ArgumentError("plant ammonium uptake conservation check failed"),
        )
        nitrate_imbalance > scalar.nitrogen_tolerance && throw(
            ArgumentError("plant nitrate uptake conservation check failed"),
        )
    end
    for values in (
        leaf_demand,
        stem_demand,
        root_demand,
        whole_demand,
        passive_ammonium,
        passive_nitrate,
        actual_active_ammonium,
        actual_active_nitrate,
        total_ammonium,
        total_nitrate,
        audit_total,
        ammonium_candidates,
        nitrate_candidates,
    )
        _require_finite_stage_d1_plant_uptake(values, "plant uptake candidate")
    end

    copyto!(cache.leaf_npp_demand, leaf_demand)
    copyto!(cache.stem_npp_demand, stem_demand)
    copyto!(cache.root_npp_demand, root_demand)
    copyto!(cache.whole_plant_npp_demand, whole_demand)
    copyto!(cache.total_ammonium_uptake, total_ammonium)
    copyto!(cache.total_nitrate_uptake, total_nitrate)
    cache.uptake_ready = true
    copyto!(state.soil_nitrogen.ammonium, ammonium_candidates)
    copyto!(state.soil_nitrogen.nitrate, nitrate_candidates)
    plant_audit = audit.plant
    copyto!(plant_audit.weighted_potential_npp_nitrogen_demand, whole_demand)
    copyto!(plant_audit.potential_ammonium_uptake, passive_ammonium)
    copyto!(plant_audit.potential_nitrate_uptake, passive_nitrate)
    copyto!(plant_audit.actual_ammonium_uptake, actual_active_ammonium)
    copyto!(plant_audit.actual_nitrate_uptake, actual_active_nitrate)
    copyto!(plant_audit.total_nitrogen_uptake, audit_total)
    return nothing
end
