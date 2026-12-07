using Test

include("classic_stage_d1_environmental_test_helpers.jl")

function phase_i_parameters(::Type{FT}; coefficient = FT(0.001)) where {FT}
    base = d1_environmental_parameters(FT)
    scalar_fields = fieldnames(typeof(base.scalar))
    scalar_values =
        FT[getproperty(base.scalar, field) for field in scalar_fields[3:end]]
    scalar_values[19] = coefficient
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

function phase_i_forcing(::Type{FT}; baseflow = FT(0.0001)) where {FT}
    base = d1_environmental_forcing(FT)
    environment = base.environment
    replaced = CLASSIC.CLASSICStageD1EnvironmentalForcing(
        environment.day_of_year,
        environment.latitude_radians,
        environment.leaf_status,
        environment.field_capacity,
        environment.wilting_point,
        FT[baseflow],
        environment.aerodynamic_conductance,
        environment.friction_velocity,
        environment.transpiration_water_flux,
        environment.root_depth,
        environment.soil_ph,
        environment.fertilizer_nitrogen,
        environment.deposition_nitrogen,
        environment.atmospheric_co2,
    )
    return CLASSIC.CLASSICStageD1Forcing(
        base.stage_c,
        replaced,
        base.plant_carbon,
        base.plant_nitrogen,
        base.plant_transfer,
    )
end

@testset "CLASSIC Stage D1 Phase I applies leaching atomically" begin
    FT = Float64
    @test isdefined(CLASSIC, :_apply_stage_d1_leaching!)
    isdefined(CLASSIC, :_apply_stage_d1_leaching!) || return

    state = d1_environmental_state(FT)
    audit = d1_environmental_audit(FT, FT(91))
    parameters = phase_i_parameters(FT)
    forcing = phase_i_forcing(FT)
    other_soil_before = map(
        field ->
            d1_environmental_bits(getproperty(state.soil_nitrogen, field)),
        filter(!=(:nitrate), propertynames(state.soil_nitrogen)),
    )
    other_audit_before = map(
        field ->
            d1_environmental_bits(getproperty(audit.pft_and_bare, field)),
        filter(!=(:leaching), propertynames(audit.pft_and_bare)),
    )
    baseflow_before = d1_environmental_bits(forcing.environment.baseflow)
    @test CLASSIC._apply_stage_d1_leaching!(
        state,
        audit,
        parameters,
        forcing,
    ) === nothing
    @test all(==(FT(0.1728)), audit.pft_and_bare.leaching)
    @test all(==(FT(19.8272)), state.soil_nitrogen.nitrate)
    @test map(
        field -> d1_environmental_bits(getproperty(state.soil_nitrogen, field)),
        filter(!=(:nitrate), propertynames(state.soil_nitrogen)),
    ) == other_soil_before
    @test map(
        field -> d1_environmental_bits(getproperty(audit.pft_and_bare, field)),
        filter(!=(:leaching), propertynames(audit.pft_and_bare)),
    ) == other_audit_before
    @test d1_environmental_bits(forcing.environment.baseflow) == baseflow_before

    clamped_state = d1_environmental_state(FT)
    clamped_audit = d1_environmental_audit(FT, FT(81))
    CLASSIC._apply_stage_d1_leaching!(
        clamped_state,
        clamped_audit,
        phase_i_parameters(FT; coefficient = FT(1)),
        phase_i_forcing(FT; baseflow = FT(1)),
    )
    @test all(==(FT(20)), clamped_audit.pft_and_bare.leaching)
    @test all(
        value -> iszero(value) && !signbit(value),
        clamped_state.soil_nitrogen.nitrate,
    )

    zero_state = d1_environmental_state(FT)
    zero_audit = d1_environmental_audit(FT, FT(71))
    CLASSIC._apply_stage_d1_leaching!(
        zero_state,
        zero_audit,
        parameters,
        phase_i_forcing(FT; baseflow = FT(0)),
    )
    @test all(
        value -> iszero(value) && !signbit(value),
        zero_audit.pft_and_bare.leaching,
    )
    @test all(==(FT(20)), zero_state.soil_nitrogen.nitrate)

    for (bad_parameters, bad_forcing) in (
        (phase_i_parameters(FT; coefficient = FT(-1)), forcing),
        (parameters, phase_i_forcing(FT; baseflow = FT(NaN))),
    )
        bad_state = d1_environmental_state(FT)
        bad_audit = d1_environmental_audit(FT, FT(61))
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
        @test_throws ArgumentError CLASSIC._apply_stage_d1_leaching!(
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
    end
end
