using Test

include("classic_stage_d1_phase_k2.jl")

function phase_k3_parameters(
    ::Type{FT};
    leaf_fraction = FT(1),
    stem_fraction = FT(1),
    root_fraction = FT(1),
) where {FT}
    base = phase_k2_parameters(FT)
    pft_values = [
        copy(getproperty(base.pft, field)) for
        field in fieldnames(typeof(base.pft))
    ]
    fill!(pft_values[15], leaf_fraction)
    fill!(pft_values[16], stem_fraction)
    fill!(pft_values[17], root_fraction)
    pft = CLASSIC.CLASSICStageD1PFTParameters(pft_values...)
    return CLASSIC.CLASSICStageD1Parameters(
        base.stage_c,
        base.scalar,
        pft,
        base.moss,
        base.classification,
    )
end

function phase_k3_caches(::Type{FT}; ready = true) where {FT}
    symbiotic = CLASSIC._stage_d1_allocation_cache(FT)
    fill!(symbiotic.nitrogen_stress, FT(0.2))
    fill!(symbiotic.natural_bnf, FT(0.3))
    fill!(symbiotic.anthropogenic_bnf, FT(0.4))
    symbiotic.symbiotic_bnf_ready = ready
    fluxes = CLASSIC._stage_d1_allocation_flux_cache(FT)
    fill!(fluxes.leaf_allocation, FT(0.6))
    fill!(fluxes.stem_allocation, FT(0.3))
    fill!(fluxes.root_allocation, FT(0.1))
    fill!(fluxes.leaf_net_change, FT(0.6))
    fill!(fluxes.stem_net_change, FT(0.3))
    fill!(fluxes.root_net_change, FT(0.1))
    fluxes.allocation_fluxes_ready = ready
    return symbiotic, fluxes
end

phase_k3_bits(values::Array{Float64}) = copy(reinterpret(UInt64, vec(values)))

@testset "CLASSIC Stage D1 Phase K3 commits plant allocation atomically" begin
    FT = Float64
    @test isdefined(CLASSIC, :_apply_stage_d1_plant_allocation!)
    isdefined(CLASSIC, :_apply_stage_d1_plant_allocation!) || return

    symbiotic, fluxes = phase_k3_caches(FT)
    forcing = phase_k2_forcing(FT)
    audit = d1_environmental_audit(FT, FT(91))
    forcing_before = map(
        field -> phase_k3_bits(getproperty(forcing.plant_nitrogen, field)),
        propertynames(forcing.plant_nitrogen),
    )
    other_audit_before = map(
        field -> phase_k3_bits(getproperty(audit.plant, field)),
        filter(
            field -> field ∉ (
                :natural_bnf,
                :anthropogenic_bnf,
                :nitrogen_stress,
                :leaf_nitrogen_allocation,
                :stem_nitrogen_allocation,
                :root_nitrogen_allocation,
                :stem_nitrogen_resorption,
                :root_nitrogen_resorption,
                :stem_to_leaf_nitrogen_reallocation,
                :root_to_leaf_nitrogen_reallocation,
                :leaf_nonstructural_to_structural_nitrogen,
                :stem_nonstructural_to_structural_nitrogen,
                :root_nonstructural_to_structural_nitrogen,
            ),
            propertynames(audit.plant),
        ),
    )
    result = CLASSIC._apply_stage_d1_plant_allocation!(
        fluxes,
        symbiotic,
        audit,
        phase_k3_parameters(FT),
        forcing,
    )
    @test result isa CLASSIC.CLASSICPlantNitrogenState{FT}
    @test all(==(FT(3.3000000000000003)), result.green_leaf_nonstructural)
    @test all(==(FT(1.3)), result.green_leaf_structural)
    @test all(==(FT(4.6000000000000005)), result.green_leaf)
    @test all(==(FT(3.15)), result.stem_nonstructural)
    @test all(==(FT(1.15)), result.stem_structural)
    @test all(==(FT(4.3)), result.stem)
    @test all(==(FT(3.0500000000000003)), result.root_nonstructural)
    @test all(==(FT(1.05)), result.root_structural)
    @test all(==(FT(4.1000000000000005)), result.root)
    @test phase_k3_bits(result.brown_leaf) ==
          phase_k3_bits(forcing.plant_nitrogen.brown_leaf)
    @test phase_k3_bits(result.moss_biomass) ==
          phase_k3_bits(forcing.plant_nitrogen.moss_biomass)
    @test all(==(FT(0.3)), audit.plant.natural_bnf)
    @test all(==(FT(0.4)), audit.plant.anthropogenic_bnf)
    @test all(==(FT(0.2)), audit.plant.nitrogen_stress)
    @test all(==(FT(0.6)), audit.plant.leaf_nitrogen_allocation)
    @test all(==(FT(0.3)), audit.plant.stem_nitrogen_allocation)
    @test all(==(FT(0.1)), audit.plant.root_nitrogen_allocation)
    @test all(==(FT(0.3)), audit.plant.leaf_nonstructural_to_structural_nitrogen)
    @test all(==(FT(0.15)), audit.plant.stem_nonstructural_to_structural_nitrogen)
    @test all(==(FT(0.05)), audit.plant.root_nonstructural_to_structural_nitrogen)
    @test map(
        field -> phase_k3_bits(getproperty(forcing.plant_nitrogen, field)),
        propertynames(forcing.plant_nitrogen),
    ) == forcing_before
    @test map(
        field -> phase_k3_bits(getproperty(audit.plant, field)),
        filter(
            field -> field ∉ (
                :natural_bnf,
                :anthropogenic_bnf,
                :nitrogen_stress,
                :leaf_nitrogen_allocation,
                :stem_nitrogen_allocation,
                :root_nitrogen_allocation,
                :stem_nitrogen_resorption,
                :root_nitrogen_resorption,
                :stem_to_leaf_nitrogen_reallocation,
                :root_to_leaf_nitrogen_reallocation,
                :leaf_nonstructural_to_structural_nitrogen,
                :stem_nonstructural_to_structural_nitrogen,
                :root_nonstructural_to_structural_nitrogen,
            ),
            propertynames(audit.plant),
        ),
    ) == other_audit_before

    clamp_symbiotic, clamp_fluxes = phase_k3_caches(FT)
    fill!(clamp_fluxes.leaf_allocation, zero(FT))
    fill!(clamp_fluxes.leaf_net_change, FT(-10))
    clamp_audit = d1_environmental_audit(FT, FT(81))
    clamped = CLASSIC._apply_stage_d1_plant_allocation!(
        clamp_fluxes,
        clamp_symbiotic,
        clamp_audit,
        phase_k3_parameters(FT),
        forcing,
    )
    @test all(value -> iszero(value) && !signbit(value), clamped.green_leaf)
    @test all(value -> iszero(value) && !signbit(value), clamped.green_leaf_nonstructural)
    @test all(value -> iszero(value) && !signbit(value), clamped.green_leaf_structural)

    for (bad_symbiotic, bad_fluxes, bad_parameters) in (
        (
            phase_k3_caches(FT; ready = false)...,
            phase_k3_parameters(FT),
        ),
        (
            phase_k3_caches(FT)...,
            phase_k3_parameters(FT; leaf_fraction = FT(NaN)),
        ),
    )
        bad_audit = d1_environmental_audit(FT, FT(71))
        audit_before = map(
            field -> phase_k3_bits(getproperty(bad_audit.plant, field)),
            propertynames(bad_audit.plant),
        )
        forcing_snapshot = map(
            field -> phase_k3_bits(getproperty(forcing.plant_nitrogen, field)),
            propertynames(forcing.plant_nitrogen),
        )
        @test_throws ArgumentError CLASSIC._apply_stage_d1_plant_allocation!(
            bad_fluxes,
            bad_symbiotic,
            bad_audit,
            bad_parameters,
            forcing,
        )
        @test map(
            field -> phase_k3_bits(getproperty(bad_audit.plant, field)),
            propertynames(bad_audit.plant),
        ) == audit_before
        @test map(
            field -> phase_k3_bits(getproperty(forcing.plant_nitrogen, field)),
            propertynames(forcing.plant_nitrogen),
        ) == forcing_snapshot
    end
end
