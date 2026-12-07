function _apply_stage_d1_litterfall!(
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
    plant_after_allocation::CLASSICPlantNitrogenState{FT},
) where {FT}
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 litterfall currently supports the no-moss acceptance configuration",
        ),
    )
    stage_b = parameters.stage_c.stage_b
    cover = forcing.stage_c.stage_b.fcancmx
    carbon = forcing.plant_carbon
    transfer = forcing.plant_transfer
    organic_litter = state.soil_nitrogen.organic_litter
    tolerance = parameters.scalar.nitrogen_tolerance
    finite_inputs = (
        cover,
        carbon.green_leaf,
        carbon.brown_leaf,
        carbon.stem,
        carbon.root,
        transfer.leaf_carbon_litterfall,
        transfer.stem_carbon_litterfall,
        transfer.root_carbon_litterfall,
        transfer.grass_green_to_brown_leaf_carbon,
        transfer.grass_brown_leaf_to_litter_carbon,
        organic_litter,
    )
    for (index, values) in enumerate(finite_inputs)
        all(isfinite, values) || throw(
            ArgumentError(
                "litterfall input $index must contain only finite values",
            ),
        )
    end
    for field in propertynames(plant_after_allocation)
        values = getproperty(plant_after_allocation, field)
        all(isfinite, values) ||
            throw(ArgumentError("litterfall plant pools must be finite"))
        all(value -> value >= zero(FT), values) ||
            throw(ArgumentError("litterfall plant pools must be nonnegative"))
    end
    isfinite(tolerance) && tolerance >= zero(FT) || throw(
        ArgumentError("litterfall tolerance must be finite and nonnegative"),
    )
    all(value -> value >= zero(FT), organic_litter) ||
        throw(ArgumentError("litter nitrogen must be nonnegative"))

    green_total = copy(plant_after_allocation.green_leaf)
    green_nonstructural =
        copy(plant_after_allocation.green_leaf_nonstructural)
    green_structural = copy(plant_after_allocation.green_leaf_structural)
    brown = copy(plant_after_allocation.brown_leaf)
    stem_total = copy(plant_after_allocation.stem)
    stem_nonstructural = copy(plant_after_allocation.stem_nonstructural)
    stem_structural = copy(plant_after_allocation.stem_structural)
    root_total = copy(plant_after_allocation.root)
    root_nonstructural = copy(plant_after_allocation.root_nonstructural)
    root_structural = copy(plant_after_allocation.root_structural)
    litter_candidate = copy(organic_litter)
    leaf_litter = zeros(FT, 1, N_PFTS)
    stem_litter = zeros(FT, 1, N_PFTS)
    root_litter = zeros(FT, 1, N_PFTS)
    grass_green_to_brown = zeros(FT, 1, N_PFTS)

    for pft in 1:N_PFTS
        pft_code = parameters.classification.pft_kind_code[pft]
        parameter_index = stage_b.sort[pft]
        if cover[1, pft] > zero(FT)
            if Int32(8) <= pft_code <= Int32(10)
                if green_total[1, pft] > zero(FT) &&
                   carbon.green_leaf[1, pft] > zero(FT)
                    grass_green_to_brown[1, pft] =
                        transfer.grass_green_to_brown_leaf_carbon[1, pft] /
                        (transfer.grass_green_to_brown_leaf_carbon[1, pft] +
                         carbon.green_leaf[1, pft]) *
                        green_total[1, pft]
                end
                if carbon.brown_leaf[1, pft] > zero(FT)
                    leaf_litter[1, pft] =
                        transfer.grass_brown_leaf_to_litter_carbon[1, pft] /
                        carbon.brown_leaf[1, pft] * brown[1, pft]
                end
            elseif carbon.green_leaf[1, pft] > zero(FT)
                litter_carbon =
                    (stage_b.deltat / FT(963.62)) *
                    transfer.leaf_carbon_litterfall[1, pft]
                litter_fraction = min(
                    litter_carbon /
                    (litter_carbon + carbon.green_leaf[1, pft]),
                    one(FT),
                )
                if forcing.environment.leaf_status[1, pft] == Int32(3) &&
                   pft_code in Int32[4, 5, 12]
                    leaf_litter[1, pft] =
                        (one(FT) -
                         parameters.pft.nitrogen_resorption_coefficient[parameter_index]) *
                        litter_fraction * green_total[1, pft]
                else
                    leaf_litter[1, pft] =
                        litter_fraction * green_total[1, pft]
                end
            end
            if carbon.stem[1, pft] > zero(FT)
                litter_carbon =
                    (stage_b.deltat / FT(963.62)) *
                    transfer.stem_carbon_litterfall[1, pft]
                stem_litter[1, pft] =
                    min(
                        litter_carbon /
                        (litter_carbon + carbon.stem[1, pft]),
                        one(FT),
                    ) * stem_total[1, pft]
            end
            if carbon.root[1, pft] > zero(FT)
                litter_carbon =
                    (stage_b.deltat / FT(963.62)) *
                    transfer.root_carbon_litterfall[1, pft]
                root_litter[1, pft] =
                    min(
                        litter_carbon /
                        (litter_carbon + carbon.root[1, pft]),
                        one(FT),
                    ) * root_total[1, pft]
            end
        end

        green_in = green_total[1, pft]
        green_ns_in = green_nonstructural[1, pft]
        green_s_in = green_structural[1, pft]
        green_flux = Int32(8) <= pft_code <= Int32(10) ?
                     grass_green_to_brown[1, pft] : leaf_litter[1, pft]
        if green_in > zero(FT)
            green_flux = min(green_flux, green_in)
            nonstructural_flux = green_flux * green_ns_in / green_in
            structural_flux = green_flux * green_s_in / green_in
            green_nonstructural[1, pft] =
                max(zero(FT), green_ns_in - nonstructural_flux)
            green_structural[1, pft] =
                max(zero(FT), green_s_in - structural_flux)
            green_total[1, pft] =
                green_nonstructural[1, pft] + green_structural[1, pft]
            if Int32(8) <= pft_code <= Int32(10)
                grass_green_to_brown[1, pft] = green_flux
            else
                leaf_litter[1, pft] = green_flux
            end
        end

        brown_in = brown[1, pft]
        if Int32(8) <= pft_code <= Int32(10)
            leaf_litter[1, pft] = min(
                leaf_litter[1, pft],
                brown_in + grass_green_to_brown[1, pft],
            )
            brown[1, pft] =
                brown_in + grass_green_to_brown[1, pft] -
                leaf_litter[1, pft]
        else
            brown[1, pft] = zero(FT)
        end

        if stem_total[1, pft] > zero(FT)
            flux = min(stem_litter[1, pft], stem_total[1, pft])
            ns_flux = flux * stem_nonstructural[1, pft] / stem_total[1, pft]
            s_flux = flux * stem_structural[1, pft] / stem_total[1, pft]
            stem_nonstructural[1, pft] -= ns_flux
            stem_structural[1, pft] -= s_flux
            stem_total[1, pft] =
                stem_nonstructural[1, pft] + stem_structural[1, pft]
            stem_litter[1, pft] = flux
        end
        if root_total[1, pft] > zero(FT)
            flux = min(root_litter[1, pft], root_total[1, pft])
            ns_flux = flux * root_nonstructural[1, pft] / root_total[1, pft]
            s_flux = flux * root_structural[1, pft] / root_total[1, pft]
            root_nonstructural[1, pft] -= ns_flux
            root_structural[1, pft] -= s_flux
            root_total[1, pft] =
                root_nonstructural[1, pft] + root_structural[1, pft]
            root_litter[1, pft] = flux
        end
        total_litter =
            leaf_litter[1, pft] + stem_litter[1, pft] +
            root_litter[1, pft]
        litter_candidate[1, pft] += total_litter
        all(
            isfinite,
            (
                green_total[1, pft],
                brown[1, pft],
                stem_total[1, pft],
                root_total[1, pft],
                litter_candidate[1, pft],
            ),
        ) || throw(ArgumentError("litterfall candidate is invalid"))
        litter_candidate[1, pft] >= zero(FT) ||
            throw(ArgumentError("litter nitrogen became negative"))
        organic_litter[1, pft] - litter_candidate[1, pft] +
        total_litter > tolerance &&
            throw(ArgumentError("litter nitrogen conservation failed"))
    end

    result = CLASSICPlantNitrogenState(
        green_total,
        green_nonstructural,
        green_structural,
        brown,
        stem_total,
        stem_nonstructural,
        stem_structural,
        root_total,
        root_nonstructural,
        root_structural,
        copy(plant_after_allocation.moss_biomass),
    )
    copyto!(state.soil_nitrogen.organic_litter, litter_candidate)
    plant_audit = audit.plant
    copyto!(plant_audit.leaf_nitrogen_litterfall, leaf_litter)
    copyto!(plant_audit.stem_nitrogen_litterfall, stem_litter)
    copyto!(plant_audit.root_nitrogen_litterfall, root_litter)
    copyto!(
        plant_audit.total_nitrogen_litterfall,
        leaf_litter .+ stem_litter .+ root_litter,
    )
    copyto!(
        plant_audit.grass_green_to_brown_leaf_nitrogen,
        grass_green_to_brown,
    )
    return result
end
