using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

function phase_d_parameters(
    ::Type{FT};
    fixation_depth = FT(0.3),
    fixation_rate = FT(0.1),
    spinfast = Int32(2),
) where {FT}
    layer_shape = (1, CLASSIC.N_SOIL_LAYERS)
    depths = reshape(FT.(0.1:0.1:2.0), layer_shape)
    isand = zeros(Int32, layer_shape)
    isand[1, 2] = Int32(-3)
    stage_b = CLASSIC.CLASSICParameters(;
        thpor = ones(FT, layer_shape),
        psisat = ones(FT, layer_shape),
        bi = ones(FT, layer_shape),
        isand,
        zbotw = depths,
        zbot = vec(copy(depths)),
        delzw = fill(FT(0.1), layer_shape),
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
    scalar_values[5] = fixation_depth
    scalar_values[6] = fixation_rate
    scalar = CLASSIC.CLASSICStageD1ScalarParameters(
        Int32(1),
        Int32(1),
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

function phase_d_forcing(::Type{FT}, temperature) where {FT}
    pool_shape = (1, CLASSIC.N_CATEGORIES, CLASSIC.N_SOIL_LAYERS)
    transfer =
        CLASSIC.StageBTransfer(zeros(FT, pool_shape), zeros(FT, pool_shape))
    stage_b = CLASSIC.CLASSICForcing(;
        tbar = temperature,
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
        Int32(1),
        zeros(FT, 1),
        zeros(Int32, 1, CLASSIC.N_PFTS),
        ones(FT, 1, CLASSIC.N_SOIL_LAYERS),
        zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
        zeros(FT, 1),
        zeros(FT, 1),
        zeros(FT, 1),
        zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
        ones(FT, 1, CLASSIC.N_PFTS),
        ones(FT, 1),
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

function phase_d_state(::Type{FT}) where {FT}
    stage_c = CLASSIC._empty_stage_c_state(FT)
    for category in 1:(CLASSIC.N_CATEGORIES)
        stage_c.shared_pools.soilcmas[1, category, 1] = FT(category) / FT(4)
        stage_c.shared_pools.soilcmas[1, category, 2] = FT(3 * category) / FT(4)
    end
    soil_nitrogen = CLASSIC.CLASSICSoilNitrogenState(
        zeros(FT, 1, CLASSIC.N_CATEGORIES),
        fill(FT(10), 1, CLASSIC.N_CATEGORIES),
        fill(FT(2), 1, CLASSIC.N_CATEGORIES),
        fill(FT(3), 1, CLASSIC.N_CATEGORIES),
        FT[4],
        FT[5],
    )
    return CLASSIC.CLASSICStageD1State(stage_c, soil_nitrogen)
end

function phase_d_audit(::Type{FT}, marker) where {FT}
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

phase_d_bits(values::Array{Float64}) = copy(reinterpret(UInt64, vec(values)))

@testset "CLASSIC Stage D1 Phase D applies free-living BNF atomically" begin
    FT = Float64
    parameters = phase_d_parameters(FT)
    temperature = fill(FT(273.16), 1, CLASSIC.N_SOIL_LAYERS)
    forcing = phase_d_forcing(FT, temperature)
    state = phase_d_state(FT)
    audit = phase_d_audit(FT, FT(99))
    organic_before = copy(state.soil_nitrogen.organic_soil)
    other_soil_before = map(
        field -> phase_d_bits(getproperty(state.soil_nitrogen, field)),
        (:organic_litter, :ammonium, :nitrate, :moss_litter, :upland_moss_soil),
    )
    carbon_before = phase_d_bits(state.stage_c.shared_pools.soilcmas)
    temperature_before = phase_d_bits(temperature)
    other_audit_before = map(
        field -> phase_d_bits(getproperty(audit.pft_and_bare, field)),
        filter(!=(:free_living_bnf), propertynames(audit.pft_and_bare)),
    )

    @test isdefined(CLASSIC, :_apply_stage_d1_free_living_bnf!)
    isdefined(CLASSIC, :_apply_stage_d1_free_living_bnf!) || return
    @test CLASSIC._apply_stage_d1_free_living_bnf!(
        state,
        audit,
        parameters,
        forcing,
    ) === nothing

    base_fixation = FT(0.0037136789107166941)
    expected_fixation = reshape(
        [base_fixation * FT(category) for category in 1:(CLASSIC.N_CATEGORIES)],
        1,
        CLASSIC.N_CATEGORIES,
    )
    @test audit.pft_and_bare.free_living_bnf == expected_fixation
    @test state.soil_nitrogen.organic_soil ==
          organic_before .+ FT(2) .* expected_fixation
    @test audit.pft_and_bare.free_living_bnf[1, 1] === base_fixation
    @test audit.pft_and_bare.free_living_bnf[1, CLASSIC.N_CATEGORIES] ===
          base_fixation * FT(CLASSIC.N_CATEGORIES)
    @test map(
        field -> phase_d_bits(getproperty(state.soil_nitrogen, field)),
        (:organic_litter, :ammonium, :nitrate, :moss_litter, :upland_moss_soil),
    ) == other_soil_before
    @test phase_d_bits(state.stage_c.shared_pools.soilcmas) == carbon_before
    @test phase_d_bits(temperature) == temperature_before
    @test map(
        field -> phase_d_bits(getproperty(audit.pft_and_bare, field)),
        filter(!=(:free_living_bnf), propertynames(audit.pft_and_bare)),
    ) == other_audit_before

    missing_bracket_parameters =
        phase_d_parameters(FT; fixation_depth = FT(0.1))
    missing_bracket_state = phase_d_state(FT)
    missing_bracket_audit = phase_d_audit(FT, FT(77))
    missing_state_before =
        phase_d_bits(missing_bracket_state.soil_nitrogen.organic_soil)
    missing_audit_before =
        phase_d_bits(missing_bracket_audit.pft_and_bare.free_living_bnf)
    @test_throws ArgumentError CLASSIC._apply_stage_d1_free_living_bnf!(
        missing_bracket_state,
        missing_bracket_audit,
        missing_bracket_parameters,
        forcing,
    )
    @test phase_d_bits(missing_bracket_state.soil_nitrogen.organic_soil) ==
          missing_state_before
    @test phase_d_bits(missing_bracket_audit.pft_and_bare.free_living_bnf) ==
          missing_audit_before

    nonfinite_temperature = copy(temperature)
    nonfinite_temperature[1, 1] = FT(NaN)
    nonfinite_forcing = phase_d_forcing(FT, nonfinite_temperature)
    nonfinite_state = phase_d_state(FT)
    nonfinite_audit = phase_d_audit(FT, FT(55))
    nonfinite_state_before =
        phase_d_bits(nonfinite_state.soil_nitrogen.organic_soil)
    nonfinite_audit_before =
        phase_d_bits(nonfinite_audit.pft_and_bare.free_living_bnf)
    @test_throws ArgumentError CLASSIC._apply_stage_d1_free_living_bnf!(
        nonfinite_state,
        nonfinite_audit,
        parameters,
        nonfinite_forcing,
    )
    @test phase_d_bits(nonfinite_state.soil_nitrogen.organic_soil) ==
          nonfinite_state_before
    @test phase_d_bits(nonfinite_audit.pft_and_bare.free_living_bnf) ==
          nonfinite_audit_before
end
