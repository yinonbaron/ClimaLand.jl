@generated function _stage_d1_phase_s_nonowned_audit_alias_guard(
    outputs,
    destinations,
    group::T,
    ) where {T}
    checks = map(1:fieldcount(T)) do index
        quote
            value = getfield(group, $index)
            for output in outputs
                output === value && throw(
                    ArgumentError(
                        "Phase S cache outputs must not alias nonowned audits",
                    ),
                )
            end
            for destination in destinations
                destination === value && throw(
                    ArgumentError(
                        "Phase S budget audits must not alias nonowned audits",
                    ),
                )
            end
        end
    end
    return quote
        $(checks...)
        nothing
    end
end

@generated function _stage_d1_phase_s_direct_argument_alias_guard(
    outputs,
    destinations,
    group::T,
    ) where {T}
    checks = map(1:fieldcount(T)) do index
        quote
            value = getfield(group, $index)
            for output in outputs
                output === value && throw(
                    ArgumentError(
                        "Phase S cache outputs must not alias inputs",
                    ),
                )
            end
            for destination in destinations
                destination === value && throw(
                    ArgumentError(
                        "Phase S budget audits must not alias inputs",
                    ),
                )
            end
        end
    end
    return quote
        $(checks...)
        nothing
    end
end

@generated function _stage_d1_phase_s_argument_alias_guard(
    outputs,
    destinations,
    group::T,
    ) where {T}
    checks = Expr[]
    for index in 1:fieldcount(T)
        field_type = fieldtype(T, index)
        if field_type <: AbstractArray
            push!(checks, quote
                value = getfield(group, $index)
                for output in outputs
                    output === value && throw(
                        ArgumentError(
                            "Phase S cache outputs must not alias inputs",
                        ),
                    )
                end
                for destination in destinations
                    destination === value && throw(
                        ArgumentError(
                            "Phase S budget audits must not alias inputs",
                        ),
                    )
                end
            end)
        elseif isstructtype(field_type) && !(field_type <: Number)
            push!(checks, quote
                _stage_d1_phase_s_argument_alias_guard(
                    outputs,
                    destinations,
                    getfield(group, $index),
                )
            end)
        end
    end
    return quote
        $(checks...)
        nothing
    end
end

function _stage_d1_phase_s_alias_guard(
    cache::CLASSICStageD1PhaseSCache,
    grid_soil,
    grid_balance,
    uptake,
    post_allocation,
    fertilizer,
    phase_o,
    baseline,
    audit,
    forcing,
    parameters,
)
    outputs = (
        cache.ammonium_residual,
        cache.nitrate_residual,
        cache.plant_residual,
        cache.organic_residual,
        cache.coupled_residual,
    )
    budgets = audit.budgets
    destinations = (
        budgets.ammonium_nitrogen_residual,
        budgets.nitrate_nitrogen_residual,
        budgets.plant_nitrogen_residual,
        budgets.organic_nitrogen_residual,
        budgets.coupled_nitrogen_residual,
    )
    inputs = (
        phase_o.soil.organic_litter,
        phase_o.soil.organic_soil,
        phase_o.soil.ammonium,
        phase_o.soil.nitrate,
        phase_o.plant.green_leaf,
        phase_o.plant.brown_leaf,
        phase_o.plant.stem,
        phase_o.plant.root,
        baseline.soil_nitrogen.organic_litter,
        baseline.soil_nitrogen.organic_soil,
        baseline.soil_nitrogen.ammonium,
        baseline.soil_nitrogen.nitrate,
        baseline.plant_nitrogen.green_leaf,
        baseline.plant_nitrogen.brown_leaf,
        baseline.plant_nitrogen.stem,
        baseline.plant_nitrogen.root,
        grid_soil.bare_fraction,
        grid_soil.ammonium,
        grid_soil.nitrate,
        grid_soil.organic_litter,
        grid_soil.organic_soil,
        uptake.total_ammonium_uptake,
        uptake.total_nitrate_uptake,
        post_allocation.leaf_net_change,
        post_allocation.stem_net_change,
        post_allocation.root_net_change,
        fertilizer.applied_fertilizer_grid,
        forcing.environment.deposition_nitrogen,
        forcing.stage_c.stage_b.fcancmx,
    )
    for index in 1:length(outputs)
        for other in (index + 1):length(outputs)
            outputs[index] === outputs[other] &&
                throw(ArgumentError("Phase S cache outputs must not alias"))
        end
        for destination in destinations
            outputs[index] === destination && throw(
                ArgumentError("Phase S cache outputs must not alias budget audits"),
            )
        end
        for input in inputs
            outputs[index] === input &&
                throw(ArgumentError("Phase S cache outputs must not alias inputs"))
        end
    end
    for index in 1:length(destinations)
        for other in (index + 1):length(destinations)
            destinations[index] === destinations[other] &&
                throw(ArgumentError("Phase S budget audits must not alias"))
        end
        for input in inputs
            destinations[index] === input &&
                throw(ArgumentError("Phase S budget audits must not alias inputs"))
        end
    end
    _stage_d1_phase_s_nonowned_audit_alias_guard(
        outputs,
        destinations,
        audit.pft_and_bare,
    )
    _stage_d1_phase_s_nonowned_audit_alias_guard(
        outputs,
        destinations,
        audit.plant,
    )
    _stage_d1_phase_s_nonowned_audit_alias_guard(
        outputs,
        destinations,
        audit.moss,
    )
    _stage_d1_phase_s_nonowned_audit_alias_guard(
        outputs,
        destinations,
        audit.stage_c.shared,
    )
    _stage_d1_phase_s_nonowned_audit_alias_guard(
        outputs,
        destinations,
        audit.stage_c,
    )
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        grid_soil,
    )
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        grid_balance,
    )
    _stage_d1_phase_s_argument_alias_guard(outputs, destinations, uptake)
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        post_allocation,
    )
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        fertilizer,
    )
    _stage_d1_phase_s_argument_alias_guard(outputs, destinations, phase_o)
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        baseline,
    )
    _stage_d1_phase_s_direct_argument_alias_guard(
        outputs,
        destinations,
        forcing.stage_c,
    )
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        forcing.stage_c.stage_b,
    )
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        forcing.environment,
    )
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        forcing.plant_carbon,
    )
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        forcing.plant_nitrogen,
    )
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        forcing.plant_transfer,
    )
    _stage_d1_phase_s_direct_argument_alias_guard(
        outputs,
        destinations,
        parameters.stage_c,
    )
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        parameters.stage_c.stage_b,
    )
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        parameters.scalar,
    )
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        parameters.pft,
    )
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        parameters.moss,
    )
    _stage_d1_phase_s_argument_alias_guard(
        outputs,
        destinations,
        parameters.classification,
    )
    return nothing
end

function _validate_stage_d1_phase_s_source_inputs(
    grid_soil,
    grid_balance,
    uptake,
    post_allocation,
    fertilizer,
    audit,
    forcing,
    parameters,
)
    values = (
        grid_soil.bare_fraction,
        grid_soil.ammonium,
        grid_soil.nitrate,
        grid_soil.organic_litter,
        grid_soil.organic_soil,
        grid_balance.green_leaf,
        grid_balance.brown_leaf,
        grid_balance.stem,
        grid_balance.root,
        grid_balance.ammonium_uptake,
        grid_balance.nitrate_uptake,
        grid_balance.leaf_net_change,
        grid_balance.stem_net_change,
        grid_balance.root_net_change,
        grid_balance.leaf_litterfall,
        grid_balance.stem_litterfall,
        grid_balance.root_litterfall,
        grid_balance.green_to_brown_leaf,
        grid_balance.volatilization,
        grid_balance.nitrification,
        grid_balance.nitrification_no,
        grid_balance.nitrification_n2o,
        grid_balance.denitrification,
        grid_balance.leaching,
        grid_balance.humification,
        grid_balance.litter_mineralization,
        grid_balance.humus_mineralization,
        grid_balance.ammonium_immobilization,
        grid_balance.nitrate_immobilization,
        grid_balance.free_living_bnf,
        uptake.total_ammonium_uptake,
        uptake.total_nitrate_uptake,
        post_allocation.leaf_net_change,
        post_allocation.stem_net_change,
        post_allocation.root_net_change,
        fertilizer.applied_fertilizer_grid,
        forcing.environment.deposition_nitrogen,
        audit.plant.grass_green_to_brown_leaf_nitrogen,
    )
    for field in values
        _require_finite_stage_d1_phase_s(field, "source balance input")
    end
    for pft in 1:N_PFTS
        parameters.classification.pft_kind_code[pft] == Int32(pft) ||
            throw(ArgumentError("Phase S PFT codebook was mutated"))
    end
    return nothing
end
