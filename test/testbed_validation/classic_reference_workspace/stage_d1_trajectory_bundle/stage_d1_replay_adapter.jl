module ClassicStageD1ReplayAdapter

using Dates
using ClimaLand.Soil.Biogeochemistry

if !isdefined(Main, :ClassicStageCCallbackAdapter)
    Base.include(
        Main,
        joinpath(
            @__DIR__,
            "..",
            "stage_c_trajectory_bundle",
            "stage_c_callback_adapter.jl",
        ),
    )
end

const CLASSIC = Biogeochemistry.CLASSIC
const StageC = Main.ClassicStageCCallbackAdapter

export initial_state,
    parameters_from_replay,
    forcing_from_drivers,
    open_streaming_replay,
    recurrent_state,
    stage_d1_replay_transition,
    streaming_step,
    transition_result

scalar(values) = only(values)

function read_streaming_payload(root, bucket, field)
    name = replace(field["name"], "." => "_") * ".bin"
    path = joinpath(root, "payloads", bucket, name)
    isfile(path) && !islink(path) ||
        throw(ArgumentError("D1 streaming payload is missing: $path"))
    element_type = field["dtype"] == "float64" ? Float64 : Int32
    storage_type = element_type === Float64 ? UInt64 : UInt32
    count = prod(field["shape"]; init = 1)
    words = open(path, "r") do io
        read!(io, Vector{storage_type}(undef, count))
    end
    values = if element_type === Float64
        [reinterpret(Float64, ltoh(value)) for value in words]
    else
        [reinterpret(Int32, ltoh(value)) for value in words]
    end
    return reshape(values, Tuple(field["shape"]))
end

function read_streaming_section(root, bucket, fields, section)
    return Dict(
        field["name"] => read_streaming_payload(root, bucket, field) for
        field in fields if field["section"] == section
    )
end

function streaming_step(root, fields, index)
    1 <= index <= 366 || throw(ArgumentError("D1 streaming step is outside 1:366"))
    bucket = "step_$(lpad(index, 8, '0'))"
    start_time = DateTime(2000, 1, 1) + Day(index - 1)
    return Main.ClassicTrajectoryBundle.TrajectoryStep(
        index,
        start_time,
        start_time + Day(1),
        read_streaming_section(root, bucket, fields, "drivers"),
        read_streaming_section(root, bucket, fields, "reference_state"),
        read_streaming_section(root, bucket, fields, "audit_diagnostics"),
    )
end

"""
    open_streaming_replay(root, schema_path; indices = 1:1)

Read selected accepted D1 events directly from the portable payload layout.
This bounded-memory adapter avoids materializing the 40 MB manifest and all 366
event dictionaries at once. Bundle validation remains the authority that seals
the payload inventory before acceptance execution.
"""
function open_streaming_replay(root, schema_path; indices = 1:1)
    isdefined(Main, :ClassicTrajectoryBundle) || throw(
        ArgumentError("ClassicTrajectoryBundle must be loaded before streaming"),
    )
    schema = Main.ClassicTrajectoryBundle.load_bundle_schema(schema_path)
    fields = schema["field"]
    static_data = read_streaming_section(root, "fixed", fields, "static_data")
    initial_state = read_streaming_section(root, "fixed", fields, "initial_state")
    steps = [streaming_step(root, fields, index) for index in indices]
    return Main.ClassicTrajectoryBundle.TrajectoryReplay(
        Dict{String, Any}(),
        static_data,
        initial_state,
        steps,
        "complete",
    )
end

const SCALAR_PARAMETER_NAMES = (
    "static.initial_c2n",
    "static.ntolerance",
    "static.k_redcoeff_vcmax",
    "static.mossInitial_c2n",
    "static.bnfdpth",
    "static.r_bnf_f",
    "static.nh3atm",
    "static.nvol_coeff",
    "static.mu_nit",
    "static.topt_nit",
    "static.nitdenitdpth",
    "static.mu_no_nit",
    "static.mu_n2o_nit",
    "static.mu_denit",
    "static.topt_denit",
    "static.mu_no_denit",
    "static.mu_n2o_denit",
    "static.denitswthrsh",
    "static.nleach_coeff",
    "static.coeff_p_nh4",
    "static.coeff_p_no3",
    "static.b_nh4",
    "static.b_no3",
    "static.kphalf",
    "static.C_cost_bnf_s",
    "static.C_cost_mossBNF",
    "static.const_c2n_humus",
)

const PFT_PARAMETER_NAMES = (
    "static.c2n_lmax",
    "static.c2n_smax",
    "static.c2n_rmax",
    "static.c2n_lmin",
    "static.c2n_smin",
    "static.c2n_rmin",
    "static.min_ns2t_l",
    "static.min_ns2t_s",
    "static.min_ns2t_r",
    "static.gleafmasmax",
    "static.stemmassmax",
    "static.rootmassmax",
    "static.coeff_a",
    "static.nresorp_coeff",
    "static.Fmax_leaf_N",
    "static.Fmax_stem_N",
    "static.Fmax_root_N",
    "static.r_bnf_s",
    "static.max_frac_bnf",
    "static.b_bnf",
)

const PLANT_NITROGEN_NAMES = (
    "forcing.plant_green_leaf_nitrogen",
    "forcing.plant_green_leaf_nonstructural_nitrogen",
    "forcing.plant_green_leaf_structural_nitrogen",
    "forcing.plant_brown_leaf_nitrogen",
    "forcing.plant_stem_nitrogen",
    "forcing.plant_stem_nonstructural_nitrogen",
    "forcing.plant_stem_structural_nitrogen",
    "forcing.plant_root_nitrogen",
    "forcing.plant_root_nonstructural_nitrogen",
    "forcing.plant_root_structural_nitrogen",
)

const PLANT_CARBON_NAMES = (
    "forcing.plant_green_leaf_carbon",
    "forcing.plant_green_leaf_nonstructural_carbon",
    "forcing.plant_green_leaf_structural_carbon",
    "forcing.plant_brown_leaf_carbon",
    "forcing.plant_stem_carbon",
    "forcing.plant_stem_nonstructural_carbon",
    "forcing.plant_stem_structural_carbon",
    "forcing.plant_root_carbon",
    "forcing.plant_root_nonstructural_carbon",
    "forcing.plant_root_structural_carbon",
)

const PLANT_TRANSFER_NAMES = (
    "forcing.leaf_carbon_allocation",
    "forcing.stem_carbon_allocation",
    "forcing.root_carbon_allocation",
    "forcing.leaf_carbon_litterfall",
    "forcing.stem_carbon_litterfall",
    "forcing.root_carbon_litterfall",
    "forcing.stem_root_to_leaf_carbon_reallocation",
    "forcing.green_leaf_area_index",
    "forcing.leaf_status_threshold",
    "forcing.leaf_nonstructural_to_structural_carbon",
    "forcing.stem_nonstructural_to_structural_carbon",
    "forcing.root_nonstructural_to_structural_carbon",
    "forcing.grass_green_to_brown_leaf_carbon",
    "forcing.grass_brown_leaf_to_litter_carbon",
)

function parameters_from_replay(replay)
    static = replay.static_data
    stage_c = StageC.stage_c_parameters(
        static,
        first(replay.steps).drivers["initial.delzw"],
    )
    scalar_parameters = CLASSIC.CLASSICStageD1ScalarParameters(
        scalar(static["static.fertstd"]),
        scalar(static["static.fertend"]),
        (scalar(static[name]) for name in SCALAR_PARAMETER_NAMES)...,
    )
    pft_parameters = CLASSIC.CLASSICStageD1PFTParameters(
        (vec(static[name]) for name in PFT_PARAMETER_NAMES)...,
    )
    moss_parameters = CLASSIC.CLASSICStageD1MossParameters(
        vec(static["static.c2n_Mossmax"]),
        vec(static["static.c2n_Mossmin"]),
        vec(static["static.r_bnf_moss"]),
    )
    classification = CLASSIC.CLASSICStageD1PFTClassification(
        vec(static["static.ctem_pft_kind_code"]),
        static["static.class_to_ctem_range"],
    )
    return CLASSIC.CLASSICStageD1Parameters(
        stage_c,
        scalar_parameters,
        pft_parameters,
        moss_parameters,
        classification,
    )
end

function forcing_from_drivers(drivers)
    stage_c = StageC.forcing_from_drivers(drivers)
    environment = CLASSIC.CLASSICStageD1EnvironmentalForcing(
        scalar(drivers["forcing.day_of_year"]),
        vec(drivers["forcing.latitude_radians"]),
        drivers["forcing.leaf_status"],
        drivers["forcing.field_capacity"],
        drivers["forcing.wilting_point"],
        vec(drivers["forcing.baseflow"]),
        vec(drivers["forcing.aerodynamic_conductance"]),
        vec(drivers["forcing.friction_velocity"]),
        drivers["forcing.transpiration_water_flux"],
        drivers["forcing.root_depth"],
        vec(drivers["forcing.soil_ph"]),
        vec(drivers["forcing.fertilizer_nitrogen"]),
        vec(drivers["forcing.deposition_nitrogen"]),
        vec(drivers["forcing.atmospheric_co2"]),
    )
    plant_carbon = CLASSIC.CLASSICStageD1PlantCarbonForcing(
        (drivers[name] for name in PLANT_CARBON_NAMES)...,
    )
    plant_nitrogen = CLASSIC.CLASSICPlantNitrogenState(
        (drivers[name] for name in PLANT_NITROGEN_NAMES)...,
        vec(drivers["forcing.live_moss_nitrogen"]),
    )
    plant_transfer = CLASSIC.CLASSICStageD1PlantTransferForcing(
        (drivers[name] for name in PLANT_TRANSFER_NAMES)...,
    )
    return CLASSIC.CLASSICStageD1Forcing(
        stage_c,
        environment,
        plant_carbon,
        plant_nitrogen,
        plant_transfer,
    )
end

function initial_state(replay)
    initial = replay.initial_state
    soil = CLASSIC.CLASSICSoilNitrogenState(
        copy(initial["pre.nlitr_nitrogen"]),
        copy(initial["pre.soil_nitrogen"]),
        copy(initial["pre.ammonium_nitrogen"]),
        copy(initial["pre.nitrate_nitrogen"]),
        vec(copy(initial["pre.moss_litter_nitrogen"])),
        vec(copy(initial["pre.upland_moss_soil_nitrogen"])),
    )
    return CLASSIC.CLASSICStageD1State(StageC.initial_state(replay), soil)
end

function recurrent_state(state)
    recurrent = StageC.recurrent_state(state.stage_c)
    soil = state.soil_nitrogen
    recurrent["nlitr_nitrogen"] = soil.organic_litter
    recurrent["soil_nitrogen"] = soil.organic_soil
    recurrent["ammonium_nitrogen"] = soil.ammonium
    recurrent["nitrate_nitrogen"] = soil.nitrate
    recurrent["moss_litter_nitrogen"] = soil.moss_litter
    recurrent["upland_moss_soil_nitrogen"] = soil.upland_moss_soil
    return recurrent
end

function add_plant!(destination, prefix, plant)
    suffixes = (
        "plant_green_leaf_nitrogen",
        "plant_green_leaf_nonstructural_nitrogen",
        "plant_green_leaf_structural_nitrogen",
        "plant_brown_leaf_nitrogen",
        "plant_stem_nitrogen",
        "plant_stem_nonstructural_nitrogen",
        "plant_stem_structural_nitrogen",
        "plant_root_nitrogen",
        "plant_root_nonstructural_nitrogen",
        "plant_root_structural_nitrogen",
        "live_moss_nitrogen",
    )
    for (field, suffix) in zip(fieldnames(typeof(plant)), suffixes)
        destination[prefix * suffix] = getfield(plant, field)
    end
    return destination
end

function add_soil!(destination, prefix, soil)
    names = (
        "nlitr_nitrogen",
        "soil_nitrogen",
        "ammonium_nitrogen",
        "nitrate_nitrogen",
        "moss_litter_nitrogen",
        "upland_moss_soil_nitrogen",
    )
    for (field, name) in zip(fieldnames(typeof(soil)), names)
        destination[prefix * name] = getfield(soil, field)
    end
    return destination
end

function transition_result(transition)
    stage_c = StageC.transition_result(
        CLASSIC.CLASSICStageCTransition(
            transition.state.stage_c,
            transition.audit.stage_c,
            transition.phases.stage_c,
        ),
    )
    state = Dict(stage_c.state)
    for name in (
        "post.moss_biomass",
        "post.peat_soil_carbon",
        "post.moss_litter",
        "post.upland_moss_soil_carbon",
    )
        delete!(state, name)
    end
    checkpoints = Dict(stage_c.checkpoints)
    audits = Dict(stage_c.audits)
    add_soil!(state, "post.", transition.state.soil_nitrogen)
    add_plant!(state, "post.", transition.plant_result.nitrogen)

    phases = transition.phases
    add_soil!(
        checkpoints,
        "intermediate.after_nitrogen_initialization_",
        phases.after_nitrogen_initialization.soil_nitrogen,
    )
    add_plant!(
        checkpoints,
        "intermediate.after_nitrogen_initialization_",
        phases.after_nitrogen_initialization.plant_nitrogen,
    )
    environmental = phases.after_environmental_processes
    checkpoints["intermediate.after_environmental_processes_soil_nitrogen"] =
        environmental.organic_soil
    checkpoints["intermediate.after_environmental_processes_ammonium_nitrogen"] =
        environmental.ammonium
    checkpoints["intermediate.after_environmental_processes_nitrate_nitrogen"] =
        environmental.nitrate
    plant_exchange = phases.after_plant_exchange
    add_plant!(
        checkpoints,
        "intermediate.after_plant_exchange_",
        plant_exchange.plant_nitrogen,
    )
    checkpoints["intermediate.after_plant_exchange_ammonium_nitrogen"] =
        plant_exchange.ammonium
    checkpoints["intermediate.after_plant_exchange_nitrate_nitrogen"] =
        plant_exchange.nitrate
    checkpoints["intermediate.after_plant_exchange_nlitr_nitrogen"] =
        plant_exchange.organic_litter
    checkpoints["intermediate.after_plant_exchange_moss_litter_nitrogen"] =
        plant_exchange.moss_litter
    add_soil!(
        checkpoints,
        "intermediate.after_organic_transformations_",
        phases.after_organic_transformations.soil_nitrogen,
    )

    pft_names = (
        "audit.bnf_tot",
        "audit.bnf_free",
        "audit.nitrifveg",
        "audit.denitveg",
        "audit.no_nitveg",
        "audit.no_denitveg",
        "audit.no_nitdenitveg",
        "audit.n2o_nitveg",
        "audit.n2o_denitveg",
        "audit.n2o_nitdenitveg",
        "audit.n2_denitveg",
        "audit.nvolveg",
        "audit.nleachveg",
        "audit.appl_fert",
        "audit.ndep_nh4",
        "audit.ndep_no3",
        "audit.c2nveg_litr",
        "audit.c2nveg_humus",
        "audit.nhumtrsveg",
        "audit.nmineralveg_litr",
        "audit.nmineralveg_humus",
        "audit.nimmobilveg_nh4",
        "audit.nimmobilveg_no3",
        "audit.netnmineralveg",
        "audit.fNnetlandveg",
    )
    plant_names = (
        "audit.bnf_nat",
        "audit.bnf_ant",
        "audit.nstress",
        "audit.ndemandveg_wp_npp",
        "audit.nuptakeveg_p_nh4",
        "audit.nuptakeveg_p_no3",
        "audit.nuptakeveg_a_actl_nh4",
        "audit.nuptakeveg_a_actl_no3",
        "audit.nuptakeveg",
        "audit.nallocveg_l",
        "audit.nallocveg_s",
        "audit.nallocveg_r",
        "audit.nresorpedveg_s",
        "audit.nresorpedveg_r",
        "audit.nre_allocveg_s2l",
        "audit.nre_allocveg_r2l",
        "audit.nleafns2sveg",
        "audit.nstemns2sveg",
        "audit.nrootns2sveg",
        "audit.nlitrveg_l",
        "audit.nlitrveg_s",
        "audit.nlitrveg_r",
        "audit.nlitrveg",
        "audit.gl2bl_grass_nflux",
        "audit.c2nveg_l",
        "audit.c2nveg_s",
        "audit.c2nveg_r",
        "audit.c2nveg_wp",
        "audit.nvgbiomas_veg",
        "audit.redcoeff_vcmax",
    )
    moss_names = (
        "audit.bnf_moss",
        "audit.redcoeff_vcmaxMoss",
        "audit.nhumtrsmoss",
        "audit.c2nMoss_litr",
        "audit.c2nMoss_humus",
        "audit.c2nMoss_live",
        "audit.nmineralmoss_litr",
        "audit.nmineralmoss_humus",
        "audit.nlitrveg_moss",
    )
    budget_names = (
        "audit.ammonium_nitrogen_budget_residual",
        "audit.nitrate_nitrogen_budget_residual",
        "audit.plant_nitrogen_budget_residual",
        "audit.organic_nitrogen_budget_residual",
        "audit.coupled_nitrogen_budget_residual",
    )
    audit = transition.audit
    for (field, name) in zip(fieldnames(typeof(audit.pft_and_bare)), pft_names)
        audits[name] = getfield(audit.pft_and_bare, field)
    end
    for (field, name) in zip(fieldnames(typeof(audit.plant)), plant_names)
        audits[name] = getfield(audit.plant, field)
    end
    for (field, name) in zip(fieldnames(typeof(audit.moss)), moss_names)
        audits[name] = getfield(audit.moss, field)
    end
    for (field, name) in zip(fieldnames(typeof(audit.budgets)), budget_names)
        audits[name] = getfield(audit.budgets, field)
    end
    return (;
        state,
        recurrent_state = recurrent_state(transition.state),
        checkpoints,
        audits,
    )
end

mutable struct StageD1ReplayTransition{P, C, S}
    parameters::P
    cache::C
    state::S
    next_index::Int
end

function (adapter::StageD1ReplayTransition)(state, _, drivers, _, _)
    adapter.next_index <= typemax(Int) ||
        throw(ArgumentError("D1 replay chronology overflowed"))
    recurrent_state(adapter.state) == state || throw(
        ArgumentError("caller attempted recurrent D1 state replacement"),
    )
    forcing = forcing_from_drivers(drivers)
    delta = drivers["forcing.intercall_nlitr_nitrogen_delta"]
    transition = CLASSIC._advance_stage_d1_replay_cached!(
        adapter.cache,
        adapter.state,
        adapter.parameters,
        forcing,
        delta,
    )
    adapter.state = transition.state
    adapter.next_index += 1
    return transition_result(transition)
end

"""
    stage_d1_replay_transition(replay)

Return an initialized private cached D1 replay adapter. The adapter advances its
own recurrent state and applies each bundle intercall litter-N delta exactly
once before nitrogen Phase A. Reference states are reporting-only.
"""
function stage_d1_replay_transition(replay)
    return StageD1ReplayTransition(
        parameters_from_replay(replay),
        CLASSIC._stage_d1_cache(Float64),
        initial_state(replay),
        1,
    )
end

end
