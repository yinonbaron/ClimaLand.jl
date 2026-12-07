using Test

include("classic_stage_d1_phase_p_balance.jl")

const D1_PHASE_P_BALANCE_FIELDS = (
    :green_leaf,
    :green_leaf_nonstructural,
    :green_leaf_structural,
    :brown_leaf,
    :stem,
    :stem_nonstructural,
    :stem_structural,
    :root,
    :root_nonstructural,
    :root_structural,
    :ammonium_uptake,
    :nitrate_uptake,
    :leaf_net_change,
    :stem_net_change,
    :root_net_change,
    :leaf_litterfall,
    :stem_litterfall,
    :root_litterfall,
    :green_to_brown_leaf,
    :volatilization,
    :nitrification,
    :nitrification_no,
    :nitrification_n2o,
    :denitrification,
    :leaching,
    :humification,
    :litter_mineralization,
    :humus_mineralization,
    :ammonium_immobilization,
    :nitrate_immobilization,
    :free_living_bnf,
)

@testset "CLASSIC Stage D1 Phase P2b exact reviewed inventory" begin
    cache = CLASSIC._stage_d1_phase_p_balance_cache(Float64)
    @test fieldnames(typeof(cache))[1:31] == D1_PHASE_P_BALANCE_FIELDS
end

@testset "CLASSIC Stage D1 Phase P2b consumes corrected K3 net change" begin
    FT = Float64
    symbiotic, source_fluxes = phase_k3_caches(FT)
    fill!(source_fluxes.leaf_allocation, zero(FT))
    fill!(source_fluxes.leaf_net_change, FT(-10))
    post_allocation = CLASSIC._stage_d1_post_allocation_cache(FT)
    result = CLASSIC._apply_stage_d1_plant_allocation!(
        source_fluxes,
        symbiotic,
        d1_environmental_audit(FT, FT(81)),
        phase_k3_parameters(FT),
        phase_k2_forcing(FT),
        post_allocation,
    )
    @test post_allocation.allocation_applied_ready
    @test post_allocation.plant === result
    @test all(==(FT(-10)), source_fluxes.leaf_net_change)
    @test all(==(FT(-4)), post_allocation.leaf_net_change)
    @test source_fluxes.leaf_net_change != post_allocation.leaf_net_change

    inputs = d1_phase_p_balance_inputs(FT)
    cache = CLASSIC._stage_d1_phase_p_balance_cache(FT)
    CLASSIC._aggregate_stage_d1_phase_p_balance!(
        cache,
        inputs.grid,
        inputs.uptake,
        post_allocation,
        inputs.plant,
        inputs.audit,
        inputs.forcing,
        inputs.parameters,
    )
    expected = zero(FT)
    cover = inputs.forcing.stage_c.stage_b.fcancmx
    for pft in 1:CLASSIC.N_PFTS
        expected = expected + post_allocation.leaf_net_change[1, pft] * cover[1, pft]
    end
    @test cache.leaf_net_change[1] === expected
    @test cache.leaf_net_change[1] === FT(-2)
    @test cache.leaf_net_change[1] !==
          source_fluxes.leaf_net_change[1, 1] * FT(0.5)
end
