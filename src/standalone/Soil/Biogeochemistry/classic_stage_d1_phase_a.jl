function _zero_stage_d1_audit!(audit, positive_zero)
    for group in (audit.pft_and_bare, audit.plant, audit.moss, audit.budgets)
        for field in propertynames(group)
            fill!(getproperty(group, field), positive_zero)
        end
    end
    return nothing
end

function _initialize_stage_d1_phase_a!(
    audit::CLASSICStageD1Audit{FT},
    state::CLASSICStageD1State{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 Phase A initialization currently supports the no-moss acceptance configuration",
        ),
    )

    positive_zero = zero(FT)
    _zero_stage_d1_audit!(audit, positive_zero)
    initial_ratio = parameters.scalar.initial_carbon_to_nitrogen_ratio
    moss_initial_ratio = parameters.scalar.moss_initial_carbon_to_nitrogen_ratio
    pft_and_bare = audit.pft_and_bare
    plant = audit.plant
    moss = audit.moss
    fill!(pft_and_bare.litter_carbon_to_nitrogen_ratio, initial_ratio)
    fill!(pft_and_bare.humus_carbon_to_nitrogen_ratio, initial_ratio)
    fill!(plant.leaf_carbon_to_nitrogen_ratio, initial_ratio)
    fill!(plant.stem_carbon_to_nitrogen_ratio, initial_ratio)
    fill!(plant.root_carbon_to_nitrogen_ratio, initial_ratio)
    fill!(plant.whole_plant_carbon_to_nitrogen_ratio, initial_ratio)
    fill!(moss.litter_carbon_to_nitrogen_ratio, moss_initial_ratio)
    fill!(moss.humus_carbon_to_nitrogen_ratio, moss_initial_ratio)
    fill!(moss.live_carbon_to_nitrogen_ratio, moss_initial_ratio)

    ratio_threshold = FT(1e-3)
    carbon_scale = FT(1000)
    plant_carbon = forcing.plant_carbon
    plant_nitrogen = forcing.plant_nitrogen
    leaf_status = forcing.environment.leaf_status
    pft_kind_code = parameters.classification.pft_kind_code
    for pft in 1:N_PFTS
        green_leaf_nitrogen = plant_nitrogen.green_leaf[1, pft]
        green_leaf_carbon = plant_carbon.green_leaf[1, pft]
        if green_leaf_nitrogen > ratio_threshold &&
           leaf_status[1, pft] != Int32(4) &&
           carbon_scale * green_leaf_carbon > ratio_threshold
            plant.leaf_carbon_to_nitrogen_ratio[1, pft] =
                (green_leaf_carbon + plant_carbon.brown_leaf[1, pft]) *
                carbon_scale /
                (green_leaf_nitrogen + plant_nitrogen.brown_leaf[1, pft])
        end

        stem_nitrogen = plant_nitrogen.stem[1, pft]
        stem_carbon = plant_carbon.stem[1, pft]
        kind = pft_kind_code[pft]
        if (kind < Int32(8) || kind > Int32(10)) &&
           stem_nitrogen > ratio_threshold &&
           carbon_scale * stem_carbon > ratio_threshold
            plant.stem_carbon_to_nitrogen_ratio[1, pft] =
                stem_carbon * carbon_scale / stem_nitrogen
        end

        root_nitrogen = plant_nitrogen.root[1, pft]
        root_carbon = plant_carbon.root[1, pft]
        if root_nitrogen > ratio_threshold &&
           carbon_scale * root_carbon > ratio_threshold
            plant.root_carbon_to_nitrogen_ratio[1, pft] =
                root_carbon * carbon_scale / root_nitrogen
        end

        total_nitrogen =
            plant_nitrogen.green_leaf[1, pft] +
            plant_nitrogen.brown_leaf[1, pft] +
            plant_nitrogen.stem[1, pft] +
            plant_nitrogen.root[1, pft]
        total_carbon =
            carbon_scale * (
                plant_carbon.green_leaf[1, pft] +
                plant_carbon.brown_leaf[1, pft] +
                plant_carbon.stem[1, pft] +
                plant_carbon.root[1, pft]
            )
        if total_nitrogen > ratio_threshold && total_carbon > ratio_threshold
            plant.whole_plant_carbon_to_nitrogen_ratio[1, pft] =
                total_carbon / total_nitrogen
        end
    end

    carbon = state.stage_c.shared_pools
    soil_nitrogen = state.soil_nitrogen
    for category in 1:N_CATEGORIES
        litter_carbon = positive_zero
        humus_carbon = positive_zero
        for layer in 1:N_SOIL_LAYERS
            litter_carbon += carbon.litrmass[1, category, layer]
            humus_carbon += carbon.soilcmas[1, category, layer]
        end
        litter_nitrogen = soil_nitrogen.organic_litter[1, category]
        humus_nitrogen = soil_nitrogen.organic_soil[1, category]
        if litter_nitrogen > ratio_threshold &&
           carbon_scale * litter_carbon > ratio_threshold
            pft_and_bare.litter_carbon_to_nitrogen_ratio[1, category] =
                litter_carbon * carbon_scale / litter_nitrogen
        end
        if humus_nitrogen > ratio_threshold &&
           carbon_scale * humus_carbon > ratio_threshold
            pft_and_bare.humus_carbon_to_nitrogen_ratio[1, category] =
                humus_carbon * carbon_scale / humus_nitrogen
        end
    end
    return nothing
end
