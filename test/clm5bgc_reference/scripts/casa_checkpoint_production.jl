if !isdefined(@__MODULE__, :TestbedReferenceHarness)
    include(
        joinpath(
            @__DIR__,
            "..",
            "..",
            "testbed_validation",
            "reference_harness.jl",
        ),
    )
end
if !isdefined(@__MODULE__, :GenerateSelectedCORPSEReference)
    include(
        joinpath(
            @__DIR__,
            "..",
            "..",
            "testbed_validation",
            "generate_selected_corpse_reference.jl",
        ),
    )
end

module CASACheckpointProduction

import SHA
import TOML
import ClimaLand

include(
    joinpath(
        @__DIR__,
        "..",
        "..",
        "testbed_validation",
        "selected_casa_workflow.jl",
    ),
)

const SelectedFixtures = TestbedSelectedCellFixtures
const ReferenceCells = TestbedReferenceCellComparisons
const SelectedCASA = TestbedSelectedCASAWorkflow
const Harness =
    getfield(parentmodule(@__MODULE__), :TestbedReferenceHarness)
const FortranFixture =
    getfield(parentmodule(@__MODULE__), :GenerateSelectedCORPSEReference)

export CheckpointProductionConfig,
    compare_plant_boundary,
    complete_schedule,
    load_checkpoint_config,
    main,
    prepare_checkpoint_fixture,
    run_fortran_reference,
    run_checkpoint_production,
    validate_handoff_reference,
    validate_checkpoint_assets,
    write_checkpoint_bundle_manifest

const SCHEMA = "climaland-casa-prehistorical-checkpoints"
const SCHEMA_VERSION = 1
const SOURCE_YEARS = 1901:2014
const REQUIRED_SOURCE_COMMIT = "27ae1a0b673411642cd780ecad66d1c8f84e6a58"
const FORTRAN_BOUNDARY_ATOL = 5.0e-3
const FORTRAN_BOUNDARY_RTOL = 1.0e-3
const FORTRAN_STAGES = (
    (
        name = "prespin",
        loops = 100,
        years = 1901:1901,
        initialization = 0,
        interval = 100,
    ),
    (
        name = "accelerated_spin",
        loops = 499,
        years = 1901:1920,
        initialization = 3,
        interval = 9960,
    ),
    (
        name = "normal_spin",
        loops = 499,
        years = 1901:1920,
        initialization = 3,
        interval = 9960,
    ),
)
const PLANT_BOUNDARY_VARIABLES = (
    "casapool%clabile" => :c_labile,
    "casapool%cplant(LEAF)" => :c_leaf,
    "casapool%cplant(WOOD)" => :c_wood,
    "casapool%cplant(FROOT)" => :c_fine_root,
)
const CANONICAL_SITES = (
    (
        site_id = "temperate_freezethaw",
        cell_id = 10630,
        pft = 12,
        grid_i = 111,
        grid_j = 70,
    ),
    (
        site_id = "semiarid_drydown",
        cell_id = 152,
        pft = 10,
        grid_i = 2,
        grid_j = 56,
    ),
    (
        site_id = "wet_tropical",
        cell_id = 11568,
        pft = 2,
        grid_i = 121,
        grid_j = 48,
    ),
    (
        site_id = "boreal_permafrost",
        cell_id = 3923,
        pft = 7,
        grid_i = 41,
        grid_j = 83,
    ),
)

struct DriverArchive
    path::String
    bytes::Int
    md5::String
end

struct CheckpointProductionConfig
    source::String
    source_root::String
    source_commit::String
    data_root::String
    output_directory::String
    fortran_reference_directory::String
    handoff_stage::Symbol
    driver_archive::DriverArchive
    sites::Vector{NamedTuple}
end

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

function required(record, key, context)
    haskey(record, key) ||
        throw(ArgumentError("$context is missing required key `$key`"))
    return record[key]
end

function absolute_path(path, directory)
    path = String(path)
    return isabspath(path) ? normpath(path) :
           normpath(joinpath(directory, path))
end

function site_identity(record)
    return (
        site_id = String(required(record, "id", "site record")),
        cell_id = Int(required(record, "cell_id", "site record")),
        pft = Int(required(record, "pft", "site record")),
        grid_i = Int(required(record, "grid_i", "site record")),
        grid_j = Int(required(record, "grid_j", "site record")),
    )
end

"Load and structurally validate the exact four-site checkpoint contract."
function load_checkpoint_config(path)
    source = abspath(path)
    parsed = TOML.parsefile(source)
    required(parsed, "schema", "checkpoint config") == SCHEMA ||
        throw(ArgumentError("unexpected checkpoint production schema"))
    Int(required(parsed, "schema_version", "checkpoint config")) ==
    SCHEMA_VERSION ||
        throw(ArgumentError("unexpected checkpoint production schema version"))
    directory = dirname(source)
    source_commit =
        String(required(parsed, "source_commit", "checkpoint config"))
    source_commit == REQUIRED_SOURCE_COMMIT || throw(
        ArgumentError(
            "CASA checkpoint production requires source commit $REQUIRED_SOURCE_COMMIT",
        ),
    )
    handoff_stage =
        Symbol(required(parsed, "handoff_stage", "checkpoint config"))
    handoff_stage == :normal_spin || throw(
        ArgumentError(
            "the independently validated pre-historical handoff is `normal_spin`",
        ),
    )
    sites = site_identity.(required(parsed, "site", "checkpoint config"))
    Tuple(sites) == CANONICAL_SITES || throw(
        ArgumentError(
            "checkpoint sites must match the canonical issue-85 order and identities",
        ),
    )
    archive = required(parsed, "driver_archive", "checkpoint config")
    filename = String(required(archive, "filename", "driver archive"))
    archive_path = absolute_path(
        filename,
        absolute_path(
            required(parsed, "data_root", "checkpoint config"),
            directory,
        ),
    )
    archive_md5 = lowercase(String(required(archive, "md5", "driver archive")))
    occursin(r"^[0-9a-f]{32}$", archive_md5) ||
        throw(ArgumentError("driver archive MD5 must contain 32 hex digits"))
    return CheckpointProductionConfig(
        source,
        absolute_path(
            required(parsed, "source_root", "checkpoint config"),
            directory,
        ),
        source_commit,
        absolute_path(
            required(parsed, "data_root", "checkpoint config"),
            directory,
        ),
        absolute_path(
            required(parsed, "output_directory", "checkpoint config"),
            directory,
        ),
        absolute_path(
            required(
                parsed,
                "fortran_reference_directory",
                "checkpoint config",
            ),
            directory,
        ),
        handoff_stage,
        DriverArchive(
            archive_path,
            Int(required(archive, "bytes", "driver archive")),
            archive_md5,
        ),
        sites,
    )
end

function source_paths(config)
    grid = joinpath(config.source_root, "GRID_CN")
    forcing = joinpath(config.data_root, "INPUT_GSWP3_CLM5dev110_hist")
    return (;
        grid = joinpath(grid, "gridinfo_igbpz_CLM5_GSWP3.csv"),
        soil = joinpath(grid, "gridinfo_soil_CLM5_GSWP3.csv"),
        casa_c_parameters = joinpath(grid, "pftlookup_igbp_updated4_exud0.csv"),
        phenology = joinpath(grid, "modis_phenology_wtundra.txt"),
        perturbation = joinpath(grid, "co2delta_control.txt"),
        accelerated_parameters =
            joinpath(grid, "pftlookup_igbp_updated4_exud0AD.csv"),
        forcing = [
            joinpath(forcing, "met_$(year)_$(year).nc") for year in SOURCE_YEARS
        ],
    )
end

"Return the validated schedule, including the historical comparison stage."
function complete_schedule()
    return Tuple(
        (stage.name, stage.forcing_days, stage.repeats) for
        stage in SelectedCASA.COMPLETE_STAGES
    )
end

"Verify the pinned archive, source checkout, and all extracted forcing members."
function validate_checkpoint_assets(config::CheckpointProductionConfig)
    archive = config.driver_archive
    isfile(archive.path) ||
        throw(ArgumentError("driver archive is missing: $(archive.path)"))
    filesize(archive.path) == archive.bytes ||
        throw(ArgumentError("driver archive size mismatch: $(archive.path)"))
    SelectedFixtures.md5sum(archive.path) == archive.md5 || throw(
        ArgumentError("driver archive checksum mismatch: $(archive.path)"),
    )
    paths = source_paths(config)
    all(isfile, paths.forcing) || throw(
        ArgumentError("the complete 1901-2014 forcing extraction is required"),
    )
    repository_inputs =
        [
            paths.grid,
            paths.soil,
            paths.casa_c_parameters,
            paths.accelerated_parameters,
            paths.phenology,
            paths.perturbation,
        ]
    SelectedFixtures.verify_repository_inputs(
        config.source_root,
        config.source_commit,
        repository_inputs,
    )
    archive_members_sha256 =
        SelectedFixtures.verify_archive_members(archive.path, paths.forcing)
    return (; paths, archive_members_sha256)
end

function fixture_manifest(config, files, archive_members_sha256)
    manifest = Dict(
        "schema" => "climaland-casa-four-site-input-fixture",
        "schema_version" => 1,
        "configuration" => "CASA carbon-only",
        "calendar" => "noleap",
        "start_year" => first(SOURCE_YEARS),
        "end_year" => last(SOURCE_YEARS),
        "source_commit" => config.source_commit,
        "source_checkout" => config.source_root,
        "driver_archive" => Dict(
            "path" => config.driver_archive.path,
            "bytes" => config.driver_archive.bytes,
            "md5" => config.driver_archive.md5,
            "members_sha256" => archive_members_sha256,
        ),
        "audit" => Dict(
            "archive_members_match_extracted_sources" => true,
            "source_selection_exact" => true,
            "fixture_roundtrip_exact" => true,
            "repository_inputs_match_commit" => true,
        ),
        "file" => Dict(
            name => Dict(
                "path" => abspath(path),
                "bytes" => filesize(path),
                "sha256" => sha256sum(path),
            ) for (name, path) in pairs(files)
        ),
        "site" => [
            Dict(String(key) => value for (key, value) in pairs(site))
            for site in config.sites
        ],
    )
    path = joinpath(config.output_directory, "inputs", "fixture.toml")
    open(path, "w") do io
        TOML.print(io, manifest; sorted = true)
    end
    return path
end

"Extract and audit the four exact cells from the verified full forcing archive."
function prepare_checkpoint_fixture(config::CheckpointProductionConfig)
    validated = validate_checkpoint_assets(config)
    paths = validated.paths
    destination = joinpath(config.output_directory, "inputs")
    mkpath(destination)
    cell_ids = getproperty.(config.sites, :cell_id)
    forcing = joinpath(destination, "forcing_1901_2014.nc")
    audit = SelectedFixtures.extract_forcing_fixture(
        paths.forcing,
        forcing,
        cell_ids,
    )
    audit.source_selection_exact && audit.fixture_roundtrip_exact ||
        error("four-site forcing extraction audit failed")
    files = Dict(
        "forcing" => forcing,
        "grid" => SelectedFixtures.write_selected_csv(
            paths.grid,
            joinpath(destination, "grid_four_sites.csv"),
            cell_ids,
        ),
        "soil" => SelectedFixtures.write_selected_csv(
            paths.soil,
            joinpath(destination, "soil_four_sites.csv"),
            cell_ids,
        ),
        "casa_c_parameters" => SelectedFixtures.copy_fixture_file(
            paths.casa_c_parameters,
            joinpath(destination, basename(paths.casa_c_parameters)),
        ),
        "phenology" => SelectedFixtures.copy_fixture_file(
            paths.phenology,
            joinpath(destination, basename(paths.phenology)),
        ),
        "perturbation" => SelectedFixtures.copy_fixture_file(
            paths.perturbation,
            joinpath(destination, basename(paths.perturbation)),
        ),
        "accelerated_parameters" => SelectedFixtures.copy_fixture_file(
            paths.accelerated_parameters,
            joinpath(destination, basename(paths.accelerated_parameters)),
        ),
    )
    manifest = fixture_manifest(config, files, validated.archive_members_sha256)
    return (; files, manifest)
end

function collection(config, fixture, sites = config.sites)
    cells = [
        ReferenceCells.ReferenceCell(
            site.cell_id,
            site.pft,
            ["issue 85 CASA litter boundary"],
        ) for site in sites
    ]
    return ReferenceCells.ReferenceCellCollection(
        "issue-85 four-site production",
        cells,
        TOML.parsefile(fixture.manifest),
        fixture.files,
    )
end


function fortran_inputs(config, fixture, selected_root, stage)
    parameters =
        stage.name == "accelerated_spin" ?
        fixture.files["accelerated_parameters"] :
        fixture.files["casa_c_parameters"]
    inputs = [
        Harness.workflow_input(
            joinpath(selected_root, "grid.csv"),
            "grid.csv",
        ),
        Harness.workflow_input(parameters, "casa_parameters.csv"),
        Harness.workflow_input(fixture.files["phenology"], "phenology.txt"),
        Harness.workflow_input(fixture.files["soil"], "soil.csv"),
        Harness.workflow_input(
            fixture.files["perturbation"],
            "perturbation.txt",
        ),
    ]
    append!(
        inputs,
        [
            Harness.workflow_input(
                joinpath(
                    selected_root,
                    "forcing",
                    "met_$(year)_$(year).nc",
                ),
                "met_$(year)_$(year).nc";
                mode = "symlink",
            ) for year in stage.years
        ],
    )
    if stage.name == "accelerated_spin"
        push!(
            inputs,
            Harness.workflow_input(
                "stage:prespin/casa_final.csv",
                "casa_initial.csv",
            ),
        )
    elseif stage.name == "normal_spin"
        push!(
            inputs,
            Harness.workflow_input(
                "stage:accelerated_spin/casa_final.csv",
                "casa_initial.csv";
                transform = "casa_passive_carbon_x10",
            ),
        )
    end
    return inputs
end

function write_fortran_stage_control(controls, points, stage)
    control = Harness.write_smoke_control(
        controls;
        points,
        daily_output = 0,
        soil_model = 1,
        loops = stage.loops,
        initialization = stage.initialization,
        years = (first(stage.years), last(stage.years)),
        cycle = 1,
        meteorology = "met_1901_1901.nc",
        casa_initial = "casa_initial.csv",
        netcdf_interval = stage.interval,
    )
    control_path = joinpath(controls, "$(stage.name).lst")
    mv(control, control_path; force = true)
    return control_path
end

function prepare_fortran_reference(config, fixture)
    root = config.fortran_reference_directory
    selected_root = joinpath(root, "selected_inputs")
    forcing_root = joinpath(selected_root, "forcing")
    controls = joinpath(root, "configuration", "controls")
    mkpath(forcing_root)
    mkpath(controls)
    FortranFixture.write_fortran_grid(
        fixture.files["grid"],
        joinpath(selected_root, "grid.csv"),
    )
    for year in 1901:1920
        FortranFixture.write_fortran_meteorology(
            fixture.files["forcing"],
            joinpath(forcing_root, "met_$(year)_$(year).nc");
            selected_year = year,
        )
    end
    stages = Dict{String, Any}[]
    for stage in FORTRAN_STAGES
        control_path = write_fortran_stage_control(
            controls,
            length(config.sites),
            stage,
        )
        push!(
            stages,
            Dict(
                "name" => stage.name,
                "control" =>
                    relpath(control_path, joinpath(root, "configuration")),
                "outputs" => ["casa_final.csv", "casa_flux_final.csv"],
                "input" =>
                    fortran_inputs(config, fixture, selected_root, stage),
            ),
        )
    end
    workflow = Dict(
        "schema_version" => 1,
        "name" => "issue-85-four-site-casa-c-fortran",
        "source_commit" => config.source_commit,
        "stage" => stages,
    )
    path = joinpath(root, "configuration", "workflow.toml")
    Harness.write_toml_atomic(path, workflow)
    return path
end

function run_fortran_reference(config, fixture)
    workflow = prepare_fortran_reference(config, fixture)
    executable = Harness.ensure_fortran_build(
        config.source_root,
        config.fortran_reference_directory;
        expected_commit = config.source_commit,
    )
    Harness.run_stage_workflow(
        executable,
        workflow,
        config.fortran_reference_directory,
    )
    return joinpath(
        config.fortran_reference_directory,
        "stages",
        "03-normal_spin",
        "casa_final.csv",
    )
end

function compare_plant_boundary(
    state,
    path;
    atol = FORTRAN_BOUNDARY_ATOL,
    rtol = FORTRAN_BOUNDARY_RTOL,
)
    columns, rows = SelectedCASA.native_casa().read_boundary_csv(path)
    metrics = Dict{String, Any}()
    for (reference_name, variable) in PLANT_BOUNDARY_VARIABLES
        haskey(columns, reference_name) ||
            error("Fortran boundary is missing $reference_name")
        actual =
            1000 .*
            vec(Array(parent(getproperty(state.casa_plant, variable))))
        expected = [
            parse(Float64, row[columns[reference_name]]) for row in rows
        ]
        metrics[reference_name] = SelectedCASA.native_casa().error_metrics(
            actual,
            expected;
            atol,
            rtol,
        )
    end
    return Dict(
        "reference" => abspath(path),
        "points" => length(rows),
        "variable" => metrics,
        "all_match" =>
            all(metric["all_match"] for metric in values(metrics)),
    )
end

function validated_fortran_boundary(config)
    root = config.fortran_reference_directory
    metadata_path = joinpath(root, "workflow_metadata.toml")
    isfile(metadata_path) ||
        error("fresh Fortran workflow metadata is missing: $metadata_path")
    metadata = TOML.parsefile(metadata_path)
    get(metadata, "status", nothing) == "complete" ||
        error("fresh Fortran workflow is not complete")
    get(metadata, "source_commit", nothing) == config.source_commit ||
        error("fresh Fortran workflow source commit differs")
    normal_root = joinpath(root, "stages", "03-normal_spin")
    stage_metadata = TOML.parsefile(joinpath(normal_root, "stage_metadata.toml"))
    get(stage_metadata, "status", nothing) == "complete" ||
        error("fresh Fortran normal spin is not complete")
    grid = SelectedCASA.native_casa().read_grid(
        joinpath(root, "stages", "01-prespin", "grid.csv"),
    )
    getproperty.(grid, :cell_id) == getproperty.(config.sites, :cell_id) ||
        error("fresh Fortran cells differ from the canonical issue-85 cells")
    getproperty.(grid, :pft) == getproperty.(config.sites, :pft) ||
        error("fresh Fortran PFTs differ from the canonical issue-85 sites")
    boundary = joinpath(normal_root, "casa_final.csv")
    isfile(boundary) || error("fresh Fortran normal-spin boundary is missing")
    return (; boundary, metadata_path)
end

function validate_handoff_reference(
    config,
    checkpoint,
    model,
    workflow_manifest,
)
    reference = validated_fortran_boundary(config)
    state, _ = ClimaLand.read_checkpoint(checkpoint; model)
    comparison = compare_plant_boundary(state, reference.boundary)
    comparison["all_match"] ||
        error("four-site normal-spin checkpoint differs from fresh Fortran")
    report = Dict(
        "schema" => "climaland-casa-fortran-handoff-validation",
        "schema_version" => 1,
        "accepted" => true,
        "source_commit" => config.source_commit,
        "checkpoint" => abspath(checkpoint),
        "checkpoint_sha256" => sha256sum(checkpoint),
        "workflow_manifest" => abspath(workflow_manifest),
        "workflow_manifest_sha256" => sha256sum(workflow_manifest),
        "fortran_boundary" => abspath(reference.boundary),
        "fortran_boundary_sha256" => sha256sum(reference.boundary),
        "fortran_workflow_metadata" => abspath(reference.metadata_path),
        "fortran_workflow_metadata_sha256" =>
            sha256sum(reference.metadata_path),
        "cell_ids" => getproperty.(config.sites, :cell_id),
        "comparison" => comparison,
    )
    path = joinpath(
        config.output_directory,
        "independent_fortran_validation.toml",
    )
    mkpath(dirname(path))
    open(path, "w") do io
        TOML.print(io, report; sorted = true)
    end
    return path
end

function checkpoint_plant_model(selected_parameters)
    FT = Float64
    drivers = ClimaLand.Vegetation.CASA.PrescribedDrivers(
        _ -> zero(FT),
        _ -> zero(FT),
        _ -> zero(FT),
        _ -> zero(FT),
        _ -> zero(FT),
        _ -> one(FT),
        _ -> zero(FT),
    )
    return ClimaLand.Vegetation.CASA.CASAPlantModel{FT}(;
        parameters = SelectedCASA.native_casa().carbon_only_plant_parameters(
            selected_parameters,
        ),
        drivers,
        domain = ClimaLand.Domains.Point(; z_sfc = zero(FT)),
        temporal_mode = ClimaLand.Vegetation.CASA.FixedInterval(FT(1800)),
    )
end

function copy_plant_state!(target, source, source_model, target_model, index)
    source_plant = source_model.casa_plant
    variables = ClimaLand.prognostic_vars(source_plant)
    variables == ClimaLand.prognostic_vars(target_model) ||
        error("source and target CASA plant checkpoint variables differ")
    for variable in variables
        source_values =
            vec(Array(parent(getproperty(source.casa_plant, variable))))
        target_values = parent(getproperty(target.casa_plant, variable))
        length(target_values) == 1 ||
            error("split checkpoint target must contain exactly one point")
        target_values[1] = source_values[index]
    end
    return target
end

function plant_state_matches(point_state, source_state, source_model, index)
    for variable in ClimaLand.prognostic_vars(source_model.casa_plant)
        source_values =
            vec(Array(parent(getproperty(source_state.casa_plant, variable))))
        point_values =
            vec(Array(parent(getproperty(point_state.casa_plant, variable))))
        length(point_values) == 1 && point_values[1] == source_values[index] ||
            return false
    end
    return true
end

function save_split_checkpoints(
    config,
    fixture,
    source_checkpoint,
    source_model,
)
    source_state, time =
        ClimaLand.read_checkpoint(source_checkpoint; model = source_model)
    records = Dict{String, Any}()
    for (index, site) in enumerate(config.sites)
        site_collection = collection(config, fixture, [site])
        setup =
            SelectedCASA.load_setup(:carbon_only; collection = site_collection)
        model = checkpoint_plant_model(setup.normal.parameters[site.pft])
        state, _, _ = ClimaLand.initialize(model)
        copy_plant_state!(state, source_state, source_model, model, index)
        directory =
            joinpath(config.output_directory, "checkpoints", site.site_id)
        mkpath(directory)
        ClimaLand.save_checkpoint(state, time, directory; model)
        checkpoint =
            only(filter(endswith(".hdf5"), readdir(directory; join = true)))
        restored, restored_time = ClimaLand.read_checkpoint(checkpoint; model)
        verified =
            restored_time == time &&
            plant_state_matches(restored, source_state, source_model, index)
        verified ||
            error("split checkpoint round trip failed for $(site.site_id)")
        records[site.site_id] = (;
            checkpoint,
            source_checkpoint,
            workflow_manifest = "",
            checkpoint_roundtrip_verified = verified,
        )
    end
    return records
end

function write_checkpoint_bundle_manifest(
    config,
    fixture_manifest_path,
    records,
    validation_report_path,
)
    validation = TOML.parsefile(validation_report_path)
    get(validation, "accepted", false) === true ||
        throw(ArgumentError("independent Fortran validation is not accepted"))
    get(validation, "source_commit", nothing) == config.source_commit ||
        throw(ArgumentError("independent Fortran source commit differs"))
    expected = Set(getproperty.(config.sites, :site_id))
    Set(keys(records)) == expected || throw(
        ArgumentError(
            "a completed bundle requires all four canonical checkpoints",
        ),
    )
    sites = map(config.sites) do site
        record = records[site.site_id]
        record.checkpoint_roundtrip_verified || throw(
            ArgumentError("checkpoint round trip failed for $(site.site_id)"),
        )
        for path in (
            record.checkpoint,
            record.source_checkpoint,
            record.workflow_manifest,
        )
            isempty(path) ||
                isfile(path) ||
                throw(
                    ArgumentError(
                        "checkpoint provenance file is missing: $path",
                    ),
                )
        end
        for (path_key, hash_key, path, label) in (
            (
                "checkpoint",
                "checkpoint_sha256",
                record.source_checkpoint,
                "source checkpoint",
            ),
            (
                "workflow_manifest",
                "workflow_manifest_sha256",
                record.workflow_manifest,
                "normal-spin workflow manifest",
            ),
        )
            get(validation, path_key, nothing) == abspath(path) ||
                throw(
                    ArgumentError(
                        "independent Fortran validation $label path differs",
                    ),
                )
            get(validation, hash_key, nothing) == sha256sum(path) ||
                throw(ArgumentError("independent Fortran validation $label SHA-256 differs"))
        end
        return Dict(
            "id" => site.site_id,
            "cell_id" => site.cell_id,
            "pft" => site.pft,
            "grid_i" => site.grid_i,
            "grid_j" => site.grid_j,
            "checkpoint" => abspath(record.checkpoint),
            "checkpoint_sha256" => sha256sum(record.checkpoint),
            "source_four_point_checkpoint" =>
                abspath(record.source_checkpoint),
            "source_four_point_checkpoint_sha256" =>
                sha256sum(record.source_checkpoint),
            "workflow_manifest" =>
                isempty(record.workflow_manifest) ? "" :
                abspath(record.workflow_manifest),
            "workflow_manifest_sha256" =>
                isempty(record.workflow_manifest) ? "" :
                sha256sum(record.workflow_manifest),
            "checkpoint_roundtrip_verified" => true,
            "checkpoint_components" => ["casa_plant"],
        )
    end
    manifest = Dict(
        "schema" => SCHEMA,
        "schema_version" => SCHEMA_VERSION,
        "status" => "complete",
        "configuration" => "CASA carbon-only",
        "handoff_stage" => String(config.handoff_stage),
        "handoff_semantics" => "validated post-normal-spin state before the historical stage",
        "fixture_manifest" => abspath(fixture_manifest_path),
        "fixture_manifest_sha256" => sha256sum(fixture_manifest_path),
        "source_commit" => config.source_commit,
        "independent_fortran_validation" => Dict(
            "path" => abspath(validation_report_path),
            "sha256" => sha256sum(validation_report_path),
            "accepted" => true,
        ),
        "schedule" => [
            Dict(
                "name" => String(name),
                "forcing_days" => days,
                "repeats" => repeats,
            ) for (name, days, repeats) in complete_schedule()
        ],
        "site" => sites,
    )
    path = joinpath(config.output_directory, "checkpoint_bundle.toml")
    mkpath(dirname(path))
    open(path, "w") do io
        TOML.print(io, manifest; sorted = true)
    end
    return path
end

"Run one four-point CASA-C workflow and split its pre-historical checkpoint."
function run_checkpoint_production(
    config::CheckpointProductionConfig;
    fixture = prepare_checkpoint_fixture(config),
)
    fortran_boundary = run_fortran_reference(config, fixture)
    isfile(fortran_boundary) ||
        error("fresh Fortran normal-spin boundary was not produced")
    combined = collection(config, fixture)
    setup = SelectedCASA.load_setup(:carbon_only; collection = combined)
    workflow_root = joinpath(config.output_directory, "four_site_workflow")
    result = SelectedCASA.run_selected_case(
        workflow_root;
        configuration = :carbon_only,
        collection = combined,
        compare_references = false,
        diagnostics = (),
    )
    handoff =
        only(filter(stage -> stage.name == config.handoff_stage, result.stages))
    handoff.checkpoint_roundtrip_verified ||
        error("four-point normal-spin checkpoint did not round trip")
    validation_report = validate_handoff_reference(
        config,
        handoff.checkpoint,
        setup.normal.model,
        handoff.manifest,
    )
    records = save_split_checkpoints(
        config,
        fixture,
        handoff.checkpoint,
        setup.normal.model,
    )
    records = Dict(
        name => merge(record, (; workflow_manifest = handoff.manifest)) for
        (name, record) in records
    )
    return write_checkpoint_bundle_manifest(
        config,
        fixture.manifest,
        records,
        validation_report,
    )
end

function usage_error(message)
    throw(
        ArgumentError(
            "$message; usage: --config PATH [--check-assets|--prepare-only]",
        ),
    )
end

function parse_arguments(arguments)
    config = nothing
    action = :run
    index = 1
    while index <= length(arguments)
        argument = arguments[index]
        if argument == "--config"
            index == length(arguments) &&
                usage_error("--config requires a path")
            index += 1
            config = arguments[index]
        elseif argument == "--check-assets"
            action == :run || usage_error("choose only one action")
            action = :check
        elseif argument == "--prepare-only"
            action == :run || usage_error("choose only one action")
            action = :prepare
        else
            usage_error("unknown argument `$argument`")
        end
        index += 1
    end
    isnothing(config) && usage_error("--config is required")
    return (; config, action)
end

function main(arguments = ARGS)
    options = parse_arguments(arguments)
    config = load_checkpoint_config(options.config)
    if options.action == :check
        validate_checkpoint_assets(config)
        println("validated pinned CASA checkpoint inputs from $(config.source)")
    elseif options.action == :prepare
        fixture = prepare_checkpoint_fixture(config)
        println(fixture.manifest)
    else
        println(run_checkpoint_production(config))
    end
    return 0
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(CASACheckpointProduction.main())
end
