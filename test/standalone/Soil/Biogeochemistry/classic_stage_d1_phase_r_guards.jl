using Test

include("classic_stage_d1_phase_r.jl")

function d1_phase_r_assert_atomic(inputs, cache; audit = inputs.audit)
    cache_before = _d1_phase_q_bits(cache.vcmax_reduction)
    audit_before = _d1_phase_q_bits(audit)
    ratios_before = _d1_phase_q_bits(inputs.q)
    parameters_before = _d1_phase_q_bits(inputs.parameters)
    @test_throws ArgumentError CLASSIC._derive_stage_d1_vcmax_reduction!(
        cache,
        audit,
        inputs.q,
        inputs.parameters,
    )
    @test !cache.reduction_ready
    @test _d1_phase_q_bits(cache.vcmax_reduction) == cache_before
    @test _d1_phase_q_bits(audit) == audit_before
    @test _d1_phase_q_bits(inputs.q) == ratios_before
    @test isequal(_d1_phase_q_bits(inputs.parameters), parameters_before)
    return nothing
end

@testset "CLASSIC Stage D1 Phase R exact gates, mapping, and clamp" begin
    FT = Float64
    inputs = d1_phase_r_inputs(FT)
    cache = CLASSIC._stage_d1_phase_r_cache(FT)
    q = inputs.q
    maxima = inputs.parameters.pft
    fill!(q.leaf_ratio, zero(FT))
    fill!(q.stem_ratio, zero(FT))
    fill!(q.root_ratio, zero(FT))
    q.leaf_ratio[1, 1] = FT(10)
    q.leaf_ratio[1, 2] = FT(2000)
    q.leaf_ratio[1, 3] = FT(2001)
    q.leaf_ratio[1, 4] = FT(1999)
    q.stem_ratio[1, 5] = FT(20)
    q.stem_ratio[1, 6] = FT(2000)
    q.stem_ratio[1, 7] = FT(1999)
    q.stem_ratio[1, 8] = FT(1999)
    q.root_ratio[1, 8] = FT(40)
    q.root_ratio[1, 9] = FT(2000)
    q.root_ratio[1, 10] = FT(1999)
    CLASSIC._derive_stage_d1_vcmax_reduction!(
        cache,
        inputs.audit,
        q,
        inputs.parameters,
    )
    @test cache.vcmax_reduction[1, 1:3] == ones(FT, 3)
    @test cache.vcmax_reduction[1, 4] < one(FT)
    @test cache.vcmax_reduction[1, 5:6] == ones(FT, 2)
    @test cache.vcmax_reduction[1, 7] < one(FT)
    @test cache.vcmax_reduction[1, 8:9] == ones(FT, 2)
    @test cache.vcmax_reduction[1, 10] < one(FT)

    fill!(maxima.maximum_leaf_carbon_to_nitrogen_ratio, FT(10))
    fill!(maxima.maximum_stem_carbon_to_nitrogen_ratio, FT(20))
    fill!(maxima.maximum_root_carbon_to_nitrogen_ratio, FT(40))
    maxima.maximum_leaf_carbon_to_nitrogen_ratio[15] = FT(8)
    maxima.maximum_stem_carbon_to_nitrogen_ratio[15] = FT(16)
    maxima.maximum_root_carbon_to_nitrogen_ratio[15] = FT(32)
    maxima.maximum_leaf_carbon_to_nitrogen_ratio[14] = FT(5)
    maxima.maximum_stem_carbon_to_nitrogen_ratio[14] = FT(2)
    maxima.maximum_root_carbon_to_nitrogen_ratio[14] = FT(10)
    inputs.parameters.stage_c.stage_b.sort[1] = Int32(15)
    inputs.parameters.stage_c.stage_b.sort[8] = Int32(14)
    fill!(q.leaf_ratio, zero(FT))
    fill!(q.stem_ratio, zero(FT))
    fill!(q.root_ratio, zero(FT))
    q.leaf_ratio[1, 1] = FT(16)
    q.stem_ratio[1, 1] = FT(32)
    q.root_ratio[1, 1] = FT(64)
    q.leaf_ratio[1, 8] = FT(10)
    q.stem_ratio[1, 8] = FT(1999)
    q.root_ratio[1, 8] = FT(20)
    CLASSIC._derive_stage_d1_vcmax_reduction!(
        cache,
        inputs.audit,
        q,
        inputs.parameters,
    )
    tree_sum = inv(FT(8)) + inv(FT(16)) + inv(FT(32))
    tree_excess =
        (FT(16) - FT(8)) * (inv(FT(8)) / tree_sum) +
        (FT(32) - FT(16)) * (inv(FT(16)) / tree_sum) +
        (FT(64) - FT(32)) * (inv(FT(32)) / tree_sum)
    grass_sum = inv(FT(5)) + inv(FT(10))
    grass_excess =
        (FT(10) - FT(5)) * (inv(FT(5)) / grass_sum) +
        (FT(20) - FT(10)) * (inv(FT(10)) / grass_sum)
    coefficient = inputs.parameters.scalar.vcmax_reduction_coefficient
    @test cache.vcmax_reduction[1, 1] ===
          max(zero(FT), min(one(FT), exp(-coefficient * tree_excess)))
    @test cache.vcmax_reduction[1, 8] ===
          max(zero(FT), min(one(FT), exp(-coefficient * grass_excess)))

    low_inputs = d1_phase_r_inputs(FT)
    fill!(low_inputs.q.leaf_ratio, FT(1999))
    low_parameters = d1_phase_r_parameters(FT; coefficient = FT(1000))
    low_cache = CLASSIC._stage_d1_phase_r_cache(FT)
    CLASSIC._derive_stage_d1_vcmax_reduction!(
        low_cache,
        low_inputs.audit,
        low_inputs.q,
        low_parameters,
    )
    @test low_cache.vcmax_reduction[1, 1] === zero(FT)
    high_parameters = d1_phase_r_parameters(FT; coefficient = -one(FT))
    CLASSIC._derive_stage_d1_vcmax_reduction!(
        low_cache,
        low_inputs.audit,
        low_inputs.q,
        high_parameters,
    )
    @test all(==(one(FT)), low_cache.vcmax_reduction)

    fill!(low_inputs.q.leaf_ratio, zero(FT))
    fill!(low_inputs.q.stem_ratio, zero(FT))
    fill!(low_inputs.q.root_ratio, zero(FT))
    CLASSIC._derive_stage_d1_vcmax_reduction!(
        low_cache,
        low_inputs.audit,
        low_inputs.q,
        low_parameters,
    )
    @test all(==(one(FT)), low_cache.vcmax_reduction)
end

@testset "CLASSIC Stage D1 Phase R fails closed" begin
    FT = Float64
    mutators = (
        inputs -> (inputs.q.ratios_ready = false),
        inputs -> (inputs.q.leaf_ratio[1, 12] = FT(NaN)),
        inputs ->
            (inputs.parameters.pft.maximum_leaf_carbon_to_nitrogen_ratio[12] =
                FT(NaN)),
        inputs ->
            (inputs.parameters.stage_c.stage_b.sort[12] = Int32(0)),
        inputs ->
            (inputs.parameters.classification.pft_kind_code[12] = Int32(1)),
        inputs -> begin
            inputs.parameters.pft.maximum_leaf_carbon_to_nitrogen_ratio[12] =
                zero(FT)
            inputs.q.leaf_ratio[1, 12] = one(FT)
        end,
    )
    for mutate in mutators
        inputs = d1_phase_r_inputs(FT)
        cache = CLASSIC._stage_d1_phase_r_cache(FT)
        fill!(cache.vcmax_reduction, FT(47))
        fill!(inputs.audit.plant.vcmax_reduction_coefficient, FT(53))
        cache.reduction_ready = true
        mutate(inputs)
        d1_phase_r_assert_atomic(inputs, cache)
    end

    moss_inputs = d1_phase_r_inputs(FT)
    moss_parameters = d1_phase_q_moss_parameters(moss_inputs.parameters)
    moss_inputs = merge(moss_inputs, (; parameters = moss_parameters))
    moss_cache = CLASSIC._stage_d1_phase_r_cache(FT)
    fill!(moss_cache.vcmax_reduction, FT(47))
    fill!(moss_inputs.audit.plant.vcmax_reduction_coefficient, FT(53))
    moss_cache.reduction_ready = true
    d1_phase_r_assert_atomic(moss_inputs, moss_cache)

    coefficient_inputs = d1_phase_r_inputs(FT)
    coefficient_inputs = merge(
        coefficient_inputs,
        (; parameters = d1_phase_r_parameters(FT; coefficient = FT(NaN))),
    )
    coefficient_cache = CLASSIC._stage_d1_phase_r_cache(FT)
    fill!(coefficient_cache.vcmax_reduction, FT(47))
    fill!(coefficient_inputs.audit.plant.vcmax_reduction_coefficient, FT(53))
    coefficient_cache.reduction_ready = true
    d1_phase_r_assert_atomic(coefficient_inputs, coefficient_cache)
end

@testset "CLASSIC Stage D1 Phase R rejects every writable alias" begin
    FT = Float64
    builders = (
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_r_cache(FT)
            cache.vcmax_reduction =
                inputs.audit.plant.vcmax_reduction_coefficient
            (; inputs, cache, audit = inputs.audit)
        end,
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_r_cache(FT)
            cache.vcmax_reduction = inputs.q.leaf_ratio
            (; inputs, cache, audit = inputs.audit)
        end,
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_r_cache(FT)
            audit = d1_phase_q_replace_plant_audit(
                inputs.audit,
                :vcmax_reduction_coefficient,
                inputs.q.root_ratio,
            )
            (; inputs, cache, audit)
        end,
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_r_cache(FT)
            destination = inputs.audit.plant.vcmax_reduction_coefficient
            audit = d1_phase_q_replace_plant_audit(
                inputs.audit,
                :total_nitrogen_uptake,
                destination,
            )
            (; inputs, cache, audit)
        end,
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_r_cache(FT)
            cache.vcmax_reduction = inputs.audit.plant.total_nitrogen_uptake
            (; inputs, cache, audit = inputs.audit)
        end,
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_r_cache(FT)
            destination = inputs.audit.plant.vcmax_reduction_coefficient
            audit = d1_phase_q_replace_budget_audit(
                inputs.audit,
                :plant_nitrogen_residual,
                destination,
            )
            (; inputs, cache, audit)
        end,
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_r_cache(FT)
            cache.vcmax_reduction =
                inputs.audit.budgets.plant_nitrogen_residual
            (; inputs, cache, audit = inputs.audit)
        end,
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_r_cache(FT)
            audit = d1_phase_q_replace_plant_audit(
                inputs.audit,
                :vcmax_reduction_coefficient,
                inputs.q.whole_plant_ratio,
            )
            (; inputs, cache, audit)
        end,
        inputs -> begin
            cache = CLASSIC._stage_d1_phase_r_cache(FT)
            cache.vcmax_reduction = inputs.q.litter_ratio
            (; inputs, cache, audit = inputs.audit)
        end,
    )
    for builder in builders
        built = builder(d1_phase_r_inputs(FT))
        fill!(built.cache.vcmax_reduction, FT(47))
        built.cache.reduction_ready = true
        d1_phase_r_assert_atomic(
            built.inputs,
            built.cache;
            audit = built.audit,
        )
    end
end
@testset "CLASSIC Stage D1 Phase R exact analytical dual precision" begin
    for FT in (Float32, Float64)
        inputs = d1_phase_r_inputs(FT)
        cache = CLASSIC._stage_d1_phase_r_cache(FT)
        CLASSIC._derive_stage_d1_vcmax_reduction!(
            cache,
            inputs.audit,
            inputs.q,
            inputs.parameters,
        )
        tree_weight_sum = inv(FT(10)) + inv(FT(20)) + inv(FT(40))
        tree_excess =
            (FT(20) - FT(10)) * (inv(FT(10)) / tree_weight_sum) +
            (FT(40) - FT(20)) * (inv(FT(20)) / tree_weight_sum) +
            (FT(80) - FT(40)) * (inv(FT(40)) / tree_weight_sum)
        grass_weight_sum = inv(FT(10)) + inv(FT(40))
        grass_excess =
            (FT(20) - FT(10)) * (inv(FT(10)) / grass_weight_sum) +
            (FT(80) - FT(40)) * (inv(FT(40)) / grass_weight_sum)
        coefficient = inputs.parameters.scalar.vcmax_reduction_coefficient
        expected_tree =
            max(zero(FT), min(one(FT), exp(-coefficient * tree_excess)))
        expected_grass =
            max(zero(FT), min(one(FT), exp(-coefficient * grass_excess)))
        @test cache.vcmax_reduction[1, 1] === expected_tree
        @test cache.vcmax_reduction[1, 8] === expected_grass
    end
end


@testset "CLASSIC Stage D1 Phase R precision and cache contract" begin
    @test fieldnames(CLASSIC.CLASSICStageD1PhaseRCache{Float64}) ==
          (:vcmax_reduction, :candidates, :reduction_ready)
    for FT in (Float32, Float64)
        inputs = d1_phase_r_inputs(FT)
        cache = CLASSIC._stage_d1_phase_r_cache(FT)
        q_before = _d1_phase_q_bits(inputs.q)
        parameters_before = _d1_phase_q_bits(inputs.parameters)
        stage_c_before = _d1_phase_q_bits(inputs.audit.stage_c)
        category_before = _d1_phase_q_bits(inputs.audit.pft_and_bare)
        moss_before = _d1_phase_q_bits(inputs.audit.moss)
        budgets_before = _d1_phase_q_bits(inputs.audit.budgets)
        plant_before = Dict(
            field => _d1_phase_q_bits(getproperty(inputs.audit.plant, field)) for
            field in propertynames(inputs.audit.plant) if
            field !== :vcmax_reduction_coefficient
        )
        d1_phase_r_hot_path!(cache, inputs)
        @test cache.vcmax_reduction[1, 1] < one(FT)
        @test cache.vcmax_reduction[1, 8] < one(FT)
        @test _d1_phase_q_bits(inputs.q) == q_before
        @test _d1_phase_q_bits(inputs.parameters) == parameters_before
        @test _d1_phase_q_bits(inputs.audit.stage_c) == stage_c_before
        @test _d1_phase_q_bits(inputs.audit.pft_and_bare) == category_before
        @test _d1_phase_q_bits(inputs.audit.moss) == moss_before
        @test _d1_phase_q_bits(inputs.audit.budgets) == budgets_before
        for field in propertynames(inputs.audit.plant)
            if field !== :vcmax_reduction_coefficient
                @test _d1_phase_q_bits(getproperty(inputs.audit.plant, field)) ==
                      plant_before[field]
            end
        end
    end
end
