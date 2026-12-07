using Test

include("classic_stage_d1_phase_q.jl")

_d1_phase_q_bits(value::AbstractArray{<:AbstractFloat}) = map(bitstring, value)
_d1_phase_q_bits(value::AbstractArray) = copy(value)
_d1_phase_q_bits(value::Number) = value
_d1_phase_q_bits(value) =
    map(field -> _d1_phase_q_bits(getproperty(value, field)), propertynames(value))

function d1_phase_q_replace_plant_audit(audit, field, replacement)
    plant = audit.plant
    values = [getproperty(plant, name) for name in propertynames(plant)]
    values[findfirst(==(field), propertynames(plant))] = replacement
    replaced = CLASSIC.CLASSICStageD1PlantAudit(values...)
    return typeof(audit)(
        audit.stage_c,
        audit.pft_and_bare,
        replaced,
        audit.moss,
        audit.budgets,
    )
end

function d1_phase_q_replace_category_audit(audit, field, replacement)
    category = audit.pft_and_bare
    values = [getproperty(category, name) for name in propertynames(category)]
    values[findfirst(==(field), propertynames(category))] = replacement
    replaced = CLASSIC.CLASSICStageD1PFTAndBareAudit(values...)
    return typeof(audit)(
        audit.stage_c,
        replaced,
        audit.plant,
        audit.moss,
        audit.budgets,
    )
end

function d1_phase_q_moss_parameters(parameters)
    stage_c = parameters.stage_c
    moss_stage_c = CLASSIC.CLASSICStageCParameters(
        stage_c.stage_b,
        stage_c.peat_base_soil_rate,
        stage_c.moss_litter_rate,
        stage_c.moss_soil_rate,
        stage_c.moss_humification,
        stage_c.moss_mortality,
        stage_c.minimum_decomposition_temperature,
        stage_c.static_peat_depth,
        Int32[1],
        Int32[1],
    )
    return CLASSIC.CLASSICStageD1Parameters(
        moss_stage_c,
        parameters.scalar,
        parameters.pft,
        parameters.moss,
        parameters.classification,
    )
end

@testset "CLASSIC Stage D1 Phase Q exact source gates" begin
    FT = Float64
    inputs = d1_phase_q_inputs(FT)
    cache = CLASSIC._stage_d1_phase_q_cache(FT)
    audit = inputs.audit
    fill!(audit.plant.leaf_carbon_to_nitrogen_ratio, FT(11))
    fill!(audit.plant.stem_carbon_to_nitrogen_ratio, FT(13))
    fill!(audit.plant.root_carbon_to_nitrogen_ratio, FT(17))
    fill!(audit.plant.whole_plant_carbon_to_nitrogen_ratio, FT(19))
    fill!(audit.pft_and_bare.litter_carbon_to_nitrogen_ratio, FT(23))
    fill!(audit.pft_and_bare.humus_carbon_to_nitrogen_ratio, FT(29))

    threshold = FT(1e-3)
    scale = FT(1000)
    inputs.phase_o.plant.green_leaf[1, 1] = threshold
    inputs.forcing.plant_carbon.green_leaf[1, 2] = threshold / scale
    @test scale * inputs.forcing.plant_carbon.green_leaf[1, 2] === threshold
    inputs.forcing.environment.leaf_status[1, 3] = Int32(4)
    inputs.phase_o.plant.root[1, 4] = threshold
    inputs.forcing.plant_carbon.root[1, 5] = threshold / scale
    inputs.phase_o.plant.stem[1, 8] = FT(2)
    inputs.forcing.plant_carbon.stem[1, 8] = FT(7)
    inputs.state.soil_nitrogen.organic_litter[1, 6] = threshold
    inputs.state.soil_nitrogen.organic_soil[1, 7] = threshold
    inputs.state.soil_nitrogen.organic_litter[1, 13] = zero(FT)
    audit.pft_and_bare.litter_carbon_to_nitrogen_ratio[1, 13] = FT(-31)
    inputs.phase_o.plant.green_leaf[1, 9] = zero(FT)
    inputs.phase_o.plant.brown_leaf[1, 9] = zero(FT)
    inputs.phase_o.plant.stem[1, 9] = zero(FT)
    inputs.phase_o.plant.root[1, 9] = zero(FT)
    audit.plant.whole_plant_carbon_to_nitrogen_ratio[1, 9] = FT(-37)
    audit.plant.stem_carbon_to_nitrogen_ratio[1, 10] = -zero(FT)

    CLASSIC._update_stage_d1_carbon_nitrogen_ratios!(
        cache,
        audit,
        inputs.state,
        inputs.phase_o,
        inputs.forcing,
        inputs.parameters,
    )
    @test cache.leaf_ratio[1, 1:3] == FT[11, 11, 11]
    @test cache.root_ratio[1, 4:5] == FT[17, 17]
    @test cache.stem_ratio[1, 8] === FT(13)
    @test cache.litter_ratio[1, 6] === FT(23)
    @test cache.humus_ratio[1, 7] === FT(29)
    @test cache.litter_ratio[1, 13] === FT(-31)
    @test cache.whole_plant_ratio[1, 9] === FT(-37)
    @test cache.stem_ratio[1, 10] === -zero(FT)
    @test signbit(cache.stem_ratio[1, 10])
end

@testset "CLASSIC Stage D1 Phase Q layer and expression order" begin
    FT = Float64
    inputs = d1_phase_q_inputs(FT)
    cache = CLASSIC._stage_d1_phase_q_cache(FT)
    carbon = inputs.state.stage_c.shared_pools.litrmass
    fill!(carbon, zero(FT))
    carbon[1, 1, 1:3] .= FT[1e16, -1e16, 1]
    inputs.state.soil_nitrogen.organic_litter[1, 1] = one(FT)
    CLASSIC._update_stage_d1_carbon_nitrogen_ratios!(
        cache,
        inputs.audit,
        inputs.state,
        inputs.phase_o,
        inputs.forcing,
        inputs.parameters,
    )
    @test cache.litter_ratio[1, 1] === FT(1000)
end

@testset "CLASSIC Stage D1 Phase Q aliases fail closed" begin
    FT = Float64
    for audit_builder in (
        inputs -> d1_phase_q_replace_plant_audit(
            inputs.audit,
            :stem_carbon_to_nitrogen_ratio,
            inputs.audit.plant.leaf_carbon_to_nitrogen_ratio,
        ),
        inputs -> d1_phase_q_replace_plant_audit(
            inputs.audit,
            :leaf_carbon_to_nitrogen_ratio,
            inputs.phase_o.plant.root,
        ),
        inputs -> d1_phase_q_replace_plant_audit(
            inputs.audit,
            :leaf_carbon_to_nitrogen_ratio,
            inputs.forcing.plant_carbon.stem,
        ),
        inputs -> d1_phase_q_replace_category_audit(
            inputs.audit,
            :litter_carbon_to_nitrogen_ratio,
            inputs.state.soil_nitrogen.organic_soil,
        ),
    )
        inputs = d1_phase_q_inputs(FT)
        audit = audit_builder(inputs)
        cache = CLASSIC._stage_d1_phase_q_cache(FT)
        cache_before = map(index -> _d1_phase_q_bits(getfield(cache, index)), 1:6)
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
        @test cache_before == map(index -> _d1_phase_q_bits(getfield(cache, index)), 1:6)
        @test audit_before == _d1_phase_q_bits(audit)
    end
end

@testset "CLASSIC Stage D1 Phase Q candidate and contract guards" begin
    FT = Float64
    for mutate! in (
        inputs -> begin
            inputs.phase_o.plant.brown_leaf[1, 1] = FT(-2)
            inputs.forcing.plant_carbon.green_leaf[1, 1] = one(FT)
        end,
        inputs -> (inputs.audit.plant.leaf_carbon_to_nitrogen_ratio[1, 1] = FT(-1)),
        inputs -> (inputs.parameters.classification.pft_kind_code[1] = Int32(2)),
    )
        inputs = d1_phase_q_inputs(FT)
        cache = CLASSIC._stage_d1_phase_q_cache(FT)
        fill!(cache.leaf_ratio, FT(101))
        cache_before = map(index -> _d1_phase_q_bits(getfield(cache, index)), 1:6)
        mutate!(inputs)
        audit_before = _d1_phase_q_bits(inputs.audit)
        @test_throws ArgumentError d1_phase_q_hot_path!(cache, inputs)
        @test !cache.ratios_ready
        @test cache_before == map(index -> _d1_phase_q_bits(getfield(cache, index)), 1:6)
        @test audit_before == _d1_phase_q_bits(inputs.audit)
    end

    inputs = d1_phase_q_inputs(FT)
    cache = CLASSIC._stage_d1_phase_q_cache(FT)
    moss_parameters = d1_phase_q_moss_parameters(inputs.parameters)
    @test_throws ArgumentError CLASSIC._update_stage_d1_carbon_nitrogen_ratios!(
        cache,
        inputs.audit,
        inputs.state,
        inputs.phase_o,
        inputs.forcing,
        moss_parameters,
    )
    @test !cache.ratios_ready
end
