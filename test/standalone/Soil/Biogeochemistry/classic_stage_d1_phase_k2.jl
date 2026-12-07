using Test

include("classic_stage_d1_phase_k1.jl")

function phase_k2_parameters(
    ::Type{FT};
    resorption = FT(0.5),
    minimum_nonstructural = FT(0.25),
) where {FT}
    base = phase_k1_parameters(FT)
    pft_values = [
        copy(getproperty(base.pft, field)) for
        field in fieldnames(typeof(base.pft))
    ]
    for index in 7:9
        fill!(pft_values[index], minimum_nonstructural)
    end
    fill!(pft_values[14], resorption)
    pft = CLASSIC.CLASSICStageD1PFTParameters(pft_values...)
    return CLASSIC.CLASSICStageD1Parameters(
        base.stage_c,
        base.scalar,
        pft,
        base.moss,
        base.classification,
    )
end

function phase_k2_forcing(
    ::Type{FT};
    cover = ones(FT, 1, CLASSIC.N_PFTS),
    day = Int32(200),
    latitude = FT(0.5),
    leaf_status = fill(Int32(2), 1, CLASSIC.N_PFTS),
    leaf_litterfall = zeros(FT, 1, CLASSIC.N_PFTS),
    leaf_reallocation = zeros(FT, 1, CLASSIC.N_PFTS),
    green_leaf_carbon = ones(FT, 1, CLASSIC.N_PFTS),
    green_leaf_nitrogen = fill(FT(4), 1, CLASSIC.N_PFTS),
    green_leaf_nonstructural = fill(FT(3), 1, CLASSIC.N_PFTS),
    green_leaf_structural = fill(FT(1), 1, CLASSIC.N_PFTS),
    stem_nitrogen = fill(FT(4), 1, CLASSIC.N_PFTS),
    stem_nonstructural = fill(FT(3), 1, CLASSIC.N_PFTS),
    stem_structural = fill(FT(1), 1, CLASSIC.N_PFTS),
    root_nitrogen = fill(FT(4), 1, CLASSIC.N_PFTS),
    root_nonstructural = fill(FT(3), 1, CLASSIC.N_PFTS),
    root_structural = fill(FT(1), 1, CLASSIC.N_PFTS),
) where {FT}
    base = phase_k1_forcing(FT)
    stage_b_base = base.stage_c.stage_b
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
    environment_base = base.environment
    environment = CLASSIC.CLASSICStageD1EnvironmentalForcing(
        day,
        FT[latitude],
        leaf_status,
        environment_base.field_capacity,
        environment_base.wilting_point,
        environment_base.baseflow,
        environment_base.aerodynamic_conductance,
        environment_base.friction_velocity,
        environment_base.transpiration_water_flux,
        environment_base.root_depth,
        environment_base.soil_ph,
        environment_base.fertilizer_nitrogen,
        environment_base.deposition_nitrogen,
        environment_base.atmospheric_co2,
    )
    carbon_base = base.plant_carbon
    plant_carbon = CLASSIC.CLASSICStageD1PlantCarbonForcing(
        green_leaf_carbon,
        carbon_base.green_leaf_nonstructural,
        carbon_base.green_leaf_structural,
        carbon_base.brown_leaf,
        carbon_base.stem,
        carbon_base.stem_nonstructural,
        carbon_base.stem_structural,
        carbon_base.root,
        carbon_base.root_nonstructural,
        carbon_base.root_structural,
    )
    plant_nitrogen = CLASSIC.CLASSICPlantNitrogenState(
        green_leaf_nitrogen,
        green_leaf_nonstructural,
        green_leaf_structural,
        base.plant_nitrogen.brown_leaf,
        stem_nitrogen,
        stem_nonstructural,
        stem_structural,
        root_nitrogen,
        root_nonstructural,
        root_structural,
        base.plant_nitrogen.moss_biomass,
    )
    transfer_base = base.plant_transfer
    transfer = CLASSIC.CLASSICStageD1PlantTransferForcing(
        transfer_base.leaf_carbon_allocation,
        transfer_base.stem_carbon_allocation,
        transfer_base.root_carbon_allocation,
        leaf_litterfall,
        transfer_base.stem_carbon_litterfall,
        transfer_base.root_carbon_litterfall,
        leaf_reallocation,
        transfer_base.green_leaf_area_index,
        transfer_base.leaf_status_threshold,
        transfer_base.leaf_nonstructural_to_structural_carbon,
        transfer_base.stem_nonstructural_to_structural_carbon,
        transfer_base.root_nonstructural_to_structural_carbon,
        transfer_base.grass_green_to_brown_leaf_carbon,
        transfer_base.grass_brown_leaf_to_litter_carbon,
    )
    return CLASSIC.CLASSICStageD1Forcing(
        stage_c,
        environment,
        plant_carbon,
        plant_nitrogen,
        transfer,
    )
end

function phase_k2_input_caches(::Type{FT}) where {FT}
    uptake = phase_k1_uptake_cache(
        FT;
        demand = zero(FT),
        ammonium_uptake = zero(FT),
    )
    allocation = CLASSIC._stage_d1_allocation_cache(FT)
    allocation.symbiotic_bnf_ready = true
    return uptake, allocation
end

phase_k2_bits(values::Array{Float64}) = copy(reinterpret(UInt64, vec(values)))

@testset "CLASSIC Stage D1 Phase K2 caches allocation fluxes" begin
    FT = Float64
    required = (
        :CLASSICStageD1AllocationFluxCache,
        :_stage_d1_allocation_flux_cache,
        :_calculate_stage_d1_allocation_fluxes!,
    )
    @test all(name -> isdefined(CLASSIC, name), required)
    all(name -> isdefined(CLASSIC, name), required) || return
    @test :CLASSICStageD1AllocationFluxCache ∉ names(CLASSIC)

    uptake, symbiotic = phase_k2_input_caches(FT)
    uptake.leaf_npp_demand[1, 1] = FT(1)
    uptake.stem_npp_demand[1, 1] = FT(2)
    uptake.root_npp_demand[1, 1] = FT(3)
    uptake.whole_plant_npp_demand[1, 1] = FT(6)
    uptake.total_ammonium_uptake[1, 1] = FT(0.4)
    uptake.total_nitrate_uptake[1, 1] = FT(0.2)
    symbiotic.natural_bnf[1, 1] = FT(0.4)
    fluxes = CLASSIC._stage_d1_allocation_flux_cache(FT)
    forcing = phase_k2_forcing(FT)
    forcing_before = map(
        field -> phase_k2_bits(getproperty(forcing.plant_nitrogen, field)),
        propertynames(forcing.plant_nitrogen),
    )
    @test CLASSIC._calculate_stage_d1_allocation_fluxes!(
        fluxes,
        uptake,
        symbiotic,
        phase_k2_parameters(FT),
        forcing,
    ) === nothing
    @test fluxes.allocation_fluxes_ready
    @test fluxes.leaf_allocation[1, 1] ≈ FT(1) / FT(6)
    @test fluxes.stem_allocation[1, 1] ≈ FT(2) / FT(6)
    @test fluxes.root_allocation[1, 1] ≈ FT(3) / FT(6)
    @test fluxes.leaf_net_change[1, 1] ≈ fluxes.leaf_allocation[1, 1]
    @test fluxes.stem_net_change[1, 1] ≈ fluxes.stem_allocation[1, 1]
    @test fluxes.root_net_change[1, 1] ≈ fluxes.root_allocation[1, 1]
    @test map(
        field -> phase_k2_bits(getproperty(forcing.plant_nitrogen, field)),
        propertynames(forcing.plant_nitrogen),
    ) == forcing_before

    leaf_off_status = fill(Int32(2), 1, CLASSIC.N_PFTS)
    leaf_off_status[1, 2] = Int32(3)
    off_uptake, off_symbiotic = phase_k2_input_caches(FT)
    off_uptake.leaf_npp_demand[1, 2] = FT(1)
    off_uptake.stem_npp_demand[1, 2] = FT(2)
    off_uptake.root_npp_demand[1, 2] = FT(3)
    off_uptake.whole_plant_npp_demand[1, 2] = FT(6)
    off_uptake.total_ammonium_uptake[1, 2] = FT(0.5)
    off_fluxes = CLASSIC._stage_d1_allocation_flux_cache(FT)
    CLASSIC._calculate_stage_d1_allocation_fluxes!(
        off_fluxes,
        off_uptake,
        off_symbiotic,
        phase_k2_parameters(FT),
        phase_k2_forcing(FT; leaf_status = leaf_off_status),
    )
    @test iszero(off_fluxes.leaf_allocation[1, 2])
    @test off_fluxes.stem_allocation[1, 2] ≈ FT(0.2)
    @test off_fluxes.root_allocation[1, 2] ≈ FT(0.3)

    no_demand_uptake, no_demand_symbiotic = phase_k2_input_caches(FT)
    no_demand_uptake.total_ammonium_uptake[1, 1] = FT(0.6)
    no_demand_fluxes = CLASSIC._stage_d1_allocation_flux_cache(FT)
    CLASSIC._calculate_stage_d1_allocation_fluxes!(
        no_demand_fluxes,
        no_demand_uptake,
        no_demand_symbiotic,
        phase_k2_parameters(FT),
        forcing,
    )
    @test no_demand_fluxes.leaf_allocation[1, 1] ≈ FT(0.2)
    @test no_demand_fluxes.stem_allocation[1, 1] ≈ FT(0.2)
    @test no_demand_fluxes.root_allocation[1, 1] ≈ FT(0.2)

    litter = zeros(FT, 1, CLASSIC.N_PFTS)
    litter[1, 2] = FT(963.62)
    resorption_fluxes = CLASSIC._stage_d1_allocation_flux_cache(FT)
    CLASSIC._calculate_stage_d1_allocation_fluxes!(
        resorption_fluxes,
        phase_k2_input_caches(FT)...,
        phase_k2_parameters(FT),
        phase_k2_forcing(FT; leaf_litterfall = litter),
    )
    @test resorption_fluxes.stem_resorption[1, 2] ≈ FT(0.5)
    @test resorption_fluxes.root_resorption[1, 2] ≈ FT(0.5)
    @test resorption_fluxes.leaf_net_change[1, 2] ≈ FT(-1)
    @test resorption_fluxes.stem_net_change[1, 2] ≈ FT(0.5)
    @test resorption_fluxes.root_net_change[1, 2] ≈ FT(0.5)

    reallocation = zeros(FT, 1, CLASSIC.N_PFTS)
    reallocation[1, 2] = FT(2)
    reallocation[1, 8] = FT(1)
    onset_fluxes = CLASSIC._stage_d1_allocation_flux_cache(FT)
    CLASSIC._calculate_stage_d1_allocation_fluxes!(
        onset_fluxes,
        phase_k2_input_caches(FT)...,
        phase_k2_parameters(FT),
        phase_k2_forcing(FT; leaf_reallocation = reallocation),
    )
    @test onset_fluxes.stem_to_leaf_reallocation[1, 2] ≈ one(FT)
    @test onset_fluxes.root_to_leaf_reallocation[1, 2] ≈ one(FT)
    @test iszero(onset_fluxes.stem_to_leaf_reallocation[1, 8])
    @test onset_fluxes.root_to_leaf_reallocation[1, 8] ≈ one(FT)

    for (bad_uptake, bad_symbiotic, bad_forcing) in (
        (
            phase_k1_uptake_cache(FT; ready = false),
            phase_k2_input_caches(FT)[2],
            forcing,
        ),
        (
            phase_k2_input_caches(FT)[1],
            CLASSIC._stage_d1_allocation_cache(FT),
            forcing,
        ),
        (
            phase_k2_input_caches(FT)...,
            phase_k2_forcing(
                FT;
                green_leaf_nitrogen = fill(FT(NaN), 1, CLASSIC.N_PFTS),
            ),
        ),
    )
        bad_fluxes = CLASSIC._stage_d1_allocation_flux_cache(FT)
        for field in fieldnames(typeof(bad_fluxes))[1:10]
            fill!(getproperty(bad_fluxes, field), FT(11))
        end
        before = map(
            field -> field == :allocation_fluxes_ready ? bad_fluxes.allocation_fluxes_ready : phase_k2_bits(getproperty(bad_fluxes, field)),
            fieldnames(typeof(bad_fluxes)),
        )
        @test_throws ArgumentError CLASSIC._calculate_stage_d1_allocation_fluxes!(
            bad_fluxes,
            bad_uptake,
            bad_symbiotic,
            phase_k2_parameters(FT),
            bad_forcing,
        )
        @test map(
            field -> field == :allocation_fluxes_ready ? bad_fluxes.allocation_fluxes_ready : phase_k2_bits(getproperty(bad_fluxes, field)),
            fieldnames(typeof(bad_fluxes)),
        ) == before
    end
end
