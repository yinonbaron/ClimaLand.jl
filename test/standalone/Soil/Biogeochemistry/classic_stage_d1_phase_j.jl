using Test

include("classic_stage_d1_environmental_test_helpers.jl")

function phase_j_parameters(
    ::Type{FT};
    passive_coefficient = one(FT),
    ammonium_shape = one(FT),
    nitrate_shape = one(FT),
    half_saturation = zero(FT),
    active_coefficient = one(FT),
) where {FT}
    base = d1_environmental_parameters(FT)
    scalar_values = FT[
        getproperty(base.scalar, field) for
        field in fieldnames(typeof(base.scalar))[3:end]
    ]
    scalar_values[20] = passive_coefficient
    scalar_values[21] = passive_coefficient
    scalar_values[22] = ammonium_shape
    scalar_values[23] = nitrate_shape
    scalar_values[24] = half_saturation
    scalar = CLASSIC.CLASSICStageD1ScalarParameters(
        base.scalar.fertilizer_start_day,
        base.scalar.fertilizer_end_day,
        scalar_values...,
    )
    pft_values = [copy(getproperty(base.pft, field)) for field in fieldnames(typeof(base.pft))]
    for index in 4:6
        fill!(pft_values[index], one(FT))
    end
    fill!(pft_values[13], active_coefficient)
    pft = CLASSIC.CLASSICStageD1PFTParameters(pft_values...)
    return CLASSIC.CLASSICStageD1Parameters(
        base.stage_c,
        scalar,
        pft,
        base.moss,
        base.classification,
    )
end

function phase_j_forcing(
    ::Type{FT};
    cover = zeros(FT, 1, CLASSIC.N_PFTS),
    liquid = fill(one(FT), 1, CLASSIC.N_SOIL_LAYERS),
    transpiration = zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
    root_depth = fill(FT(0.1), 1, CLASSIC.N_PFTS),
    leaf_allocation = zeros(FT, 1, CLASSIC.N_PFTS),
    stem_allocation = zeros(FT, 1, CLASSIC.N_PFTS),
    root_allocation = zeros(FT, 1, CLASSIC.N_PFTS),
    root_carbon = zeros(FT, 1, CLASSIC.N_PFTS),
) where {FT}
    base = d1_environmental_forcing(FT)
    stage_b_base = base.stage_c.stage_b
    stage_b = CLASSIC.CLASSICForcing(;
        tbar = stage_b_base.tbar,
        thliq = liquid,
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
    environment_base = base.environment
    environment = CLASSIC.CLASSICStageD1EnvironmentalForcing(
        environment_base.day_of_year,
        environment_base.latitude_radians,
        environment_base.leaf_status,
        environment_base.field_capacity,
        environment_base.wilting_point,
        environment_base.baseflow,
        environment_base.aerodynamic_conductance,
        environment_base.friction_velocity,
        transpiration,
        root_depth,
        environment_base.soil_ph,
        environment_base.fertilizer_nitrogen,
        environment_base.deposition_nitrogen,
        environment_base.atmospheric_co2,
    )
    zero_pft = zeros(FT, 1, CLASSIC.N_PFTS)
    plant_carbon = CLASSIC.CLASSICStageD1PlantCarbonForcing(
        zero_pft,
        zero_pft,
        zero_pft,
        zero_pft,
        zero_pft,
        zero_pft,
        zero_pft,
        root_carbon,
        zero_pft,
        zero_pft,
    )
    transfer = CLASSIC.CLASSICStageD1PlantTransferForcing(
        leaf_allocation,
        stem_allocation,
        root_allocation,
        ntuple(_ -> zero_pft, 11)...,
    )
    return CLASSIC.CLASSICStageD1Forcing(
        stage_c,
        environment,
        plant_carbon,
        base.plant_nitrogen,
        transfer,
    )
end

function phase_j_state(::Type{FT}; ammonium = FT(10), nitrate = FT(10)) where {FT}
    base = d1_environmental_state(FT)
    soil = base.soil_nitrogen
    nitrogen = CLASSIC.CLASSICSoilNitrogenState(
        soil.organic_litter,
        soil.organic_soil,
        fill(ammonium, 1, CLASSIC.N_CATEGORIES),
        fill(nitrate, 1, CLASSIC.N_CATEGORIES),
        soil.moss_litter,
        soil.upland_moss_soil,
    )
    return CLASSIC.CLASSICStageD1State(base.stage_c, nitrogen)
end

phase_j_bits(values::Array{Float64}) = copy(reinterpret(UInt64, vec(values)))

@testset "CLASSIC Stage D1 Phase J applies plant uptake atomically" begin
    FT = Float64
    required = (
        :CLASSICStageD1PlantExchangeCache,
        :_stage_d1_plant_exchange_cache,
        :_apply_stage_d1_plant_uptake!,
    )
    @test all(name -> isdefined(CLASSIC, name), required)
    all(name -> isdefined(CLASSIC, name), required) || return
    @test :CLASSICStageD1PlantExchangeCache ∉ names(CLASSIC)

    inactive_state = phase_j_state(FT)
    inactive_audit = d1_environmental_audit(FT, FT(91))
    inactive_cache = CLASSIC._stage_d1_plant_exchange_cache(FT)
    inactive_forcing = phase_j_forcing(FT)
    inactive_before = (
        phase_j_bits(inactive_state.soil_nitrogen.ammonium),
        phase_j_bits(inactive_state.soil_nitrogen.nitrate),
    )
    @test CLASSIC._apply_stage_d1_plant_uptake!(
        inactive_cache,
        inactive_state,
        inactive_audit,
        phase_j_parameters(FT),
        inactive_forcing,
    ) === nothing
    @test inactive_cache.uptake_ready
    for field in fieldnames(typeof(inactive_cache))[1:6]
        @test all(value -> iszero(value) && !signbit(value), getproperty(inactive_cache, field))
    end
    for field in (
        :weighted_potential_npp_nitrogen_demand,
        :potential_ammonium_uptake,
        :potential_nitrate_uptake,
        :actual_ammonium_uptake,
        :actual_nitrate_uptake,
        :total_nitrogen_uptake,
    )
        @test all(value -> iszero(value) && !signbit(value), getproperty(inactive_audit.plant, field))
    end
    @test (
        phase_j_bits(inactive_state.soil_nitrogen.ammonium),
        phase_j_bits(inactive_state.soil_nitrogen.nitrate),
    ) == inactive_before

    cover = zeros(FT, 1, CLASSIC.N_PFTS)
    cover[1, 1] = one(FT)
    cover[1, 8] = one(FT)
    leaf = zeros(FT, 1, CLASSIC.N_PFTS)
    stem = zeros(FT, 1, CLASSIC.N_PFTS)
    root = zeros(FT, 1, CLASSIC.N_PFTS)
    leaf[1, 1] = FT(0.96362)
    stem[1, 1] = FT(0.96362)
    root[1, 1] = FT(0.96362)
    leaf[1, 8] = FT(0.96362)
    stem[1, 8] = FT(0.96362)
    root[1, 8] = FT(0.96362)
    root_carbon = zeros(FT, 1, CLASSIC.N_PFTS)
    root_carbon[1, 1] = one(FT)
    root_carbon[1, 8] = one(FT)
    transpiration = zeros(FT, 1, CLASSIC.N_SOIL_LAYERS)
    transpiration[1, 1] = inv(FT(86400000))
    forcing = phase_j_forcing(
        FT;
        cover,
        transpiration,
        leaf_allocation = leaf,
        stem_allocation = stem,
        root_allocation = root,
        root_carbon,
    )
    state = phase_j_state(FT)
    audit = d1_environmental_audit(FT, FT(81))
    cache = CLASSIC._stage_d1_plant_exchange_cache(FT)
    forcing_before = map(
        field -> phase_j_bits(getproperty(forcing.plant_nitrogen, field)),
        propertynames(forcing.plant_nitrogen),
    )
    other_soil_before = map(
        field -> phase_j_bits(getproperty(state.soil_nitrogen, field)),
        (:organic_litter, :organic_soil, :moss_litter, :upland_moss_soil),
    )
    other_audit_before = map(
        field -> phase_j_bits(getproperty(audit.plant, field)),
        filter(
            field -> field ∉ (
                :weighted_potential_npp_nitrogen_demand,
                :potential_ammonium_uptake,
                :potential_nitrate_uptake,
                :actual_ammonium_uptake,
                :actual_nitrate_uptake,
                :total_nitrogen_uptake,
            ),
            propertynames(audit.plant),
        ),
    )
    CLASSIC._apply_stage_d1_plant_uptake!(
        cache,
        state,
        audit,
        phase_j_parameters(FT),
        forcing,
    )
    @test cache.leaf_npp_demand[1, 1] === one(FT)
    @test cache.stem_npp_demand[1, 1] === one(FT)
    @test cache.root_npp_demand[1, 1] === one(FT)
    @test cache.whole_plant_npp_demand[1, 1] === FT(3)
    @test cache.leaf_npp_demand[1, 8] === one(FT)
    @test iszero(cache.stem_npp_demand[1, 8])
    @test cache.root_npp_demand[1, 8] === one(FT)
    @test cache.whole_plant_npp_demand[1, 8] === FT(2)
    passive = FT(10) / FT(100000)
    @test audit.plant.potential_ammonium_uptake[1, 1] === passive
    @test audit.plant.potential_nitrate_uptake[1, 1] === passive
    @test audit.plant.actual_ammonium_uptake[1, 1] === FT(0.08)
    @test audit.plant.actual_nitrate_uptake[1, 1] === FT(0.08)
    @test cache.total_ammonium_uptake[1, 1] === passive + FT(0.08)
    @test cache.total_nitrate_uptake[1, 1] === passive + FT(0.08)
    @test audit.plant.total_nitrogen_uptake[1, 1] === FT(2) * (passive + FT(0.08))
    @test state.soil_nitrogen.ammonium[1, 1] === FT(10) - passive - FT(0.08)
    @test state.soil_nitrogen.nitrate[1, 1] === FT(10) - passive - FT(0.08)
    @test state.soil_nitrogen.ammonium[1, CLASSIC.N_CATEGORIES] === FT(10)
    @test state.soil_nitrogen.nitrate[1, CLASSIC.N_CATEGORIES] === FT(10)
    @test map(
        field -> phase_j_bits(getproperty(state.soil_nitrogen, field)),
        (:organic_litter, :organic_soil, :moss_litter, :upland_moss_soil),
    ) == other_soil_before
    @test map(
        field -> phase_j_bits(getproperty(forcing.plant_nitrogen, field)),
        propertynames(forcing.plant_nitrogen),
    ) == forcing_before
    @test map(
        field -> phase_j_bits(getproperty(audit.plant, field)),
        filter(
            field -> field ∉ (
                :weighted_potential_npp_nitrogen_demand,
                :potential_ammonium_uptake,
                :potential_nitrate_uptake,
                :actual_ammonium_uptake,
                :actual_nitrate_uptake,
                :total_nitrogen_uptake,
            ),
            propertynames(audit.plant),
        ),
    ) == other_audit_before

    shallow_depth = fill(prevfloat(FT(0.1)), 1, CLASSIC.N_PFTS)
    shallow_state = phase_j_state(FT)
    shallow_audit = d1_environmental_audit(FT, FT(71))
    shallow_cache = CLASSIC._stage_d1_plant_exchange_cache(FT)
    CLASSIC._apply_stage_d1_plant_uptake!(
        shallow_cache,
        shallow_state,
        shallow_audit,
        phase_j_parameters(FT; active_coefficient = zero(FT)),
        phase_j_forcing(FT; cover, transpiration, root_depth = shallow_depth),
    )
    @test iszero(shallow_audit.plant.potential_ammonium_uptake[1, 1])
    @test iszero(shallow_audit.plant.potential_nitrate_uptake[1, 1])

    for target_demand in (FT(0), FT(0.08))
        branch_leaf = zeros(FT, 1, CLASSIC.N_PFTS)
        branch_leaf[1, 1] = target_demand * FT(0.96362)
        branch_state = phase_j_state(FT)
        branch_audit = d1_environmental_audit(FT, FT(61))
        branch_cache = CLASSIC._stage_d1_plant_exchange_cache(FT)
        CLASSIC._apply_stage_d1_plant_uptake!(
            branch_cache,
            branch_state,
            branch_audit,
            phase_j_parameters(FT),
            phase_j_forcing(
                FT;
                cover,
                transpiration,
                leaf_allocation = branch_leaf,
                root_carbon,
            ),
        )
        expected_active = target_demand == zero(FT) ? zero(FT) : (target_demand - FT(2) * passive) / FT(2)
        @test branch_audit.plant.actual_ammonium_uptake[1, 1] ≈ expected_active
        @test branch_audit.plant.actual_nitrate_uptake[1, 1] ≈ expected_active
    end

    overdraw_transpiration = zeros(FT, 1, CLASSIC.N_SOIL_LAYERS)
    overdraw_transpiration[1, 1] = FT(200000) / FT(86400000)
    overdraw_state = phase_j_state(FT; ammonium = FT(0.01), nitrate = FT(0.01))
    overdraw_audit = d1_environmental_audit(FT, FT(51))
    overdraw_cache = CLASSIC._stage_d1_plant_exchange_cache(FT)
    CLASSIC._apply_stage_d1_plant_uptake!(
        overdraw_cache,
        overdraw_state,
        overdraw_audit,
        phase_j_parameters(FT; active_coefficient = zero(FT)),
        phase_j_forcing(FT; cover, transpiration = overdraw_transpiration),
    )
    @test overdraw_audit.plant.potential_ammonium_uptake[1, 1] ≈ FT(0.02)
    @test overdraw_audit.plant.total_nitrogen_uptake[1, 1] ≈ FT(0.04)
    @test overdraw_cache.total_ammonium_uptake[1, 1] ≈ FT(0.01)
    @test overdraw_cache.total_nitrate_uptake[1, 1] ≈ FT(0.01)
    @test iszero(overdraw_state.soil_nitrogen.ammonium[1, 1])
    @test iszero(overdraw_state.soil_nitrogen.nitrate[1, 1])

    for (bad_parameters, bad_forcing) in (
        (phase_j_parameters(FT; ammonium_shape = zero(FT)), forcing),
        (
            phase_j_parameters(FT),
            phase_j_forcing(
                FT;
                cover,
                transpiration = fill(-one(FT), 1, CLASSIC.N_SOIL_LAYERS),
            ),
        ),
    )
        bad_state = phase_j_state(FT)
        bad_audit = d1_environmental_audit(FT, FT(41))
        bad_cache = CLASSIC._stage_d1_plant_exchange_cache(FT)
        soil_before = (
            phase_j_bits(bad_state.soil_nitrogen.ammonium),
            phase_j_bits(bad_state.soil_nitrogen.nitrate),
        )
        audit_before = map(
            field -> phase_j_bits(getproperty(bad_audit.plant, field)),
            propertynames(bad_audit.plant),
        )
        cache_before = map(
            field -> field == :uptake_ready ? bad_cache.uptake_ready : phase_j_bits(getproperty(bad_cache, field)),
            fieldnames(typeof(bad_cache)),
        )
        @test_throws ArgumentError CLASSIC._apply_stage_d1_plant_uptake!(
            bad_cache,
            bad_state,
            bad_audit,
            bad_parameters,
            bad_forcing,
        )
        @test (
            phase_j_bits(bad_state.soil_nitrogen.ammonium),
            phase_j_bits(bad_state.soil_nitrogen.nitrate),
        ) == soil_before
        @test map(
            field -> phase_j_bits(getproperty(bad_audit.plant, field)),
            propertynames(bad_audit.plant),
        ) == audit_before
        @test map(
            field -> field == :uptake_ready ? bad_cache.uptake_ready : phase_j_bits(getproperty(bad_cache, field)),
            fieldnames(typeof(bad_cache)),
        ) == cache_before
    end
end
