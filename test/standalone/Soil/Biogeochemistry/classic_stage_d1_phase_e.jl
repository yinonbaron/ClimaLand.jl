using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

function phase_e_parameters(
    ::Type{FT};
    fertilizer_start_day = Int32(100),
    fertilizer_end_day = Int32(110),
    spinfast = Int32(1),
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
    scalar = CLASSIC.CLASSICStageD1ScalarParameters(
        fertilizer_start_day,
        fertilizer_end_day,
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

function phase_e_forcing(
    ::Type{FT};
    day = Int32(100),
    latitude = FT(0.6),
    fertilizer = FT(20),
    deposition = FT(36.5),
    leap_year = Int32(0),
) where {FT}
    pool_shape = (1, CLASSIC.N_CATEGORIES, CLASSIC.N_SOIL_LAYERS)
    transfer =
        CLASSIC.StageBTransfer(zeros(FT, pool_shape), zeros(FT, pool_shape))
    stage_b = CLASSIC.CLASSICForcing(;
        tbar = ones(FT, 1, CLASSIC.N_SOIL_LAYERS),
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
        leap_year,
    )
    environment = CLASSIC.CLASSICStageD1EnvironmentalForcing(
        day,
        FT[latitude],
        zeros(Int32, 1, CLASSIC.N_PFTS),
        ones(FT, 1, CLASSIC.N_SOIL_LAYERS),
        zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
        zeros(FT, 1),
        zeros(FT, 1),
        zeros(FT, 1),
        zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
        ones(FT, 1, CLASSIC.N_PFTS),
        ones(FT, 1),
        FT[fertilizer],
        FT[deposition],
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

function phase_e_state(::Type{FT}) where {FT}
    soil_nitrogen = CLASSIC.CLASSICSoilNitrogenState(
        zeros(FT, 1, CLASSIC.N_CATEGORIES),
        zeros(FT, 1, CLASSIC.N_CATEGORIES),
        fill(FT(10), 1, CLASSIC.N_CATEGORIES),
        fill(FT(20), 1, CLASSIC.N_CATEGORIES),
        FT[3],
        FT[4],
    )
    return CLASSIC.CLASSICStageD1State(
        CLASSIC._empty_stage_c_state(FT),
        soil_nitrogen,
    )
end

function phase_e_audit(::Type{FT}, marker) where {FT}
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

phase_e_bits(values::Array{Float64}) = copy(reinterpret(UInt64, vec(values)))

function apply_phase_e(::Type{FT}; forcing_keywords...) where {FT}
    state = phase_e_state(FT)
    audit = phase_e_audit(FT, FT(91))
    forcing = phase_e_forcing(FT; forcing_keywords...)
    parameters = phase_e_parameters(FT; spinfast = Int32(9))
    CLASSIC._apply_stage_d1_fertilizer_and_deposition!(
        state,
        audit,
        parameters,
        forcing,
    )
    return (; state, audit, forcing)
end

@testset "CLASSIC Stage D1 Phase E applies fertilizer and deposition atomically" begin
    FT = Float64
    @test isdefined(CLASSIC, :_apply_stage_d1_fertilizer_and_deposition!)
    isdefined(CLASSIC, :_apply_stage_d1_fertilizer_and_deposition!) || return

    active = apply_phase_e(FT)
    expected_fertilizer = zeros(FT, 1, CLASSIC.N_CATEGORIES)
    expected_fertilizer[1, 6:7] .= FT(2)
    expected_deposition =
        fill(FT(0.5) * FT(36.5) / FT(365), 1, CLASSIC.N_CATEGORIES)
    @test active.audit.pft_and_bare.applied_fertilizer == expected_fertilizer
    @test active.audit.pft_and_bare.ammonium_deposition == expected_deposition
    @test active.audit.pft_and_bare.nitrate_deposition == expected_deposition
    @test active.state.soil_nitrogen.ammonium ==
          fill(FT(10), 1, CLASSIC.N_CATEGORIES) .+ expected_fertilizer .+
          expected_deposition
    @test active.state.soil_nitrogen.nitrate ==
          fill(FT(20), 1, CLASSIC.N_CATEGORIES) .+ expected_deposition

    tropical = apply_phase_e(
        FT;
        day = Int32(366),
        latitude = FT(pi) / FT(6),
        leap_year = Int32(1),
    )
    @test tropical.audit.pft_and_bare.applied_fertilizer[1, 6] ===
          FT(20) / FT(366)
    @test tropical.audit.pft_and_bare.applied_fertilizer[1, 7] ===
          FT(20) / FT(366)
    @test tropical.audit.pft_and_bare.ammonium_deposition[1, 13] ===
          FT(0.5) * FT(36.5) / FT(366)

    north_end = apply_phase_e(FT; day = Int32(110))
    south_end = apply_phase_e(FT; day = Int32(110), latitude = FT(-0.6))
    @test iszero(north_end.audit.pft_and_bare.applied_fertilizer[1, 6])
    @test south_end.audit.pft_and_bare.applied_fertilizer[1, 6] === FT(2)
    @test all(iszero, north_end.audit.pft_and_bare.applied_fertilizer[1, 1:5])
    @test all(iszero, north_end.audit.pft_and_bare.applied_fertilizer[1, 8:13])

    zero_case = apply_phase_e(FT; fertilizer = FT(0), deposition = FT(0))
    for field in
        (:applied_fertilizer, :ammonium_deposition, :nitrate_deposition)
        values = getproperty(zero_case.audit.pft_and_bare, field)
        @test all(value -> iszero(value) && !signbit(value), values)
    end
    @test phase_e_bits(zero_case.state.soil_nitrogen.ammonium) ==
          phase_e_bits(fill(FT(10), 1, CLASSIC.N_CATEGORIES))
    @test phase_e_bits(zero_case.state.soil_nitrogen.nitrate) ==
          phase_e_bits(fill(FT(20), 1, CLASSIC.N_CATEGORIES))

    state = phase_e_state(FT)
    audit = phase_e_audit(FT, FT(77))
    forcing = phase_e_forcing(FT; fertilizer = FT(-200))
    parameters = phase_e_parameters(FT)
    soil_before = map(
        field -> phase_e_bits(getproperty(state.soil_nitrogen, field)),
        propertynames(state.soil_nitrogen),
    )
    audit_before = map(
        field -> phase_e_bits(getproperty(audit.pft_and_bare, field)),
        propertynames(audit.pft_and_bare),
    )
    forcing_before = map(
        field -> phase_e_bits(getproperty(forcing.environment, field)),
        (:latitude_radians, :fertilizer_nitrogen, :deposition_nitrogen),
    )
    @test_throws ArgumentError CLASSIC._apply_stage_d1_fertilizer_and_deposition!(
        state,
        audit,
        parameters,
        forcing,
    )
    @test map(
        field -> phase_e_bits(getproperty(state.soil_nitrogen, field)),
        propertynames(state.soil_nitrogen),
    ) == soil_before
    @test map(
        field -> phase_e_bits(getproperty(audit.pft_and_bare, field)),
        propertynames(audit.pft_and_bare),
    ) == audit_before
    @test map(
        field -> phase_e_bits(getproperty(forcing.environment, field)),
        (:latitude_radians, :fertilizer_nitrogen, :deposition_nitrogen),
    ) == forcing_before

    nan_state = phase_e_state(FT)
    nan_audit = phase_e_audit(FT, FT(66))
    nan_forcing = phase_e_forcing(FT; latitude = FT(NaN))
    @test_throws ArgumentError CLASSIC._apply_stage_d1_fertilizer_and_deposition!(
        nan_state,
        nan_audit,
        parameters,
        nan_forcing,
    )
    @test all(==(FT(10)), nan_state.soil_nitrogen.ammonium)
    @test all(==(FT(66)), nan_audit.pft_and_bare.applied_fertilizer)
end
