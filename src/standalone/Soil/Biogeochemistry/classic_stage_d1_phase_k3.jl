mutable struct CLASSICStageD1PostAllocationCache{FT <: AbstractFloat}
    plant::Union{Nothing, CLASSICPlantNitrogenState{FT}}
    leaf_net_change::Matrix{FT}
    stem_net_change::Matrix{FT}
    root_net_change::Matrix{FT}
    allocation_applied_ready::Bool
end

function _stage_d1_post_allocation_cache(::Type{FT}) where {FT <: AbstractFloat}
    return CLASSICStageD1PostAllocationCache(
        nothing,
        zeros(FT, 1, N_PFTS),
        zeros(FT, 1, N_PFTS),
        zeros(FT, 1, N_PFTS),
        false,
    )
end

function _apply_stage_d1_plant_allocation!(
    source_fluxes::CLASSICStageD1AllocationFluxCache{FT},
    symbiotic::CLASSICStageD1AllocationCache{FT},
    audit::CLASSICStageD1Audit{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
    post_allocation::CLASSICStageD1PostAllocationCache{FT} =
        _stage_d1_post_allocation_cache(FT),
) where {FT}
    post_allocation.plant = nothing
    post_allocation.allocation_applied_ready = false
    source_fluxes.allocation_fluxes_ready || throw(
        ArgumentError(
            "plant allocation pool update requires completed allocation fluxes",
        ),
    )
    symbiotic.symbiotic_bnf_ready || throw(
        ArgumentError(
            "plant allocation pool update requires completed symbiotic BNF",
        ),
    )
    only(parameters.stage_c.moss_type) == Int32(0) || throw(
        ArgumentError(
            "Stage D1 plant allocation currently supports the no-moss acceptance configuration",
        ),
    )

    stage_b = parameters.stage_c.stage_b
    pft_parameters = parameters.pft
    tolerance = parameters.scalar.nitrogen_tolerance
    plant = forcing.plant_nitrogen
    plant_arrays = ntuple(
        index -> getfield(plant, index),
        Val(fieldcount(typeof(plant)) - 1),
    )
    for values in plant_arrays
        all(isfinite, values) || throw(
            ArgumentError("plant allocation pools must contain only finite values"),
        )
        all(value -> value >= zero(FT), values) ||
            throw(ArgumentError("plant allocation pools must be nonnegative"))
    end
    finite_parameter_arrays = (
        pft_parameters.minimum_leaf_nonstructural_fraction,
        pft_parameters.minimum_stem_nonstructural_fraction,
        pft_parameters.minimum_root_nonstructural_fraction,
        pft_parameters.maximum_leaf_nitrogen_fraction,
        pft_parameters.maximum_stem_nitrogen_fraction,
        pft_parameters.maximum_root_nitrogen_fraction,
    )
    for values in finite_parameter_arrays
        all(isfinite, values) || throw(
            ArgumentError(
                "plant allocation parameters must contain only finite values",
            ),
        )
    end
    isfinite(tolerance) && tolerance >= zero(FT) || throw(
        ArgumentError("plant allocation tolerance must be finite and nonnegative"),
    )

    leaf_allocation = copy(source_fluxes.leaf_allocation)
    stem_allocation = copy(source_fluxes.stem_allocation)
    root_allocation = copy(source_fluxes.root_allocation)
    stem_resorption = copy(source_fluxes.stem_resorption)
    root_resorption = copy(source_fluxes.root_resorption)
    stem_to_leaf = copy(source_fluxes.stem_to_leaf_reallocation)
    root_to_leaf = copy(source_fluxes.root_to_leaf_reallocation)
    leaf_net_change = copy(source_fluxes.leaf_net_change)
    stem_net_change = copy(source_fluxes.stem_net_change)
    root_net_change = copy(source_fluxes.root_net_change)
    for values in (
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
        symbiotic.nitrogen_stress,
        symbiotic.natural_bnf,
        symbiotic.anthropogenic_bnf,
    )
        all(isfinite, values) ||
            throw(ArgumentError("plant allocation flux is invalid"))
    end

    leaf_total = copy(plant.green_leaf)
    leaf_nonstructural = copy(plant.green_leaf_nonstructural)
    leaf_structural = copy(plant.green_leaf_structural)
    stem_total = copy(plant.stem)
    stem_nonstructural = copy(plant.stem_nonstructural)
    stem_structural = copy(plant.stem_structural)
    root_total = copy(plant.root)
    root_nonstructural = copy(plant.root_nonstructural)
    root_structural = copy(plant.root_structural)
    leaf_conversion = zeros(FT, 1, N_PFTS)
    stem_conversion = zeros(FT, 1, N_PFTS)
    root_conversion = zeros(FT, 1, N_PFTS)

    function update_net_changes!(pft)
        leaf_net_change[1, pft] =
            leaf_allocation[1, pft] + stem_to_leaf[1, pft] +
            root_to_leaf[1, pft] - stem_resorption[1, pft] -
            root_resorption[1, pft]
        stem_net_change[1, pft] =
            stem_allocation[1, pft] - stem_to_leaf[1, pft] +
            stem_resorption[1, pft]
        root_net_change[1, pft] =
            root_allocation[1, pft] - root_to_leaf[1, pft] +
            root_resorption[1, pft]
        return nothing
    end

    for pft in 1:N_PFTS
        parameter_index = stage_b.sort[pft]
        total_in = leaf_total[1, pft]
        nonstructural_in = leaf_nonstructural[1, pft]
        structural_in = leaf_structural[1, pft]
        net_change = leaf_net_change[1, pft]
        if net_change > zero(FT) && total_in > zero(FT)
            leaf_conversion[1, pft] =
                pft_parameters.maximum_leaf_nitrogen_fraction[parameter_index] *
                net_change *
                max(
                    zero(FT),
                    nonstructural_in / total_in -
                    pft_parameters.minimum_leaf_nonstructural_fraction[parameter_index],
                )
        end
        if nonstructural_in + net_change < zero(FT) && total_in > zero(FT)
            proportional_nonstructural =
                net_change * nonstructural_in / total_in
            proportional_structural = net_change * structural_in / total_in
            if nonstructural_in + proportional_nonstructural >= zero(FT) &&
               structural_in + proportional_structural >= zero(FT)
                temporary_nonstructural = proportional_nonstructural
                temporary_structural = proportional_structural
            else
                resorption_sum =
                    stem_resorption[1, pft] + root_resorption[1, pft]
                if resorption_sum > zero(FT)
                    stem_resorption[1, pft] =
                        total_in * stem_resorption[1, pft] / resorption_sum
                    root_resorption[1, pft] =
                        total_in * root_resorption[1, pft] /
                        (stem_resorption[1, pft] + root_resorption[1, pft])
                else
                    stem_resorption[1, pft] = total_in * FT(0.75)
                    root_resorption[1, pft] = total_in * FT(0.25)
                end
                update_net_changes!(pft)
                net_change = leaf_net_change[1, pft]
                temporary_nonstructural =
                    net_change * nonstructural_in / total_in
                temporary_structural = net_change * structural_in / total_in
            end
        else
            temporary_nonstructural = net_change
            temporary_structural = zero(FT)
        end
        if nonstructural_in + net_change < leaf_conversion[1, pft]
            leaf_conversion[1, pft] =
                max(zero(FT), nonstructural_in + net_change)
            temporary_nonstructural = net_change
            temporary_structural = zero(FT)
        end
        if nonstructural_in + net_change < zero(FT)
            if structural_in > abs(nonstructural_in + net_change)
                temporary_structural = nonstructural_in + net_change
                temporary_nonstructural = net_change - temporary_structural
            else
                temporary_structural = -structural_in
                temporary_nonstructural = -nonstructural_in
                leaf_net_change[1, pft] =
                    temporary_structural + temporary_nonstructural
                net_change = leaf_net_change[1, pft]
            end
        end
        leaf_nonstructural[1, pft] =
            nonstructural_in - leaf_conversion[1, pft] +
            temporary_nonstructural
        leaf_structural[1, pft] =
            structural_in + leaf_conversion[1, pft] + temporary_structural
        leaf_total[1, pft] =
            leaf_nonstructural[1, pft] + leaf_structural[1, pft]
        if leaf_nonstructural[1, pft] < zero(FT) &&
           abs(leaf_nonstructural[1, pft]) < FT(1e-5)
            leaf_nonstructural[1, pft] = zero(FT)
            leaf_total[1, pft] = leaf_structural[1, pft]
        end
        if leaf_structural[1, pft] < zero(FT) &&
           abs(leaf_structural[1, pft]) < FT(1e-5)
            leaf_structural[1, pft] = zero(FT)
            leaf_total[1, pft] = leaf_nonstructural[1, pft]
        end
        all(
            value -> value >= zero(FT),
            (
                leaf_nonstructural[1, pft],
                leaf_structural[1, pft],
                leaf_total[1, pft],
            ),
        ) || throw(ArgumentError("plant leaf nitrogen became negative"))
        total_in - leaf_total[1, pft] + leaf_allocation[1, pft] +
        stem_to_leaf[1, pft] + root_to_leaf[1, pft] -
        stem_resorption[1, pft] - root_resorption[1, pft] > tolerance &&
            throw(ArgumentError("plant leaf nitrogen conservation failed"))
        nonstructural_in - leaf_nonstructural[1, pft] +
        temporary_nonstructural - leaf_conversion[1, pft] > tolerance &&
            throw(
                ArgumentError(
                    "plant leaf nonstructural nitrogen conservation failed",
                ),
            )
        structural_in - leaf_structural[1, pft] + temporary_structural +
        leaf_conversion[1, pft] > tolerance && throw(
            ArgumentError(
                "plant leaf structural nitrogen conservation failed",
            ),
        )
    end

    for pft in 1:N_PFTS
        parameter_index = stage_b.sort[pft]
        total_in = stem_total[1, pft]
        nonstructural_in = stem_nonstructural[1, pft]
        structural_in = stem_structural[1, pft]
        net_change = stem_net_change[1, pft]
        if net_change > zero(FT) && total_in > zero(FT)
            stem_conversion[1, pft] =
                pft_parameters.maximum_stem_nitrogen_fraction[parameter_index] *
                net_change *
                max(
                    zero(FT),
                    nonstructural_in / total_in -
                    pft_parameters.minimum_stem_nonstructural_fraction[parameter_index],
                )
        end
        if nonstructural_in + net_change < zero(FT) && total_in > zero(FT)
            temporary_nonstructural =
                net_change * nonstructural_in / total_in
            temporary_structural = net_change * structural_in / total_in
            if !(nonstructural_in + temporary_nonstructural >= zero(FT) &&
                 structural_in + temporary_structural >= zero(FT))
                stem_to_leaf[1, pft] = total_in
                update_net_changes!(pft)
                net_change = stem_net_change[1, pft]
                temporary_nonstructural =
                    net_change * nonstructural_in / total_in
                temporary_structural = net_change * structural_in / total_in
            end
        else
            temporary_nonstructural = net_change
            temporary_structural = zero(FT)
        end
        if nonstructural_in + net_change < stem_conversion[1, pft]
            stem_conversion[1, pft] =
                max(zero(FT), nonstructural_in + net_change)
            temporary_nonstructural = net_change
            temporary_structural = zero(FT)
        end
        if nonstructural_in + net_change < zero(FT)
            if structural_in > abs(nonstructural_in + net_change)
                temporary_structural = nonstructural_in + net_change
                temporary_nonstructural = net_change - temporary_structural
            else
                temporary_structural = -structural_in
                temporary_nonstructural = -nonstructural_in
                stem_net_change[1, pft] =
                    temporary_structural + temporary_nonstructural
            end
        end
        stem_nonstructural[1, pft] =
            nonstructural_in - stem_conversion[1, pft] +
            temporary_nonstructural
        stem_structural[1, pft] =
            structural_in + stem_conversion[1, pft] + temporary_structural
        stem_total[1, pft] =
            stem_nonstructural[1, pft] + stem_structural[1, pft]
        if stem_nonstructural[1, pft] < zero(FT) &&
           abs(stem_nonstructural[1, pft]) < FT(1e-5)
            stem_nonstructural[1, pft] = zero(FT)
            stem_total[1, pft] = stem_structural[1, pft]
        end
        if stem_structural[1, pft] < zero(FT) &&
           abs(stem_structural[1, pft]) < FT(1e-5)
            stem_structural[1, pft] = zero(FT)
            stem_total[1, pft] = stem_nonstructural[1, pft]
        end
        all(
            value -> value >= zero(FT),
            (
                stem_nonstructural[1, pft],
                stem_structural[1, pft],
                stem_total[1, pft],
            ),
        ) || throw(ArgumentError("plant stem nitrogen became negative"))
        total_in - stem_total[1, pft] + stem_allocation[1, pft] -
        stem_to_leaf[1, pft] + stem_resorption[1, pft] > tolerance &&
            throw(ArgumentError("plant stem nitrogen conservation failed"))
    end

    for pft in 1:N_PFTS
        parameter_index = stage_b.sort[pft]
        total_in = root_total[1, pft]
        nonstructural_in = root_nonstructural[1, pft]
        structural_in = root_structural[1, pft]
        net_change = root_net_change[1, pft]
        if net_change > zero(FT) && total_in > zero(FT)
            root_conversion[1, pft] =
                pft_parameters.maximum_root_nitrogen_fraction[parameter_index] *
                net_change *
                max(
                    zero(FT),
                    nonstructural_in / total_in -
                    pft_parameters.minimum_root_nonstructural_fraction[parameter_index],
                )
        end
        if nonstructural_in + net_change < zero(FT) && total_in > zero(FT)
            temporary_nonstructural =
                net_change * nonstructural_in / total_in
            temporary_structural = net_change * structural_in / total_in
            if !(nonstructural_in + temporary_nonstructural >= zero(FT) &&
                 structural_in + temporary_structural >= zero(FT))
                root_to_leaf[1, pft] = total_in
                update_net_changes!(pft)
                net_change = root_net_change[1, pft]
                temporary_nonstructural =
                    net_change * nonstructural_in / total_in
                temporary_structural = net_change * structural_in / total_in
            end
        else
            temporary_nonstructural = net_change
            temporary_structural = zero(FT)
        end
        if nonstructural_in + net_change < root_conversion[1, pft]
            root_conversion[1, pft] =
                max(zero(FT), nonstructural_in + net_change)
            temporary_nonstructural = net_change
            temporary_structural = zero(FT)
        end
        if nonstructural_in + net_change < zero(FT)
            if structural_in > abs(nonstructural_in + net_change)
                temporary_structural = nonstructural_in + net_change
                temporary_nonstructural = net_change - temporary_structural
            else
                temporary_structural = -structural_in
                temporary_nonstructural = -nonstructural_in
                root_net_change[1, pft] =
                    temporary_structural + temporary_nonstructural
            end
        end
        root_nonstructural[1, pft] =
            nonstructural_in - root_conversion[1, pft] +
            temporary_nonstructural
        root_structural[1, pft] =
            structural_in + root_conversion[1, pft] + temporary_structural
        root_total[1, pft] =
            root_nonstructural[1, pft] + root_structural[1, pft]
        if root_nonstructural[1, pft] < zero(FT) &&
           abs(root_nonstructural[1, pft]) < FT(1e-5)
            root_nonstructural[1, pft] = zero(FT)
            root_total[1, pft] = root_structural[1, pft]
        end
        if root_structural[1, pft] < zero(FT) &&
           abs(root_structural[1, pft]) < FT(1e-5)
            root_structural[1, pft] = zero(FT)
            root_total[1, pft] = root_nonstructural[1, pft]
        end
        all(
            value -> value >= zero(FT),
            (
                root_nonstructural[1, pft],
                root_structural[1, pft],
                root_total[1, pft],
            ),
        ) || throw(ArgumentError("plant root nitrogen became negative"))
        total_in - root_total[1, pft] + root_allocation[1, pft] -
        root_to_leaf[1, pft] + root_resorption[1, pft] > tolerance &&
            throw(ArgumentError("plant root nitrogen conservation failed"))
    end

    result = CLASSICPlantNitrogenState(
        leaf_total,
        leaf_nonstructural,
        leaf_structural,
        copy(plant.brown_leaf),
        stem_total,
        stem_nonstructural,
        stem_structural,
        root_total,
        root_nonstructural,
        root_structural,
        copy(plant.moss_biomass),
    )
    plant_audit = audit.plant
    for (destination, source) in (
        (plant_audit.natural_bnf, symbiotic.natural_bnf),
        (plant_audit.anthropogenic_bnf, symbiotic.anthropogenic_bnf),
        (plant_audit.nitrogen_stress, symbiotic.nitrogen_stress),
        (plant_audit.leaf_nitrogen_allocation, leaf_allocation),
        (plant_audit.stem_nitrogen_allocation, stem_allocation),
        (plant_audit.root_nitrogen_allocation, root_allocation),
        (plant_audit.stem_nitrogen_resorption, stem_resorption),
        (plant_audit.root_nitrogen_resorption, root_resorption),
        (plant_audit.stem_to_leaf_nitrogen_reallocation, stem_to_leaf),
        (plant_audit.root_to_leaf_nitrogen_reallocation, root_to_leaf),
        (
            plant_audit.leaf_nonstructural_to_structural_nitrogen,
            leaf_conversion,
        ),
        (
            plant_audit.stem_nonstructural_to_structural_nitrogen,
            stem_conversion,
        ),
        (
            plant_audit.root_nonstructural_to_structural_nitrogen,
            root_conversion,
        ),
    )
        copyto!(destination, source)
    end
    post_allocation.plant = result
    copyto!(post_allocation.leaf_net_change, leaf_net_change)
    copyto!(post_allocation.stem_net_change, stem_net_change)
    copyto!(post_allocation.root_net_change, root_net_change)
    post_allocation.allocation_applied_ready = true
    return result
end
