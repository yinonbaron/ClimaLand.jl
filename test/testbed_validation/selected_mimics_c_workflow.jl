if !isdefined(@__MODULE__, :TestbedSelectedCASAWorkflow)
    include(joinpath(@__DIR__, "selected_casa_workflow.jl"))
end
if !isdefined(@__MODULE__, :TestbedNativeMIMICSCReconstruction)
    include(joinpath(@__DIR__, "native_mimics_c_reconstruction.jl"))
end
if !isdefined(@__MODULE__, :TestbedMIMICSCCalibration)
    include(joinpath(@__DIR__, "mimics_c_calibration.jl"))
end

module TestbedSelectedMIMICSCWorkflow

import ClimaLand
import NCDatasets
import TOML

const selected_casa =
    getfield(parentmodule(@__MODULE__), :TestbedSelectedCASAWorkflow)
const native_mimics =
    getfield(parentmodule(@__MODULE__), :TestbedNativeMIMICSCReconstruction)
const calibration =
    getfield(parentmodule(@__MODULE__), :TestbedMIMICSCCalibration)

const STAGE_NAMES = ("prespin", "spin", "historical")
const HISTORICAL_YEARS = 1901:2014
const BOUNDARY_NAMES = Tuple(
    "$(component).$(variable)" for
    (_, _, component, variable) in native_mimics.BOUNDARY_VARIABLES
)
const ANNUAL_STATE_NAMES = Tuple(
    replace(native_name, "__" => ".") for
    (_, _, native_name, scale) in native_mimics.HISTORICAL_VARIABLES if
    scale == 1000.0
)
const ANNUAL_FLUX_NAMES = Tuple(
    replace(native_name, "__" => ".") for
    (_, _, native_name, scale) in native_mimics.HISTORICAL_VARIABLES if
    scale != 1000.0
)
const DAILY_NAMES = Tuple(
    replace(native_name, "__" => ".") for
    (_, _, native_name, _) in native_mimics.HISTORICAL_VARIABLES
)

function fixed_daily_sample_days()
    starts = (1, 91, 182, 274)
    return sort!([
        (year - first(HISTORICAL_YEARS)) * 365 + start + offset for
        year in (1901, 1957, 2014) for start in starts for offset in 0:6
    ],)
end

function validate_names(values, required, location)
    Set(String.(keys(values))) == Set(required) ||
        error("$location has incompatible variables")
    return nothing
end

function validate_values(
    values,
    required,
    value_count,
    cell_ids,
    eligible_positions,
    location,
)
    validate_names(values, required, location)
    expected_length = length(cell_ids) * value_count
    for name in required
        data = values[name]
        data isa AbstractVector && length(data) == expected_length ||
            error("$location.$name has incompatible dimensions")
        for position in eligible_positions
            for index in position:length(cell_ids):length(data)
                value = data[index]
                value isa Real && isfinite(value) || error(
                    "MIMICS-C oracle has an eligible nonfinite value for cell $(cell_ids[position]) at $location.$name",
                )
            end
        end
    end
    return nothing
end

function validate_tolerance(values, required, location)
    validate_names(values, required, location)
    for name in required
        tolerance = values[name]
        Set(String.(keys(tolerance))) == Set(("atol", "rtol")) ||
            error("$location.$name has an incompatible tolerance")
        all(
            value -> value isa Real && isfinite(value) && value >= 0,
            Base.values(tolerance),
        ) || error("$location.$name has an invalid tolerance")
    end
    return nothing
end

function validate_policy(policy)
    Set(String.(keys(policy))) == Set((
        "fresh_fortran_boundary",
        "fresh_fortran_annual",
        "fresh_fortran_daily",
        "fresh_fortran_budget",
    )) || error("MIMICS-C Comparison Policy has incompatible rules")
    boundaries = policy["fresh_fortran_boundary"]
    Set(String.(keys(boundaries))) == Set(STAGE_NAMES) ||
        error("MIMICS-C boundary policy has incompatible stages")
    for stage in STAGE_NAMES
        validate_tolerance(
            boundaries[stage],
            BOUNDARY_NAMES,
            "fresh_fortran_boundary.$stage",
        )
    end
    annual = policy["fresh_fortran_annual"]
    Set(String.(keys(annual))) ==
    Set(("annual_mean", "end_of_year", "annual_total")) ||
        error("MIMICS-C annual policy has incompatible reducers")
    validate_tolerance(
        annual["annual_mean"],
        ANNUAL_STATE_NAMES,
        "fresh_fortran_annual.annual_mean",
    )
    validate_tolerance(
        annual["end_of_year"],
        ANNUAL_STATE_NAMES,
        "fresh_fortran_annual.end_of_year",
    )
    validate_tolerance(
        annual["annual_total"],
        ANNUAL_FLUX_NAMES,
        "fresh_fortran_annual.annual_total",
    )
    validate_tolerance(
        policy["fresh_fortran_daily"],
        DAILY_NAMES,
        "fresh_fortran_daily",
    )
    validate_tolerance(
        policy["fresh_fortran_budget"],
        ("historical_residual_kg_c",),
        "fresh_fortran_budget",
    )
    return nothing
end

function validate_gaps(gaps, cell_ids)
    seen = Set{Int}()
    for gap in gaps
        get(gap, "model", nothing) == "MIMICS-C" ||
            error("MIMICS-C Eligibility Gap has the wrong model")
        cell_id = get(gap, "cell_id", nothing)
        cell_id in cell_ids ||
            error("MIMICS-C Eligibility Gap is outside the supplied collection")
        get(gap, "reviewed", false) === true &&
            !isempty(strip(String(get(gap, "reason", "")))) ||
            error("MIMICS-C Eligibility Gap is not reviewed")
        haskey(gap, "first_nonfinite_stage") &&
            haskey(gap, "first_nonfinite_date") &&
            haskey(gap, "first_nonfinite_variable") ||
            error("MIMICS-C Eligibility Gap lacks nonfinite evidence")
        cell_id in seen && error("MIMICS-C Eligibility Gap is duplicated")
        push!(seen, cell_id)
    end
    return seen
end

function validate_provenance(provenance)
    revision = get(provenance, "fortran_source_revision", "")
    length(revision) == 40 && all(isxdigit, revision) ||
        error("MIMICS-C oracle Fortran source revision is invalid")
    for name in ("generator_sha256", "scope_manifest_sha256")
        digest = get(provenance, name, "")
        length(digest) == 64 && all(isxdigit, digest) ||
            error("MIMICS-C oracle $name is invalid")
    end
    for name in ("fortran_grid", "fixture_grid", "fortran_workflow")
        source = get(provenance, name, Dict{String, Any}())
        !isempty(String(get(source, "id", ""))) ||
            error("MIMICS-C oracle $name has no logical ID")
        digest = get(source, "sha256", "")
        length(digest) == 64 && all(isxdigit, digest) ||
            error("MIMICS-C oracle $name SHA-256 is invalid")
    end
    return nothing
end

function validate_cells(reference, collection)
    cells = get(reference, "cell", Dict{String, Any}[])
    length(cells) == length(collection.cells) ||
        error("Pinned MIMICS-C oracle has incompatible cell metadata")
    for (record, cell) in zip(cells, collection.cells)
        get(record, "cell_id", nothing) == cell.id &&
            get(record, "pft", nothing) == cell.pft &&
            all(
                value -> value isa Real && isfinite(value),
                (
                    get(record, "latitude", nothing),
                    get(record, "longitude", nothing),
                ),
            ) || error("Pinned MIMICS-C oracle has invalid cell metadata")
    end
    return nothing
end

function scope_contract(
    collection,
    reference,
    scope_manifest_path,
    runtime_gaps,
)
    isfile(scope_manifest_path) ||
        error("MIMICS-C Scope Manifest is missing: $scope_manifest_path")
    scope = TOML.parsefile(scope_manifest_path)
    get(scope, "schema_version", nothing) == 1 ||
        error("Unsupported MIMICS-C Scope Manifest schema")
    get(scope, "name", nothing) == collection.name ||
        error("MIMICS-C Scope Manifest name does not match the collection")
    cell_ids = Int.(get(scope, "cell_ids", Int[]))
    cell_ids == Int.(getproperty.(collection.cells, :id)) ||
        error("MIMICS-C Scope Manifest cells do not match the collection")
    digest = native_mimics.native_workflow().sha256sum(scope_manifest_path)
    digest == reference["provenance"]["scope_manifest_sha256"] ||
        error("MIMICS-C Scope Manifest hash does not match the oracle")
    gaps = [
        gap for
        gap in get(scope, "eligibility_gaps", Dict{String, Any}[]) if
        get(gap, "model", nothing) == "MIMICS-C"
    ]
    isnothing(runtime_gaps) ||
        runtime_gaps == gaps ||
        error(
            "Runtime MIMICS-C Eligibility Gaps differ from the Scope Manifest",
        )
    return gaps
end

"""
    workflow_reference(collection; path, comparison_policy, scope_manifest_path)

Load and validate one reduced MIMICS-C Comparison Oracle against the exact
supplied cell collection. Reviewed gaps remove a cell atomically; all values
for every other cell must be finite.
"""
function workflow_reference(
    collection;
    path,
    comparison_policy,
    scope_manifest_path = joinpath(
        @__DIR__,
        "validation",
        "scopes",
        "$(collection.name).toml",
    ),
    eligibility_gaps = nothing,
)
    isfile(path) || error("Pinned MIMICS-C oracle is missing: $path")
    reference = TOML.parsefile(path)
    get(reference, "schema_version", nothing) == 1 ||
        error("Unsupported MIMICS-C oracle schema")
    get(reference, "model", nothing) == "MIMICS-C" ||
        error("Pinned oracle is not for MIMICS-C")
    get(reference, "scope", nothing) == collection.name ||
        error("Pinned MIMICS-C oracle scope does not match the collection")
    cell_ids = Int.(get(reference, "cell_ids", Int[]))
    supplied_ids = Int.(getproperty.(collection.cells, :id))
    cell_ids == supplied_ids || error(
        "Pinned MIMICS-C oracle cell IDs do not exactly match the supplied collection",
    )
    validate_cells(reference, collection)
    eligibility_gaps = scope_contract(
        collection,
        reference,
        scope_manifest_path,
        eligibility_gaps,
    )
    gap_ids = validate_gaps(eligibility_gaps, cell_ids)
    eligible_ids = filter(id -> id ∉ gap_ids, cell_ids)
    positions = findall(id -> id ∉ gap_ids, cell_ids)
    isempty(positions) && error("MIMICS-C Scope Manifest has no eligible cells")
    validate_provenance(get(reference, "provenance", Dict{String, Any}()))
    validate_policy(comparison_policy)

    oracle = get(reference, "oracle", Dict{String, Any}())
    Set(String.(keys(oracle))) ==
    Set(("boundary", "annual", "daily", "budget")) ||
        error("Pinned MIMICS-C oracle has incompatible sections")
    boundaries = oracle["boundary"]
    Set(String.(keys(boundaries))) == Set(STAGE_NAMES) ||
        error("Pinned MIMICS-C oracle has incompatible boundary stages")
    for stage in STAGE_NAMES
        validate_values(
            boundaries[stage],
            BOUNDARY_NAMES,
            1,
            cell_ids,
            positions,
            "boundary.$stage",
        )
    end
    annual = oracle["annual"]
    Int.(get(annual, "years", Int[])) == collect(HISTORICAL_YEARS) ||
        error("Pinned MIMICS-C oracle has incompatible annual years")
    year_count = length(HISTORICAL_YEARS)
    validate_values(
        annual["annual_mean"],
        ANNUAL_STATE_NAMES,
        year_count,
        cell_ids,
        positions,
        "annual.annual_mean",
    )
    validate_values(
        annual["end_of_year"],
        ANNUAL_STATE_NAMES,
        year_count,
        cell_ids,
        positions,
        "annual.end_of_year",
    )
    validate_values(
        annual["annual_total"],
        ANNUAL_FLUX_NAMES,
        year_count,
        cell_ids,
        positions,
        "annual.annual_total",
    )
    daily = oracle["daily"]
    Int.(get(daily, "sample_days", Int[])) == fixed_daily_sample_days() ||
        error("Pinned MIMICS-C oracle must retain the fixed 84 daily samples")
    validate_values(
        daily["variable"],
        DAILY_NAMES,
        length(fixed_daily_sample_days()),
        cell_ids,
        positions,
        "daily.variable",
    )
    budget = oracle["budget"]
    get(budget, "units", nothing) == "kg C" &&
        get(budget, "reducer", nothing) == "maximum_absolute_residual" ||
        error("Pinned MIMICS-C oracle has an incompatible budget reducer")
    residual = get(budget, "maximum_absolute_residual_kg_c", nothing)
    residual isa Real && isfinite(residual) && residual >= 0 ||
        error("Pinned MIMICS-C oracle has an invalid budget residual")
    validate_values(
        Dict("historical_residual_kg_c" => budget["historical_residual_kg_c"]),
        ("historical_residual_kg_c",),
        1,
        cell_ids,
        positions,
        "budget",
    )
    residual == maximum(abs, budget["historical_residual_kg_c"][positions]) ||
        error("Pinned MIMICS-C oracle budget reducer is inconsistent")
    by_id = Dict(id => index for (index, id) in enumerate(cell_ids))
    return (;
        reference,
        oracle,
        cell_ids,
        eligible_ids,
        eligibility_gaps,
        indices = (; by_id),
        comparison_policy,
        provenance = reference["provenance"],
        path = abspath(path),
    )
end

function compare_payload(
    actual,
    expected,
    tolerance,
    collection,
    reference_indices,
    concurrency_budget = getfield(
        parentmodule(@__MODULE__),
        :TestbedReferenceCellComparisons,
    ).ConcurrencyBudget(
        1,
    ),
)
    indices =
        reference_indices isa AbstractDict ? (; by_id = reference_indices) :
        reference_indices
    return selected_casa.compare_snapshot(
        actual,
        expected,
        tolerance,
        collection,
        indices,
        concurrency_budget,
    )
end

mutable struct PackedMIMICSForcing{B, F, T}
    base::B
    buffers::F
    porosity::Vector{Float64}
    frozen_saturation::Matrix{Float64}
    forced_annual_npp::Matrix{Float64}
    annual_npp_tracker::T
end

function PackedMIMICSForcing(
    dataset,
    cell_indices,
    grid,
    soils,
    parameters,
    phenology_path,
    buffers,
    domain,
)
    # `PackedForcing` never reads the deposition field for carbon-only runs.
    deposition = zero(buffers.gpp)
    base = selected_casa.PackedForcing(
        dataset,
        cell_indices,
        grid,
        soils,
        parameters,
        phenology_path,
        buffers,
        deposition,
    )
    points = length(grid)
    days = length(HISTORICAL_YEARS) * 365
    roots = reduce(
        vcat,
        permutedims(
            collect(native_mimics.casa().root_fractions(parameters[point.pft])),
        ) for point in grid
    )
    frozen_raw = Float64.(dataset["xfrznmoist"][:, :, cell_indices])
    frozen = zeros(points, days)
    porosity = [soils[point.cell_id].porosity for point in grid]
    for point in eachindex(grid)
        base.active[point] || continue
        for day in 1:days
            frozen[point, day] = min(
                1.0,
                sum(
                    roots[point, layer] * frozen_raw[layer, day, point] for
                    layer in axes(roots, 2)
                ) / porosity[point],
            )
        end
    end
    raw_gpp = permutedims(Float64.(dataset["xcgpp"][:, cell_indices]))
    annual_npp = zeros(points, length(HISTORICAL_YEARS))
    for (year_index, _) in enumerate(HISTORICAL_YEARS)
        year_days = ((year_index - 1) * 365 + 1):(year_index * 365)
        for point in eachindex(grid)
            base.active[point] || continue
            annual_npp[point, year_index] =
                sum(view(raw_gpp, point, year_days)) / 2 / 1000
        end
    end
    tracker = native_mimics.AnnualNPPTracker(domain)
    return PackedMIMICSForcing(
        base,
        buffers,
        porosity,
        frozen,
        annual_npp,
        tracker,
    )
end

function update_forcing!(forcing::PackedMIMICSForcing, stage, index, time)
    selected_casa.update_forcing!(forcing.base, stage, index, time)
    year, day = native_mimics.casa().forcing_year_day(stage, index)
    source_index = (year - first(HISTORICAL_YEARS)) * 365 + day
    liquid = vec(parent(forcing.buffers.liquid_water))
    liquid_saturation = vec(parent(forcing.buffers.liquid_saturation))
    frozen_saturation = vec(parent(forcing.buffers.frozen_saturation))
    for point in eachindex(liquid)
        if forcing.base.active[point]
            liquid_saturation[point] =
                min(1.0, liquid[point] / forcing.porosity[point])
            frozen_saturation[point] =
                forcing.frozen_saturation[point, source_index]
        else
            liquid_saturation[point] = 0.0
            frozen_saturation[point] = 0.0
        end
    end
    day == 1 || return nothing
    tracker = forcing.annual_npp_tracker
    annual_npp = vec(parent(forcing.buffers.annual_npp))
    forced =
        view(forcing.forced_annual_npp, :, year - first(HISTORICAL_YEARS) + 1)
    if tracker.active_stage != stage.name
        tracker.active_stage = stage.name
        annual_npp .= forced
    else
        annual_npp .= vec(parent(tracker.accumulated))
        native_mimics.apply_annual_npp_sentinel!(annual_npp, forced)
    end
    tracker.accumulated .= 0.0
    return nothing
end

function load_setup(; collection)
    cells =
        getfield(parentmodule(@__MODULE__), :TestbedReferenceCellComparisons)
    return cells.with_fixture(collection) do fixture
        grid =
            selected_casa.selected_grid(fixture.files["grid"], fixture.cell_ids)
        soils = native_mimics.casa().read_soils(fixture.files["soil"])
        domain = native_mimics.casa().gridded_domain(length(grid))
        buffers = native_mimics.MIMICSBuffers(domain)
        built = native_mimics.build_gridded_model(
            grid,
            soils,
            fixture.files["casa_c_parameters"],
            fixture.files["mimics_parameters"],
            buffers;
            domain,
        )
        forcing = PackedMIMICSForcing(
            fixture.forcing,
            fixture.cell_indices,
            grid,
            soils,
            built.parameters,
            fixture.files["phenology"],
            buffers,
            domain,
        )
        return (;
            collection,
            cell_ids = fixture.cell_ids,
            grid,
            soils,
            domain,
            buffers,
            built,
            forcing,
            initial_state = native_mimics.gridded_initial_state(
                built.model,
                grid,
                built.parameters,
            ),
            files = fixture.files,
        )
    end
end

state_snapshot(Y) = native_mimics.casa().state_snapshot(Y)

function historical_restart(reference, cell_ids)
    length(cell_ids) == 1 || throw(
        ArgumentError(
            "historical MIMICS-C runs require exactly one cell",
        ),
    )
    cell_id = only(cell_ids)
    cell_id in reference.eligible_ids || throw(
        ArgumentError("cell $cell_id is not eligible for pinned MIMICS-C"),
    )
    position = get(reference.indices.by_id, cell_id, nothing)
    isnothing(position) && throw(
        ArgumentError(
            "cell $cell_id is absent from the pinned MIMICS-C oracle",
        ),
    )
    boundary = reference.oracle["boundary"]["spin"]
    values = Dict(
        name => [Float64(boundary[name][position])] for name in BOUNDARY_NAMES
    )
    return (; stage = :spin, cell_ids = [cell_id], values)
end

function load_historical_restart!(state, restart)
    snapshot = state_snapshot(state)
    Set(keys(restart.values)) == Set(keys(snapshot)) ||
        error("MIMICS-C historical restart has incompatible variables")
    for (name, values) in restart.values
        component_name, variable = Symbol.(split(name, '.'))
        destination = vec(
            parent(getproperty(getproperty(state, component_name), variable)),
        )
        length(destination) == length(values) ||
            error("MIMICS-C historical restart has incompatible cell count")
        destination .= values
    end
    return state
end

function compare_boundary_reference(
    reference,
    stage,
    Y,
    collection,
    concurrency_budget,
)
    return compare_payload(
        state_snapshot(Y),
        reference.oracle["boundary"][String(stage.name)],
        reference.comparison_policy["fresh_fortran_boundary"][String(
            stage.name,
        )],
        collection,
        reference.indices,
        concurrency_budget,
    )
end

function compare_historical_reference(
    reference,
    path,
    actual_budget,
    collection,
    concurrency_budget,
)
    daily = reference.oracle["daily"]
    daily_actual = NCDatasets.NCDataset(path) do output
        Dict(
            name => vec(
                Array(
                    output[replace(name, "." => "__")][:, daily["sample_days"]],
                ),
            ) for name in DAILY_NAMES
        )
    end
    daily_report = compare_payload(
        daily_actual,
        daily["variable"],
        reference.comparison_policy["fresh_fortran_daily"],
        collection,
        reference.indices,
        concurrency_budget,
    )
    annual_reports = Dict{String, Any}()
    NCDatasets.NCDataset(path) do output
        actual = selected_casa.reduced_annual_values(
            output,
            reference.oracle["annual"],
        )
        for reducer in ("annual_mean", "end_of_year", "annual_total")
            annual_reports[reducer] = compare_payload(
                actual[reducer],
                reference.oracle["annual"][reducer],
                reference.comparison_policy["fresh_fortran_annual"][reducer],
                collection,
                reference.indices,
                concurrency_budget,
            )
        end
    end
    annual = Dict(
        "reducer" => annual_reports,
        "all_match" =>
            all(report["all_match"] for report in values(annual_reports)),
    )
    budget = compare_budget_reference(
        reference,
        actual_budget,
        collection,
        concurrency_budget,
    )
    return Dict(
        "output" => Dict("records" => NCDatasets.NCDataset(path) do output
            size(output["time"], 1)
        end),
        "reference" => reference.path,
        "provenance" => reference.provenance,
        "fixed_daily_samples" => daily_report,
        "annual" => annual,
        "budget" => budget,
        "all_match" =>
            daily_report["all_match"] &&
            annual["all_match"] &&
            budget["all_match"],
    )
end

function historical_budget_values(boundaries, path, grid)
    cell_count = length(grid)
    start = zeros(cell_count)
    stop = zeros(cell_count)
    for name in BOUNDARY_NAMES
        start .+= boundaries["spin"][name]
        stop .+= boundaries["historical"][name]
    end
    npp, respiration = NCDatasets.NCDataset(path) do output
        (
            vec(sum(output["diagnostic__cnpp"][:, :]; dims = 2)) .*
            native_mimics.DAY_SECONDS,
            vec(
                sum(output["diagnostic__mimics_respiration"][:, :]; dims = 2),
            ) .* native_mimics.DAY_SECONDS,
        )
    end
    residual_per_area = stop .- start .- (npp .- respiration)
    residual_kg = getproperty.(grid, :area_m2) .* residual_per_area
    all(isfinite, residual_kg) ||
        error("eligible Julia MIMICS-C budget contains a nonfinite value")
    return Dict(
        "units" => "kg C",
        "reducer" => "maximum_absolute_residual",
        "maximum_absolute_residual_kg_c" => maximum(abs, residual_kg),
        "historical_residual_kg_c" => residual_kg,
    )
end

function compare_budget_reference(
    reference,
    actual,
    collection,
    concurrency_budget,
)
    expected = reference.oracle["budget"]
    comparison = compare_payload(
        Dict("historical_residual_kg_c" =>
                actual["historical_residual_kg_c"]),
        Dict(
            "historical_residual_kg_c" =>
                expected["historical_residual_kg_c"],
        ),
        reference.comparison_policy["fresh_fortran_budget"],
        collection,
        reference.indices,
        concurrency_budget,
    )
    comparison["units"] = "kg C"
    comparison["reducer"] = "maximum_absolute_residual"
    comparison["julia_maximum_absolute_residual_kg_c"] =
        actual["maximum_absolute_residual_kg_c"]
    comparison["fortran_maximum_absolute_residual_kg_c"] =
        expected["maximum_absolute_residual_kg_c"]
    return comparison
end

function stage_provenance(setup, stage)
    return Dict(
        "model" => "ClimaLand integrated CASA plant and MIMICS carbon-only soil",
        "configuration" => "selected-cell $(setup.collection.name) collection",
        "pft" => "exact supplied Scope Manifest cell IDs",
        "parameter_file" => Dict(
            "source" => abspath(setup.files["mimics_parameters"]),
            "sha256" => native_mimics.native_workflow().sha256sum(
                setup.files["mimics_parameters"],
            ),
            "mimics_source" => abspath(setup.files["mimics_parameters"]),
            "mimics_sha256" => native_mimics.native_workflow().sha256sum(
                setup.files["mimics_parameters"],
            ),
            "casa_source" => abspath(setup.files["casa_c_parameters"]),
            "casa_sha256" => native_mimics.native_workflow().sha256sum(
                setup.files["casa_c_parameters"],
            ),
        ),
        "forcing" => [
            Dict(
                "stage" => String(stage.name),
                "source" => abspath(setup.files["forcing"]),
                "sha256" => native_mimics.native_workflow().sha256sum(
                    setup.files["forcing"],
                ),
            ),
        ],
    )
end

function annotate_report!(
    path,
    scope_collection,
    active_collection,
    eligibility_gaps,
)
    report = TOML.parsefile(path)
    budget = report["carbon_budget"]
    stage_budgets = collect(values(budget["stage"]))
    budget["units"] = "kg C"
    budget["reducer"] = "maximum_absolute_residual"
    budget["maximum_absolute_residual_kg_c"] =
        maximum(abs(values["residual_kg_c"]) for values in stage_budgets)
    report["coverage"] = Dict(
        "scope_cell_ids" => getproperty.(scope_collection.cells, :id),
        "eligible_cell_ids" => getproperty.(active_collection.cells, :id),
        "scope_cells" => length(scope_collection.cells),
        "compared_cells" => length(active_collection.cells),
        "eligibility_gaps" => eligibility_gaps,
    )
    temporary = "$path.tmp"
    open(temporary, "w") do io
        TOML.print(io, report; sorted = true)
    end
    mv(temporary, path; force = true)
    return path
end

function run_selected_case(
    output_root;
    collection,
    concurrency_budget = getfield(
        parentmodule(@__MODULE__),
        :TestbedReferenceCellComparisons,
    ).ConcurrencyBudget(
        1,
    ),
    stages = (
        native_mimics.native_workflow().NativeStage(
            :prespin,
            365,
            100;
            write_output = false,
        ),
        native_mimics.native_workflow().NativeStage(
            :spin,
            20 * 365,
            499;
            write_output = false,
        ),
        native_mimics.native_workflow().NativeStage(:historical, 114 * 365, 1),
    ),
    budget_rtol = 5e-12,
    compare_references = true,
    reference_path = nothing,
    comparison_policy = nothing,
    scope_manifest_path = joinpath(
        @__DIR__,
        "validation",
        "scopes",
        "$(collection.name).toml",
    ),
    eligibility_gaps = nothing,
    execution_cell_ids = nothing,
    nonfinite_observer = nothing,
    historical_restart_stage = nothing,
)
    reference = if compare_references
        isnothing(reference_path) &&
            error("Pinned MIMICS-C oracle path is required")
        isnothing(comparison_policy) &&
            error("MIMICS-C Comparison Policy is required")
        workflow_reference(
            collection;
            path = reference_path,
            comparison_policy,
            scope_manifest_path,
            eligibility_gaps,
        )
    else
        nothing
    end
    cells =
        getfield(parentmodule(@__MODULE__), :TestbedReferenceCellComparisons)
    scope_collection =
        isnothing(execution_cell_ids) ? collection :
        cells.subset(collection, execution_cell_ids)
    requested_ids = getproperty.(scope_collection.cells, :id)
    requested = Set(requested_ids)
    eligible_ids =
        isnothing(reference) ? requested_ids :
        filter(id -> id in requested, reference.eligible_ids)
    active_collection = cells.subset(scope_collection, eligible_ids)
    reported_gaps =
        isnothing(reference) ? Dict{String, Any}[] :
        filter(
            gap -> Int(gap["cell_id"]) in requested,
            reference.eligibility_gaps,
        )
    setup = load_setup(; collection = active_collection)
    boundary_snapshots = Dict{String, Any}()
    if !isnothing(historical_restart_stage)
        historical_restart_stage == :spin || throw(
            ArgumentError(
                "MIMICS-C historical restart must use the spin boundary",
            ),
        )
        getproperty.(stages, :name) == (:historical,) || throw(
            ArgumentError(
                "a historical restart may execute only the historical stage",
            ),
        )
        isnothing(reference) && throw(
            ArgumentError(
                "a historical restart requires a pinned MIMICS-C oracle",
            ),
        )
        restart = historical_restart(reference, eligible_ids)
        load_historical_restart!(setup.initial_state, restart)
        boundary_snapshots[String(restart.stage)] =
            state_snapshot(setup.initial_state)
    end
    budget = native_mimics.CarbonBudgetAccumulator(setup.grid, setup.domain)
    stoichiometry = native_mimics.casa().CarbonOnlyPlantStoichiometryTracker(
        setup.grid,
        setup.built.parameters,
    )
    isnothing(historical_restart_stage) ||
        native_mimics.casa().restore_stoichiometry!(
            stoichiometry,
            setup.initial_state,
        )
    plant_points = native_mimics.casa().point_field(
        setup.domain,
        [setup.built.parameters[point.pft] for point in setup.grid],
    )
    fmet_coefficients = (
        setup.built.mimics["fmet_p(1)"],
        setup.built.mimics["fmet_p(2)"],
        setup.built.mimics["fmet_p(3)"],
    )
    set_initial_cache! = ClimaLand.make_set_initial_cache(setup.built.model)
    diagnostics = native_mimics.mimics_diagnostics()
    function update_drivers!(stage, index, time)
        update_forcing!(setup.forcing, stage, index, time)
        native_mimics.casa().apply_stoichiometry!(
            stoichiometry,
            stage.name,
            setup.built.model,
        )
    end
    function before_step!(stage, _, Y, p, time)
        native_mimics.update_litter_quality!(
            setup.buffers,
            set_initial_cache!,
            plant_points,
            fmet_coefficients,
            Y,
            p,
            time,
        )
    end
    function after_step!(stage, step, Y, p, _)
        native_mimics.accumulate_annual_npp!(
            setup.forcing.annual_npp_tracker,
            p,
        )
        native_mimics.accumulate_budget!(budget, stage, p)
        native_mimics.casa().update_stoichiometry!(stoichiometry, Y)
        if !isnothing(nonfinite_observer)
            nonfinite_observer(stage, step, Y, p, diagnostics)
        end
    end
    carbon_budget(stage, initial_state, final_state) =
        native_mimics.carbon_budget_report(
            budget,
            stage,
            initial_state,
            final_state,
            budget_rtol,
        )
    function compare_boundary(stage, result)
        boundary_snapshots[String(stage.name)] = state_snapshot(result.state)
        return isnothing(reference) ?
               Dict("skipped" => "reference comparison disabled") :
               compare_boundary_reference(
            reference,
            stage,
            result.state,
            active_collection,
            concurrency_budget,
        )
    end
    function compare_historical(path)
        model_budget =
            historical_budget_values(boundary_snapshots, path, setup.grid)
        return isnothing(reference) ?
               Dict(
            "output" => Dict("records" => NCDatasets.NCDataset(path) do output
                size(output["time"], 1)
            end),
            "budget" => model_budget,
            "skipped" => "reference comparison disabled",
        ) :
               compare_historical_reference(
            reference,
            path,
            model_budget,
            active_collection,
            concurrency_budget,
        )
    end
    result = native_mimics.run_case(
        setup.initial_state,
        stages,
        output_root;
        model = setup.built.model,
        update_forcing! = update_drivers!,
        before_step!,
        after_step!,
        diagnostics,
        output_eltype = Float32,
        deflatelevel = 1,
        provenance = stage -> stage_provenance(setup, stage),
        compare_boundary,
        compare_historical,
        carbon_budget,
    )
    annotate_report!(
        result.report,
        scope_collection,
        active_collection,
        reported_gaps,
    )
    return result
end

function run_historical_case(
    output_root;
    collection,
    cell_id::Integer,
    concurrency_budget = getfield(
        parentmodule(@__MODULE__),
        :TestbedReferenceCellComparisons,
    ).ConcurrencyBudget(
        1,
    ),
    reference_path,
    comparison_policy,
    scope_manifest_path = joinpath(
        @__DIR__,
        "validation",
        "scopes",
        "representative.toml",
    ),
    eligibility_gaps = Dict{String, Any}[],
)
    stages = (native_mimics.native_workflow().NativeStage(
        :historical,
        114 * 365,
        1,
    ),)
    return run_selected_case(
        output_root;
        collection,
        concurrency_budget,
        stages,
        reference_path,
        comparison_policy,
        scope_manifest_path,
        eligibility_gaps,
        execution_cell_ids = [Int(cell_id)],
        historical_restart_stage = :spin,
    )
end

end
