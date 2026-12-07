using Test

include("classic_stage_d1_phase_k3.jl")

function phase_l_forcing(::Type{FT}; bad_carbon = false) where {FT}
    base = phase_k2_forcing(FT)
    stage_b_base = base.stage_c.stage_b
    cover = zeros(FT, 1, CLASSIC.N_PFTS)
    cover[1, 1] = one(FT)
    cover[1, 8] = one(FT)
    stage_b = CLASSIC.CLASSICForcing(;
        tbar = stage_b_base.tbar,
        thliq = stage_b_base.thliq,
        thice = stage_b_base.thice,
        fcancmx = cover,
        fg = stage_b_base.fg,
        rmrveg = stage_b_base.rmrveg,
        rmr = stage_b_base.rmr,
        max_annual_active_layer = stage_b_base.max_annual_active_layer,
        competition = stage_b_base.competition,
        land_use = stage_b_base.land_use,
        harvest = stage_b_base.harvest,
        turnover = stage_b_base.turnover,
        mortality = stage_b_base.mortality,
        disturbance = stage_b_base.disturbance,
    )
    stage_c = CLASSIC.CLASSICStageCForcing(
        stage_b,
        base.stage_c.water_table,
        base.stage_c.moss_npp,
        base.stage_c.permeable_layer_thickness,
        base.stage_c.leap_year,
    )
    carbon = ones(FT, 1, CLASSIC.N_PFTS)
    bad_carbon && (carbon[1, 1] = FT(NaN))
    zeros_pft = zeros(FT, 1, CLASSIC.N_PFTS)
    plant_carbon = CLASSIC.CLASSICStageD1PlantCarbonForcing(
        carbon,
        zeros_pft,
        zeros_pft,
        carbon,
        carbon,
        zeros_pft,
        zeros_pft,
        carbon,
        zeros_pft,
        zeros_pft,
    )
    leaf_litter = zeros(FT, 1, CLASSIC.N_PFTS)
    stem_litter = zeros(FT, 1, CLASSIC.N_PFTS)
    root_litter = zeros(FT, 1, CLASSIC.N_PFTS)
    leaf_litter[1, 1] = FT(963.62)
    stem_litter[1, 1] = FT(963.62)
    root_litter[1, 1] = FT(963.62)
    green_to_brown = zeros(FT, 1, CLASSIC.N_PFTS)
    brown_to_litter = zeros(FT, 1, CLASSIC.N_PFTS)
    green_to_brown[1, 8] = one(FT)
    brown_to_litter[1, 8] = FT(0.5)
    transfer = CLASSIC.CLASSICStageD1PlantTransferForcing(
        zeros_pft,
        zeros_pft,
        zeros_pft,
        leaf_litter,
        stem_litter,
        root_litter,
        zeros_pft,
        zeros_pft,
        zeros_pft,
        zeros_pft,
        zeros_pft,
        zeros_pft,
        green_to_brown,
        brown_to_litter,
    )
    return CLASSIC.CLASSICStageD1Forcing(
        stage_c,
        base.environment,
        plant_carbon,
        base.plant_nitrogen,
        transfer,
    )
end

function phase_l_plant(::Type{FT}) where {FT}
    total = fill(FT(4), 1, CLASSIC.N_PFTS)
    nonstructural = fill(FT(3), 1, CLASSIC.N_PFTS)
    structural = fill(FT(1), 1, CLASSIC.N_PFTS)
    return CLASSIC.CLASSICPlantNitrogenState(
        total,
        nonstructural,
        structural,
        fill(FT(2), 1, CLASSIC.N_PFTS),
        total,
        nonstructural,
        structural,
        total,
        nonstructural,
        structural,
        zeros(FT, 1),
    )
end

@testset "CLASSIC Stage D1 Phase L applies litterfall atomically" begin
    FT = Float64
    @test isdefined(CLASSIC, :_apply_stage_d1_litterfall!)
    isdefined(CLASSIC, :_apply_stage_d1_litterfall!) || return
    state = phase_j_state(FT)
    fill!(state.soil_nitrogen.organic_litter, FT(5))
    audit = d1_environmental_audit(FT, FT(91))
    forcing = phase_l_forcing(FT)
    plant = phase_l_plant(FT)
    forcing_before = map(
        field -> phase_k3_bits(getproperty(plant, field)),
        propertynames(plant),
    )
    result = CLASSIC._apply_stage_d1_litterfall!(
        state,
        audit,
        phase_k3_parameters(FT),
        forcing,
        plant,
    )
    @test result isa CLASSIC.CLASSICPlantNitrogenState{FT}
    @test result.green_leaf[1, 1] === FT(2)
    @test result.stem[1, 1] === FT(2)
    @test result.root[1, 1] === FT(2)
    @test state.soil_nitrogen.organic_litter[1, 1] === FT(11)
    @test audit.plant.leaf_nitrogen_litterfall[1, 1] === FT(2)
    @test audit.plant.stem_nitrogen_litterfall[1, 1] === FT(2)
    @test audit.plant.root_nitrogen_litterfall[1, 1] === FT(2)
    @test audit.plant.total_nitrogen_litterfall[1, 1] === FT(6)
    @test audit.plant.grass_green_to_brown_leaf_nitrogen[1, 8] === FT(2)
    @test audit.plant.leaf_nitrogen_litterfall[1, 8] === FT(1)
    @test result.green_leaf[1, 8] === FT(2)
    @test result.brown_leaf[1, 8] === FT(3)
    @test state.soil_nitrogen.organic_litter[1, 8] === FT(6)
    @test state.soil_nitrogen.organic_litter[1, CLASSIC.N_CATEGORIES] === FT(5)
    @test map(
        field -> phase_k3_bits(getproperty(plant, field)),
        propertynames(plant),
    ) == forcing_before

    bad_state = phase_j_state(FT)
    bad_audit = d1_environmental_audit(FT, FT(71))
    litter_before = phase_k3_bits(bad_state.soil_nitrogen.organic_litter)
    audit_before = map(
        field -> phase_k3_bits(getproperty(bad_audit.plant, field)),
        propertynames(bad_audit.plant),
    )
    @test_throws ArgumentError CLASSIC._apply_stage_d1_litterfall!(
        bad_state,
        bad_audit,
        phase_k3_parameters(FT),
        phase_l_forcing(FT; bad_carbon = true),
        plant,
    )
    @test phase_k3_bits(bad_state.soil_nitrogen.organic_litter) == litter_before
    @test map(
        field -> phase_k3_bits(getproperty(bad_audit.plant, field)),
        propertynames(bad_audit.plant),
    ) == audit_before
end
