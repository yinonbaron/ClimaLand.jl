using Test

include("classic_stage_d1_environmental_test_helpers.jl")

function phase_h_parameters(
    ::Type{FT};
    maximum_denitrification_rate = FT(0.1),
    optimal_denitrification_temperature = FT(20),
    denitrification_no_rate = FT(0.1),
    denitrification_n2o_rate = FT(0.2),
    soil_water_threshold = FT(0.5),
    process_depth = FT(0.25),
    isand = zeros(Int32, 1, CLASSIC.N_SOIL_LAYERS),
) where {FT}
    base = d1_environmental_parameters(
        FT;
        maximum_nitrification_rate = FT(0),
        process_depth,
        isand,
    )
    scalar_fields = fieldnames(typeof(base.scalar))
    scalar_values =
        FT[getproperty(base.scalar, field) for field in scalar_fields[3:end]]
    scalar_values[14] = maximum_denitrification_rate
    scalar_values[15] = optimal_denitrification_temperature
    scalar_values[16] = denitrification_no_rate
    scalar_values[17] = denitrification_n2o_rate
    scalar_values[18] = soil_water_threshold
    scalar = CLASSIC.CLASSICStageD1ScalarParameters(
        base.scalar.fertilizer_start_day,
        base.scalar.fertilizer_end_day,
        scalar_values...,
    )
    return CLASSIC.CLASSICStageD1Parameters(
        base.stage_c,
        scalar,
        base.pft,
        base.moss,
        base.classification,
    )
end

function phase_h_ready_case(
    ::Type{FT};
    parameter_keywords = NamedTuple(),
    forcing = d1_environmental_forcing(FT),
) where {FT}
    parameters = phase_h_parameters(FT; parameter_keywords...)
    state = d1_environmental_state(FT)
    audit = d1_environmental_audit(FT, FT(91))
    cache = CLASSIC._stage_d1_environmental_cache(FT)
    CLASSIC._apply_stage_d1_nitrification!(
        cache,
        state,
        audit,
        parameters,
        forcing,
    )
    return (; cache, state, audit, parameters, forcing)
end

@testset "CLASSIC Stage D1 Phase H applies denitrification atomically" begin
    FT = Float64
    @test isdefined(CLASSIC, :_apply_stage_d1_denitrification!)
    isdefined(CLASSIC, :_apply_stage_d1_denitrification!) || return

    active = phase_h_ready_case(FT)
    other_soil_before = map(
        field -> d1_environmental_bits(
            getproperty(active.state.soil_nitrogen, field),
        ),
        filter(!=(:nitrate), propertynames(active.state.soil_nitrogen)),
    )
    forcing_before = (
        d1_environmental_bits(active.forcing.stage_c.stage_b.tbar),
        d1_environmental_bits(active.forcing.stage_c.stage_b.thliq),
        d1_environmental_bits(active.forcing.environment.field_capacity),
        d1_environmental_bits(active.forcing.environment.wilting_point),
    )
    @test CLASSIC._apply_stage_d1_denitrification!(
        active.cache,
        active.state,
        active.audit,
        active.parameters,
        active.forcing,
    ) === nothing
    @test all(==(FT(2)), active.audit.pft_and_bare.denitrification)
    @test all(==(FT(0.2)), active.audit.pft_and_bare.denitrification_no)
    @test all(==(FT(0.4)), active.audit.pft_and_bare.denitrification_n2o)
    @test all(==(FT(1.4)), active.audit.pft_and_bare.denitrification_n2)
    @test all(==(FT(18)), active.state.soil_nitrogen.nitrate)
    @test map(
        field -> d1_environmental_bits(
            getproperty(active.state.soil_nitrogen, field),
        ),
        filter(!=(:nitrate), propertynames(active.state.soil_nitrogen)),
    ) == other_soil_before
    @test (
        d1_environmental_bits(active.forcing.stage_c.stage_b.tbar),
        d1_environmental_bits(active.forcing.stage_c.stage_b.thliq),
        d1_environmental_bits(active.forcing.environment.field_capacity),
        d1_environmental_bits(active.forcing.environment.wilting_point),
    ) == forcing_before

    bedrock = zeros(Int32, 1, CLASSIC.N_SOIL_LAYERS)
    bedrock[1, 2] = Int32(-3)
    bedrock_case =
        phase_h_ready_case(FT; parameter_keywords = (; isand = bedrock))
    CLASSIC._apply_stage_d1_denitrification!(
        bedrock_case.cache,
        bedrock_case.state,
        bedrock_case.audit,
        bedrock_case.parameters,
        bedrock_case.forcing,
    )
    @test zero(FT) <
          bedrock_case.audit.pft_and_bare.denitrification[1, 1] <
          active.audit.pft_and_bare.denitrification[1, 1]

    overdraw = phase_h_ready_case(
        FT;
        parameter_keywords = (; maximum_denitrification_rate = FT(2)),
    )
    CLASSIC._apply_stage_d1_denitrification!(
        overdraw.cache,
        overdraw.state,
        overdraw.audit,
        overdraw.parameters,
        overdraw.forcing,
    )
    @test all(iszero, overdraw.state.soil_nitrogen.nitrate)
    @test all(==(FT(20)), overdraw.audit.pft_and_bare.denitrification)
    @test all(==(FT(4)), overdraw.audit.pft_and_bare.denitrification_no)
    @test all(==(FT(8)), overdraw.audit.pft_and_bare.denitrification_n2o)
    @test all(==(FT(28)), overdraw.audit.pft_and_bare.denitrification_n2)

    for setup in (:unready_cache, :nonfinite_cache, :missing_bracket)
        case = phase_h_ready_case(FT)
        if setup == :unready_cache
            case.cache.nitrification_ready = false
        elseif setup == :nonfinite_cache
            case.cache.soil_temperature_average[1] = FT(NaN)
        else
            case = merge(
                case,
                (;
                    parameters = phase_h_parameters(
                        FT;
                        process_depth = FT(0.1),
                    )
                ),
            )
        end
        soil_before = map(
            field -> d1_environmental_bits(
                getproperty(case.state.soil_nitrogen, field),
            ),
            propertynames(case.state.soil_nitrogen),
        )
        audit_before = map(
            field -> d1_environmental_bits(
                getproperty(case.audit.pft_and_bare, field),
            ),
            propertynames(case.audit.pft_and_bare),
        )
        @test_throws ArgumentError CLASSIC._apply_stage_d1_denitrification!(
            case.cache,
            case.state,
            case.audit,
            case.parameters,
            case.forcing,
        )
        @test map(
            field -> d1_environmental_bits(
                getproperty(case.state.soil_nitrogen, field),
            ),
            propertynames(case.state.soil_nitrogen),
        ) == soil_before
        @test map(
            field -> d1_environmental_bits(
                getproperty(case.audit.pft_and_bare, field),
            ),
            propertynames(case.audit.pft_and_bare),
        ) == audit_before
    end
end
