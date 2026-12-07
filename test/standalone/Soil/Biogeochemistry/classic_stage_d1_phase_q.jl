using Test

include("classic_stage_d1_phase_o_readiness.jl")

function d1_phase_q_inputs(::Type{FT}) where {FT}
    state = d1_environmental_state(FT)
    audit = d1_environmental_audit(FT, FT(50))
    forcing = d1_environmental_forcing(FT)
    parameters = d1_environmental_parameters(FT)
    plant = CLASSIC.CLASSICPlantNitrogenState(
        ntuple(_ -> fill(FT(2), 1, CLASSIC.N_PFTS), 10)...,
        zeros(FT, 1),
    )
    phase_o = CLASSIC._stage_d1_phase_o_cache(FT)
    CLASSIC._finalize_stage_d1_phase_o!(
        phase_o,
        state,
        audit,
        plant,
        parameters,
    )
    return (; state, audit, forcing, parameters, phase_o)
end

function d1_phase_q_hot_path!(cache, inputs)
    CLASSIC._update_stage_d1_carbon_nitrogen_ratios!(
        cache,
        inputs.audit,
        inputs.state,
        inputs.phase_o,
        inputs.forcing,
        inputs.parameters,
    )
    return nothing
end

@testset "CLASSIC Stage D1 Phase Q updates source ratios" begin
    @test isdefined(CLASSIC, :CLASSICStageD1PhaseQCache)
    @test isdefined(CLASSIC, :_stage_d1_phase_q_cache)
    @test isdefined(CLASSIC, :_update_stage_d1_carbon_nitrogen_ratios!)
    all(
        name -> isdefined(CLASSIC, name),
        (
            :CLASSICStageD1PhaseQCache,
            :_stage_d1_phase_q_cache,
            :_update_stage_d1_carbon_nitrogen_ratios!,
        ),
    ) || return

    FT = Float64
    inputs = d1_phase_q_inputs(FT)
    carbon = inputs.forcing.plant_carbon
    nitrogen = inputs.phase_o.plant
    fill!(carbon.green_leaf, FT(2))
    fill!(carbon.brown_leaf, FT(1))
    fill!(carbon.stem, FT(3))
    fill!(carbon.root, FT(4))
    fill!(nitrogen.green_leaf, FT(2))
    fill!(nitrogen.brown_leaf, FT(1))
    fill!(nitrogen.stem, FT(3))
    fill!(nitrogen.root, FT(4))
    for category in 1:CLASSIC.N_CATEGORIES
        inputs.state.soil_nitrogen.organic_litter[1, category] = FT(2)
        inputs.state.soil_nitrogen.organic_soil[1, category] = FT(4)
        inputs.state.stage_c.shared_pools.litrmass[1, category, 1] = FT(1)
        inputs.state.stage_c.shared_pools.soilcmas[1, category, 1] = FT(2)
    end
    cache = CLASSIC._stage_d1_phase_q_cache(FT)
    result = @inferred CLASSIC._update_stage_d1_carbon_nitrogen_ratios!(
        cache,
        inputs.audit,
        inputs.state,
        inputs.phase_o,
        inputs.forcing,
        inputs.parameters,
    )
    @test result === cache
    @test cache.ratios_ready
    @test all(==(FT(1000)), cache.leaf_ratio)
    @test all(==(FT(1000)), cache.root_ratio)
    @test all(==(FT(1000)), cache.whole_plant_ratio)
    @test all(==(FT(500)), cache.litter_ratio)
    @test all(==(FT(500)), cache.humus_ratio)
    @test all(==(FT(1000)), cache.stem_ratio[:, [1:7; 11:12]])
    @test all(==(FT(50)), cache.stem_ratio[:, 8:10])
    @test inputs.audit.plant.leaf_carbon_to_nitrogen_ratio == cache.leaf_ratio
    @test inputs.audit.pft_and_bare.humus_carbon_to_nitrogen_ratio ==
          cache.humus_ratio
end

@testset "CLASSIC Stage D1 Phase Q gates and readiness" begin
    for FT in (Float32, Float64)
        inputs = d1_phase_q_inputs(FT)
        cache = CLASSIC._stage_d1_phase_q_cache(FT)
        d1_phase_q_hot_path!(cache, inputs)
        @test @allocated(d1_phase_q_hot_path!(cache, inputs)) == 0
        inputs.phase_o.finalization_ready = false
        @test_throws ArgumentError d1_phase_q_hot_path!(cache, inputs)
        @test !cache.ratios_ready
    end

    inputs = d1_phase_q_inputs(Float64)
    cache = CLASSIC._stage_d1_phase_q_cache(Float64)
    fill!(inputs.audit.plant.leaf_carbon_to_nitrogen_ratio, 7.0)
    inputs.forcing.environment.leaf_status[1, 1] = Int32(4)
    inputs.phase_o.plant.green_leaf[1, 2] = 1e-3
    inputs.forcing.plant_carbon.green_leaf[1, 3] = 1e-6
    CLASSIC._update_stage_d1_carbon_nitrogen_ratios!(
        cache,
        inputs.audit,
        inputs.state,
        inputs.phase_o,
        inputs.forcing,
        inputs.parameters,
    )
    @test cache.leaf_ratio[1, 1:3] == [7.0, 7.0, 7.0]
end
