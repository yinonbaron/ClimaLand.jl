using Test

include("classic_stage_d1_phase_q_guards.jl")

function d1_phase_q_replace_budget_audit(audit, field, replacement)
    budgets = audit.budgets
    values = [getproperty(budgets, name) for name in propertynames(budgets)]
    values[findfirst(==(field), propertynames(budgets))] = replacement
    replaced = CLASSIC.CLASSICStageD1BudgetAudit(values...)
    return typeof(audit)(
        audit.stage_c,
        audit.pft_and_bare,
        audit.plant,
        audit.moss,
        replaced,
    )
end

@testset "CLASSIC Stage D1 Phase Q guards complete ownership graph" begin
    FT = Float64
    builders = (
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_q_cache(FT)
            cache.stem_ratio = cache.leaf_ratio
            (; inputs, cache, audit = inputs.audit)
        end,
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_q_cache(FT)
            cache.leaf_ratio = inputs.audit.plant.leaf_carbon_to_nitrogen_ratio
            (; inputs, cache, audit = inputs.audit)
        end,
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_q_cache(FT)
            cache.leaf_ratio = inputs.phase_o.plant.green_leaf
            (; inputs, cache, audit = inputs.audit)
        end,
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_q_cache(FT)
            audit = d1_phase_q_replace_plant_audit(
                inputs.audit,
                :total_nitrogen_uptake,
                inputs.audit.plant.leaf_carbon_to_nitrogen_ratio,
            )
            (; inputs, cache, audit)
        end,
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_q_cache(FT)
            cache.leaf_ratio = inputs.audit.plant.total_nitrogen_uptake
            (; inputs, cache, audit = inputs.audit)
        end,
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_q_cache(FT)
            audit = d1_phase_q_replace_budget_audit(
                inputs.audit,
                :plant_nitrogen_residual,
                inputs.audit.plant.leaf_carbon_to_nitrogen_ratio,
            )
            (; inputs, cache, audit)
        end,
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_q_cache(FT)
            cache.litter_ratio =
                inputs.audit.budgets.ammonium_nitrogen_residual
            (; inputs, cache, audit = inputs.audit)
        end,
    )
    for builder in builders
        built = builder(d1_phase_q_inputs(FT))
        inputs = built.inputs
        cache = built.cache
        audit = built.audit
        state_before = _d1_phase_q_bits(inputs.state)
        plant_before = _d1_phase_q_bits(inputs.phase_o.plant)
        forcing_before = _d1_phase_q_bits(inputs.forcing)
        audit_before = _d1_phase_q_bits(audit)
        @test_throws ArgumentError CLASSIC._update_stage_d1_carbon_nitrogen_ratios!(
            cache,
            audit,
            inputs.state,
            inputs.phase_o,
            inputs.forcing,
            inputs.parameters,
        )
        @test !cache.ratios_ready
        @test _d1_phase_q_bits(inputs.state) == state_before
        @test _d1_phase_q_bits(inputs.phase_o.plant) == plant_before
        @test _d1_phase_q_bits(inputs.forcing) == forcing_before
        @test _d1_phase_q_bits(audit) == audit_before
    end
end

@testset "CLASSIC Stage D1 Phase Q nontrivial Float32 source behavior" begin
    FT = Float32
    inputs = d1_phase_q_inputs(FT)
    cache = CLASSIC._stage_d1_phase_q_cache(FT)
    audit = inputs.audit
    fill!(audit.plant.leaf_carbon_to_nitrogen_ratio, FT(11))
    fill!(audit.plant.stem_carbon_to_nitrogen_ratio, FT(13))
    fill!(audit.plant.whole_plant_carbon_to_nitrogen_ratio, FT(17))
    carbon = inputs.forcing.plant_carbon
    plant = inputs.phase_o.plant
    fill!(carbon.green_leaf, FT(3))
    fill!(carbon.brown_leaf, one(FT))
    fill!(carbon.stem, FT(3))
    fill!(carbon.root, FT(5))
    fill!(plant.green_leaf, FT(2))
    fill!(plant.brown_leaf, FT(2))
    fill!(plant.stem, FT(2))
    fill!(plant.root, FT(5))
    inputs.forcing.environment.leaf_status[1, 2] = Int32(4)
    audit.plant.stem_carbon_to_nitrogen_ratio[1, 8] = -zero(FT)
    CLASSIC._update_stage_d1_carbon_nitrogen_ratios!(
        cache,
        audit,
        inputs.state,
        inputs.phase_o,
        inputs.forcing,
        inputs.parameters,
    )
    @test cache.leaf_ratio[1, 1] === FT(1000)
    @test cache.leaf_ratio[1, 2] === FT(11)
    @test cache.stem_ratio[1, 1] === FT(1500)
    @test cache.stem_ratio[1, 8] === -zero(FT)
    @test signbit(cache.stem_ratio[1, 8])
    @test cache.whole_plant_ratio[1, 1] ===
          FT(1000) * (FT(3) + one(FT) + FT(3) + FT(5)) /
          (FT(2) + FT(2) + FT(2) + FT(5))
end

@testset "CLASSIC Stage D1 Phase Q strict carbon-side thresholds" begin
    FT = Float64
    inputs = d1_phase_q_inputs(FT)
    cache = CLASSIC._stage_d1_phase_q_cache(FT)
    audit = inputs.audit
    threshold = FT(1e-3)
    carbon_at_threshold = threshold / FT(1000)
    fill!(audit.plant.stem_carbon_to_nitrogen_ratio, FT(13))
    fill!(audit.plant.whole_plant_carbon_to_nitrogen_ratio, FT(17))
    fill!(audit.pft_and_bare.litter_carbon_to_nitrogen_ratio, FT(19))
    fill!(audit.pft_and_bare.humus_carbon_to_nitrogen_ratio, FT(23))
    inputs.phase_o.plant.stem[1, 1] = threshold
    inputs.forcing.plant_carbon.stem[1, 2] = carbon_at_threshold
    inputs.phase_o.plant.green_leaf[1, 3] = threshold
    inputs.phase_o.plant.brown_leaf[1, 3] = zero(FT)
    inputs.phase_o.plant.stem[1, 3] = zero(FT)
    inputs.phase_o.plant.root[1, 3] = zero(FT)
    inputs.forcing.plant_carbon.green_leaf[1, 4] = carbon_at_threshold
    inputs.forcing.plant_carbon.brown_leaf[1, 4] = zero(FT)
    inputs.forcing.plant_carbon.stem[1, 4] = zero(FT)
    inputs.forcing.plant_carbon.root[1, 4] = zero(FT)
    inputs.state.soil_nitrogen.organic_litter[1, 5] = FT(2)
    fill!(view(inputs.state.stage_c.shared_pools.litrmass, 1, 5, :), zero(FT))
    inputs.state.stage_c.shared_pools.litrmass[1, 5, 1] = carbon_at_threshold
    inputs.state.soil_nitrogen.organic_soil[1, 6] = FT(2)
    fill!(view(inputs.state.stage_c.shared_pools.soilcmas, 1, 6, :), zero(FT))
    inputs.state.stage_c.shared_pools.soilcmas[1, 6, 1] = carbon_at_threshold
    CLASSIC._update_stage_d1_carbon_nitrogen_ratios!(
        cache,
        audit,
        inputs.state,
        inputs.phase_o,
        inputs.forcing,
        inputs.parameters,
    )
    @test cache.stem_ratio[1, 1:2] == FT[13, 13]
    @test cache.whole_plant_ratio[1, 3:4] == FT[17, 17]
    @test cache.litter_ratio[1, 5] === FT(19)
    @test cache.humus_ratio[1, 6] === FT(23)
end

@testset "CLASSIC Stage D1 Phase Q negative-check precedence" begin
    FT = Float64
    inputs = d1_phase_q_inputs(FT)
    cache = CLASSIC._stage_d1_phase_q_cache(FT)
    audit = inputs.audit
    fill!(inputs.phase_o.plant.green_leaf, zero(FT))
    fill!(inputs.phase_o.plant.stem, zero(FT))
    fill!(inputs.phase_o.plant.root, zero(FT))
    fill!(inputs.forcing.plant_carbon.green_leaf, zero(FT))
    fill!(inputs.forcing.plant_carbon.stem, zero(FT))
    fill!(inputs.forcing.plant_carbon.root, zero(FT))
    fill!(inputs.state.soil_nitrogen.organic_litter, zero(FT))
    fill!(inputs.state.soil_nitrogen.organic_soil, zero(FT))
    audit.plant.leaf_carbon_to_nitrogen_ratio[1, 1] = FT(-1)
    audit.plant.stem_carbon_to_nitrogen_ratio[1, 1] = FT(-2)
    audit.plant.root_carbon_to_nitrogen_ratio[1, 1] = FT(-3)
    audit.pft_and_bare.litter_carbon_to_nitrogen_ratio[1, 1] = FT(-4)
    audit.pft_and_bare.humus_carbon_to_nitrogen_ratio[1, 1] = FT(-5)
    fields_and_messages = (
        (
            audit.plant.leaf_carbon_to_nitrogen_ratio,
            "Phase Q leaf ratio became negative",
        ),
        (
            audit.plant.stem_carbon_to_nitrogen_ratio,
            "Phase Q stem ratio became negative",
        ),
        (
            audit.plant.root_carbon_to_nitrogen_ratio,
            "Phase Q root ratio became negative",
        ),
        (
            audit.pft_and_bare.litter_carbon_to_nitrogen_ratio,
            "Phase Q litter ratio became negative",
        ),
        (
            audit.pft_and_bare.humus_carbon_to_nitrogen_ratio,
            "Phase Q humus ratio became negative",
        ),
    )
    for (values, message) in fields_and_messages
        error = try
            d1_phase_q_hot_path!(cache, inputs)
            nothing
        catch exception
            exception
        end
        @test error isa ArgumentError
        @test error.msg == message
        @test !cache.ratios_ready
        values[1, 1] = one(FT)
    end
end
