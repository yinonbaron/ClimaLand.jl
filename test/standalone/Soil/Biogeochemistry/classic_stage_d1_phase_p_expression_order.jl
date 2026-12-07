using Test

include("classic_stage_d1_environmental_test_helpers.jl")

@testset "CLASSIC Stage D1 Phase P preserves source expression order" begin
    FT = Float64
    audit = d1_environmental_audit(FT, zero(FT))
    category = 3
    audit.pft_and_bare.nitrification_no[1, category] = FT(1.0e16)
    audit.pft_and_bare.denitrification_no[1, category] = one(FT)
    audit.pft_and_bare.nitrification_n2o[1, category] = -FT(1.0e16)
    audit.pft_and_bare.denitrification_n2o[1, category] = -one(FT)
    audit.pft_and_bare.litter_mineralization[1, category] = FT(1.0e16)
    audit.pft_and_bare.humus_mineralization[1, category] = -FT(1.0e16)
    audit.pft_and_bare.ammonium_immobilization[1, category] = -one(FT)
    audit.pft_and_bare.nitrate_immobilization[1, category] = -one(FT)
    audit.plant.potential_ammonium_uptake[1, category] = FT(1.0e16)
    audit.plant.potential_nitrate_uptake[1, category] = -FT(1.0e16)
    audit.plant.actual_ammonium_uptake[1, category] = one(FT)
    audit.plant.actual_nitrate_uptake[1, category] = one(FT)
    audit.plant.leaf_nitrogen_litterfall[1, category] = FT(1.0e16)
    audit.plant.stem_nitrogen_litterfall[1, category] = -FT(1.0e16)
    audit.plant.root_nitrogen_litterfall[1, category] = one(FT)

    bare = CLASSIC.N_CATEGORIES
    audit.pft_and_bare.nitrification_no[1, bare] = FT(1.0e16)
    audit.pft_and_bare.denitrification_no[1, bare] = one(FT)
    audit.pft_and_bare.nitrification_n2o[1, bare] = -FT(1.0e16)
    audit.pft_and_bare.denitrification_n2o[1, bare] = -one(FT)
    audit.pft_and_bare.litter_mineralization[1, bare] = FT(1.0e16)
    audit.pft_and_bare.humus_mineralization[1, bare] = -FT(1.0e16)
    audit.pft_and_bare.ammonium_immobilization[1, bare] = -one(FT)
    audit.pft_and_bare.nitrate_immobilization[1, bare] = -one(FT)

    CLASSIC._derive_stage_d1_phase_p_diagnostics!(
        CLASSIC._stage_d1_phase_p_cache(FT),
        audit,
    )
    @test audit.pft_and_bare.total_no[1, category] === FT(1.0e16)
    @test audit.pft_and_bare.total_n2o[1, category] === -FT(1.0e16)
    @test audit.pft_and_bare.net_mineralization[1, category] === FT(2)
    @test audit.plant.total_nitrogen_uptake[1, category] === FT(2)
    @test audit.plant.total_nitrogen_litterfall[1, category] === one(FT)
    @test audit.pft_and_bare.total_no[1, bare] === FT(1.0e16)
    @test audit.pft_and_bare.total_n2o[1, bare] === -FT(1.0e16)
    @test audit.pft_and_bare.net_mineralization[1, bare] === FT(2)
end
