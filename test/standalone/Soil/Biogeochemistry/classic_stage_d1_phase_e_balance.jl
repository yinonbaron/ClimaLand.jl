using Test

include("classic_stage_d1_phase_e.jl")

phase_e_balance_bits(value::AbstractArray{<:AbstractFloat}) =
    map(bitstring, value)
phase_e_balance_bits(value::AbstractArray) = copy(value)
phase_e_balance_bits(value::Number) = value
phase_e_balance_bits(value) = map(
    field -> phase_e_balance_bits(getproperty(value, field)), propertynames(value))

function d1_phase_e_balance_hot_path!(cache, state, audit, parameters, forcing)
    CLASSIC._apply_stage_d1_fertilizer_and_deposition!(
        cache,
        state,
        audit,
        parameters,
        forcing,
    )
    return nothing
end

function d1_phase_e_replace_soil(state, field, replacement)
    soil = state.soil_nitrogen
    values = [getproperty(soil, name) for name in propertynames(soil)]
    values[findfirst(==(field), propertynames(soil))] = replacement
    return CLASSIC.CLASSICStageD1State(
        state.stage_c,
        CLASSIC.CLASSICSoilNitrogenState(values...),
    )
end

function d1_phase_e_replace_category_audit(audit, field, replacement)
    category = audit.pft_and_bare
    values = [getproperty(category, name) for name in propertynames(category)]
    values[findfirst(==(field), propertynames(category))] = replacement
    return typeof(audit)(
        audit.stage_c,
        CLASSIC.CLASSICStageD1PFTAndBareAudit(values...),
        audit.plant,
        audit.moss,
        audit.budgets,
    )
end

function d1_phase_e_replace_budget_audit(audit, field, replacement)
    budgets = audit.budgets
    values = [getproperty(budgets, name) for name in propertynames(budgets)]
    values[findfirst(==(field), propertynames(budgets))] = replacement
    return typeof(audit)(
        audit.stage_c,
        audit.pft_and_bare,
        audit.plant,
        audit.moss,
        CLASSIC.CLASSICStageD1BudgetAudit(values...),
    )
end

function d1_phase_e_assert_atomic(cache, state, audit, parameters, forcing)
    output_before = phase_e_balance_bits(cache.applied_fertilizer_grid)
    state_before = phase_e_balance_bits(state)
    audit_before = phase_e_balance_bits(audit)
    parameters_before = phase_e_balance_bits(parameters)
    forcing_before = phase_e_balance_bits(forcing)
    @test_throws ArgumentError d1_phase_e_balance_hot_path!(
        cache,
        state,
        audit,
        parameters,
        forcing,
    )
    @test !cache.fertilizer_grid_ready
    @test phase_e_balance_bits(cache.applied_fertilizer_grid) == output_before
    @test phase_e_balance_bits(state) == state_before
    @test phase_e_balance_bits(audit) == audit_before
    @test phase_e_balance_bits(parameters) == parameters_before
    @test phase_e_balance_bits(forcing) == forcing_before
    return nothing
end

@testset "CLASSIC Stage D1 Phase E publishes fertilizer-grid readiness" begin
    @test isdefined(CLASSIC, :CLASSICStageD1FertilizerBalanceCache)
    @test isdefined(CLASSIC, :_stage_d1_fertilizer_balance_cache)
    all(
        name -> isdefined(CLASSIC, name),
        (
            :CLASSICStageD1FertilizerBalanceCache,
            :_stage_d1_fertilizer_balance_cache,
        ),
    ) || return

    for FT in (Float32, Float64)
        state = phase_e_state(FT)
        audit = phase_e_audit(FT, FT(91))
        forcing = phase_e_forcing(FT; deposition = zero(FT))
        forcing.stage_c.stage_b.fcancmx[1, :] .=
            FT[0.01, 0.02, 0.03, 0.04, 0.05, 0.06, 0.07, 0.08, 0.09, 0.1, 0.11, 0.12]
        parameters = phase_e_parameters(FT)
        cache = CLASSIC._stage_d1_fertilizer_balance_cache(FT)
        result = @inferred CLASSIC._apply_stage_d1_fertilizer_and_deposition!(
            cache,
            state,
            audit,
            parameters,
            forcing,
        )
        expected = FT(2) * FT(0.06) + FT(2) * FT(0.07)
        @test result === cache
        @test cache.fertilizer_grid_ready
        @test cache.applied_fertilizer_grid[1] === expected
        d1_phase_e_balance_hot_path!(cache, state, audit, parameters, forcing)
        @test @allocated(
            d1_phase_e_balance_hot_path!(
                cache,
                state,
                audit,
                parameters,
                forcing,
            )
        ) == 0
    end
end

@testset "CLASSIC Stage D1 Phase E fertilizer grid fails closed" begin
    FT = Float64
    state = phase_e_state(FT)
    audit = phase_e_audit(FT, FT(91))
    forcing = phase_e_forcing(FT)
    forcing.stage_c.stage_b.fcancmx[1, 1] = FT(NaN)
    parameters = phase_e_parameters(FT)
    cache = CLASSIC._stage_d1_fertilizer_balance_cache(FT)
    fill!(cache.applied_fertilizer_grid, FT(47))
    cache.fertilizer_grid_ready = true
    d1_phase_e_assert_atomic(cache, state, audit, parameters, forcing)

    malformed = CLASSIC.CLASSICStageD1FertilizerBalanceCache(
        FT[],
        true,
    )
    state = phase_e_state(FT)
    audit = phase_e_audit(FT, FT(91))
    forcing = phase_e_forcing(FT; deposition = zero(FT))
    d1_phase_e_assert_atomic(malformed, state, audit, parameters, forcing)
end

@testset "CLASSIC Stage D1 Phase E cache output rejects aliases" begin
    FT = Float64
    builders = (
        (cache, state, audit, parameters, forcing) ->
            (cache.applied_fertilizer_grid = state.soil_nitrogen.moss_litter),
        (cache, state, audit, parameters, forcing) ->
            (cache.applied_fertilizer_grid =
                state.stage_c.peat_moss.moss_biomass),
        (cache, state, audit, parameters, forcing) ->
            (cache.applied_fertilizer_grid =
                state.stage_c.peat_moss.peat_soil_carbon),
        (cache, state, audit, parameters, forcing) ->
            (cache.applied_fertilizer_grid =
                state.stage_c.geometry.peat_depth),
        (cache, state, audit, parameters, forcing) ->
            (cache.applied_fertilizer_grid =
                state.stage_c.geometry.soil_depth),
        (cache, state, audit, parameters, forcing) ->
            (cache.applied_fertilizer_grid =
                forcing.plant_nitrogen.moss_biomass),
        (cache, state, audit, parameters, forcing) ->
            (cache.applied_fertilizer_grid = audit.moss.bnf),
        (cache, state, audit, parameters, forcing) ->
            (cache.applied_fertilizer_grid =
                audit.budgets.coupled_nitrogen_residual),
        (cache, state, audit, parameters, forcing) ->
            (cache.applied_fertilizer_grid =
                audit.stage_c.peat_soil_respiration),
        (cache, state, audit, parameters, forcing) ->
            (cache.applied_fertilizer_grid =
                forcing.environment.fertilizer_nitrogen),
        (cache, state, audit, parameters, forcing) ->
            (cache.applied_fertilizer_grid = forcing.stage_c.water_table),
        (cache, state, audit, parameters, forcing) ->
            (cache.applied_fertilizer_grid = forcing.stage_c.stage_b.fg),
        (cache, state, audit, parameters, forcing) ->
            (cache.applied_fertilizer_grid =
                parameters.pft.maximum_leaf_carbon_to_nitrogen_ratio),
        (cache, state, audit, parameters, forcing) ->
            (cache.applied_fertilizer_grid = parameters.moss.bnf_rate),
    )
    for build in builders
        state = phase_e_state(FT)
        audit = phase_e_audit(FT, FT(91))
        forcing = phase_e_forcing(FT; deposition = zero(FT))
        parameters = phase_e_parameters(FT)
        cache = CLASSIC._stage_d1_fertilizer_balance_cache(FT)
        build(cache, state, audit, parameters, forcing)
        cache.fertilizer_grid_ready = true
        d1_phase_e_assert_atomic(cache, state, audit, parameters, forcing)
    end
end

@testset "CLASSIC Stage D1 Phase E matrix destinations reject aliases" begin
    FT = Float64
    builders = (
        (state, audit) -> begin
            state = d1_phase_e_replace_soil(
                state,
                :nitrate,
                state.soil_nitrogen.ammonium,
            )
            (; state, audit)
        end,
        (state, audit) -> begin
            state = d1_phase_e_replace_soil(
                state,
                :ammonium,
                state.soil_nitrogen.organic_litter,
            )
            (; state, audit)
        end,
        (state, audit) -> begin
            audit = d1_phase_e_replace_category_audit(
                audit,
                :ammonium_deposition,
                audit.pft_and_bare.applied_fertilizer,
            )
            (; state, audit)
        end,
        (state, audit) -> begin
            audit = d1_phase_e_replace_category_audit(
                audit,
                :applied_fertilizer,
                audit.pft_and_bare.volatilization,
            )
            (; state, audit)
        end,
        (state, audit) -> begin
            audit = d1_phase_e_replace_category_audit(
                audit,
                :nitrate_deposition,
                state.soil_nitrogen.nitrate,
            )
            (; state, audit)
        end,
        (state, audit) -> begin
            audit = d1_phase_e_replace_category_audit(
                audit,
                :applied_fertilizer,
                audit.stage_c.shared.hetrsveg,
            )
            (; state, audit)
        end,
        (state, audit) -> begin
            replacement = audit.budgets.ammonium_nitrogen_residual
            audit = d1_phase_e_replace_category_audit(
                audit,
                :applied_fertilizer,
                replacement,
            )
            (; state, audit)
        end,
    )
    for build in builders
        built = build(phase_e_state(FT), phase_e_audit(FT, FT(91)))
        forcing = phase_e_forcing(FT; deposition = zero(FT))
        parameters = phase_e_parameters(FT)
        cache = CLASSIC._stage_d1_fertilizer_balance_cache(FT)
        fill!(cache.applied_fertilizer_grid, FT(47))
        cache.fertilizer_grid_ready = true
        d1_phase_e_assert_atomic(
            cache,
            built.state,
            built.audit,
            parameters,
            forcing,
        )
    end
end
