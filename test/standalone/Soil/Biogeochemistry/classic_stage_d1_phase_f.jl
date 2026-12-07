using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

function phase_f_parameters(
    ::Type{FT};
    atmospheric_ammonia = FT(0),
    volatilization_coefficient = FT(0.01),
    spinfast = Int32(7),
) where {FT}
    layer_shape = (1, CLASSIC.N_SOIL_LAYERS)
    stage_b = CLASSIC.CLASSICParameters(;
        thpor = ones(FT, layer_shape),
        psisat = ones(FT, layer_shape),
        bi = ones(FT, layer_shape),
        isand = zeros(Int32, layer_shape),
        zbotw = ones(FT, layer_shape),
        zbot = ones(FT, CLASSIC.N_SOIL_LAYERS),
        delzw = ones(FT, layer_shape),
        sort = Int32.(1:(CLASSIC.N_PFTS)),
        bsratelt = ones(FT, CLASSIC.N_PARAMETER_PFTS),
        bsratesc = ones(FT, CLASSIC.N_PARAMETER_PFTS),
        humicfac = ones(FT, CLASSIC.N_PARAMETER_PFTS),
        bsratelt_g = one(FT),
        bsratesc_g = one(FT),
        humicfac_bg = one(FT),
        tanhq10 = ones(FT, 4),
        deltat = one(FT),
        tfrez = FT(273.16),
        zero = FT(1e-20),
        tcrit = -one(FT),
        frozered = one(FT),
        r_depthredu = one(FT),
        cryodiffus = zero(FT),
        biodiffus = zero(FT),
        kterm = one(FT),
        spinfast,
        turbation_on = false,
    )
    stage_c = CLASSIC.CLASSICStageCParameters(
        stage_b,
        ones(FT, CLASSIC.N_PARAMETER_PFTS),
        ones(FT, 2),
        ones(FT, 2),
        ones(FT, 2),
        ones(FT, 2),
        FT(269),
        Int32(0),
        Int32[0],
        Int32[0],
    )
    scalar_values = ones(FT, 27)
    scalar_values[2] = FT(1e-12)
    scalar_values[7] = atmospheric_ammonia
    scalar_values[8] = volatilization_coefficient
    scalar = CLASSIC.CLASSICStageD1ScalarParameters(
        Int32(100),
        Int32(110),
        scalar_values...,
    )
    pft = CLASSIC.CLASSICStageD1PFTParameters(
        ntuple(_ -> ones(FT, CLASSIC.N_PARAMETER_PFTS), 20)...,
    )
    moss = CLASSIC.CLASSICStageD1MossParameters(ntuple(_ -> ones(FT, 2), 3)...)
    classification = CLASSIC.CLASSICStageD1PFTClassification(
        Int32.(1:(CLASSIC.N_PFTS)),
        Int32[1 2; 3 5; 6 7; 8 10; 11 12],
    )
    return CLASSIC.CLASSICStageD1Parameters(
        stage_c,
        scalar,
        pft,
        moss,
        classification,
    )
end

function phase_f_forcing(
    ::Type{FT};
    temperature = FT(298.15),
    aerodynamic_conductance = FT(0.02),
    friction_velocity = FT(0.25),
    soil_ph = FT(7),
) where {FT}
    pool_shape = (1, CLASSIC.N_CATEGORIES, CLASSIC.N_SOIL_LAYERS)
    transfer =
        CLASSIC.StageBTransfer(zeros(FT, pool_shape), zeros(FT, pool_shape))
    stage_b = CLASSIC.CLASSICForcing(;
        tbar = fill(temperature, 1, CLASSIC.N_SOIL_LAYERS),
        thliq = ones(FT, 1, CLASSIC.N_SOIL_LAYERS),
        thice = zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
        fcancmx = zeros(FT, 1, CLASSIC.N_PFTS),
        fg = ones(FT, 1),
        rmrveg = zeros(FT, 1, CLASSIC.N_PFTS),
        rmr = zeros(FT, 1),
        max_annual_active_layer = ones(FT, 1),
        competition = transfer,
        land_use = transfer,
        harvest = transfer,
        turnover = transfer,
        mortality = transfer,
        disturbance = transfer,
    )
    stage_c = CLASSIC.CLASSICStageCForcing(
        stage_b,
        zeros(FT, 1),
        zeros(FT, 1),
        ones(FT, 1, CLASSIC.N_SOIL_LAYERS),
        Int32(0),
    )
    environment = CLASSIC.CLASSICStageD1EnvironmentalForcing(
        Int32(100),
        zeros(FT, 1),
        zeros(Int32, 1, CLASSIC.N_PFTS),
        ones(FT, 1, CLASSIC.N_SOIL_LAYERS),
        zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
        zeros(FT, 1),
        FT[aerodynamic_conductance],
        FT[friction_velocity],
        zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
        ones(FT, 1, CLASSIC.N_PFTS),
        FT[soil_ph],
        zeros(FT, 1),
        zeros(FT, 1),
        ones(FT, 1),
    )
    plant_carbon = CLASSIC.CLASSICStageD1PlantCarbonForcing(
        ntuple(_ -> zeros(FT, 1, CLASSIC.N_PFTS), 10)...,
    )
    plant_nitrogen = CLASSIC.CLASSICPlantNitrogenState(
        ntuple(_ -> zeros(FT, 1, CLASSIC.N_PFTS), 10)...,
        zeros(FT, 1),
    )
    plant_transfer = CLASSIC.CLASSICStageD1PlantTransferForcing(
        ntuple(_ -> zeros(FT, 1, CLASSIC.N_PFTS), 14)...,
    )
    return CLASSIC.CLASSICStageD1Forcing(
        stage_c,
        environment,
        plant_carbon,
        plant_nitrogen,
        plant_transfer,
    )
end

function phase_f_state(::Type{FT}) where {FT}
    ammonium = reshape(FT.(1:(CLASSIC.N_CATEGORIES)), 1, CLASSIC.N_CATEGORIES)
    soil_nitrogen = CLASSIC.CLASSICSoilNitrogenState(
        zeros(FT, 1, CLASSIC.N_CATEGORIES),
        zeros(FT, 1, CLASSIC.N_CATEGORIES),
        ammonium,
        fill(FT(20), 1, CLASSIC.N_CATEGORIES),
        FT[3],
        FT[4],
    )
    return CLASSIC.CLASSICStageD1State(
        CLASSIC._empty_stage_c_state(FT),
        soil_nitrogen,
    )
end

function phase_f_audit(::Type{FT}, marker) where {FT}
    return CLASSIC.CLASSICStageD1Audit(
        CLASSIC._empty_stage_c_transition(FT).audit,
        CLASSIC.CLASSICStageD1PFTAndBareAudit(
            ntuple(_ -> fill(marker, 1, CLASSIC.N_CATEGORIES), 25)...,
        ),
        CLASSIC.CLASSICStageD1PlantAudit(
            ntuple(_ -> fill(marker, 1, CLASSIC.N_PFTS), 30)...,
        ),
        CLASSIC.CLASSICStageD1MossAudit(ntuple(_ -> fill(marker, 1), 9)...),
        CLASSIC.CLASSICStageD1BudgetAudit(
            fill(marker, 1, CLASSIC.N_CATEGORIES),
            fill(marker, 1, CLASSIC.N_CATEGORIES),
            fill(marker, 1, CLASSIC.N_PFTS),
            fill(marker, 1, CLASSIC.N_CATEGORIES),
            fill(marker, 1),
        ),
    )
end

phase_f_bits(values::Array{Float64}) = copy(reinterpret(UInt64, vec(values)))

function apply_phase_f(
    ::Type{FT};
    parameter_keywords = NamedTuple(),
    forcing_keywords = NamedTuple(),
) where {FT}
    state = phase_f_state(FT)
    audit = phase_f_audit(FT, FT(91))
    forcing = phase_f_forcing(FT; forcing_keywords...)
    parameters = phase_f_parameters(FT; parameter_keywords...)
    CLASSIC._apply_stage_d1_volatilization!(state, audit, parameters, forcing)
    return (; state, audit, forcing)
end

@testset "CLASSIC Stage D1 Phase F applies volatilization atomically" begin
    FT = Float64
    @test isdefined(CLASSIC, :_apply_stage_d1_volatilization!)
    isdefined(CLASSIC, :_apply_stage_d1_volatilization!) || return

    active = apply_phase_f(FT)
    expected = reshape(
        FT[
            4.209962196243954e-6,
            8.419924392487908e-6,
            1.262988658873186e-5,
            1.6839848784975816e-5,
            2.1049810981219765e-5,
            2.525977317746372e-5,
            2.9469735373707676e-5,
            3.367969756995163e-5,
            3.788965976619558e-5,
            4.209962196243953e-5,
            4.6309584158683495e-5,
            5.051954635492744e-5,
            5.47295085511714e-5,
        ],
        1,
        CLASSIC.N_CATEGORIES,
    )
    @test active.audit.pft_and_bare.volatilization == expected
    @test active.audit.pft_and_bare.volatilization[1, 10] ===
          FT(4.209962196243953e-5)
    @test active.state.soil_nitrogen.ammonium ==
          reshape(FT.(1:(CLASSIC.N_CATEGORIES)), 1, CLASSIC.N_CATEGORIES) .-
          expected

    captured = apply_phase_f(
        FT;
        parameter_keywords = (; volatilization_coefficient = FT(1e8)),
    )
    @test captured.audit.pft_and_bare.volatilization ==
          reshape(FT.(1:(CLASSIC.N_CATEGORIES)), 1, CLASSIC.N_CATEGORIES)
    @test all(
        value -> iszero(value) && !signbit(value),
        captured.state.soil_nitrogen.ammonium,
    )

    for forcing_keywords in
        ((; aerodynamic_conductance = FT(0)), (; friction_velocity = FT(0)))
        no_exchange = apply_phase_f(FT; forcing_keywords)
        @test all(iszero, no_exchange.audit.pft_and_bare.volatilization)
        @test no_exchange.state.soil_nitrogen.ammonium ==
              reshape(FT.(1:(CLASSIC.N_CATEGORIES)), 1, CLASSIC.N_CATEGORIES)
    end
    atmospheric =
        apply_phase_f(FT; parameter_keywords = (; atmospheric_ammonia = FT(1)))
    @test all(iszero, atmospheric.audit.pft_and_bare.volatilization)

    state = phase_f_state(FT)
    audit = phase_f_audit(FT, FT(77))
    forcing = phase_f_forcing(FT; temperature = FT(NaN))
    parameters = phase_f_parameters(FT)
    soil_before = map(
        field -> phase_f_bits(getproperty(state.soil_nitrogen, field)),
        propertynames(state.soil_nitrogen),
    )
    audit_before = map(
        field -> phase_f_bits(getproperty(audit.pft_and_bare, field)),
        propertynames(audit.pft_and_bare),
    )
    forcing_before = (
        phase_f_bits(forcing.stage_c.stage_b.tbar),
        phase_f_bits(forcing.environment.aerodynamic_conductance),
        phase_f_bits(forcing.environment.friction_velocity),
        phase_f_bits(forcing.environment.soil_ph),
    )
    @test_throws ArgumentError CLASSIC._apply_stage_d1_volatilization!(
        state,
        audit,
        parameters,
        forcing,
    )
    @test map(
        field -> phase_f_bits(getproperty(state.soil_nitrogen, field)),
        propertynames(state.soil_nitrogen),
    ) == soil_before
    @test map(
        field -> phase_f_bits(getproperty(audit.pft_and_bare, field)),
        propertynames(audit.pft_and_bare),
    ) == audit_before
    @test (
        phase_f_bits(forcing.stage_c.stage_b.tbar),
        phase_f_bits(forcing.environment.aerodynamic_conductance),
        phase_f_bits(forcing.environment.friction_velocity),
        phase_f_bits(forcing.environment.soil_ph),
    ) == forcing_before

    negative_state = phase_f_state(FT)
    negative_state.soil_nitrogen.ammonium[1, 13] = FT(-1)
    negative_audit = phase_f_audit(FT, FT(66))
    negative_before = phase_f_bits(negative_state.soil_nitrogen.ammonium)
    @test_throws ArgumentError CLASSIC._apply_stage_d1_volatilization!(
        negative_state,
        negative_audit,
        parameters,
        phase_f_forcing(FT),
    )
    @test phase_f_bits(negative_state.soil_nitrogen.ammonium) == negative_before
    @test all(==(FT(66)), negative_audit.pft_and_bare.volatilization)
end
