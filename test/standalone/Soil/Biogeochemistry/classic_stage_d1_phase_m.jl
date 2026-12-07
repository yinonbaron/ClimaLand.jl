using Test

include("classic_stage_d1_environmental_test_helpers.jl")

@testset "CLASSIC Stage D1 Phase M applies humification atomically" begin
    FT = Float64
    @test isdefined(CLASSIC, :_apply_stage_d1_humification!)
    @test isdefined(CLASSIC, :_stage_d1_humification_cache)
    isdefined(CLASSIC, :_apply_stage_d1_humification!) || return
    isdefined(CLASSIC, :_stage_d1_humification_cache) || return
    state = d1_environmental_state(FT)
    fill!(state.soil_nitrogen.organic_litter, FT(5))
    fill!(state.soil_nitrogen.organic_soil, FT(7))
    audit = d1_environmental_audit(FT, FT(91))
    fill!(audit.stage_c.shared.humtrsvg, FT(0.048181))
    fill!(audit.pft_and_bare.litter_carbon_to_nitrogen_ratio, FT(20))
    parameters = d1_environmental_parameters(FT)
    @test CLASSIC._apply_stage_d1_humification!(
        state,
        audit,
        parameters,
        d1_environmental_forcing(
            FT;
            canopy_fraction = ones(FT, 1, CLASSIC.N_PFTS),
        ),
    ) === nothing
    @test all(==(FT(0.05000000000000001)), audit.pft_and_bare.humification)
    @test all(==(FT(4.95)), state.soil_nitrogen.organic_litter)
    @test all(==(FT(7.05)), state.soil_nitrogen.organic_soil)

    fast_state = d1_environmental_state(FT)
    fill!(fast_state.soil_nitrogen.organic_litter, FT(0.01))
    fill!(fast_state.soil_nitrogen.organic_soil, FT(2))
    fast_audit = d1_environmental_audit(FT, FT(81))
    fill!(fast_audit.stage_c.shared.humtrsvg, FT(1))
    fill!(fast_audit.pft_and_bare.litter_carbon_to_nitrogen_ratio, one(FT))
    fast_parameters = d1_environmental_parameters(FT; spinfast = Int32(4))
    CLASSIC._apply_stage_d1_humification!(
        fast_state,
        fast_audit,
        fast_parameters,
        d1_environmental_forcing(
            FT;
            canopy_fraction = ones(FT, 1, CLASSIC.N_PFTS),
        ),
    )
    @test all(==(FT(0.01)), fast_audit.pft_and_bare.humification)
    @test all(iszero, fast_state.soil_nitrogen.organic_litter)
    @test all(==(FT(2.04)), fast_state.soil_nitrogen.organic_soil)

    gated_state = d1_environmental_state(FT)
    fill!(gated_state.soil_nitrogen.organic_litter, FT(5))
    fill!(gated_state.soil_nitrogen.organic_soil, FT(7))
    gated_audit = d1_environmental_audit(FT, FT(61))
    fill!(gated_audit.stage_c.shared.humtrsvg, FT(0.048181))
    fill!(gated_audit.pft_and_bare.litter_carbon_to_nitrogen_ratio, FT(20))
    pft_litter_before =
        d1_environmental_bits(gated_state.soil_nitrogen.organic_litter[:, 1:12])
    pft_soil_before =
        d1_environmental_bits(gated_state.soil_nitrogen.organic_soil[:, 1:12])
    CLASSIC._apply_stage_d1_humification!(
        gated_state,
        gated_audit,
        parameters,
        d1_environmental_forcing(FT),
    )
    @test all(iszero, gated_audit.pft_and_bare.humification[:, 1:12])
    @test d1_environmental_bits(
        gated_state.soil_nitrogen.organic_litter[:, 1:12],
    ) == pft_litter_before
    @test d1_environmental_bits(
        gated_state.soil_nitrogen.organic_soil[:, 1:12],
    ) == pft_soil_before
    @test gated_audit.pft_and_bare.humification[1, 13] ===
          FT(0.05000000000000001)
    @test gated_state.soil_nitrogen.organic_litter[1, 13] === FT(4.95)
    @test gated_state.soil_nitrogen.organic_soil[1, 13] === FT(7.05)

    bad_state = d1_environmental_state(FT)
    bad_audit = d1_environmental_audit(FT, FT(71))
    fill!(bad_audit.stage_c.shared.humtrsvg, FT(NaN))
    before = map(
        field -> d1_environmental_bits(
            getproperty(bad_state.soil_nitrogen, field),
        ),
        propertynames(bad_state.soil_nitrogen),
    )
    audit_before = d1_environmental_bits(bad_audit.pft_and_bare.humification)
    @test_throws ArgumentError CLASSIC._apply_stage_d1_humification!(
        bad_state,
        bad_audit,
        parameters,
        d1_environmental_forcing(FT),
    )
    @test map(
        field ->
            d1_environmental_bits(getproperty(bad_state.soil_nitrogen, field)),
        propertynames(bad_state.soil_nitrogen),
    ) == before
    @test d1_environmental_bits(bad_audit.pft_and_bare.humification) ==
          audit_before

    invalid_cover_state = d1_environmental_state(FT)
    invalid_cover_audit = d1_environmental_audit(FT, FT(51))
    invalid_cover_state_before = map(
        field -> d1_environmental_bits(
            getproperty(invalid_cover_state.soil_nitrogen, field),
        ),
        propertynames(invalid_cover_state.soil_nitrogen),
    )
    invalid_cover_audit_before =
        d1_environmental_bits(invalid_cover_audit.pft_and_bare.humification)
    @test_throws ArgumentError CLASSIC._apply_stage_d1_humification!(
        invalid_cover_state,
        invalid_cover_audit,
        parameters,
        d1_environmental_forcing(
            FT;
            canopy_fraction = fill(FT(NaN), 1, CLASSIC.N_PFTS),
        ),
    )
    @test map(
        field -> d1_environmental_bits(
            getproperty(invalid_cover_state.soil_nitrogen, field),
        ),
        propertynames(invalid_cover_state.soil_nitrogen),
    ) == invalid_cover_state_before
    @test d1_environmental_bits(
        invalid_cover_audit.pft_and_bare.humification,
    ) == invalid_cover_audit_before

    for Precision in (Float32, Float64)
        precision_state = d1_environmental_state(Precision)
        fill!(precision_state.soil_nitrogen.organic_litter, Precision(5))
        fill!(precision_state.soil_nitrogen.organic_soil, Precision(7))
        precision_audit = d1_environmental_audit(Precision, Precision(41))
        fill!(precision_audit.stage_c.shared.humtrsvg, Precision(0.048181))
        fill!(
            precision_audit.pft_and_bare.litter_carbon_to_nitrogen_ratio,
            Precision(20),
        )
        precision_parameters = d1_environmental_parameters(
            Precision;
            nitrogen_tolerance = Precision(4) * eps(Precision),
        )
        precision_forcing = d1_environmental_forcing(
            Precision;
            canopy_fraction = ones(Precision, 1, CLASSIC.N_PFTS),
        )
        cache = CLASSIC._stage_d1_humification_cache(Precision)
        @test @inferred(
            CLASSIC._apply_stage_d1_humification!(
                cache,
                precision_state,
                precision_audit,
                precision_parameters,
                precision_forcing,
            ),
        ) === nothing
        @test @allocated(
            CLASSIC._apply_stage_d1_humification!(
                cache,
                precision_state,
                precision_audit,
                precision_parameters,
                precision_forcing,
            ),
        ) == 0
    end
end
