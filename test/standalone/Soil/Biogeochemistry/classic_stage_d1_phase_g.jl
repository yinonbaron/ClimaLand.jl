using Test

include("classic_stage_d1_environmental_test_helpers.jl")

@testset "CLASSIC Stage D1 Phase G applies nitrification atomically" begin
    FT = Float64
    @test isdefined(CLASSIC, :CLASSICStageD1EnvironmentalCache)
    @test isdefined(CLASSIC, :_stage_d1_environmental_cache)
    @test isdefined(CLASSIC, :_apply_stage_d1_nitrification!)
    all(
        name -> isdefined(CLASSIC, name),
        (
            :CLASSICStageD1EnvironmentalCache,
            :_stage_d1_environmental_cache,
            :_apply_stage_d1_nitrification!,
        ),
    ) || return

    state = d1_environmental_state(FT)
    audit = d1_environmental_audit(FT, FT(91))
    parameters = d1_environmental_parameters(FT)
    forcing = d1_environmental_forcing(FT)
    cache = CLASSIC._stage_d1_environmental_cache(FT)
    other_soil_before = map(
        field ->
            d1_environmental_bits(getproperty(state.soil_nitrogen, field)),
        (:organic_litter, :organic_soil, :moss_litter, :upland_moss_soil),
    )
    forcing_before = (
        d1_environmental_bits(forcing.stage_c.stage_b.tbar),
        d1_environmental_bits(forcing.stage_c.stage_b.thliq),
        d1_environmental_bits(forcing.stage_c.stage_b.thice),
    )
    other_audit_before = map(
        field ->
            d1_environmental_bits(getproperty(audit.pft_and_bare, field)),
        filter(
            field ->
                field ∉ (:nitrification, :nitrification_no, :nitrification_n2o),
            propertynames(audit.pft_and_bare),
        ),
    )

    @test CLASSIC._apply_stage_d1_nitrification!(
        cache,
        state,
        audit,
        parameters,
        forcing,
    ) === nothing
    gross = reshape(
        [FT(0.05) * FT(category) for category in 1:(CLASSIC.N_CATEGORIES)],
        1,
        CLASSIC.N_CATEGORIES,
    )
    expected_no = FT(0.1) .* gross
    expected_n2o = FT(0.2) .* gross
    expected_net = gross .- expected_no .- expected_n2o
    @test audit.pft_and_bare.nitrification == expected_net
    @test audit.pft_and_bare.nitrification_no == expected_no
    @test audit.pft_and_bare.nitrification_n2o == expected_n2o
    @test state.soil_nitrogen.ammonium ==
          reshape(FT.(1:(CLASSIC.N_CATEGORIES)), 1, CLASSIC.N_CATEGORIES) .-
          gross
    @test state.soil_nitrogen.nitrate ==
          fill(FT(20), 1, CLASSIC.N_CATEGORIES) .+ expected_net
    @test cache.nitrification_ready
    @test only(cache.soil_temperature_average) === FT(293.16)
    @test map(
        field -> d1_environmental_bits(getproperty(state.soil_nitrogen, field)),
        (:organic_litter, :organic_soil, :moss_litter, :upland_moss_soil),
    ) == other_soil_before
    @test (
        d1_environmental_bits(forcing.stage_c.stage_b.tbar),
        d1_environmental_bits(forcing.stage_c.stage_b.thliq),
        d1_environmental_bits(forcing.stage_c.stage_b.thice),
    ) == forcing_before
    @test map(
        field -> d1_environmental_bits(getproperty(audit.pft_and_bare, field)),
        filter(
            field ->
                field ∉ (:nitrification, :nitrification_no, :nitrification_n2o),
            propertynames(audit.pft_and_bare),
        ),
    ) == other_audit_before

    bedrock = zeros(Int32, 1, CLASSIC.N_SOIL_LAYERS)
    bedrock[1, 2] = Int32(-3)
    bedrock_state = d1_environmental_state(FT)
    bedrock_audit = d1_environmental_audit(FT, FT(81))
    bedrock_cache = CLASSIC._stage_d1_environmental_cache(FT)
    CLASSIC._apply_stage_d1_nitrification!(
        bedrock_cache,
        bedrock_state,
        bedrock_audit,
        d1_environmental_parameters(FT; isand = bedrock),
        forcing,
    )
    @test bedrock_audit.pft_and_bare.nitrification[1, 1] ===
          FT(0.1) * FT(0.35) * FT(1) - FT(0.1) * (FT(0.1) * FT(0.35) * FT(1)) -
          FT(0.2) * (FT(0.1) * FT(0.35) * FT(1))

    overdraw_state = d1_environmental_state(FT)
    overdraw_audit = d1_environmental_audit(FT, FT(71))
    overdraw_cache = CLASSIC._stage_d1_environmental_cache(FT)
    CLASSIC._apply_stage_d1_nitrification!(
        overdraw_cache,
        overdraw_state,
        overdraw_audit,
        d1_environmental_parameters(FT; maximum_nitrification_rate = FT(4)),
        forcing,
    )
    @test iszero(overdraw_state.soil_nitrogen.ammonium[1, 1])
    @test overdraw_audit.pft_and_bare.nitrification[1, 1] === FT(0.7)
    @test overdraw_state.soil_nitrogen.nitrate[1, 1] === FT(21.4)
    @test iszero(overdraw_state.soil_nitrogen.ammonium[1, 13])
    @test overdraw_audit.pft_and_bare.nitrification[1, 13] === FT(9.1)
    @test overdraw_state.soil_nitrogen.nitrate[1, 13] === FT(29.1)

    for (bad_parameters, bad_forcing) in (
        (d1_environmental_parameters(FT; process_depth = FT(0.1)), forcing),
        (
            parameters,
            d1_environmental_forcing(
                FT;
                liquid = fill(FT(NaN), 1, CLASSIC.N_SOIL_LAYERS),
            ),
        ),
    )
        bad_state = d1_environmental_state(FT)
        bad_audit = d1_environmental_audit(FT, FT(61))
        bad_cache = CLASSIC._stage_d1_environmental_cache(FT)
        soil_before = map(
            field -> d1_environmental_bits(
                getproperty(bad_state.soil_nitrogen, field),
            ),
            propertynames(bad_state.soil_nitrogen),
        )
        audit_before = map(
            field -> d1_environmental_bits(
                getproperty(bad_audit.pft_and_bare, field),
            ),
            propertynames(bad_audit.pft_and_bare),
        )
        cache_before = copy(bad_cache.soil_temperature_average)
        @test_throws ArgumentError CLASSIC._apply_stage_d1_nitrification!(
            bad_cache,
            bad_state,
            bad_audit,
            bad_parameters,
            bad_forcing,
        )
        @test map(
            field -> d1_environmental_bits(
                getproperty(bad_state.soil_nitrogen, field),
            ),
            propertynames(bad_state.soil_nitrogen),
        ) == soil_before
        @test map(
            field -> d1_environmental_bits(
                getproperty(bad_audit.pft_and_bare, field),
            ),
            propertynames(bad_audit.pft_and_bare),
        ) == audit_before
        @test bad_cache.soil_temperature_average == cache_before
        @test !bad_cache.nitrification_ready
    end
end
