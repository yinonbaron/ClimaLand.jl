using Test

include("classic_stage_d1_environmental_test_helpers.jl")

function d1_phase_n_checkpoint(::Type{FT}, marker) where {FT}
    soil = CLASSIC.CLASSICSoilNitrogenState(
        ntuple(_ -> fill(marker, 1, CLASSIC.N_CATEGORIES), 4)...,
        fill(marker, 1),
        fill(marker, 1),
    )
    return CLASSIC.CLASSICStageD1OrganicTransformationCheckpoint(soil)
end

@testset "CLASSIC Stage D1 Phase N mineralizes and immobilizes atomically" begin
    FT = Float64
    @test isdefined(CLASSIC, :_stage_d1_mineralization_cache)
    @test isdefined(CLASSIC, :_apply_stage_d1_mineralization_immobilization!)
    isdefined(CLASSIC, :_stage_d1_mineralization_cache) || return
    isdefined(CLASSIC, :_apply_stage_d1_mineralization_immobilization!) ||
        return

    state = d1_environmental_state(FT)
    fill!(state.soil_nitrogen.organic_litter, FT(1))
    fill!(state.soil_nitrogen.organic_soil, FT(2))
    fill!(state.soil_nitrogen.ammonium, FT(4))
    fill!(state.soil_nitrogen.nitrate, FT(6))
    fill!(state.stage_c.shared_pools.litrmass, zero(FT))
    fill!(state.stage_c.shared_pools.soilcmas, zero(FT))
    state.stage_c.shared_pools.litrmass[:, :, 1] .= FT(0.002)
    state.stage_c.shared_pools.soilcmas[:, :, 1] .= FT(0.003)
    audit = d1_environmental_audit(FT, FT(91))
    fill!(audit.stage_c.shared.ltresveg, zero(FT))
    fill!(audit.stage_c.shared.scresveg, zero(FT))
    parameters = d1_environmental_parameters(FT)
    rate_to_step = parameters.stage_c.stage_b.rate_to_step
    deltat = parameters.stage_c.stage_b.deltat
    audit.stage_c.shared.ltresveg[:, :, 1] .= FT(0.0002) * rate_to_step / deltat
    audit.stage_c.shared.scresveg[:, :, 1] .= FT(0.0003) * rate_to_step / deltat
    checkpoint = d1_phase_n_checkpoint(FT, FT(81))
    cache = CLASSIC._stage_d1_mineralization_cache(FT)

    litter_step =
        audit.stage_c.shared.ltresveg[1, 1, 1] * (deltat / rate_to_step)
    humus_step =
        audit.stage_c.shared.scresveg[1, 1, 1] * (deltat / rate_to_step)
    litter_mineralization = litter_step / (FT(0.002) / FT(1))
    humus_mineralization = humus_step / (FT(0.003) / FT(2))
    ammonium_immobilization = FT(0.4)
    nitrate_immobilization = FT(0.6)
    net_before = d1_environmental_bits(audit.pft_and_bare.net_mineralization)
    moss_before = (
        d1_environmental_bits(state.soil_nitrogen.moss_litter),
        d1_environmental_bits(state.soil_nitrogen.upland_moss_soil),
    )

    @test CLASSIC._apply_stage_d1_mineralization_immobilization!(
        cache,
        state,
        audit,
        checkpoint,
        parameters,
    ) === nothing
    @test all(
        ==(litter_mineralization),
        audit.pft_and_bare.litter_mineralization,
    )
    @test all(==(humus_mineralization), audit.pft_and_bare.humus_mineralization)
    @test all(
        ==(ammonium_immobilization),
        audit.pft_and_bare.ammonium_immobilization,
    )
    @test all(
        ==(nitrate_immobilization),
        audit.pft_and_bare.nitrate_immobilization,
    )
    @test all(
        ==(
            FT(4) + litter_mineralization + humus_mineralization -
            ammonium_immobilization,
        ),
        state.soil_nitrogen.ammonium,
    )
    @test all(==(FT(6) - nitrate_immobilization), state.soil_nitrogen.nitrate)
    @test all(
        ==(FT(1) - litter_mineralization),
        state.soil_nitrogen.organic_litter,
    )
    @test all(
        ==(
            FT(2) +
            FT(parameters.stage_c.stage_b.spinfast) * (
                -humus_mineralization +
                ammonium_immobilization +
                nitrate_immobilization
            ),
        ),
        state.soil_nitrogen.organic_soil,
    )
    @test d1_environmental_bits(audit.pft_and_bare.net_mineralization) ==
          net_before
    @test checkpoint.soil_nitrogen.organic_litter ==
          state.soil_nitrogen.organic_litter
    @test checkpoint.soil_nitrogen.organic_soil ==
          state.soil_nitrogen.organic_soil
    @test checkpoint.soil_nitrogen.ammonium == state.soil_nitrogen.ammonium
    @test checkpoint.soil_nitrogen.nitrate == state.soil_nitrogen.nitrate
    @test (
        d1_environmental_bits(state.soil_nitrogen.moss_litter),
        d1_environmental_bits(state.soil_nitrogen.upland_moss_soil),
    ) == moss_before
    @test checkpoint.soil_nitrogen.moss_litter ==
          state.soil_nitrogen.moss_litter
    @test checkpoint.soil_nitrogen.upland_moss_soil ==
          state.soil_nitrogen.upland_moss_soil

    cap_state = d1_environmental_state(FT)
    fill!(cap_state.soil_nitrogen.organic_litter, FT(0.1))
    fill!(cap_state.soil_nitrogen.organic_soil, FT(0.2))
    fill!(cap_state.soil_nitrogen.ammonium, FT(0.05))
    fill!(cap_state.soil_nitrogen.nitrate, FT(0.07))
    fill!(cap_state.stage_c.shared_pools.litrmass, FT(0.002))
    fill!(cap_state.stage_c.shared_pools.soilcmas, FT(0.003))
    cap_audit = d1_environmental_audit(FT, FT(71))
    fill!(cap_audit.stage_c.shared.ltresveg, rate_to_step)
    fill!(cap_audit.stage_c.shared.scresveg, rate_to_step)
    cap_checkpoint = d1_phase_n_checkpoint(FT, FT(61))
    CLASSIC._apply_stage_d1_mineralization_immobilization!(
        cache,
        cap_state,
        cap_audit,
        cap_checkpoint,
        parameters,
    )
    @test all(==(FT(0.1)), cap_audit.pft_and_bare.litter_mineralization)
    @test all(==(FT(0.2)), cap_audit.pft_and_bare.humus_mineralization)
    @test all(iszero, cap_state.soil_nitrogen.organic_litter)
    @test all(value -> value >= zero(FT), cap_state.soil_nitrogen.organic_soil)
    @test all(value -> value >= zero(FT), cap_state.soil_nitrogen.ammonium)
    @test all(iszero, cap_state.soil_nitrogen.nitrate)

    credit_state = d1_environmental_state(FT)
    fill!(credit_state.soil_nitrogen.organic_litter, FT(1))
    fill!(credit_state.soil_nitrogen.organic_soil, FT(2))
    fill!(credit_state.soil_nitrogen.ammonium, FT(0.1))
    fill!(credit_state.soil_nitrogen.nitrate, FT(0))
    fill!(credit_state.stage_c.shared_pools.litrmass, zero(FT))
    fill!(credit_state.stage_c.shared_pools.soilcmas, zero(FT))
    credit_state.stage_c.shared_pools.litrmass[:, :, 1] .= FT(0.002)
    credit_state.stage_c.shared_pools.soilcmas[:, :, 1] .= FT(0.0021)
    credit_audit = d1_environmental_audit(FT, FT(51))
    fill!(credit_audit.stage_c.shared.ltresveg, zero(FT))
    fill!(credit_audit.stage_c.shared.scresveg, zero(FT))
    credit_audit.stage_c.shared.ltresveg[:, :, 1] .=
        FT(0.0004) * rate_to_step / deltat
    credit_checkpoint = d1_phase_n_checkpoint(FT, FT(41))
    CLASSIC._apply_stage_d1_mineralization_immobilization!(
        cache,
        credit_state,
        credit_audit,
        credit_checkpoint,
        parameters,
    )
    expected_credit_immobilization = FT(1000) * FT(0.0021) - FT(2)
    @test all(
        ==(expected_credit_immobilization),
        credit_audit.pft_and_bare.ammonium_immobilization,
    )
    @test all(==(FT(0.2)), credit_audit.pft_and_bare.litter_mineralization)
    @test all(
        ==(FT(0.1) + FT(0.2) - expected_credit_immobilization),
        credit_state.soil_nitrogen.ammonium,
    )

    invalid_state = d1_environmental_state(FT)
    invalid_audit = d1_environmental_audit(FT, FT(31))
    invalid_checkpoint = d1_phase_n_checkpoint(FT, FT(21))
    invalid_state.stage_c.shared_pools.litrmass[1, 1, 1] = FT(NaN)
    state_before = map(
        field -> d1_environmental_bits(
            getproperty(invalid_state.soil_nitrogen, field),
        ),
        propertynames(invalid_state.soil_nitrogen),
    )
    audit_before = map(
        field -> d1_environmental_bits(
            getproperty(invalid_audit.pft_and_bare, field),
        ),
        (
            :litter_mineralization,
            :humus_mineralization,
            :ammonium_immobilization,
            :nitrate_immobilization,
        ),
    )
    checkpoint_before = map(
        field -> d1_environmental_bits(
            getproperty(invalid_checkpoint.soil_nitrogen, field),
        ),
        propertynames(invalid_checkpoint.soil_nitrogen),
    )
    @test_throws ArgumentError CLASSIC._apply_stage_d1_mineralization_immobilization!(
        cache,
        invalid_state,
        invalid_audit,
        invalid_checkpoint,
        parameters,
    )
    @test map(
        field -> d1_environmental_bits(
            getproperty(invalid_state.soil_nitrogen, field),
        ),
        propertynames(invalid_state.soil_nitrogen),
    ) == state_before
    @test map(
        field -> d1_environmental_bits(
            getproperty(invalid_audit.pft_and_bare, field),
        ),
        (
            :litter_mineralization,
            :humus_mineralization,
            :ammonium_immobilization,
            :nitrate_immobilization,
        ),
    ) == audit_before
    @test map(
        field -> d1_environmental_bits(
            getproperty(invalid_checkpoint.soil_nitrogen, field),
        ),
        propertynames(invalid_checkpoint.soil_nitrogen),
    ) == checkpoint_before
end
