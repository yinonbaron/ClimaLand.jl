using Test
using StaticArrays
import ClimaLand
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

@testset "CLASSIC Stage C owns carbon and recurrent peat geometry" begin
    @test isdefined(CLASSIC, :CLASSICPeatMossCarbonState)
    @test isdefined(CLASSIC, :CLASSICPeatGeometryState)
    @test isdefined(CLASSIC, :CLASSICStageCState)

    required = (
        :CLASSICPeatMossCarbonState,
        :CLASSICPeatGeometryState,
        :CLASSICStageCState,
    )
    if all(name -> isdefined(CLASSIC, name), required)
        shared_pools = CLASSIC.CLASSICState(
            zeros(Float64, 1, 13, 20),
            zeros(Float64, 1, 13, 20),
        )
        moss_biomass = [0.02]
        moss_litter = zeros(Float64, 1, 20)
        peat_soil_carbon = [195.0]
        upland_moss_soil_carbon = zeros(Float64, 1, 20)
        peat_depth = [2.5]
        permeable_layer_thickness = fill(0.1, 1, 20)
        soil_depth = [2.0]

        peat_moss = CLASSIC.CLASSICPeatMossCarbonState(
            moss_biomass,
            moss_litter,
            peat_soil_carbon,
            upland_moss_soil_carbon,
        )
        geometry = CLASSIC.CLASSICPeatGeometryState(
            peat_depth,
            permeable_layer_thickness,
            soil_depth,
        )
        state = CLASSIC.CLASSICStageCState(shared_pools, peat_moss, geometry)

        @test propertynames(peat_moss) == (
            :moss_biomass,
            :moss_litter,
            :peat_soil_carbon,
            :upland_moss_soil_carbon,
        )
        @test peat_moss.moss_biomass === moss_biomass
        @test peat_moss.moss_litter === moss_litter
        @test peat_moss.peat_soil_carbon === peat_soil_carbon
        @test peat_moss.upland_moss_soil_carbon === upland_moss_soil_carbon
        @test propertynames(geometry) ==
              (:peat_depth, :permeable_layer_thickness, :soil_depth)
        @test geometry.peat_depth === peat_depth
        @test geometry.permeable_layer_thickness === permeable_layer_thickness
        @test geometry.soil_depth === soil_depth
        @test propertynames(state) == (:shared_pools, :peat_moss, :geometry)
        @test state.shared_pools === shared_pools
        @test state.peat_moss === peat_moss
        @test state.geometry === geometry

        @test_throws ArgumentError CLASSIC.CLASSICPeatMossCarbonState(
            zeros(Float64, 2),
            moss_litter,
            peat_soil_carbon,
            upland_moss_soil_carbon,
        )
        @test_throws ArgumentError CLASSIC.CLASSICPeatMossCarbonState(
            moss_biomass,
            zeros(Float64, 1, 19),
            peat_soil_carbon,
            upland_moss_soil_carbon,
        )
        @test_throws ArgumentError CLASSIC.CLASSICPeatMossCarbonState(
            moss_biomass,
            moss_litter,
            zeros(Float64, 2),
            upland_moss_soil_carbon,
        )
        @test_throws ArgumentError CLASSIC.CLASSICPeatMossCarbonState(
            moss_biomass,
            moss_litter,
            peat_soil_carbon,
            zeros(Float64, 2, 20),
        )
        @test_throws ArgumentError CLASSIC.CLASSICPeatGeometryState(
            zeros(Float64, 2),
            permeable_layer_thickness,
            soil_depth,
        )
        @test_throws ArgumentError CLASSIC.CLASSICPeatGeometryState(
            peat_depth,
            zeros(Float64, 1, 19),
            soil_depth,
        )
        @test_throws ArgumentError CLASSIC.CLASSICPeatGeometryState(
            peat_depth,
            permeable_layer_thickness,
            zeros(Float64, 2),
        )
    end
end

function stage_b_parameters(
    ::Type{FT} = Float64;
    turbation_on = false,
    cryodiffus = zero(FT),
    biodiffus = zero(FT),
) where {FT}
    return CLASSIC.CLASSICParameters(;
        thpor = fill(FT(0.5), 1, 20),
        psisat = fill(FT(4), 1, 20),
        bi = fill(one(FT), 1, 20),
        isand = fill(Int32(0), 1, 20),
        zbotw = reshape(collect(FT(0.1):FT(0.1):FT(2)), 1, :),
        zbot = collect(FT(0.1):FT(0.1):FT(2)),
        delzw = fill(FT(0.1), 1, 20),
        sort = Int32[1, 2, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14],
        bsratelt = zeros(FT, 15),
        bsratesc = zeros(FT, 15),
        humicfac = zeros(FT, 15),
        bsratelt_g = zero(FT),
        bsratesc_g = zero(FT),
        humicfac_bg = zero(FT),
        tanhq10 = FT[2.16, 0.67, 0.075, 28.1],
        deltat = one(FT),
        tfrez = FT(273.16),
        zero = FT(1.0e-20),
        tcrit = -one(FT),
        frozered = FT(0.1),
        r_depthredu = FT(8.3),
        cryodiffus,
        biodiffus,
        kterm = FT(3),
        spinfast = Int32(1),
        turbation_on,
    )
end

function stage_c_parameters(
    stage_b;
    peat_base_soil_rate = zeros(Float64, 15),
    moss_litter_rate = zeros(Float64, 2),
    moss_soil_rate = zeros(Float64, 2),
    moss_humification = zeros(Float64, 2),
    moss_mortality = zeros(Float64, 2),
    minimum_decomposition_temperature = 269.0,
    static_peat_depth = Int32(1),
    peatland_type = Int32[1],
    moss_type = Int32[1],
)
    return CLASSIC.CLASSICStageCParameters(
        stage_b,
        peat_base_soil_rate,
        moss_litter_rate,
        moss_soil_rate,
        moss_humification,
        moss_mortality,
        minimum_decomposition_temperature,
        static_peat_depth,
        peatland_type,
        moss_type,
    )
end

@testset "CLASSIC Stage C parameters preserve source configuration" begin
    @test isdefined(CLASSIC, :CLASSICStageCParameters)

    if isdefined(CLASSIC, :CLASSICStageCParameters)
        stage_b = stage_b_parameters()
        peat_base_soil_rate = fill(0.01, 15)
        moss_litter_rate = fill(0.02, 2)
        moss_soil_rate = fill(0.03, 2)
        moss_humification = fill(0.4, 2)
        moss_mortality = fill(0.05, 2)
        peatland_type = Int32[1]
        moss_type = Int32[1]
        parameters = CLASSIC.CLASSICStageCParameters(
            stage_b,
            peat_base_soil_rate,
            moss_litter_rate,
            moss_soil_rate,
            moss_humification,
            moss_mortality,
            269.0,
            Int32(1),
            peatland_type,
            moss_type,
        )

        @test propertynames(parameters) == (
            :stage_b,
            :peat_base_soil_rate,
            :moss_litter_rate,
            :moss_soil_rate,
            :moss_humification,
            :moss_mortality,
            :minimum_decomposition_temperature,
            :static_peat_depth,
            :peatland_type,
            :moss_type,
        )
        @test parameters.stage_b === stage_b
        @test parameters.peat_base_soil_rate === peat_base_soil_rate
        @test parameters.moss_litter_rate === moss_litter_rate
        @test parameters.moss_soil_rate === moss_soil_rate
        @test parameters.moss_humification === moss_humification
        @test parameters.moss_mortality === moss_mortality
        @test parameters.peatland_type === peatland_type
        @test parameters.moss_type === moss_type
        @test parameters.minimum_decomposition_temperature == 269.0
        @test parameters.static_peat_depth == Int32(1)

        @test_throws ArgumentError stage_c_parameters(
            stage_b;
            peat_base_soil_rate = zeros(Float64, 14),
        )
        @test_throws ArgumentError stage_c_parameters(
            stage_b;
            moss_litter_rate = zeros(Float64, 3),
        )
        @test_throws ArgumentError stage_c_parameters(
            stage_b;
            peatland_type = Int32[1, 2],
        )
        @test_throws ArgumentError stage_c_parameters(
            stage_b;
            moss_type = Int32[1, 1],
        )
        for static_peat_depth in Int32[-1, 2]
            @test_throws ArgumentError stage_c_parameters(
                stage_b;
                static_peat_depth,
            )
        end
        valid_configurations = Set(((0, 0), (0, 2), (1, 1), (2, 1)))
        for peatland in 0:3, moss in 0:3
            constructor =
                () -> stage_c_parameters(
                    stage_b;
                    peatland_type = Int32[peatland],
                    moss_type = Int32[moss],
                )
            if (peatland, moss) in valid_configurations
                @test constructor() isa CLASSIC.CLASSICStageCParameters
            else
                @test_throws ArgumentError constructor()
            end
        end
    end
end

function stage_b_forcing(::Type{FT} = Float64) where {FT}
    shape = (1, 13, 20)
    transfer = CLASSIC.StageBTransfer(zeros(FT, shape), zeros(FT, shape))
    return CLASSIC.CLASSICForcing(;
        tbar = fill(FT(288.16), 1, 20),
        thliq = fill(FT(0.5), 1, 20),
        thice = zeros(FT, 1, 20),
        fcancmx = zeros(FT, 1, 12),
        fg = ones(FT, 1),
        rmrveg = zeros(FT, 1, 12),
        rmr = zeros(FT, 1),
        max_annual_active_layer = fill(FT(2), 1),
        competition = transfer,
        land_use = transfer,
        harvest = transfer,
        turnover = transfer,
        mortality = transfer,
        disturbance = transfer,
    )
end

@testset "CLASSIC Stage C forcing preserves external peat and moss inputs" begin
    @test isdefined(CLASSIC, :CLASSICStageCForcing)

    if isdefined(CLASSIC, :CLASSICStageCForcing)
        stage_b = stage_b_forcing()
        water_table = [-0.15]
        moss_npp = [0.001]
        permeable_layer_thickness = fill(0.1, 1, 20)
        forcing = CLASSIC.CLASSICStageCForcing(
            stage_b,
            water_table,
            moss_npp,
            permeable_layer_thickness,
            Int32(1),
        )

        @test propertynames(forcing) == (
            :stage_b,
            :water_table,
            :moss_npp,
            :permeable_layer_thickness,
            :leap_year,
        )
        @test forcing.stage_b === stage_b
        @test forcing.water_table === water_table
        @test forcing.moss_npp === moss_npp
        @test forcing.permeable_layer_thickness === permeable_layer_thickness
        @test forcing.leap_year == Int32(1)
        for position in (-0.15, 0.0, 0.15)
            signed_water_table = [position]
            signed_forcing = CLASSIC.CLASSICStageCForcing(
                stage_b,
                signed_water_table,
                moss_npp,
                permeable_layer_thickness,
                Int32(1),
            )
            @test signed_forcing.water_table === signed_water_table
        end
        @test_throws ArgumentError CLASSIC.CLASSICStageCForcing(
            stage_b,
            zeros(Float64, 2),
            moss_npp,
            permeable_layer_thickness,
            Int32(1),
        )
        @test_throws ArgumentError CLASSIC.CLASSICStageCForcing(
            stage_b,
            water_table,
            zeros(Float64, 2),
            permeable_layer_thickness,
            Int32(1),
        )
        @test_throws ArgumentError CLASSIC.CLASSICStageCForcing(
            stage_b,
            water_table,
            moss_npp,
            zeros(Float64, 2, 20),
            Int32(1),
        )
        for leap_year in Int32[-1, 2]
            @test_throws ArgumentError CLASSIC.CLASSICStageCForcing(
                stage_b,
                water_table,
                moss_npp,
                permeable_layer_thickness,
                leap_year,
            )
        end
        @test CLASSIC.CLASSICStageCForcing(
            stage_b,
            water_table,
            moss_npp,
            permeable_layer_thickness,
            Int32(0),
        ) isa CLASSIC.CLASSICStageCForcing
    end
end

function stage_c_state(::Type{FT} = Float64) where {FT}
    shared_shape = (1, 13, 20)
    shared_pools =
        CLASSIC.CLASSICState(zeros(FT, shared_shape), zeros(FT, shared_shape))
    peat_moss = CLASSIC.CLASSICPeatMossCarbonState(
        zeros(FT, 1),
        zeros(FT, 1, 20),
        zeros(FT, 1),
        zeros(FT, 1, 20),
    )
    geometry = CLASSIC.CLASSICPeatGeometryState(
        zeros(FT, 1),
        zeros(FT, 1, 20),
        zeros(FT, 1),
    )
    return CLASSIC.CLASSICStageCState(shared_pools, peat_moss, geometry)
end

function shared_audit(::Type{FT} = Float64) where {FT}
    pool = zeros(FT, 1, 13, 20)
    category = zeros(FT, 1, 13)
    tile = zeros(FT, 1)
    return CLASSIC.CLASSICAudit(
        pool,
        pool,
        category,
        tile,
        tile,
        tile,
        tile,
        pool,
        tile,
        pool,
        pool,
        pool,
        pool,
    )
end

function stage_c_audit(
    shared;
    moss_litter_respiration = zeros(Float64, 1, 20),
    peat_soil_respiration = zeros(Float64, 1),
    upland_moss_soil_respiration = zeros(Float64, 1, 20),
    oxic_peat_respiration = zeros(Float64, 1),
    anoxic_peat_respiration = zeros(Float64, 1),
    moss_litterfall = zeros(Float64, 1),
    moss_litter_respired_step = zeros(Float64, 1, 20),
    moss_humified_step = zeros(Float64, 1, 20),
    total_soil_respired_step = zeros(Float64, 1),
)
    return CLASSIC.CLASSICStageCAudit(
        shared,
        moss_litter_respiration,
        peat_soil_respiration,
        upland_moss_soil_respiration,
        oxic_peat_respiration,
        anoxic_peat_respiration,
        moss_litterfall,
        moss_litter_respired_step,
        moss_humified_step,
        total_soil_respired_step,
    )
end

@testset "CLASSIC Stage C results retain shared and specialized evidence" begin
    @test isdefined(CLASSIC, :CLASSICStageCAudit)
    @test isdefined(CLASSIC, :CLASSICStageCPhases)
    @test isdefined(CLASSIC, :CLASSICStageCTransition)

    required =
        (:CLASSICStageCAudit, :CLASSICStageCPhases, :CLASSICStageCTransition)
    if all(name -> isdefined(CLASSIC, name), required)
        state = stage_c_state()
        shared = shared_audit()
        moss_litter_respiration = zeros(Float64, 1, 20)
        peat_soil_respiration = zeros(Float64, 1)
        upland_moss_soil_respiration = zeros(Float64, 1, 20)
        oxic_peat_respiration = zeros(Float64, 1)
        anoxic_peat_respiration = zeros(Float64, 1)
        moss_litterfall = zeros(Float64, 1)
        moss_litter_respired_step = zeros(Float64, 1, 20)
        moss_humified_step = zeros(Float64, 1, 20)
        total_soil_respired_step = zeros(Float64, 1)
        audit = CLASSIC.CLASSICStageCAudit(
            shared,
            moss_litter_respiration,
            peat_soil_respiration,
            upland_moss_soil_respiration,
            oxic_peat_respiration,
            anoxic_peat_respiration,
            moss_litterfall,
            moss_litter_respired_step,
            moss_humified_step,
            total_soil_respired_step,
        )
        shared_phases = CLASSIC.CLASSICPhases(
            state.shared_pools,
            state.shared_pools,
            state.shared_pools,
        )
        after_pool_update = state.peat_moss
        after_moss_update_biomass = copy(state.peat_moss.moss_biomass)
        final_geometry = state.geometry
        static_peat_reset_correction = zeros(Float64, 1)
        phases = CLASSIC.CLASSICStageCPhases(
            shared_phases,
            after_pool_update,
            after_moss_update_biomass,
            final_geometry,
            static_peat_reset_correction,
        )
        transition = CLASSIC.CLASSICStageCTransition(state, audit, phases)

        @test propertynames(audit) == (
            :shared,
            :moss_litter_respiration,
            :peat_soil_respiration,
            :upland_moss_soil_respiration,
            :oxic_peat_respiration,
            :anoxic_peat_respiration,
            :moss_litterfall,
            :moss_litter_respired_step,
            :moss_humified_step,
            :total_soil_respired_step,
        )
        @test audit.shared === shared
        @test audit.moss_litter_respiration === moss_litter_respiration
        @test audit.peat_soil_respiration === peat_soil_respiration
        @test audit.upland_moss_soil_respiration ===
              upland_moss_soil_respiration
        @test audit.oxic_peat_respiration === oxic_peat_respiration
        @test audit.anoxic_peat_respiration === anoxic_peat_respiration
        @test audit.moss_litterfall === moss_litterfall
        @test audit.moss_litter_respired_step === moss_litter_respired_step
        @test audit.moss_humified_step === moss_humified_step
        @test audit.total_soil_respired_step === total_soil_respired_step
        @test propertynames(phases) == (
            :shared,
            :after_pool_update,
            :after_moss_update_biomass,
            :final_geometry,
            :static_peat_reset_correction,
        )
        @test phases.shared === shared_phases
        @test phases.after_pool_update === after_pool_update
        @test phases.after_moss_update_biomass === after_moss_update_biomass
        @test phases.final_geometry === final_geometry
        @test phases.static_peat_reset_correction ===
              static_peat_reset_correction
        @test propertynames(transition) == (:state, :audit, :phases)
        @test transition.state === state
        @test transition.audit === audit
        @test transition.phases === phases
        @test transition isa CLASSIC.CLASSICStageCTransition{Float64}

        @test_throws ArgumentError stage_c_audit(
            shared;
            moss_litter_respiration = zeros(Float64, 1, 19),
        )
        @test_throws ArgumentError stage_c_audit(
            shared;
            peat_soil_respiration = zeros(Float64, 2),
        )
        @test_throws ArgumentError CLASSIC.CLASSICStageCPhases(
            shared_phases,
            after_pool_update,
            zeros(Float64, 2),
            final_geometry,
            static_peat_reset_correction,
        )
        @test_throws ArgumentError CLASSIC.CLASSICStageCPhases(
            shared_phases,
            after_pool_update,
            after_moss_update_biomass,
            final_geometry,
            zeros(Float64, 2),
        )
    end
end

@testset "CLASSIC Stage C receives daily layer thickness from outer CLASS" begin
    stage_b = stage_b_parameters()
    state = stage_c_state()
    @test state.geometry.permeable_layer_thickness != stage_b.delzw
    original_delzw = copy(state.geometry.permeable_layer_thickness)
    parameters = stage_c_parameters(
        stage_b;
        peatland_type = Int32[0],
        moss_type = Int32[0],
    )
    forcing = CLASSIC.CLASSICStageCForcing(
        stage_b_forcing(),
        [0.2],
        [0.0],
        stage_b.delzw,
        Int32(0),
    )
    transition = CLASSIC.advance_stage_c(state, parameters, forcing)
    @test transition.state.geometry.permeable_layer_thickness == stage_b.delzw
    @test state.geometry.permeable_layer_thickness == original_delzw
end

function branch_state(;
    shared_litter = 0.0,
    shared_soil = 0.0,
    upland_moss = 0.0,
)
    litter = zeros(Float64, 1, 13, 20)
    soil = zeros(Float64, 1, 13, 20)
    litter[1, 1, 1] = shared_litter
    soil[1, 1, 1] = shared_soil
    shared = CLASSIC.CLASSICState(litter, soil)
    moss_soil = zeros(Float64, 1, 20)
    moss_soil[1, 1] = upland_moss
    carbon = CLASSIC.CLASSICPeatMossCarbonState(
        [0.2],
        reshape(collect(0.01:0.01:0.2), 1, :),
        [80.0],
        moss_soil,
    )
    geometry = CLASSIC.CLASSICPeatGeometryState([1.0], fill(0.1, 1, 20), [1.0])
    return CLASSIC.CLASSICStageCState(shared, carbon, geometry)
end

@testset "CLASSIC Stage C Fen respiration follows the Fen branch" begin
    state = branch_state()
    shared = stage_b_parameters()
    forcing = CLASSIC.CLASSICStageCForcing(
        stage_b_forcing(),
        [-0.1],
        [0.0],
        shared.delzw,
        Int32(0),
    )
    fen = CLASSIC.advance_stage_c(
        state,
        stage_c_parameters(
            shared;
            peatland_type = Int32[2],
            moss_type = Int32[1],
        ),
        forcing,
    )
    bog = CLASSIC.advance_stage_c(
        state,
        stage_c_parameters(
            shared;
            peatland_type = Int32[1],
            moss_type = Int32[1],
        ),
        forcing,
    )
    @test only(fen.audit.oxic_peat_respiration) == 0.0
    @test only(fen.audit.anoxic_peat_respiration) > 0.0
    @test only(fen.audit.peat_soil_respiration) ==
          only(fen.audit.oxic_peat_respiration) +
          only(fen.audit.anoxic_peat_respiration)
    @test fen.audit.anoxic_peat_respiration != bog.audit.anoxic_peat_respiration
end

@testset "CLASSIC Stage C preserves the Feather source respiration defect" begin
    state = branch_state(; upland_moss = 2.0)
    moss_soil_rate = [0.0, 1.0]
    parameters = stage_c_parameters(
        stage_b_parameters();
        moss_soil_rate,
        peatland_type = Int32[0],
        moss_type = Int32[2],
    )
    forcing = CLASSIC.CLASSICStageCForcing(
        stage_b_forcing(),
        [0.2],
        [0.0],
        parameters.stage_b.delzw,
        Int32(0),
    )
    transition = CLASSIC.advance_stage_c(state, parameters, forcing)
    respiration = transition.audit.upland_moss_soil_respiration[1, 1]
    expected = state.peat_moss.upland_moss_soil_carbon[1, 1] - respiration
    converted =
        state.peat_moss.upland_moss_soil_carbon[1, 1] -
        respiration / parameters.stage_b.rate_to_step
    @test respiration > 0.0
    @test transition.state.peat_moss.upland_moss_soil_carbon[1, 1] == expected
    @test transition.state.peat_moss.upland_moss_soil_carbon[1, 1] != converted
end

@testset "CLASSIC Stage C turbates only shared non-peat pools" begin
    stage_b = stage_b_parameters(; turbation_on = true, biodiffus = 3.57059e-7)
    forcing = CLASSIC.CLASSICStageCForcing(
        stage_b_forcing(),
        [0.2],
        [0.0],
        stage_b.delzw,
        Int32(0),
    )
    for (peatland_type, moss_type) in
        ((Int32[0], Int32[0]), (Int32[0], Int32[2]))
        state = branch_state(; shared_litter = 1.0, shared_soil = 2.0)
        parameters = stage_c_parameters(stage_b; peatland_type, moss_type)
        transition = CLASSIC.advance_stage_c(state, parameters, forcing)
        before = transition.phases.shared.before_turbation
        @test any(!iszero, transition.audit.shared.turbation_litter_delta)
        @test any(!iszero, transition.audit.shared.turbation_soil_delta)
        @test transition.state.shared_pools.litrmass ==
              before.litrmass .+ transition.audit.shared.turbation_litter_delta
        @test transition.state.shared_pools.soilcmas ==
              before.soilcmas .+ transition.audit.shared.turbation_soil_delta
        @test transition.state.peat_moss.moss_biomass ==
              state.peat_moss.moss_biomass
        @test transition.state.peat_moss.moss_litter ==
              state.peat_moss.moss_litter
        @test transition.state.peat_moss.upland_moss_soil_carbon ==
              state.peat_moss.upland_moss_soil_carbon
    end
end

@noinline function allocated_stage_c_advance(model, Y, time)
    return @allocated CLASSIC.advance!(model, Y, time)
end

@testset "CLASSIC Stage C model advances recurrent state once per day" begin
    public_state_values =
        state -> (
            state.shared_pools.litrmass,
            state.shared_pools.soilcmas,
            state.peat_moss.moss_litter,
            state.peat_moss.upland_moss_soil_carbon,
            state.geometry.permeable_layer_thickness,
            state.peat_moss.moss_biomass,
            state.peat_moss.peat_soil_carbon,
            state.geometry.peat_depth,
            state.geometry.soil_depth,
        )
    required = (
        :CLASSICStageCSoilModel,
        :advance_stage_c!,
        :stage_c_state_from_prognostic,
    )
    for name in required
        @test isdefined(CLASSIC, name)
    end

    if all(name -> isdefined(CLASSIC, name), required)
        for FT in (Float32, Float64)
            stage_b = stage_b_parameters(FT)
            parameters = stage_c_parameters(
                stage_b;
                peat_base_soil_rate = zeros(FT, 15),
                moss_litter_rate = zeros(FT, 2),
                moss_soil_rate = zeros(FT, 2),
                moss_humification = zeros(FT, 2),
                moss_mortality = zeros(FT, 2),
                minimum_decomposition_temperature = FT(269),
                peatland_type = Int32[0],
                moss_type = Int32[0],
            )
            first_forcing = CLASSIC.CLASSICStageCForcing(
                stage_b_forcing(FT),
                zeros(FT, 1),
                zeros(FT, 1),
                stage_b.delzw,
                Int32(0),
            )
            second_forcing = CLASSIC.CLASSICStageCForcing(
                stage_b_forcing(FT),
                zeros(FT, 1),
                zeros(FT, 1),
                stage_b.delzw,
                Int32(0),
            )
            first_forcing.stage_b.competition.litter[1, 1, 1] = FT(1)
            second_forcing.stage_b.competition.litter[1, 1, 1] = FT(2)
            day = FT(24 * 60 * 60)
            provider = CLASSIC.PrescribedDailyForcingProvider(
                (day, FT(2) * day),
                (first_forcing, second_forcing),
            )
            @test_throws ArgumentError CLASSIC.forcing_at(provider, FT(3) * day)
            @test_throws ArgumentError CLASSIC.PrescribedDailyForcingProvider(
                (day, day),
                (first_forcing, second_forcing),
            )
            model =
                CLASSIC.CLASSICStageCSoilModel(parameters; drivers = provider)
            @test typeof(model).parameters[1] == FT
            @test model isa Biogeochemistry.AbstractSoilBiogeochemistryModel{FT}
            @test ClimaLand.name(model) == :classic_stage_c_soil
            @test ClimaLand.prognostic_vars(model) == (
                :litrmass,
                :soilcmas,
                :moss_litter,
                :upland_moss_soil_carbon,
                :permeable_layer_thickness,
                :moss_biomass,
                :peat_soil_carbon,
                :peat_depth,
                :soil_depth,
            )
            @test ClimaLand.prognostic_types(model) ==
                  (SVector{13, FT}, SVector{13, FT}, FT, FT, FT, FT, FT, FT, FT)
            @test length(
                ClimaLand.get_model_callbacks(model; t0 = zero(FT), Δt = day),
            ) == 1

            Y, _, _ = ClimaLand.initialize(model)
            initialized_Y = Y
            initial = stage_c_state(FT)
            CLASSIC.set_prognostic_state!(Y, initial)
            expected_first =
                CLASSIC.advance_stage_c(initial, parameters, first_forcing)
            transition = @inferred CLASSIC.advance!(model, Y, day)
            first_state = @inferred CLASSIC.stage_c_state_from_prognostic(Y)
            @test first_state.shared_pools.litrmass ==
                  expected_first.state.shared_pools.litrmass
            @test first_state.peat_moss.moss_biomass ==
                  expected_first.state.peat_moss.moss_biomass
            @test first_state.geometry.permeable_layer_thickness ==
                  expected_first.state.geometry.permeable_layer_thickness

            expected_second = CLASSIC.advance_stage_c(
                expected_first.state,
                parameters,
                second_forcing,
            )
            @inferred CLASSIC.advance!(model, Y, FT(2) * day)
            second_state = @inferred CLASSIC.stage_c_state_from_prognostic(Y)
            @test second_state.shared_pools.litrmass ==
                  expected_second.state.shared_pools.litrmass
            @test second_state.shared_pools.litrmass !=
                  first_state.shared_pools.litrmass
            @test Y === initialized_Y

            public_state = stage_c_state(FT)
            public_transition = @inferred CLASSIC.advance_stage_c!(
                public_state,
                parameters,
                first_forcing,
            )
            @test public_transition isa CLASSIC.CLASSICStageCTransition{FT}
            @test public_state_values(public_state) ==
                  public_state_values(public_transition.state)
            @test public_state_values(public_state) ==
                  public_state_values(expected_first.state)

            CLASSIC.set_prognostic_state!(Y, initial)
            CLASSIC.advance!(model, Y, day)
            CLASSIC.set_prognostic_state!(Y, initial)
            allocated_stage_c_advance(model, Y, day)
            CLASSIC.set_prognostic_state!(Y, initial)
            @test allocated_stage_c_advance(model, Y, day) == 0
            @test transition === model.cache.transition
        end
    end
end

function callback_stage_c_state(::Type{FT}) where {FT}
    shared_litter = reshape(FT.(1:260) .* FT(1.0e-4), 1, 13, 20)
    shared_soil = reshape(FT.(261:520) .* FT(2.0e-4), 1, 13, 20)
    shared = CLASSIC.CLASSICState(shared_litter, shared_soil)
    peat_moss = CLASSIC.CLASSICPeatMossCarbonState(
        FT[0.7],
        reshape(FT.(1:20) .* FT(0.01), 1, 20),
        FT[123.0],
        reshape(FT.(21:40) .* FT(0.02), 1, 20),
    )
    geometry = CLASSIC.CLASSICPeatGeometryState(
        FT[1.25],
        reshape(FT.(1:20) .* FT(0.005), 1, 20),
        FT[1.75],
    )
    return CLASSIC.CLASSICStageCState(shared, peat_moss, geometry)
end

function stage_c_state_values(state)
    return (
        state.shared_pools.litrmass,
        state.shared_pools.soilcmas,
        state.peat_moss.moss_litter,
        state.peat_moss.upland_moss_soil_carbon,
        state.geometry.permeable_layer_thickness,
        state.peat_moss.moss_biomass,
        state.peat_moss.peat_soil_carbon,
        state.geometry.peat_depth,
        state.geometry.soil_depth,
    )
end

function same_stage_c_state(left, right)
    return all(
        pair -> first(pair) == last(pair),
        zip(stage_c_state_values(left), stage_c_state_values(right)),
    )
end

@testset "CLASSIC Stage C callback preserves and advances all prognostics" begin
    for FT in (Float32, Float64)
        stage_b = stage_b_parameters(FT)
        parameters = stage_c_parameters(
            stage_b;
            peat_base_soil_rate = fill(FT(0.004), 15),
            moss_litter_rate = fill(FT(0.003), 2),
            moss_soil_rate = fill(FT(0.002), 2),
            moss_humification = fill(FT(0.25), 2),
            moss_mortality = fill(FT(0.01), 2),
            minimum_decomposition_temperature = FT(269),
            static_peat_depth = Int32(1),
            peatland_type = Int32[1],
            moss_type = Int32[1],
        )
        first_shared = stage_b_forcing(FT)
        second_shared = stage_b_forcing(FT)
        first_shared.competition.litter[1, 1, 1] = FT(0.01)
        second_shared.competition.soil[1, 2, 2] = FT(0.02)
        first_forcing = CLASSIC.CLASSICStageCForcing(
            first_shared,
            FT[0.12],
            FT[0.02],
            stage_b.delzw,
            Int32(0),
        )
        second_forcing = CLASSIC.CLASSICStageCForcing(
            second_shared,
            FT[0.18],
            FT[0.03],
            stage_b.delzw,
            Int32(0),
        )
        day = FT(24 * 60 * 60)
        provider = CLASSIC.PrescribedDailyForcingProvider(
            (day, FT(2) * day),
            (first_forcing, second_forcing),
        )
        model = CLASSIC.CLASSICStageCSoilModel(parameters; drivers = provider)
        callback =
            only(ClimaLand.get_model_callbacks(model; t0 = zero(FT), Δt = day))
        Y, _, _ = ClimaLand.initialize(model)
        initialized_Y = Y
        initial = callback_stage_c_state(FT)
        CLASSIC.set_prognostic_state!(Y, initial)
        @test same_stage_c_state(
            CLASSIC.stage_c_state_from_prognostic(Y),
            initial,
        )

        expected_first =
            CLASSIC.advance_stage_c(initial, parameters, first_forcing)
        first_transition = callback.affect!((; u = Y, t = day))
        first_state = CLASSIC.stage_c_state_from_prognostic(Y)
        @test first_transition === model.cache.transition
        @test same_stage_c_state(first_state, expected_first.state)
        @test !same_stage_c_state(first_state, initial)
        @test first_state.peat_moss.moss_biomass !=
              initial.peat_moss.moss_biomass
        @test first_state.peat_moss.moss_litter != initial.peat_moss.moss_litter
        @test first_state.peat_moss.peat_soil_carbon !=
              initial.peat_moss.peat_soil_carbon
        @test Y === initialized_Y

        expected_second = CLASSIC.advance_stage_c(
            expected_first.state,
            parameters,
            second_forcing,
        )
        second_transition = callback.affect!((; u = Y, t = FT(2) * day))
        second_state = CLASSIC.stage_c_state_from_prognostic(Y)
        @test second_transition === model.cache.transition
        @test same_stage_c_state(second_state, expected_second.state)
        @test !same_stage_c_state(second_state, first_state)
        @test Y === initialized_Y

        before_exhaustion = CLASSIC.stage_c_state_from_prognostic(Y)
        @test_throws ArgumentError callback.affect!((; u = Y, t = FT(3) * day))
        @test same_stage_c_state(
            CLASSIC.stage_c_state_from_prognostic(Y),
            before_exhaustion,
        )
        @test Y === initialized_Y
    end
end
