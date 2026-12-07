using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

function phase_a_stage_b_parameters(::Type{FT}) where {FT}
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
        zero = FT(1e-20),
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

function phase_a_parameters(::Type{FT}) where {FT}
    stage_c = CLASSIC.CLASSICStageCParameters(
        phase_a_stage_b_parameters(FT),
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
    scalar_values = collect(FT, 1:27)
    scalar_values[1] = FT(500)
    scalar_values[4] = FT(300)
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

function phase_a_stage_b_forcing(::Type{FT}) where {FT}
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

function phase_a_forcing(
    ::Type{FT},
    plant_carbon,
    plant_nitrogen,
    leaf_status,
) where {FT}
    stage_c = CLASSIC.CLASSICStageCForcing(
        phase_a_stage_b_forcing(FT),
        zeros(FT, 1),
        zeros(FT, 1),
        ones(FT, 1, CLASSIC.N_SOIL_LAYERS),
        Int32(0),
    )
    environment = CLASSIC.CLASSICStageD1EnvironmentalForcing(
        Int32(1),
        zeros(FT, 1),
        leaf_status,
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

function phase_a_audit(::Type{FT}, marker) where {FT}
    stage_c = CLASSIC._empty_stage_c_transition(FT).audit
    stage_c.moss_litterfall .= marker
    pft_and_bare = CLASSIC.CLASSICStageD1PFTAndBareAudit(
        ntuple(_ -> fill(marker, 1, CLASSIC.N_CATEGORIES), 25)...,
    )
    plant = CLASSIC.CLASSICStageD1PlantAudit(
        ntuple(_ -> fill(marker, 1, CLASSIC.N_PFTS), 30)...,
    )
    moss = CLASSIC.CLASSICStageD1MossAudit(ntuple(_ -> fill(marker, 1), 9)...)
    budgets = CLASSIC.CLASSICStageD1BudgetAudit(
        fill(marker, 1, CLASSIC.N_CATEGORIES),
        fill(marker, 1, CLASSIC.N_CATEGORIES),
        fill(marker, 1, CLASSIC.N_PFTS),
        fill(marker, 1, CLASSIC.N_CATEGORIES),
        fill(marker, 1),
    )
    return CLASSIC.CLASSICStageD1Audit(
        stage_c,
        pft_and_bare,
        plant,
        moss,
        budgets,
    )
end

function positive_zeros(values)
    return all(value -> iszero(value) && !signbit(value), values)
end

@testset "CLASSIC Stage D1 Phase A initializes no-moss audit and C:N" begin
    FT = Float64
    state_stage_c = CLASSIC._empty_stage_c_state(FT)
    state_stage_c.shared_pools.litrmass[1, 1, 1] = FT(0.006)
    state_stage_c.shared_pools.soilcmas[1, 1, 1] = FT(0.008)
    state_stage_c.shared_pools.litrmass[1, 2, 1] = FT(0.01)
    state_stage_c.shared_pools.soilcmas[1, 2, 1] = FT(0.01)
    state_stage_c.shared_pools.litrmass[1, 3, 1] = FT(0.000001)
    state_stage_c.shared_pools.soilcmas[1, 3, 1] = FT(0.000001)

    soil_pools = ntuple(_ -> zeros(FT, 1, CLASSIC.N_CATEGORIES), 4)
    soil_pools[1][1, 1:3] .= FT[2, 0.001, 1]
    soil_pools[2][1, 1:3] .= FT[4, 0.001, 1]
    soil_nitrogen =
        CLASSIC.CLASSICSoilNitrogenState(soil_pools..., FT[2], FT[4])
    state = CLASSIC.CLASSICStageD1State(state_stage_c, soil_nitrogen)

    plant_carbon_pools = ntuple(_ -> zeros(FT, 1, CLASSIC.N_PFTS), 10)
    green_leaf_c, brown_leaf_c, stem_c, root_c = plant_carbon_pools[1],
    plant_carbon_pools[4],
    plant_carbon_pools[5],
    plant_carbon_pools[8]
    green_leaf_c[1, 1] = FT(0.004)
    brown_leaf_c[1, 1] = FT(0.002)
    stem_c[1, 1] = FT(0.006)
    root_c[1, 1] = FT(0.008)
    green_leaf_c[1, 2] = FT(0.004)
    green_leaf_c[1, 3] = FT(0.004)
    green_leaf_c[1, 4] = FT(0.000001)
    stem_c[1, 8] = FT(0.006)
    plant_carbon =
        CLASSIC.CLASSICStageD1PlantCarbonForcing(plant_carbon_pools...)

    plant_nitrogen_pools = ntuple(_ -> zeros(FT, 1, CLASSIC.N_PFTS), 10)
    green_leaf_n, brown_leaf_n, stem_n, root_n = plant_nitrogen_pools[1],
    plant_nitrogen_pools[4],
    plant_nitrogen_pools[5],
    plant_nitrogen_pools[8]
    green_leaf_n[1, 1] = FT(2)
    brown_leaf_n[1, 1] = FT(1)
    stem_n[1, 1] = FT(2)
    root_n[1, 1] = FT(4)
    green_leaf_n[1, 2] = FT(2)
    green_leaf_n[1, 3] = FT(0.001)
    green_leaf_n[1, 4] = FT(2)
    stem_n[1, 8] = FT(2)
    plant_nitrogen =
        CLASSIC.CLASSICPlantNitrogenState(plant_nitrogen_pools..., FT[2])
    leaf_status = zeros(Int32, 1, CLASSIC.N_PFTS)
    leaf_status[1, 2] = Int32(4)
    forcing = phase_a_forcing(FT, plant_carbon, plant_nitrogen, leaf_status)
    parameters = phase_a_parameters(FT)
    audit = phase_a_audit(FT, FT(99))
    state_before = map(copy, soil_pools)
    plant_n_before = map(copy, plant_nitrogen_pools)
    plant_c_before = map(copy, plant_carbon_pools)

    @test isdefined(CLASSIC, :_initialize_stage_d1_phase_a!)
    isdefined(CLASSIC, :_initialize_stage_d1_phase_a!) || return
    @test CLASSIC._initialize_stage_d1_phase_a!(
        audit,
        state,
        parameters,
        forcing,
    ) === nothing

    @test audit.stage_c.moss_litterfall == FT[99]
    pft_ratios =
        (:litter_carbon_to_nitrogen_ratio, :humus_carbon_to_nitrogen_ratio)
    plant_ratios = (
        :leaf_carbon_to_nitrogen_ratio,
        :stem_carbon_to_nitrogen_ratio,
        :root_carbon_to_nitrogen_ratio,
        :whole_plant_carbon_to_nitrogen_ratio,
    )
    moss_ratios = (
        :litter_carbon_to_nitrogen_ratio,
        :humus_carbon_to_nitrogen_ratio,
        :live_carbon_to_nitrogen_ratio,
    )
    for field in setdiff(propertynames(audit.pft_and_bare), pft_ratios)
        @test positive_zeros(getproperty(audit.pft_and_bare, field))
    end
    for field in setdiff(propertynames(audit.plant), plant_ratios)
        @test positive_zeros(getproperty(audit.plant, field))
    end
    for field in setdiff(propertynames(audit.moss), moss_ratios)
        @test positive_zeros(getproperty(audit.moss, field))
    end
    for field in propertynames(audit.budgets)
        @test positive_zeros(getproperty(audit.budgets, field))
    end

    expected_litter = fill(FT(500), 1, CLASSIC.N_CATEGORIES)
    expected_humus = fill(FT(500), 1, CLASSIC.N_CATEGORIES)
    expected_litter[1, 1] = FT(3)
    expected_humus[1, 1] = FT(2)
    @test audit.pft_and_bare.litter_carbon_to_nitrogen_ratio == expected_litter
    @test audit.pft_and_bare.humus_carbon_to_nitrogen_ratio == expected_humus

    expected_leaf = fill(FT(500), 1, CLASSIC.N_PFTS)
    expected_stem = fill(FT(500), 1, CLASSIC.N_PFTS)
    expected_root = fill(FT(500), 1, CLASSIC.N_PFTS)
    expected_whole = fill(FT(500), 1, CLASSIC.N_PFTS)
    expected_leaf[1, 1] = FT(2)
    expected_stem[1, 1] = FT(3)
    expected_root[1, 1] = FT(2)
    expected_whole[1, 1] = FT(20) / FT(9)
    expected_whole[1, 2] = FT(2)
    expected_whole[1, 8] = FT(3)
    @test audit.plant.leaf_carbon_to_nitrogen_ratio == expected_leaf
    @test audit.plant.stem_carbon_to_nitrogen_ratio == expected_stem
    @test audit.plant.root_carbon_to_nitrogen_ratio == expected_root
    @test audit.plant.whole_plant_carbon_to_nitrogen_ratio == expected_whole
    @test audit.moss.litter_carbon_to_nitrogen_ratio == FT[300]
    @test audit.moss.humus_carbon_to_nitrogen_ratio == FT[300]
    @test audit.moss.live_carbon_to_nitrogen_ratio == FT[300]

    @test map(copy, soil_pools) == state_before
    @test map(copy, plant_nitrogen_pools) == plant_n_before
    @test map(copy, plant_carbon_pools) == plant_c_before
end
