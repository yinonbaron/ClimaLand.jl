using Test

include("classic_stage_d1_phase_k3.jl")

@testset "CLASSIC Stage D1 Phase K3 publishes final net changes" begin
    FT = Float64
    @test isdefined(CLASSIC, :CLASSICStageD1PostAllocationCache)
    @test isdefined(CLASSIC, :_stage_d1_post_allocation_cache)
    isdefined(CLASSIC, :CLASSICStageD1PostAllocationCache) || return
    isdefined(CLASSIC, :_stage_d1_post_allocation_cache) || return

    symbiotic, fluxes = phase_k3_caches(FT)
    audit = d1_environmental_audit(FT, FT(73))
    cache = CLASSIC._stage_d1_post_allocation_cache(FT)
    result = CLASSIC._apply_stage_d1_plant_allocation!(
        fluxes,
        symbiotic,
        audit,
        phase_k3_parameters(FT),
        phase_k2_forcing(FT),
        cache,
    )
    @test result isa CLASSIC.CLASSICPlantNitrogenState{FT}
    @test cache.allocation_applied_ready
    @test cache.plant === result
    @test all(==(FT(0.6)), cache.leaf_net_change)
    @test all(==(FT(0.3)), cache.stem_net_change)
    @test all(==(FT(0.1)), cache.root_net_change)

    invalid_symbiotic, invalid_fluxes = phase_k3_caches(FT; ready = false)
    cache.allocation_applied_ready = true
    @test_throws ArgumentError CLASSIC._apply_stage_d1_plant_allocation!(
        invalid_fluxes,
        invalid_symbiotic,
        d1_environmental_audit(FT, FT(79)),
        phase_k3_parameters(FT),
        phase_k2_forcing(FT),
        cache,
    )
    @test !cache.allocation_applied_ready
end
