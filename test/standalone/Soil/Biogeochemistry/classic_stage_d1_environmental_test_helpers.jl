using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

function d1_environmental_parameters(
    ::Type{FT};
    isand = zeros(Int32, 1, CLASSIC.N_SOIL_LAYERS),
    maximum_nitrification_rate = FT(0.1),
    optimal_nitrification_temperature = FT(20),
    process_depth = FT(0.25),
    nitrification_no_rate = FT(0.1),
    nitrification_n2o_rate = FT(0.2),
    spinfast = Int32(1),
    nitrogen_tolerance = FT(1e-12),
    humus_carbon_to_nitrogen_ratio = one(FT),
) where {FT}
    layer_shape = (1, CLASSIC.N_SOIL_LAYERS)
    depths = reshape(FT.(0.1:0.1:2.0), layer_shape)
    stage_b = CLASSIC.CLASSICParameters(;
        thpor = fill(FT(0.5), layer_shape),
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
        tanhq10 = FT[1.44, 0.56, 0.075, 46],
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
    scalar_values[2] = nitrogen_tolerance
    scalar_values[9] = maximum_nitrification_rate
    scalar_values[10] = optimal_nitrification_temperature
    scalar_values[11] = process_depth
    scalar_values[12] = nitrification_no_rate
    scalar_values[13] = nitrification_n2o_rate
    scalar_values[27] = humus_carbon_to_nitrogen_ratio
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

function d1_environmental_forcing(
    ::Type{FT};
    temperature = fill(FT(293.16), 1, CLASSIC.N_SOIL_LAYERS),
    liquid = fill(FT(0.505), 1, CLASSIC.N_SOIL_LAYERS),
    ice = zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
    canopy_fraction = zeros(FT, 1, CLASSIC.N_PFTS),
) where {FT}
    pool_shape = (1, CLASSIC.N_CATEGORIES, CLASSIC.N_SOIL_LAYERS)
    transfer =
        CLASSIC.StageBTransfer(zeros(FT, pool_shape), zeros(FT, pool_shape))
    stage_b = CLASSIC.CLASSICForcing(;
        tbar = temperature,
        thliq = liquid,
        thice = ice,
        fcancmx = canopy_fraction,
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
        fill(FT(0.4), 1, CLASSIC.N_SOIL_LAYERS),
        fill(FT(0.1), 1, CLASSIC.N_SOIL_LAYERS),
        zeros(FT, 1),
        FT[0.02],
        FT[0.25],
        zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
        ones(FT, 1, CLASSIC.N_PFTS),
        FT[7],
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

function d1_environmental_state(::Type{FT}) where {FT}
    soil_nitrogen = CLASSIC.CLASSICSoilNitrogenState(
        zeros(FT, 1, CLASSIC.N_CATEGORIES),
        zeros(FT, 1, CLASSIC.N_CATEGORIES),
        reshape(FT.(1:(CLASSIC.N_CATEGORIES)), 1, CLASSIC.N_CATEGORIES),
        fill(FT(20), 1, CLASSIC.N_CATEGORIES),
        FT[3],
        FT[4],
    )
    return CLASSIC.CLASSICStageD1State(
        CLASSIC._empty_stage_c_state(FT),
        soil_nitrogen,
    )
end

function d1_environmental_audit(::Type{FT}, marker) where {FT}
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

d1_environmental_bits(values::Array{Float64}) =
    copy(reinterpret(UInt64, vec(values)))
