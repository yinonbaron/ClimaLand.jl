using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

function phase_b_stage_c_state(::Type{FT}) where {FT}
    shared_shape = (1, CLASSIC.N_CATEGORIES, CLASSIC.N_SOIL_LAYERS)
    layer_shape = (1, CLASSIC.N_SOIL_LAYERS)
    return CLASSIC.CLASSICStageCState(
        CLASSIC.CLASSICState(zeros(FT, shared_shape), zeros(FT, shared_shape)),
        CLASSIC.CLASSICPeatMossCarbonState(
            zeros(FT, 1),
            zeros(FT, layer_shape),
            zeros(FT, 1),
            zeros(FT, layer_shape),
        ),
        CLASSIC.CLASSICPeatGeometryState(
            zeros(FT, 1),
            zeros(FT, layer_shape),
            zeros(FT, 1),
        ),
    )
end

function phase_b_stage_b_parameters(::Type{FT}, threshold) where {FT}
    layer_shape = (1, CLASSIC.N_SOIL_LAYERS)
    return CLASSIC.CLASSICParameters(;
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
        zero = threshold,
        tcrit = -one(FT),
        frozered = one(FT),
        r_depthredu = one(FT),
        cryodiffus = zero(FT),
        biodiffus = zero(FT),
        kterm = one(FT),
        spinfast = Int32(1),
        turbation_on = false,
    )
end

function phase_b_parameters(::Type{FT}, threshold) where {FT}
    stage_b = phase_b_stage_b_parameters(FT, threshold)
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
    scalar = CLASSIC.CLASSICStageD1ScalarParameters(
        Int32(1),
        Int32(1),
        ntuple(_ -> one(FT), 27)...,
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

function phase_b_stage_b_forcing(::Type{FT}) where {FT}
    pool_shape = (1, CLASSIC.N_CATEGORIES, CLASSIC.N_SOIL_LAYERS)
    transfer =
        CLASSIC.StageBTransfer(zeros(FT, pool_shape), zeros(FT, pool_shape))
    return CLASSIC.CLASSICForcing(;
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
end

function phase_b_forcing(::Type{FT}, plant_nitrogen) where {FT}
    stage_c = CLASSIC.CLASSICStageCForcing(
        phase_b_stage_b_forcing(FT),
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

function phase_b_pool(::Type{FT}, columns, threshold) where {FT}
    values = fill(FT(7), 1, columns)
    values[1, 1:5] .= (
        -threshold / FT(2),
        threshold / FT(2),
        -threshold,
        threshold,
        -zero(FT),
    )
    return values
end

bitwords(values::Array{Float64}) = reinterpret(UInt64, vec(copy(values)))

@testset "CLASSIC Stage D1 Phase B forms the no-moss conservation baseline" begin
    FT = Float64
    threshold = FT(1e-20)
    soil_pools =
        ntuple(_ -> phase_b_pool(FT, CLASSIC.N_CATEGORIES, threshold), 4)
    moss_litter = FT[-threshold / 2]
    upland_moss_soil = FT[-zero(FT)]
    soil_nitrogen = CLASSIC.CLASSICSoilNitrogenState(
        soil_pools...,
        moss_litter,
        upland_moss_soil,
    )
    state =
        CLASSIC.CLASSICStageD1State(phase_b_stage_c_state(FT), soil_nitrogen)

    green_leaf = phase_b_pool(FT, CLASSIC.N_PFTS, threshold)
    stem = phase_b_pool(FT, CLASSIC.N_PFTS, threshold)
    root = phase_b_pool(FT, CLASSIC.N_PFTS, threshold)
    unsanitized = ntuple(_ -> fill(-threshold / 2, 1, CLASSIC.N_PFTS), 7)
    plant_nitrogen = CLASSIC.CLASSICPlantNitrogenState(
        green_leaf,
        unsanitized[1],
        unsanitized[2],
        unsanitized[3],
        stem,
        unsanitized[4],
        unsanitized[5],
        root,
        unsanitized[6],
        unsanitized[7],
        FT[-threshold / 2],
    )
    parameters = phase_b_parameters(FT, threshold)
    forcing = phase_b_forcing(FT, plant_nitrogen)
    checkpoint = CLASSIC.CLASSICStageD1NitrogenInitializationCheckpoint(
        CLASSIC.CLASSICSoilNitrogenState(
            ntuple(_ -> zeros(FT, 1, CLASSIC.N_CATEGORIES), 4)...,
            zeros(FT, 1),
            zeros(FT, 1),
        ),
        CLASSIC.CLASSICPlantNitrogenState(
            ntuple(_ -> zeros(FT, 1, CLASSIC.N_PFTS), 10)...,
            zeros(FT, 1),
        ),
    )
    soil_before = map(bitwords, soil_pools)
    moss_before = (bitwords(moss_litter), bitwords(upland_moss_soil))
    plant_before = map(
        field -> bitwords(getproperty(plant_nitrogen, field)),
        propertynames(plant_nitrogen),
    )

    @test isdefined(CLASSIC, :_initialize_stage_d1_nitrogen!)
    isdefined(CLASSIC, :_initialize_stage_d1_nitrogen!) || return
    @test CLASSIC._initialize_stage_d1_nitrogen!(
        checkpoint,
        state,
        parameters,
        forcing,
    ) === nothing

    for field in (:organic_litter, :organic_soil, :ammonium, :nitrate)
        values = getproperty(checkpoint.soil_nitrogen, field)
        @test all(iszero, values[1, [1, 2, 5]])
        @test all(signbit(value) == false for value in values[1, [1, 2, 5]])
        @test values[1, 3] === -threshold
        @test values[1, 4] === threshold
    end
    for field in (:green_leaf, :stem, :root)
        values = getproperty(checkpoint.plant_nitrogen, field)
        @test all(iszero, values[1, [1, 2, 5]])
        @test all(signbit(value) == false for value in values[1, [1, 2, 5]])
        @test values[1, 3] === -threshold
        @test values[1, 4] === threshold
    end
    for field in (
        :green_leaf_nonstructural,
        :green_leaf_structural,
        :brown_leaf,
        :stem_nonstructural,
        :stem_structural,
        :root_nonstructural,
        :root_structural,
    )
        @test getproperty(checkpoint.plant_nitrogen, field) ==
              fill(-threshold / 2, 1, CLASSIC.N_PFTS)
    end
    @test checkpoint.soil_nitrogen.moss_litter[1] === -threshold / 2
    @test signbit(checkpoint.soil_nitrogen.upland_moss_soil[1])
    @test checkpoint.plant_nitrogen.moss_biomass[1] === -threshold / 2

    @test map(bitwords, soil_pools) == soil_before
    @test (bitwords(moss_litter), bitwords(upland_moss_soil)) == moss_before
    @test map(
        field -> bitwords(getproperty(plant_nitrogen, field)),
        propertynames(plant_nitrogen),
    ) == plant_before
    @test checkpoint.soil_nitrogen.organic_litter !==
          soil_nitrogen.organic_litter
    @test checkpoint.plant_nitrogen.green_leaf !== plant_nitrogen.green_leaf
end
