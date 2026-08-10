module ClassicStageCCallbackAdapter

import ClimaLand
using ClimaLand.Soil.Biogeochemistry

export stage_c_callback_transition

const CLASSIC = Biogeochemistry.CLASSIC

scalar(values) = only(values)

function stage_b_parameters(static, delzw)
    return CLASSIC.CLASSICParameters(;
        thpor = static["static.thpor"],
        psisat = static["static.psisat"],
        bi = static["static.bi"],
        isand = static["static.isand"],
        zbotw = static["static.zbotw"],
        zbot = vec(static["static.zbot"]),
        delzw,
        sort = vec(static["static.sort"]),
        bsratelt = vec(static["static.bsratelt"]),
        bsratesc = vec(static["static.bsratesc"]),
        humicfac = vec(static["static.humicfac"]),
        bsratelt_g = scalar(static["static.bsratelt_g"]),
        bsratesc_g = scalar(static["static.bsratesc_g"]),
        humicfac_bg = scalar(static["static.humicfac_bg"]),
        tanhq10 = vec(static["static.tanhq10"]),
        deltat = scalar(static["static.deltat"]),
        tfrez = scalar(static["static.tfrez"]),
        zero = scalar(static["static.zero"]),
        tcrit = scalar(static["static.tcrit"]),
        frozered = scalar(static["static.frozered"]),
        r_depthredu = scalar(static["static.r_depthredu"]),
        cryodiffus = scalar(static["static.cryodiffus"]),
        biodiffus = scalar(static["static.biodiffus"]),
        kterm = scalar(static["static.kterm"]),
        spinfast = scalar(static["static.spinfast"]),
        turbation_on = !iszero(scalar(static["static.turbation_on"])),
    )
end

function stage_c_parameters(static, delzw)
    shared = stage_b_parameters(static, delzw)
    return CLASSIC.CLASSICStageCParameters(
        shared,
        vec(static["static.peat_base_soil_rate"]),
        vec(static["static.moss_litter_rate"]),
        vec(static["static.moss_soil_rate"]),
        vec(static["static.moss_humification"]),
        vec(static["static.moss_mortality"]),
        scalar(static["static.minimum_decomposition_temperature"]),
        scalar(static["static.static_peat_depth"]),
        vec(static["static.peatland_type"]),
        vec(static["static.moss_type"]),
    )
end

function transfer(drivers, prefix)
    return CLASSIC.StageBTransfer(
        drivers[prefix * "_delta_litter"],
        drivers[prefix * "_delta_soil"],
    )
end

function forcing_from_drivers(drivers)
    shared = CLASSIC.CLASSICForcing(;
        tbar = drivers["forcing.tbar"],
        thliq = drivers["forcing.thliq"],
        thice = drivers["forcing.thice"],
        fcancmx = drivers["forcing.fcancmx"],
        fg = vec(drivers["forcing.fg"]),
        rmrveg = drivers["forcing.rmrveg"],
        rmr = vec(drivers["forcing.rmr"]),
        max_annual_active_layer = vec(
            drivers["forcing.max_annual_active_layer"],
        ),
        competition = transfer(drivers, "forcing.pre_resp_competition"),
        land_use = transfer(drivers, "forcing.pre_resp_land_use"),
        harvest = transfer(drivers, "forcing.pre_resp_harvest"),
        turnover = transfer(drivers, "forcing.post_resp_turnover"),
        mortality = transfer(drivers, "forcing.post_resp_mortality"),
        disturbance = transfer(drivers, "forcing.post_resp_disturbance"),
    )
    return CLASSIC.CLASSICStageCForcing(
        shared,
        vec(drivers["forcing.water_table"]),
        vec(drivers["forcing.moss_npp"]),
        drivers["initial.delzw"],
        scalar(drivers["forcing.leap_year"]),
    )
end

function initial_state(replay)
    initial = replay.initial_state
    geometry = CLASSIC.CLASSICPeatGeometryState(
        vec(copy(initial["initial.peat_depth"])),
        copy(first(replay.steps).drivers["initial.delzw"]),
        vec(copy(initial["initial.soil_depth"])),
    )
    carbon = CLASSIC.CLASSICPeatMossCarbonState(
        vec(copy(initial["initial.moss_biomass"])),
        copy(initial["initial.moss_litter"]),
        vec(copy(initial["initial.peat_soil_carbon"])),
        copy(initial["initial.upland_moss_soil_carbon"]),
    )
    shared = CLASSIC.CLASSICState(
        copy(initial["pre.litrmass"]),
        copy(initial["pre.soilcmas"]),
    )
    return CLASSIC.CLASSICStageCState(shared, carbon, geometry)
end

function recurrent_state(state)
    return Dict(
        "litrmass" => state.shared_pools.litrmass,
        "soilcmas" => state.shared_pools.soilcmas,
        "moss_litter" => state.peat_moss.moss_litter,
        "upland_moss_soil_carbon" => state.peat_moss.upland_moss_soil_carbon,
        "moss_biomass" => state.peat_moss.moss_biomass,
        "peat_soil_carbon" => state.peat_moss.peat_soil_carbon,
        "peat_depth" => state.geometry.peat_depth,
        "soil_depth" => state.geometry.soil_depth,
    )
end

function transition_result(transition)
    state = transition.state
    shared = transition.audit.shared
    audit = transition.audit
    phases = transition.phases
    litter_residual =
        dropdims(sum(shared.turbation_litter_delta; dims = 3); dims = 3)
    soil_residual =
        dropdims(sum(shared.turbation_soil_delta; dims = 3); dims = 3)
    return (
        state = Dict(
            "post.litrmass" => state.shared_pools.litrmass,
            "post.soilcmas" => state.shared_pools.soilcmas,
            "post.moss_litter" => state.peat_moss.moss_litter,
            "post.upland_moss_soil_carbon" =>
                state.peat_moss.upland_moss_soil_carbon,
            "post.moss_biomass" => state.peat_moss.moss_biomass,
            "post.peat_soil_carbon" => state.peat_moss.peat_soil_carbon,
            "post.peat_depth" => state.geometry.peat_depth,
            "post.delzw" => state.geometry.permeable_layer_thickness,
            "post.soil_depth" => state.geometry.soil_depth,
        ),
        recurrent_state = recurrent_state(state),
        checkpoints = Dict(
            "intermediate.after_pool_update_litrmass" =>
                phases.shared.after_pool_update.litrmass,
            "intermediate.after_pool_update_soilcmas" =>
                phases.shared.after_pool_update.soilcmas,
            "intermediate.before_turbation_litrmass" =>
                phases.shared.before_turbation.litrmass,
            "intermediate.before_turbation_soilcmas" =>
                phases.shared.before_turbation.soilcmas,
            "intermediate.after_pool_update_moss_litter" =>
                phases.after_pool_update.moss_litter,
            "intermediate.after_pool_update_upland_moss_soil_carbon" =>
                phases.after_pool_update.upland_moss_soil_carbon,
            "intermediate.after_pool_update_peat_soil_carbon" =>
                phases.after_pool_update.peat_soil_carbon,
            "intermediate.after_moss_update_biomass" =>
                phases.after_moss_update_biomass,
        ),
        audits = Dict(
            "audit.ltresveg" => shared.ltresveg,
            "audit.scresveg" => shared.scresveg,
            "audit.humtrsvg" => shared.humtrsvg,
            "audit.hetrsveg" => shared.hetrsveg,
            "audit.litres" => shared.litres,
            "audit.socres" => shared.socres,
            "audit.hetrores" => shared.hetrores,
            "audit.soilresp" => shared.soilresp,
            "audit.humiftrs" => shared.humiftrs,
            "audit.litter_clamp_correction" => shared.litter_clamp_correction,
            "audit.soil_clamp_correction" => shared.soil_clamp_correction,
            "audit.turbation_delta_litter" => shared.turbation_litter_delta,
            "audit.turbation_delta_soil" => shared.turbation_soil_delta,
            "audit.turbation_litter_column_residual" => litter_residual,
            "audit.turbation_soil_column_residual" => soil_residual,
            "audit.moss_litter_respiration" => audit.moss_litter_respiration,
            "audit.peat_soil_respiration" => audit.peat_soil_respiration,
            "audit.upland_moss_soil_respiration" =>
                audit.upland_moss_soil_respiration,
            "audit.oxic_peat_respiration" => audit.oxic_peat_respiration,
            "audit.anoxic_peat_respiration" => audit.anoxic_peat_respiration,
            "audit.moss_litterfall" => audit.moss_litterfall,
            "audit.moss_litter_respired_step" =>
                audit.moss_litter_respired_step,
            "audit.moss_humified_step" => audit.moss_humified_step,
            "audit.total_soil_respired_step" => audit.total_soil_respired_step,
            "audit.static_peat_reset_correction" =>
                phases.static_peat_reset_correction,
        ),
    )
end

mutable struct StageCCallbackTransition{M, Y, C, D}
    model::M
    prognostic::Y
    callback::C
    drivers::D
    next_index::Int
end

function (adapter::StageCCallbackTransition)(state, _, drivers, _, _)
    adapter.next_index <= length(adapter.drivers) ||
        throw(ArgumentError("Stage C callback has no remaining forcing"))
    current = CLASSIC.stage_c_state_from_prognostic(adapter.prognostic)
    recurrent_state(current) == state || throw(
        ArgumentError("caller attempted recurrent Stage C state replacement"),
    )
    expected = adapter.drivers[adapter.next_index]
    drivers == expected ||
        throw(ArgumentError("Stage C driver chronology differs from provider"))
    time = adapter.next_index * adapter.model.callback_period
    transition = adapter.callback.affect!((; u = adapter.prognostic, t = time))
    adapter.next_index += 1
    return transition_result(transition)
end

"""
    stage_c_callback_transition(replay)

Create one initialized Stage C model and its daily callback for a complete
trajectory. Reference states are used only by the replay reporter.
"""
function stage_c_callback_transition(replay)
    drivers = Tuple(step.drivers for step in replay.steps)
    forcings = Tuple(forcing_from_drivers(driver) for driver in drivers)
    parameters = stage_c_parameters(
        replay.static_data,
        first(forcings).permeable_layer_thickness,
    )
    period = 24.0 * 60.0 * 60.0
    times = Tuple(index * period for index in eachindex(forcings))
    provider = CLASSIC.PrescribedDailyForcingProvider(times, forcings)
    model = CLASSIC.CLASSICStageCSoilModel(
        parameters;
        drivers = provider,
        callback_period = period,
    )
    prognostic, _, _ = ClimaLand.initialize(model)
    initial = initial_state(replay)
    CLASSIC.set_prognostic_state!(prognostic, initial)
    callback = only(ClimaLand.get_model_callbacks(model; t0 = 0.0, Δt = period))
    return StageCCallbackTransition(model, prognostic, callback, drivers, 1)
end

end
