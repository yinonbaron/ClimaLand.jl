using Test

include("classic_stage_d1_phase_q_review_guards.jl")

function d1_phase_r_parameters(::Type{FT}; coefficient = FT(0.01)) where {FT}
    base = d1_environmental_parameters(FT)
    scalar_values = [
        getproperty(base.scalar, field) for
        field in fieldnames(typeof(base.scalar))[3:end]
    ]
    scalar_values[3] = coefficient
    scalar = CLASSIC.CLASSICStageD1ScalarParameters(
        base.scalar.fertilizer_start_day,
        base.scalar.fertilizer_end_day,
        scalar_values...,
    )
    pft_values = [
        copy(getproperty(base.pft, field)) for field in fieldnames(typeof(base.pft))
    ]
    fill!(pft_values[1], FT(10))
    fill!(pft_values[2], FT(20))
    fill!(pft_values[3], FT(40))
    pft = CLASSIC.CLASSICStageD1PFTParameters(pft_values...)
    return CLASSIC.CLASSICStageD1Parameters(
        base.stage_c,
        scalar,
        pft,
        base.moss,
        base.classification,
    )
end

function d1_phase_r_inputs(::Type{FT}) where {FT}
    inputs = d1_phase_q_inputs(FT)
    parameters = d1_phase_r_parameters(FT)
    q = CLASSIC._stage_d1_phase_q_cache(FT)
    fill!(q.leaf_ratio, FT(20))
    fill!(q.stem_ratio, FT(40))
    fill!(q.root_ratio, FT(80))
    q.ratios_ready = true
    return merge(inputs, (; parameters, q))
end

function d1_phase_r_hot_path!(cache, inputs)
    CLASSIC._derive_stage_d1_vcmax_reduction!(
        cache,
        inputs.audit,
        inputs.q,
        inputs.parameters,
    )
    return nothing
end

@testset "CLASSIC Stage D1 Phase R derives Vcmax reduction" begin
    @test isdefined(CLASSIC, :CLASSICStageD1PhaseRCache)
    @test isdefined(CLASSIC, :_stage_d1_phase_r_cache)
    @test isdefined(CLASSIC, :_derive_stage_d1_vcmax_reduction!)
    all(
        name -> isdefined(CLASSIC, name),
        (
            :CLASSICStageD1PhaseRCache,
            :_stage_d1_phase_r_cache,
            :_derive_stage_d1_vcmax_reduction!,
        ),
    ) || return

    FT = Float64
    inputs = d1_phase_r_inputs(FT)
    cache = CLASSIC._stage_d1_phase_r_cache(FT)
    result = @inferred CLASSIC._derive_stage_d1_vcmax_reduction!(
        cache,
        inputs.audit,
        inputs.q,
        inputs.parameters,
    )
    @test result === cache
    @test cache.reduction_ready
    tree_weight_sum = inv(FT(10)) + inv(FT(20)) + inv(FT(40))
    tree_excess =
        (FT(20) - FT(10)) * (inv(FT(10)) / tree_weight_sum) +
        (FT(40) - FT(20)) * (inv(FT(20)) / tree_weight_sum) +
        (FT(80) - FT(40)) * (inv(FT(40)) / tree_weight_sum)
    grass_weight_sum = inv(FT(10)) + inv(FT(40))
    grass_excess =
        (FT(20) - FT(10)) * (inv(FT(10)) / grass_weight_sum) +
        (FT(80) - FT(40)) * (inv(FT(40)) / grass_weight_sum)
    expected_tree = max(zero(FT), min(one(FT), exp(-FT(0.01) * tree_excess)))
    expected_grass =
        max(zero(FT), min(one(FT), exp(-FT(0.01) * grass_excess)))
    @test all(==(expected_tree), cache.vcmax_reduction[:, [1:7; 11:12]])
    @test all(==(expected_grass), cache.vcmax_reduction[:, 8:10])
    @test inputs.audit.plant.vcmax_reduction_coefficient == cache.vcmax_reduction
end

@testset "CLASSIC Stage D1 Phase R readiness and performance" begin
    for FT in (Float32, Float64)
        inputs = d1_phase_r_inputs(FT)
        cache = CLASSIC._stage_d1_phase_r_cache(FT)
        d1_phase_r_hot_path!(cache, inputs)
        @test @allocated(d1_phase_r_hot_path!(cache, inputs)) == 0
        inputs.q.ratios_ready = false
        @test_throws ArgumentError d1_phase_r_hot_path!(cache, inputs)
        @test !cache.reduction_ready
    end
end
