using Test

include("classic_stage_d1_advance_zero_day.jl")

function d1_forcing_with_state_transfer_alias(state, forcing)
    stage_b = forcing.stage_c.stage_b
    aliased_transfer = CLASSIC.StageBTransfer(
        state.stage_c.shared_pools.litrmass,
        zeros(
            eltype(state.stage_c.shared_pools.soilcmas),
            size(state.stage_c.shared_pools.soilcmas),
        ),
    )
    aliased_stage_b = CLASSIC.CLASSICForcing(;
        tbar = stage_b.tbar,
        thliq = stage_b.thliq,
        thice = stage_b.thice,
        fcancmx = stage_b.fcancmx,
        fg = stage_b.fg,
        rmrveg = stage_b.rmrveg,
        rmr = stage_b.rmr,
        max_annual_active_layer = stage_b.max_annual_active_layer,
        competition = aliased_transfer,
        land_use = stage_b.land_use,
        harvest = stage_b.harvest,
        turnover = stage_b.turnover,
        mortality = stage_b.mortality,
        disturbance = stage_b.disturbance,
    )
    stage_c = CLASSIC.CLASSICStageCForcing(
        aliased_stage_b,
        forcing.stage_c.water_table,
        forcing.stage_c.moss_npp,
        forcing.stage_c.permeable_layer_thickness,
        forcing.stage_c.leap_year,
    )
    return CLASSIC.CLASSICStageD1Forcing(
        stage_c,
        forcing.environment,
        forcing.plant_carbon,
        forcing.plant_nitrogen,
        forcing.plant_transfer,
    )
end

@testset "CLASSIC Stage D1 mutating advance rejects state-forcing aliases" begin
    for FT in (Float32, Float64)
        state = d1_zero_state(FT)
        state.stage_c.shared_pools.litrmass[1, 1, 1] = FT(1e-4)
        parameters = d1_zero_parameters(FT)
        forcing = d1_forcing_with_state_transfer_alias(
            state,
            d1_environmental_forcing(FT),
        )
        before = copy(state.stage_c.shared_pools.litrmass)

        @test state.stage_c.shared_pools.litrmass ===
              forcing.stage_c.stage_b.competition.litter
        @test_throws ArgumentError CLASSIC.advance_stage_d1!(
            state,
            parameters,
            forcing,
        )
        @test isequal(state.stage_c.shared_pools.litrmass, before)
        @test isequal(forcing.stage_c.stage_b.competition.litter, before)
    end
end
