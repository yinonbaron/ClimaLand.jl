using Test

include("classic_stage_d1_phase_j.jl")

function phase_k1_parameters(
    ::Type{FT};
    rate = FT(2),
    maximum_fraction = FT(0.25),
    response_shape = FT(0.1),
    carbon_cost = zero(FT),
    first_layer_code = Int32(0),
) where {FT}
    base = phase_j_parameters(FT)
    stage_b_base = base.stage_c.stage_b
    soil_codes = copy(stage_b_base.isand)
    soil_codes[1, 1] = first_layer_code
    stage_b = CLASSIC.CLASSICParameters(;
        thpor = stage_b_base.thpor,
        psisat = stage_b_base.psisat,
        bi = stage_b_base.bi,
        isand = soil_codes,
        zbotw = stage_b_base.zbotw,
        zbot = stage_b_base.zbot,
        delzw = stage_b_base.delzw,
        sort = stage_b_base.sort,
        bsratelt = stage_b_base.bsratelt,
        bsratesc = stage_b_base.bsratesc,
        humicfac = stage_b_base.humicfac,
        bsratelt_g = stage_b_base.bsratelt_g,
        bsratesc_g = stage_b_base.bsratesc_g,
        humicfac_bg = stage_b_base.humicfac_bg,
        tanhq10 = stage_b_base.tanhq10,
        deltat = stage_b_base.deltat,
        tfrez = stage_b_base.tfrez,
        zero = stage_b_base.zero,
        tcrit = stage_b_base.tcrit,
        frozered = stage_b_base.frozered,
        r_depthredu = stage_b_base.r_depthredu,
        cryodiffus = stage_b_base.cryodiffus,
        biodiffus = stage_b_base.biodiffus,
        kterm = stage_b_base.kterm,
        spinfast = stage_b_base.spinfast,
        turbation_on = stage_b_base.turbation_on,
    )
    stage_c = CLASSIC.CLASSICStageCParameters(
        stage_b,
        base.stage_c.peat_base_soil_rate,
        base.stage_c.moss_litter_rate,
        base.stage_c.moss_soil_rate,
        base.stage_c.moss_humification,
        base.stage_c.moss_mortality,
        base.stage_c.minimum_decomposition_temperature,
        base.stage_c.static_peat_depth,
        base.stage_c.peatland_type,
        base.stage_c.moss_type,
    )
    scalar_values = FT[
        getproperty(base.scalar, field) for
        field in fieldnames(typeof(base.scalar))[3:end]
    ]
    scalar_values[25] = carbon_cost
    scalar = CLASSIC.CLASSICStageD1ScalarParameters(
        base.scalar.fertilizer_start_day,
        base.scalar.fertilizer_end_day,
        scalar_values...,
    )
    pft_values = [copy(getproperty(base.pft, field)) for field in fieldnames(typeof(base.pft))]
    fill!(pft_values[18], rate)
    fill!(pft_values[19], maximum_fraction)
    fill!(pft_values[20], response_shape)
    pft = CLASSIC.CLASSICStageD1PFTParameters(pft_values...)
    return CLASSIC.CLASSICStageD1Parameters(
        stage_c,
        scalar,
        pft,
        base.moss,
        base.classification,
    )
end

function phase_k1_forcing(
    ::Type{FT};
    temperature = FT(305.87),
    root_allocation = fill(one(FT), 1, CLASSIC.N_PFTS),
    root_nonstructural_carbon = fill(one(FT), 1, CLASSIC.N_PFTS),
) where {FT}
    base = phase_j_forcing(FT; root_allocation)
    stage_b_base = base.stage_c.stage_b
    stage_b = CLASSIC.CLASSICForcing(;
        tbar = fill(temperature, 1, CLASSIC.N_SOIL_LAYERS),
        thliq = stage_b_base.thliq,
        thice = stage_b_base.thice,
        fcancmx = stage_b_base.fcancmx,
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
    zero_pft = zeros(FT, 1, CLASSIC.N_PFTS)
    plant_carbon = CLASSIC.CLASSICStageD1PlantCarbonForcing(
        zero_pft,
        zero_pft,
        zero_pft,
        zero_pft,
        zero_pft,
        zero_pft,
        zero_pft,
        zero_pft,
        root_nonstructural_carbon,
        zero_pft,
    )
    return CLASSIC.CLASSICStageD1Forcing(
        stage_c,
        base.environment,
        plant_carbon,
        base.plant_nitrogen,
        base.plant_transfer,
    )
end

function phase_k1_uptake_cache(
    ::Type{FT};
    demand = FT(2),
    ammonium_uptake = FT(0.5),
    nitrate_uptake = FT(0),
    ready = true,
) where {FT}
    cache = CLASSIC._stage_d1_plant_exchange_cache(FT)
    fill!(cache.whole_plant_npp_demand, demand)
    fill!(cache.total_ammonium_uptake, ammonium_uptake)
    fill!(cache.total_nitrate_uptake, nitrate_uptake)
    cache.uptake_ready = ready
    return cache
end

phase_k1_bits(values::Array{Float64}) = copy(reinterpret(UInt64, vec(values)))

@testset "CLASSIC Stage D1 Phase K1 caches stress and symbiotic BNF" begin
    FT = Float64
    required = (
        :CLASSICStageD1AllocationCache,
        :_stage_d1_allocation_cache,
        :_calculate_stage_d1_symbiotic_bnf!,
    )
    @test all(name -> isdefined(CLASSIC, name), required)
    all(name -> isdefined(CLASSIC, name), required) || return
    @test :CLASSICStageD1AllocationCache ∉ names(CLASSIC)

    uptake = phase_k1_uptake_cache(FT)
    allocation = CLASSIC._stage_d1_allocation_cache(FT)
    forcing = phase_k1_forcing(FT)
    forcing_before = (
        phase_k1_bits(forcing.plant_carbon.root_nonstructural),
        phase_k1_bits(forcing.plant_transfer.root_carbon_allocation),
        phase_k1_bits(forcing.stage_c.stage_b.tbar),
    )
    uptake_before = map(
        field -> field == :uptake_ready ? uptake.uptake_ready : phase_k1_bits(getproperty(uptake, field)),
        fieldnames(typeof(uptake)),
    )
    @test CLASSIC._calculate_stage_d1_symbiotic_bnf!(
        allocation,
        uptake,
        phase_k1_parameters(FT),
        forcing,
    ) === nothing
    @test allocation.symbiotic_bnf_ready
    @test all(==(FT(0.75)), allocation.nitrogen_stress)
    @test allocation.natural_bnf[1, 1] ≈ FT(1.7)
    @test allocation.anthropogenic_bnf[1, 1] === zero(FT)
    @test allocation.natural_bnf[1, 6] === zero(FT)
    @test allocation.anthropogenic_bnf[1, 6] ≈ FT(1.6)
    @test allocation.natural_bnf[1, 7] === zero(FT)
    @test allocation.anthropogenic_bnf[1, 7] ≈ FT(1.6)
    @test allocation.natural_bnf[1, 8] ≈ FT(1.7)
    @test (
        phase_k1_bits(forcing.plant_carbon.root_nonstructural),
        phase_k1_bits(forcing.plant_transfer.root_carbon_allocation),
        phase_k1_bits(forcing.stage_c.stage_b.tbar),
    ) == forcing_before
    @test map(
        field -> field == :uptake_ready ? uptake.uptake_ready : phase_k1_bits(getproperty(uptake, field)),
        fieldnames(typeof(uptake)),
    ) == uptake_before

    capped = CLASSIC._stage_d1_allocation_cache(FT)
    CLASSIC._calculate_stage_d1_symbiotic_bnf!(
        capped,
        uptake,
        phase_k1_parameters(FT; carbon_cost = FT(1000)),
        forcing,
    )
    @test capped.natural_bnf[1, 1] === FT(0.25)
    @test capped.anthropogenic_bnf[1, 6] === FT(0.25)

    for (parameters, branch_forcing) in (
        (
            phase_k1_parameters(FT),
            phase_k1_forcing(FT; temperature = FT(273.16)),
        ),
        (
            phase_k1_parameters(FT; first_layer_code = Int32(-3)),
            forcing,
        ),
        (
            phase_k1_parameters(FT),
            phase_k1_forcing(
                FT;
                root_allocation = zeros(FT, 1, CLASSIC.N_PFTS),
            ),
        ),
    )
        branch = CLASSIC._stage_d1_allocation_cache(FT)
        CLASSIC._calculate_stage_d1_symbiotic_bnf!(
            branch,
            uptake,
            parameters,
            branch_forcing,
        )
        @test all(value -> iszero(value) && !signbit(value), branch.natural_bnf)
        @test all(value -> iszero(value) && !signbit(value), branch.anthropogenic_bnf)
    end

    no_demand = CLASSIC._stage_d1_allocation_cache(FT)
    CLASSIC._calculate_stage_d1_symbiotic_bnf!(
        no_demand,
        phase_k1_uptake_cache(FT; demand = zero(FT)),
        phase_k1_parameters(FT),
        forcing,
    )
    @test all(value -> iszero(value) && !signbit(value), no_demand.nitrogen_stress)
    @test no_demand.natural_bnf[1, 1] ≈ FT(0.2)

    for (bad_uptake, bad_parameters, bad_forcing) in (
        (
            phase_k1_uptake_cache(FT; ready = false),
            phase_k1_parameters(FT),
            forcing,
        ),
        (
            uptake,
            phase_k1_parameters(FT; rate = FT(NaN)),
            forcing,
        ),
        (
            uptake,
            phase_k1_parameters(FT),
            phase_k1_forcing(
                FT;
                root_nonstructural_carbon = fill(
                    FT(NaN),
                    1,
                    CLASSIC.N_PFTS,
                ),
            ),
        ),
    )
        bad_allocation = CLASSIC._stage_d1_allocation_cache(FT)
        fill!(bad_allocation.nitrogen_stress, FT(11))
        fill!(bad_allocation.natural_bnf, FT(12))
        fill!(bad_allocation.anthropogenic_bnf, FT(13))
        allocation_before = map(
            field -> field == :symbiotic_bnf_ready ? bad_allocation.symbiotic_bnf_ready : phase_k1_bits(getproperty(bad_allocation, field)),
            fieldnames(typeof(bad_allocation)),
        )
        @test_throws ArgumentError CLASSIC._calculate_stage_d1_symbiotic_bnf!(
            bad_allocation,
            bad_uptake,
            bad_parameters,
            bad_forcing,
        )
        @test map(
            field -> field == :symbiotic_bnf_ready ? bad_allocation.symbiotic_bnf_ready : phase_k1_bits(getproperty(bad_allocation, field)),
            fieldnames(typeof(bad_allocation)),
        ) == allocation_before
    end
end
