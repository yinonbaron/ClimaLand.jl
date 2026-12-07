using Test

include("classic_stage_d1_environmental_test_helpers.jl")

function d1_phase_n_guard_checkpoint(::Type{FT}, marker) where {FT}
    soil = CLASSIC.CLASSICSoilNitrogenState(
        ntuple(_ -> fill(marker, 1, CLASSIC.N_CATEGORIES), 4)...,
        fill(marker, 1),
        fill(marker, 1),
    )
    return CLASSIC.CLASSICStageD1OrganicTransformationCheckpoint(soil)
end

function d1_phase_n_assert_atomic_failure!(state, audit, checkpoint, parameters)
    cache = CLASSIC._stage_d1_mineralization_cache(
        eltype(state.soil_nitrogen.ammonium),
    )
    state_before = map(
        field -> copy(getproperty(state.soil_nitrogen, field)),
        propertynames(state.soil_nitrogen),
    )
    audit_fields = (
        :litter_mineralization,
        :humus_mineralization,
        :ammonium_immobilization,
        :nitrate_immobilization,
    )
    audit_before =
        map(field -> copy(getproperty(audit.pft_and_bare, field)), audit_fields)
    checkpoint_before = map(
        field -> copy(getproperty(checkpoint.soil_nitrogen, field)),
        propertynames(checkpoint.soil_nitrogen),
    )
    @test_throws ArgumentError CLASSIC._apply_stage_d1_mineralization_immobilization!(
        cache,
        state,
        audit,
        checkpoint,
        parameters,
    )
    @test map(
        field -> getproperty(state.soil_nitrogen, field),
        propertynames(state.soil_nitrogen),
    ) == state_before
    @test map(field -> getproperty(audit.pft_and_bare, field), audit_fields) ==
          audit_before
    @test map(
        field -> getproperty(checkpoint.soil_nitrogen, field),
        propertynames(checkpoint.soil_nitrogen),
    ) == checkpoint_before
    return nothing
end

@testset "CLASSIC Stage D1 Phase N guards, corrections, and cache" begin
    FT = Float64
    zero_state = d1_environmental_state(FT)
    for field in propertynames(zero_state.soil_nitrogen)
        fill!(getproperty(zero_state.soil_nitrogen, field), zero(FT))
    end
    zero_audit = d1_environmental_audit(FT, FT(91))
    zero_checkpoint = d1_phase_n_guard_checkpoint(FT, FT(81))
    CLASSIC._apply_stage_d1_mineralization_immobilization!(
        CLASSIC._stage_d1_mineralization_cache(FT),
        zero_state,
        zero_audit,
        zero_checkpoint,
        d1_environmental_parameters(FT),
    )
    for field in (
        :litter_mineralization,
        :humus_mineralization,
        :ammonium_immobilization,
        :nitrate_immobilization,
    )
        values = getproperty(zero_audit.pft_and_bare, field)
        @test all(value -> value === 0.0 && !signbit(value), values)
    end
    for field in propertynames(zero_state.soil_nitrogen)
        state_values = getproperty(zero_state.soil_nitrogen, field)
        checkpoint_values = getproperty(zero_checkpoint.soil_nitrogen, field)
        @test all(value -> value === 0.0 && !signbit(value), state_values)
        @test checkpoint_values == state_values
        @test checkpoint_values !== state_values
    end
    zero_checkpoint.soil_nitrogen.ammonium[1, 1] = FT(7)
    @test zero_state.soil_nitrogen.ammonium[1, 1] === zero(FT)

    cap_parameters = d1_environmental_parameters(FT)
    cap_state = d1_environmental_state(FT)
    fill!(cap_state.soil_nitrogen.organic_litter, FT(0.1))
    fill!(cap_state.soil_nitrogen.organic_soil, FT(0.2))
    fill!(cap_state.soil_nitrogen.ammonium, FT(0.05))
    fill!(cap_state.soil_nitrogen.nitrate, FT(0.07))
    fill!(cap_state.stage_c.shared_pools.litrmass, FT(0.002))
    fill!(cap_state.stage_c.shared_pools.soilcmas, FT(0.003))
    cap_audit = d1_environmental_audit(FT, FT(71))
    rate_to_step = cap_parameters.stage_c.stage_b.rate_to_step
    fill!(cap_audit.stage_c.shared.ltresveg, rate_to_step)
    fill!(cap_audit.stage_c.shared.scresveg, rate_to_step)
    CLASSIC._apply_stage_d1_mineralization_immobilization!(
        CLASSIC._stage_d1_mineralization_cache(FT),
        cap_state,
        cap_audit,
        d1_phase_n_guard_checkpoint(FT, FT(61)),
        cap_parameters,
    )
    @test all(==(FT(0.05)), cap_audit.pft_and_bare.ammonium_immobilization)
    @test all(==(FT(0.07)), cap_audit.pft_and_bare.nitrate_immobilization)
    @test all(iszero, cap_state.soil_nitrogen.nitrate)

    tiny_parameters = d1_environmental_parameters(FT; spinfast = Int32(10))
    tiny_state = d1_environmental_state(FT)
    fill!(tiny_state.soil_nitrogen.organic_litter, zero(FT))
    fill!(tiny_state.soil_nitrogen.organic_soil, FT(1e-10))
    fill!(tiny_state.soil_nitrogen.ammonium, zero(FT))
    fill!(tiny_state.soil_nitrogen.nitrate, zero(FT))
    fill!(tiny_state.stage_c.shared_pools.litrmass, zero(FT))
    fill!(tiny_state.stage_c.shared_pools.soilcmas, zero(FT))
    tiny_state.stage_c.shared_pools.soilcmas[1, :, 1] .= one(FT)
    tiny_audit = d1_environmental_audit(FT, FT(51))
    fill!(tiny_audit.stage_c.shared.ltresveg, zero(FT))
    fill!(tiny_audit.stage_c.shared.scresveg, zero(FT))
    tiny_audit.stage_c.shared.scresveg[1, :, 1] .= rate_to_step
    pre_correction_flux = FT(1e-10) / FT(10)
    tiny_negative = FT(1e-10) - FT(10) * pre_correction_flux
    @test tiny_negative < zero(FT)
    CLASSIC._apply_stage_d1_mineralization_immobilization!(
        CLASSIC._stage_d1_mineralization_cache(FT),
        tiny_state,
        tiny_audit,
        d1_phase_n_guard_checkpoint(FT, FT(41)),
        tiny_parameters,
    )
    @test all(
        value -> value === zero(FT) && !signbit(value),
        tiny_state.soil_nitrogen.organic_soil,
    )
    @test all(
        ==(pre_correction_flux),
        tiny_audit.pft_and_bare.humus_mineralization,
    )

    correction_soil = FT(5.848594140457952e10)
    correction_state = d1_environmental_state(FT)
    fill!(correction_state.soil_nitrogen.organic_litter, zero(FT))
    fill!(correction_state.soil_nitrogen.organic_soil, correction_soil)
    fill!(correction_state.soil_nitrogen.ammonium, zero(FT))
    fill!(correction_state.soil_nitrogen.nitrate, zero(FT))
    fill!(correction_state.stage_c.shared_pools.litrmass, zero(FT))
    fill!(correction_state.stage_c.shared_pools.soilcmas, zero(FT))
    correction_state.stage_c.shared_pools.soilcmas[1, :, 1] .= one(FT)
    correction_audit = d1_environmental_audit(FT, FT(45))
    fill!(correction_audit.stage_c.shared.ltresveg, zero(FT))
    fill!(correction_audit.stage_c.shared.scresveg, zero(FT))
    correction_audit.stage_c.shared.scresveg[1, :, 1] .= rate_to_step
    capped_flux = correction_soil / FT(10)
    negative_candidate = correction_soil - FT(10) * capped_flux
    @test negative_candidate === FT(-7.62939453125e-6)
    @test abs(negative_candidate) >= FT(1e-15)
    corrected_flux =
        capped_flux -
        capped_flux * abs(negative_candidate / (FT(10) * capped_flux))
    correction_parameters =
        d1_environmental_parameters(FT; spinfast = Int32(10))
    CLASSIC._apply_stage_d1_mineralization_immobilization!(
        CLASSIC._stage_d1_mineralization_cache(FT),
        correction_state,
        correction_audit,
        d1_phase_n_guard_checkpoint(FT, FT(35)),
        correction_parameters,
    )
    @test all(
        value -> value === zero(FT) && !signbit(value),
        correction_state.soil_nitrogen.organic_soil,
    )
    @test all(
        ==(corrected_flux),
        correction_audit.pft_and_bare.humus_mineralization,
    )

    for invalid_parameters in (
        d1_environmental_parameters(FT; spinfast = Int32(0)),
        d1_environmental_parameters(
            FT;
            humus_carbon_to_nitrogen_ratio = zero(FT),
        ),
        d1_environmental_parameters(FT; nitrogen_tolerance = -one(FT)),
    )
        d1_phase_n_assert_atomic_failure!(
            d1_environmental_state(FT),
            d1_environmental_audit(FT, FT(31)),
            d1_phase_n_guard_checkpoint(FT, FT(21)),
            invalid_parameters,
        )
    end
    negative_state = d1_environmental_state(FT)
    negative_state.soil_nitrogen.organic_litter[1, 1] = -one(FT)
    d1_phase_n_assert_atomic_failure!(
        negative_state,
        d1_environmental_audit(FT, FT(31)),
        d1_phase_n_guard_checkpoint(FT, FT(21)),
        d1_environmental_parameters(FT),
    )

    for Precision in (Float32, Float64)
        precision_state = d1_environmental_state(Precision)
        fill!(precision_state.soil_nitrogen.organic_litter, Precision(1))
        fill!(precision_state.soil_nitrogen.organic_soil, Precision(2))
        fill!(precision_state.soil_nitrogen.ammonium, Precision(4))
        fill!(precision_state.soil_nitrogen.nitrate, Precision(6))
        fill!(precision_state.stage_c.shared_pools.litrmass, zero(Precision))
        fill!(precision_state.stage_c.shared_pools.soilcmas, zero(Precision))
        precision_state.stage_c.shared_pools.litrmass[1, :, 1] .=
            Precision(0.002)
        precision_state.stage_c.shared_pools.soilcmas[1, :, 1] .=
            Precision(0.003)
        precision_parameters = d1_environmental_parameters(
            Precision;
            nitrogen_tolerance = Precision(8) * eps(Precision),
        )
        precision_audit = d1_environmental_audit(Precision, Precision(11))
        precision_rate = precision_parameters.stage_c.stage_b.rate_to_step
        fill!(precision_audit.stage_c.shared.ltresveg, zero(Precision))
        fill!(precision_audit.stage_c.shared.scresveg, zero(Precision))
        precision_audit.stage_c.shared.ltresveg[1, :, 1] .=
            Precision(0.0002) * precision_rate
        precision_audit.stage_c.shared.scresveg[1, :, 1] .=
            Precision(0.0003) * precision_rate
        precision_checkpoint =
            d1_phase_n_guard_checkpoint(Precision, Precision(1))
        precision_cache = CLASSIC._stage_d1_mineralization_cache(Precision)
        @test @inferred(
            CLASSIC._apply_stage_d1_mineralization_immobilization!(
                precision_cache,
                precision_state,
                precision_audit,
                precision_checkpoint,
                precision_parameters,
            ),
        ) === nothing
        @test @allocated(
            CLASSIC._apply_stage_d1_mineralization_immobilization!(
                precision_cache,
                precision_state,
                precision_audit,
                precision_checkpoint,
                precision_parameters,
            ),
        ) == 0
    end
end
