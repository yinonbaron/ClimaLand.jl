module ClassicStageD1SchemaContract

import TOML

export stage_d1_derived_names,
    stage_d1_intercall_name,
    stage_d1_raw_names, validate_stage_d1_schema_relation, write_stage_d1_schemas

const ROOT = @__DIR__
const DEFAULT_STAGE_C_RAW = joinpath(ROOT, "..", "stage_c_snapshots", "schema.toml")
const DEFAULT_STAGE_C_TRAJECTORY =
    joinpath(ROOT, "..", "stage_c_trajectory_bundle", "schema.toml")

const SOIL = (
    ("nlitr_nitrogen", "nlitrmass", "pft_and_bare"),
    ("soil_nitrogen", "soilnmas", "pft_and_bare"),
    ("ammonium_nitrogen", "nh4_mass", "pft_and_bare"),
    ("nitrate_nitrogen", "no3_mass", "pft_and_bare"),
    ("moss_litter_nitrogen", "litrmsmossN", "scalar"),
    ("upland_moss_soil_nitrogen", "upMossSoilN", "scalar"),
)
const PLANT = (
    ("plant_green_leaf_nitrogen", "ngleafmas", "pft"),
    ("plant_green_leaf_nonstructural_nitrogen", "ngleafmas_ns", "pft"),
    ("plant_green_leaf_structural_nitrogen", "ngleafmas_s", "pft"),
    ("plant_brown_leaf_nitrogen", "nbleafmas", "pft"),
    ("plant_stem_nitrogen", "nstemmass", "pft"),
    ("plant_stem_nonstructural_nitrogen", "nstemmass_ns", "pft"),
    ("plant_stem_structural_nitrogen", "nstemmass_s", "pft"),
    ("plant_root_nitrogen", "nrootmass", "pft"),
    ("plant_root_nonstructural_nitrogen", "nrootmass_ns", "pft"),
    ("plant_root_structural_nitrogen", "nrootmass_s", "pft"),
    ("live_moss_nitrogen", "Nmossmas", "scalar"),
)

const ENVIRONMENT = (
    ("day_of_year", "iday", "scalar", "int32", "day of year"),
    ("latitude_radians", "radj", "scalar", "float64", "rad"),
    ("leaf_status", "lfstatus", "pft", "int32", "1"),
    ("field_capacity", "THFC", "soil_layer", "float64", "m3 m-3"),
    ("wilting_point", "THLW", "soil_layer", "float64", "m3 m-3"),
    ("baseflow", "ROFB", "scalar", "float64", "kg H2O m-2 s-1"),
    ("aerodynamic_conductance", "CFLUX_GA", "scalar", "float64", "m s-1"),
    ("friction_velocity", "USTARBS_GA", "scalar", "float64", "m s-1"),
    ("transpiration_water_flux", "QFC", "soil_layer", "float64", "kg H2O m-2 s-1"),
    ("root_depth", "rootdpth", "pft", "float64", "m"),
    ("soil_ph", "soilpH", "scalar", "float64", "1"),
    ("fertilizer_nitrogen", "nfertil", "scalar", "float64", "g N m-2 yr-1"),
    ("deposition_nitrogen", "ndeposit", "scalar", "float64", "g N m-2 yr-1"),
    ("atmospheric_co2", "co2conc", "scalar", "float64", "ppm"),
)
const PLANT_C = (
    ("plant_green_leaf_carbon", "gleafmas"),
    ("plant_green_leaf_nonstructural_carbon", "gleafmas_ns"),
    ("plant_green_leaf_structural_carbon", "gleafmas_s"),
    ("plant_brown_leaf_carbon", "bleafmas"),
    ("plant_stem_carbon", "stemmass"),
    ("plant_stem_nonstructural_carbon", "stemmass_ns"),
    ("plant_stem_structural_carbon", "stemmass_s"),
    ("plant_root_carbon", "rootmass"),
    ("plant_root_nonstructural_carbon", "rootmass_ns"),
    ("plant_root_structural_carbon", "rootmass_s"),
)
const TRANSFER = (
    ("leaf_carbon_allocation", "ntchlveg", "umol CO2 m-2 s-1"),
    ("stem_carbon_allocation", "ntchsveg", "umol CO2 m-2 s-1"),
    ("root_carbon_allocation", "ntchrveg", "umol CO2 m-2 s-1"),
    ("leaf_carbon_litterfall", "tltrleaf", "umol CO2 m-2 s-1"),
    ("stem_carbon_litterfall", "tltrstem", "umol CO2 m-2 s-1"),
    ("root_carbon_litterfall", "tltrroot", "umol CO2 m-2 s-1"),
    ("stem_root_to_leaf_carbon_reallocation", "re_alloc_sr2l", "g C m-2 day-1"),
    ("green_leaf_area_index", "ailcg", "1"),
    ("leaf_status_threshold", "lfthrs", "1"),
    ("leaf_nonstructural_to_structural_carbon", "leafns2s", "umol CO2 m-2 s-1"),
    ("stem_nonstructural_to_structural_carbon", "stemns2s", "umol CO2 m-2 s-1"),
    ("root_nonstructural_to_structural_carbon", "rootns2s", "umol CO2 m-2 s-1"),
    ("grass_green_to_brown_leaf_carbon", "gl2bl_grass_cflux", "kg C m-2 day-1"),
    ("grass_brown_leaf_to_litter_carbon", "bl2ltr_grass_cflux", "kg C m-2 day-1"),
)

const SCALAR_PARAMETERS = (
    "fertstd",
    "fertend",
    "initial_c2n",
    "ntolerance",
    "k_redcoeff_vcmax",
    "mossInitial_c2n",
    "bnfdpth",
    "r_bnf_f",
    "nh3atm",
    "nvol_coeff",
    "mu_nit",
    "topt_nit",
    "nitdenitdpth",
    "mu_no_nit",
    "mu_n2o_nit",
    "mu_denit",
    "topt_denit",
    "mu_no_denit",
    "mu_n2o_denit",
    "denitswthrsh",
    "nleach_coeff",
    "coeff_p_nh4",
    "coeff_p_no3",
    "b_nh4",
    "b_no3",
    "kphalf",
    "C_cost_bnf_s",
    "C_cost_mossBNF",
    "const_c2n_humus",
)
const PFT_PARAMETERS = (
    "c2n_lmax",
    "c2n_smax",
    "c2n_rmax",
    "c2n_lmin",
    "c2n_smin",
    "c2n_rmin",
    "min_ns2t_l",
    "min_ns2t_s",
    "min_ns2t_r",
    "gleafmasmax",
    "stemmassmax",
    "rootmassmax",
    "coeff_a",
    "nresorp_coeff",
    "Fmax_leaf_N",
    "Fmax_stem_N",
    "Fmax_root_N",
    "r_bnf_s",
    "max_frac_bnf",
    "b_bnf",
)
const MOSS_PARAMETERS = ("c2n_Mossmax", "c2n_Mossmin", "r_bnf_moss")

const PFT_AND_BARE_AUDITS = (
    "bnf_tot",
    "bnf_free",
    "nitrifveg",
    "denitveg",
    "no_nitveg",
    "no_denitveg",
    "no_nitdenitveg",
    "n2o_nitveg",
    "n2o_denitveg",
    "n2o_nitdenitveg",
    "n2_denitveg",
    "nvolveg",
    "nleachveg",
    "appl_fert",
    "ndep_nh4",
    "ndep_no3",
    "c2nveg_litr",
    "c2nveg_humus",
    "nhumtrsveg",
    "nmineralveg_litr",
    "nmineralveg_humus",
    "nimmobilveg_nh4",
    "nimmobilveg_no3",
    "netnmineralveg",
    "fNnetlandveg",
)
const PLANT_AUDITS = (
    "bnf_nat",
    "bnf_ant",
    "nstress",
    "ndemandveg_wp_npp",
    "nuptakeveg_p_nh4",
    "nuptakeveg_p_no3",
    "nuptakeveg_a_actl_nh4",
    "nuptakeveg_a_actl_no3",
    "nuptakeveg",
    "nallocveg_l",
    "nallocveg_s",
    "nallocveg_r",
    "nresorpedveg_s",
    "nresorpedveg_r",
    "nre_allocveg_s2l",
    "nre_allocveg_r2l",
    "nleafns2sveg",
    "nstemns2sveg",
    "nrootns2sveg",
    "nlitrveg_l",
    "nlitrveg_s",
    "nlitrveg_r",
    "nlitrveg",
    "gl2bl_grass_nflux",
    "c2nveg_l",
    "c2nveg_s",
    "c2nveg_r",
    "c2nveg_wp",
    "nvgbiomas_veg",
    "redcoeff_vcmax",
)
const MOSS_AUDITS = (
    "bnf_moss",
    "redcoeff_vcmaxMoss",
    "nhumtrsmoss",
    "c2nMoss_litr",
    "c2nMoss_humus",
    "c2nMoss_live",
    "nmineralmoss_litr",
    "nmineralmoss_humus",
    "nlitrveg_moss",
)

function field(
    name,
    fortran_name,
    dimensions,
    units;
    phase,
    role,
    source_phase,
    dtype = "float64",
    section = nothing,
    sampling = nothing,
    application_phase = nothing,
    metadata = Dict{String,Any}(),
)
    record = Dict{String,Any}(
        "name" => name,
        "fortran_name" => fortran_name,
        "dimensions" => source_phase == "classicParams" ? dimensions : ["tile"; dimensions],
        "dtype" => dtype,
        "units" => units,
        "phase" => phase,
        "role" => role,
        "source_phase" => source_phase,
    )
    # Trajectory-only metadata is attached after raw composition.
    isnothing(section) || (record["section"] = section)
    isnothing(sampling) || (record["sampling"] = sampling)
    isnothing(application_phase) || (record["application_phase"] = application_phase)
    merge!(record, metadata)
    return record
end

pool_field(prefix, semantic, fortran, dimension; phase, role, source_phase) = field(
    "$prefix.$semantic",
    fortran,
    dimension == "scalar" ? String[] : [dimension],
    "g N m-2";
    phase,
    role,
    source_phase,
)

function d1_raw_fields()
    fields = Dict{String,Any}[]
    append!(
        fields,
        [
            pool_field(
                "pre",
                x...;
                phase = "pre_state",
                role = "owned_state",
                source_phase = "n_processes_entry",
            ) for x in SOIL
        ],
    )
    append!(
        fields,
        [
            pool_field(
                "forcing",
                x...;
                phase = "forcing",
                role = "external_forcing",
                source_phase = "n_processes_entry",
            ) for x in PLANT
        ],
    )

    for (tag, source_phase, members) in (
        ("after_nitrogen_initialization", "after_source_B", (SOIL..., PLANT...)),
        ("after_environmental_processes", "after_source_I", (SOIL[2], SOIL[3], SOIL[4])),
        (
            "after_plant_exchange",
            "after_source_L",
            (PLANT..., SOIL[3], SOIL[4], SOIL[1], SOIL[5]),
        ),
        ("after_organic_transformations", "after_source_N", SOIL),
    )
        append!(
            fields,
            [
                pool_field(
                    "intermediate",
                    "$(tag)_$(x[1])",
                    x[2],
                    x[3];
                    phase = "intermediate_state",
                    role = "reference_state",
                    source_phase,
                ) for x in members
            ],
        )
    end
    append!(
        fields,
        [
            pool_field(
                "post",
                x...;
                phase = "post_state",
                role = "reference_state",
                source_phase = "after_source_S",
            ) for x in (SOIL..., PLANT...)
        ],
    )

    append!(
        fields,
        [
            field(
                "forcing.$(x[1])",
                x[2],
                x[3] == "scalar" ? String[] : [x[3]],
                x[5];
                phase = "forcing",
                role = "external_forcing",
                source_phase = "n_processes_entry",
                dtype = x[4],
            ) for x in ENVIRONMENT
        ],
    )
    append!(
        fields,
        [
            field(
                "forcing.$(x[1])",
                x[2],
                ["pft"],
                "kg C m-2";
                phase = "forcing",
                role = "external_forcing",
                source_phase = "n_processes_entry",
            ) for x in PLANT_C
        ],
    )
    append!(
        fields,
        [
            field(
                "forcing.$(x[1])",
                x[2],
                ["pft"],
                x[3];
                phase = "forcing",
                role = "external_forcing",
                source_phase = "n_processes_entry",
            ) for x in TRANSFER
        ],
    )

    append!(
        fields,
        [
            field(
                "static.$name",
                name,
                String[],
                parameter_units(name);
                phase = "forcing",
                role = "parameter",
                source_phase = "classicParams",
                dtype = parameter_dtype(name),
            ) for name in SCALAR_PARAMETERS
        ],
    )
    append!(
        fields,
        [
            field(
                "static.$name",
                name,
                ["parameter_class"],
                parameter_units(name);
                phase = "forcing",
                role = "parameter",
                source_phase = "classicParams",
            ) for name in PFT_PARAMETERS
        ],
    )
    append!(
        fields,
        [
            field(
                "static.$name",
                name,
                ["moss_type"],
                parameter_units(name);
                phase = "forcing",
                role = "parameter",
                source_phase = "classicParams",
            ) for name in MOSS_PARAMETERS
        ],
    )
    push!(
        fields,
        field(
            "static.ctem_pft_kind_code",
            "ctempfts",
            ["pft"],
            "CLASSIC PFT code";
            phase = "forcing",
            role = "parameter",
            source_phase = "classicParams",
            dtype = "int32",
            metadata = Dict(
                "codebook" => [
                    "1=NdlEvgTr",
                    "2=NdlDcdTr",
                    "3=BdlEvgTr",
                    "4=BdlDCoTr",
                    "5=BdlDDrTr",
                    "6=CropC3",
                    "7=CropC4",
                    "8=GrassC3",
                    "9=GrassC4",
                    "10=Sedge",
                    "11=BdlEvgSh",
                    "12=BdlDCoSh",
                ],
            ),
        ),
    )
    push!(
        fields,
        field(
            "static.class_to_ctem_range",
            "reindexPFTs",
            ["class_pft", "range_bound"],
            "CTEM PFT index";
            phase = "forcing",
            role = "parameter",
            source_phase = "classicParams",
            dtype = "int32",
            metadata = Dict(
                "range_components" => ["ctem_start", "ctem_end"],
                "class_pft_row_order" =>
                    ["1=NdlTr", "2=BdlTr", "3=Crops", "4=Grass", "5=BdlSh"],
            ),
        ),
    )

    append!(fields, audit_fields(PFT_AND_BARE_AUDITS, "pft_and_bare"))
    append!(fields, audit_fields(PLANT_AUDITS, "pft"))
    append!(fields, audit_fields(MOSS_AUDITS, "scalar"))
    length(fields) == 231 || error("D1 raw inventory is not 231 fields")
    return fields
end

parameter_dtype(name) = name in ("fertstd", "fertend") ? "int32" : "float64"

function parameter_units(name)
    name in ("fertstd", "fertend") && return "day of year"
    name in (
        "initial_c2n",
        "mossInitial_c2n",
        "const_c2n_humus",
        "c2n_lmax",
        "c2n_smax",
        "c2n_rmax",
        "c2n_lmin",
        "c2n_smin",
        "c2n_rmin",
        "c2n_Mossmax",
        "c2n_Mossmin",
    ) && return "g C g N-1"
    name == "ntolerance" && return "g N m-2"
    name == "k_redcoeff_vcmax" && return "g N g C-1"
    name in ("bnfdpth", "nitdenitdpth") && return "m"
    name == "r_bnf_f" && return "g N kg C-1 day-1"
    name == "nh3atm" && return "g N m-3"
    name in ("mu_nit", "mu_denit") && return "day-1"
    name in ("topt_nit", "topt_denit") && return "degC"
    name == "kphalf" && return "g N m-2"
    name in ("C_cost_bnf_s", "C_cost_mossBNF") && return "g C g N-1"
    name in ("gleafmasmax", "stemmassmax", "rootmassmax") && return "kg C m-2"
    name == "coeff_a" && return "g N g C-1 day-1"
    name in ("r_bnf_s", "r_bnf_moss") && return "g N m-2 day-1"
    return "1"
end

function audit_units(name)
    occursin("c2n", lowercase(name)) && return "g C g N-1"
    occursin("redcoeff", lowercase(name)) && return "1"
    name == "nstress" && return "1"
    occursin("biomas", lowercase(name)) && return "g N m-2"
    return "g N m-2 day-1"
end

audit_fields(names, dimension) = [
    field(
        "audit.$name",
        name,
        dimension == "scalar" ? String[] : [dimension],
        audit_units(name);
        phase = "audit",
        role = "audit_diagnostic",
        source_phase = "after_source_S",
    ) for name in names
]

stage_d1_raw_names() = [record["name"] for record in d1_raw_fields()]

stage_d1_intercall_name() = "forcing.intercall_nlitr_nitrogen_delta"

stage_d1_derived_names() = [
    "audit.ammonium_nitrogen_budget_residual",
    "audit.nitrate_nitrogen_budget_residual",
    "audit.plant_nitrogen_budget_residual",
    "audit.organic_nitrogen_budget_residual",
    "audit.coupled_nitrogen_budget_residual",
]

const DERIVED_FORMULAS = Dict(
    "audit.ammonium_nitrogen_budget_residual" => "abs(post_ammonium - (baseline_ammonium + fertilizer + deposition_nh4 - volatilization - nitrification - nitrification_no - nitrification_n2o + litter_mineralization + humus_mineralization - ammonium_immobilization - ammonium_uptake))",
    "audit.nitrate_nitrogen_budget_residual" => "abs(post_nitrate - (baseline_nitrate + deposition_no3 + nitrification - denitrification - leaching - nitrate_immobilization - nitrate_uptake))",
    "audit.plant_nitrogen_budget_residual" => "abs(post_green_brown_stem_root - (baseline_green_brown_stem_root + ammonium_uptake + nitrate_uptake + natural_bnf + anthropogenic_bnf - leaf_litterfall - stem_litterfall - root_litterfall))",
    "audit.organic_nitrogen_budget_residual" => "abs(post_litter_soil - (baseline_litter_soil + vascular_litterfall + free_living_bnf - litter_mineralization - humus_mineralization + ammonium_immobilization + nitrate_immobilization))",
    "audit.coupled_nitrogen_budget_residual" => "abs(coverage_weighted_post_ammonium_nitrate_green_brown_stem_root_litter_soil - (coverage_weighted_baseline_ammonium_nitrate_green_brown_stem_root_litter_soil + coverage_weighted_total_bnf + coverage_weighted_fertilizer + coverage_weighted_deposition_nh4 + coverage_weighted_deposition_no3 - coverage_weighted_volatilization - coverage_weighted_leaching - coverage_weighted_nitrification_no - coverage_weighted_nitrification_n2o - coverage_weighted_denitrification))",
)

function derived_metadata(name)
    coupled = endswith(name, "coupled_nitrogen_budget_residual")
    return Dict{String,Any}(
        "formula" => DERIVED_FORMULAS[name],
        "residual_convention" => "absolute",
        "baseline" => "after_nitrogen_initialization",
        "evaluation" => "post_transition",
        "budget_scope" =>
            coupled ? "coverage-weighted coupled vascular and bare-ground nitrogen" :
            replace(name, "audit." => "", "_budget_residual" => ""),
        "moss_terms" => "excluded",
        "weighting" =>
            coupled ?
            "12 PFT fcancmx fractions plus bare fraction 1-sum(fcancmx); category 14 excluded" :
            "per source category; no coverage weighting",
        "independent_recomputation" => coupled,
    )
end

function schema_header(scope, dimensions; trajectory = false)
    header = Dict{String,Any}(
        "schema_version" => 1,
        "contract_version" => "stage_d1_v1",
        "scope" => scope,
        "site" => "runtime_bound",
        "endianness" => "little",
        "storage_order" => "fortran_column_major",
        "acceptance_configuration" => "spinfast=1; mineral soil; no moss",
        "deferred_budget" => "moss whole-system conservation",
        "dimensions" => dimensions,
        "compiled_dimensions" => Dict("ican" => 5, "icc" => 12, "kk" => 15),
        "oracle_namelist_dimensions" => Dict("testican" => 5, "testicc" => 12),
    )
    trajectory && (
        header["time"] = Dict(
            "calendar" => "proleptic_gregorian",
            "step_days" => 1.0,
            "time_standard" => "UTC",
            "timestamp_format" => "ISO-8601",
        )
    )
    return header
end

function instantaneous_audit(name)
    stem = lowercase(split(name, ".")[end])
    return occursin("c2n", stem) ||
           stem == "nstress" ||
           occursin("redcoeff", stem) ||
           occursin("biomas", stem) ||
           occursin("budget_residual", stem)
end

function trajectory_metadata!(record)
    role = record["role"]
    phase = record["phase"]
    record["section"] =
        role == "parameter" ? "static_data" :
        phase == "pre_state" ? "initial_state" :
        phase == "forcing" ? "drivers" :
        phase in ("intermediate_state", "post_state") ? "reference_state" :
        "audit_diagnostics"
    record["sampling"] =
        role == "parameter" ? "constant" :
        phase == "pre_state" ? "beginning" :
        phase == "post_state" ? "end" :
        role == "audit_diagnostic" && !instantaneous_audit(record["name"]) ?
        "interval_sum" : "instantaneous"
    record["application_phase"] = get(record, "source_phase", "stage_d1_audit")
    return record
end

function validate_stage_c(raw, trajectory)
    get(raw, "contract_version", nothing) == "stage_c_v1" &&
        length(get(raw, "field", Any[])) == 101 ||
        throw(ArgumentError("Stage C raw parent is not the frozen 101-field contract"))
    get(trajectory, "contract_version", nothing) == "stage_c_v1" &&
        length(get(trajectory, "field", Any[])) == 105 || throw(
        ArgumentError("Stage C trajectory parent is not the frozen 105-field contract"),
    )
    raw_names = [x["name"] for x in raw["field"]]
    trajectory_names = [x["name"] for x in trajectory["field"]]
    trajectory_names[1:101] == raw_names ||
        throw(ArgumentError("Stage C raw and trajectory prefixes differ"))
    trajectory_names[102:105] == [
        "audit.litter_clamp_correction",
        "audit.soil_clamp_correction",
        "audit.turbation_litter_column_residual",
        "audit.turbation_soil_column_residual",
    ] || throw(ArgumentError("Stage C derived audits differ from the frozen contract"))
end

function add_shapes!(schema)
    dimensions = schema["dimensions"]
    for record in schema["field"]
        record["shape"] = [dimensions[name] for name in record["dimensions"]]
    end
    return schema
end

function build_schemas(stage_c_raw_path, stage_c_trajectory_path)
    stage_c_raw = TOML.parsefile(stage_c_raw_path)
    stage_c_trajectory = TOML.parsefile(stage_c_trajectory_path)
    validate_stage_c(stage_c_raw, stage_c_trajectory)
    dimensions = copy(stage_c_raw["dimensions"])
    dimensions["class_pft"] = 5
    dimensions["range_bound"] = 2
    raw = schema_header("CLASSIC Stage D1 coupled nitrogen transition", dimensions)
    raw["field"] = vcat(deepcopy(stage_c_raw["field"]), d1_raw_fields())
    add_shapes!(raw)

    trajectory = schema_header(
        "CLASSIC Stage D1 coupled nitrogen trajectory",
        dimensions;
        trajectory = true,
    )
    trajectory["field"] = vcat(
        deepcopy(stage_c_trajectory["field"][1:101]),
        trajectory_metadata!.(deepcopy(raw["field"][102:end])),
    )
    intercall = field(
        stage_d1_intercall_name(),
        "derived_intercall",
        ["pft_and_bare"],
        "g N m-2";
        phase = "forcing",
        role = "external_forcing",
        source_phase = "derived_intercall_difference",
        section = "drivers",
        sampling = "beginning",
        application_phase = "outer_class_between_d1_calls",
        metadata = Dict(
            "formula" =>
                "event 1: exact +0; event t>1: pre.nlitr_nitrogen[t] - post.nlitr_nitrogen[t-1]",
            "source_boundary" =>
                "aggregate outer CLASS transfer between consecutive Stage D1 calls",
            "recurrent_state_replacement" => false,
        ),
    )
    push!(trajectory["field"], intercall)
    append!(trajectory["field"], deepcopy(stage_c_trajectory["field"][102:105]))
    for (name, dimension) in zip(
        stage_d1_derived_names(),
        ("pft_and_bare", "pft_and_bare", "pft", "pft_and_bare", "scalar"),
    )
        record = field(
            name,
            "derived",
            dimension == "scalar" ? String[] : [dimension],
            "g N m-2";
            phase = "audit",
            role = "audit_diagnostic",
            source_phase = "derived_absolute_budget",
            metadata = derived_metadata(name),
        )
        trajectory_metadata!(record)
        push!(trajectory["field"], record)
    end
    add_shapes!(trajectory)
    return raw, trajectory
end

function validate_stage_d1_schema_relation(raw, trajectory)
    raw_names = [x["name"] for x in raw["field"]]
    trajectory_names = [x["name"] for x in trajectory["field"]]
    length(raw_names) == 332 && length(unique(raw_names)) == 332 ||
        throw(ArgumentError("raw schema is not the unique 332-field contract"))
    length(trajectory_names) == 342 && length(unique(trajectory_names)) == 342 ||
        throw(ArgumentError("trajectory schema is not the unique 342-field contract"))
    trajectory_names[1:332] == raw_names ||
        throw(ArgumentError("trajectory does not preserve the raw prefix"))
    trajectory_names[333] == stage_d1_intercall_name() ||
        throw(ArgumentError("trajectory inter-call driver differs"))
    trajectory_names[338:342] == stage_d1_derived_names() ||
        throw(ArgumentError("trajectory D1 derived audit inventory differs"))
    return true
end

function write_schema(path, schema)
    mkpath(dirname(abspath(path)))
    open(path, "w") do io
        TOML.print(io, schema; sorted = true)
    end
end

function write_stage_d1_schemas(
    raw_path,
    trajectory_path;
    stage_c_raw_path = DEFAULT_STAGE_C_RAW,
    stage_c_trajectory_path = DEFAULT_STAGE_C_TRAJECTORY,
)
    (ispath(raw_path) || ispath(trajectory_path)) &&
        throw(ArgumentError("Stage D1 schema output already exists"))
    raw, trajectory = build_schemas(stage_c_raw_path, stage_c_trajectory_path)
    validate_stage_d1_schema_relation(raw, trajectory)
    write_schema(raw_path, raw)
    write_schema(trajectory_path, trajectory)
    return (; raw_path, trajectory_path)
end

end


