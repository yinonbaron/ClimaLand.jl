if !isdefined(@__MODULE__, :TestbedHistoricalSiteComparison)
    include(joinpath(@__DIR__, "historical_site_comparison.jl"))
end
if !isdefined(@__MODULE__, :TestbedPinnedCORPSEAdapter)
    include(joinpath(@__DIR__, "pinned_corpse_adapter.jl"))
end
if !isdefined(@__MODULE__, :TestbedPinnedCORPSEExecutor)
    include(joinpath(@__DIR__, "pinned_corpse_executor.jl"))
end

module TestbedHistoricalCORPSESite

import Pkg
import TOML

const HistoricalSite =
    getfield(parentmodule(@__MODULE__), :TestbedHistoricalSiteComparison)
const PinnedAdapter =
    getfield(parentmodule(@__MODULE__), :TestbedPinnedCORPSEAdapter)
const PinnedExecutor =
    getfield(parentmodule(@__MODULE__), :TestbedPinnedCORPSEExecutor)
const VALIDATION_ARTIFACTS =
    joinpath(@__DIR__, "validation", "Artifacts.toml")
const REPRESENTATIVE_SCOPE =
    joinpath(@__DIR__, "validation", "scopes", "representative.toml")
const SPIN_CONTINUATION_DIRECTORY = "03-spin_continuation"
const HISTORICAL_YEARS = 1901:2014

native_corpse() = PinnedExecutor.native_corpse()
selected_corpse() = PinnedExecutor.selected_corpse()
native_casa() = PinnedExecutor.native_casa()
native_workflow() = PinnedExecutor.native_workflow()
reference_cells() = PinnedExecutor.reference_cells()

function artifact_root(binding)
    hash = Pkg.Artifacts.artifact_hash(binding, VALIDATION_ARTIFACTS)
    isnothing(hash) && error("$binding artifact binding is missing")
    if !Pkg.Artifacts.artifact_exists(hash)
        Pkg.Artifacts.ensure_artifact_installed(binding, VALIDATION_ARTIFACTS)
    end
    Pkg.Artifacts.artifact_exists(hash) || error(
        "$binding artifact $hash could not be installed; " *
        "historical site runs never regenerate it",
    )
    return Pkg.Artifacts.artifact_path(hash), string(hash)
end

function boundary_rows(boundary_root)
    root = joinpath(
        boundary_root,
        "stages",
        SPIN_CONTINUATION_DIRECTORY,
    )
    casa_columns, casa_rows =
        native_corpse().csv_table(joinpath(root, "casa_final.csv"))
    corpse_columns, corpse_rows =
        native_corpse().csv_table(joinpath(root, "corpse_final.csv"))
    reference_grid = native_casa().read_grid(joinpath(root, "grid.csv"))
    length(reference_grid) == length(casa_rows) ||
        error("CORPSE spin-continuation CASA boundary and grid differ")
    casa_by_id = Dict(
        point.cell_id => casa_rows[index] for
        (index, point) in enumerate(reference_grid)
    )
    corpse_id = corpse_columns["ijgcm"]
    corpse_by_id = Dict(
        parse(Int, row[corpse_id]) => row for row in corpse_rows
    )
    return (; casa_columns, casa_by_id, corpse_columns, corpse_by_id)
end

"Restore the complete post-spinup CASA--CORPSE boundary for selected cells."
function restore_spin_continuation_state!(state, grid, boundary_root)
    rows = boundary_rows(boundary_root)
    for (index, point) in enumerate(grid)
        haskey(rows.casa_by_id, point.cell_id) ||
            error(
                "CORPSE spin-continuation CASA boundary lacks cell " *
                "$(point.cell_id)",
            )
        haskey(rows.corpse_by_id, point.cell_id) ||
            error(
                "CORPSE spin-continuation cohort boundary lacks cell " *
                "$(point.cell_id)",
            )
        casa_row = rows.casa_by_id[point.cell_id]
        corpse_row = rows.corpse_by_id[point.cell_id]
        for (source, (component, variable)) in native_corpse().CASA_VARIABLES
            destination = getproperty(getproperty(state, component), variable)
            vec(parent(destination))[index] =
                parse(Float64, casa_row[rows.casa_columns[source]]) / 1000
        end
        for (source, suffix) in native_corpse().CORPSE_COMPONENTS,
            layer in native_corpse().LAYERS,
            cohort in native_corpse().COHORTS

            short = cohort == "rhizosphere" ? "rhiz" : "bulk"
            variable = Symbol(layer, '_', short, '_', suffix)
            column = rows.corpse_columns[
                native_corpse().corpse_column_name(layer, cohort, source)
            ]
            destination = getproperty(state.corpse_soil, variable)
            vec(parent(destination))[index] = parse(Float64, corpse_row[column])
        end
    end
    return state
end

function comparison_contract(initial_boundary, historical)
    authoritative_match =
        PinnedExecutor.stage_passed(initial_boundary) &&
        get(historical, "all_match", false)
    return Dict{String, Any}(
        "fresh_fortran" => Dict(
            "designation" => "representative-linux-v1 fresh Fortran",
            "authoritative" => true,
            "used_as_oracle" => true,
            "all_match" => authoritative_match,
            "initial_boundary" => initial_boundary,
            "historical" => historical,
        ),
        "legacy_mean" => Dict(
            "status" => "informational_only",
            "used_as_oracle" => false,
            "compared" => false,
            "reason" =>
                "the published 2000--2010 legacy mean is not " *
                "reproducible from the archived inputs",
        ),
    )
end

function annual_diagnostics(reduced, plant_labile)
    state = reduced.annual_mean
    flux = reduced.annual_total
    plant_carbon =
        state["cleaf"] .+
        state["cwood"] .+
        state["cfroot"] .+
        plant_labile
    soil_names = [
        description.name for
        description in native_corpse().REDUCED_STATE_VARIABLES if
        description.source == :state &&
        description.component == :corpse_soil
    ]
    soil_carbon = zero(first(values(state)))
    for name in soil_names
        soil_carbon .+= state[name]
    end
    gpp = flux["cgpp"]
    autotrophic_respiration = gpp .- flux["cnpp"]
    heterotrophic_respiration =
        flux["Soil_CO2"] .+ flux["LitterLayer_CO2"]
    series(values, units, aggregation) = Dict(
        "values" => vec(copy(values)) ./ 1000,
        "units" => units,
        "aggregation" => aggregation,
    )
    return Dict{String, Any}(
        "years" => collect(HISTORICAL_YEARS),
        "plant_carbon" =>
            series(plant_carbon, "kg C m-2", "annual_mean"),
        "soil_carbon" =>
            series(soil_carbon, "kg C m-2", "annual_mean"),
        "gpp" => series(gpp, "kg C m-2 yr-1", "annual_total"),
        "autotrophic_respiration" => series(
            autotrophic_respiration,
            "kg C m-2 yr-1",
            "annual_total",
        ),
        "heterotrophic_respiration" => series(
            heterotrophic_respiration,
            "kg C m-2 yr-1",
            "annual_total",
        ),
        "model_specific" => Dict(
            name => series(state[name], "kg C m-2", "annual_mean") for
            name in soil_names
        ),
    )
end

struct HistoricalAfterStep{S, A, R, L}
    stoichiometry::S
    annual_npp::A
    reduced::R
    plant_labile::L
end

function (callback::HistoricalAfterStep)(stage, step, state, parameters, time)
    native_casa().update_stoichiometry!(callback.stoichiometry, state)
    selected_corpse().accumulate_annual_npp!(callback.annual_npp, parameters)
    callback.reduced(stage, step, state, parameters, time)
    year = cld(step, 365)
    labile = vec(parent(state.casa_plant.c_labile))
    for index in eachindex(labile)
        callback.plant_labile[index, year] += 1000 * labile[index]
    end
    return nothing
end

function historical_comparison(reduced_comparison, final_boundary)
    sections = Dict{String, Any}(
        "annual_summaries" => reduced_comparison["annual_mean"],
        "end_of_year" => reduced_comparison["end_of_year"],
        "annual_budgets" => reduced_comparison["annual_total"],
        "fixed_daily_samples" => reduced_comparison["fixed_daily_sample"],
        "final_boundary" => final_boundary,
    )
    sections["all_match"] =
        PinnedExecutor.reduced_passed(reduced_comparison) &&
        PinnedExecutor.stage_passed(final_boundary)
    return sections
end

function execute_historical_site(
    output_root;
    bundle,
    boundary_root,
    fixture_manifest,
    scope_manifest,
    workers,
    cell_ids,
    forcing_artifact_hash,
    reference_artifact_hash,
)
    native_corpse().assert_single_threaded()
    length(cell_ids) == 1 ||
        throw(
            ArgumentError(
                "historical CORPSE site execution requires one cell",
            ),
        )
    scope = native_corpse().representative_scope(scope_manifest)
    cell_id = only(cell_ids)
    cell_id in scope.eligible_cell_ids || throw(
        ArgumentError(
            "cell $cell_id is not CORPSE-eligible in Representative scope",
        ),
    )
    collection = reference_cells().selected_cell_collection(
        "representative historical site",
        cell_ids;
        manifest_path = fixture_manifest,
    )
    setup = selected_corpse().load_complete_setup(collection)
    current_state = restore_spin_continuation_state!(
        setup.initial_state,
        setup.grid,
        boundary_root,
    )
    calibration_path = joinpath(
        @__DIR__,
        "validation",
        "corpse_c_representative_calibration.toml",
    )
    calibration = native_corpse().calibration_policy(calibration_path)
    spin_stage = only(
        filter(
            stage -> stage.name == :spin_continuation,
            native_corpse().canonical_stages(),
        ),
    )
    initial_boundary = PinnedExecutor.compare_boundary_summary(
        native_corpse().boundary_pairs(
            current_state,
            spin_stage,
            setup.grid,
            boundary_root,
        ),
        calibration,
        spin_stage,
        false,
    )
    before_rebase = selected_corpse().corpse_carbon_totals(current_state)
    selected_corpse().rebase_corpse_stage!(current_state)
    stoichiometry =
        native_casa().CarbonOnlyPlantStoichiometry(setup.grid, setup.parameters)
    native_casa().restore_stoichiometry!(stoichiometry, current_state)
    rebase = selected_corpse().rebase_conservation(
        before_rebase,
        selected_corpse().corpse_carbon_totals(current_state),
    )
    rebase.verified || error("CORPSE historical bookkeeping rebase failed")

    stage = only(
        filter(
            stage -> stage.name == :historical,
            native_corpse().canonical_stages(),
        ),
    )
    annual_npp = selected_corpse().AnnualNPPTracker(setup.buffers)
    reduced = native_corpse().ReducedCORPSEHistorical(1)
    plant_labile = zeros(1, length(HISTORICAL_YEARS))
    forcing_callback = PinnedExecutor.PackedForcingCallback(
        setup.forcing,
        stoichiometry,
        setup.model,
        annual_npp,
    )
    after_step_callback = HistoricalAfterStep(
        stoichiometry,
        annual_npp,
        reduced,
        plant_labile,
    )
    started = time()
    result = native_workflow().run_workflow(
        setup.model,
        current_state,
        [stage],
        joinpath(output_root, "stages", "historical");
        update_forcing! = forcing_callback,
        after_step! = after_step_callback,
        diagnostics = (),
        provenance = PinnedExecutor.stage_provenance(
            setup,
            stage,
            boundary_root,
        ),
    )
    final_state = result.state
    conservation = selected_corpse().corpse_conservation(final_state)
    conservation.verified ||
        error("CORPSE historical state violates carbon conservation")
    output = native_corpse().write_reduced_historical(
        joinpath(output_root, "historical_corpse_site.nc"),
        reduced,
        setup.grid,
        trues(1),
    )
    reduced_comparison = PinnedExecutor.compare_reduced_historical(
        output,
        bundle.reduced_history,
        calibration;
        require_full_population = false,
    )
    final_boundary = PinnedExecutor.compare_boundary_summary(
        native_corpse().boundary_pairs(
            final_state,
            stage,
            setup.grid,
            boundary_root,
        ),
        calibration,
        stage,
        false,
    )
    historical = historical_comparison(reduced_comparison, final_boundary)
    comparison = comparison_contract(initial_boundary, historical)
    passed = comparison["fresh_fortran"]["all_match"]
    point = only(setup.grid)
    site = (;
        latitude = point.latitude,
        longitude =
            point.longitude > 180 ? point.longitude - 360 : point.longitude,
        pft = point.pft,
    )
    diagnostics = annual_diagnostics(reduced, plant_labile ./ 365)
    provenance = Dict{String, Any}(
        "generation" => "representative-linux-v1",
        "forcing_artifact" => forcing_artifact_hash,
        "reference_artifact" => reference_artifact_hash,
        "fortran_source_revision" => bundle.provenance["source_revision"],
        "initial_boundary_stage" => "spin_continuation",
        "spinup_executed" => false,
        "fortran_executed" => false,
        "workers" => workers,
    )
    report_document = Dict{String, Any}(
        "schema_version" => 1,
        "model" => "CORPSE",
        "cell_id" => cell_id,
        "site" => Dict(String(key) => value for (key, value) in pairs(site)),
        "years" => [first(HISTORICAL_YEARS), last(HISTORICAL_YEARS)],
        "stages" => ["historical"],
        "outcome" => passed ? "passed" : "failed",
        "initial_state" => Dict(
            "boundary" => "spin_continuation",
            "complete_casa_corpse_state" => true,
            "bookkeeping_rebased" => rebase.verified,
        ),
        "comparison" => comparison,
        "diagnostics" => diagnostics,
        "provenance" => provenance,
        "conservation" => Dict(
            "maximum_absolute_residual_kg_c_m2" =>
                conservation.maximum_residual,
            "tolerance_kg_c_m2" => conservation.tolerance,
            "verified" => conservation.verified,
        ),
    )
    mkpath(output_root)
    report = joinpath(output_root, "historical_corpse_site.toml")
    open(report, "w") do io
        TOML.print(io, report_document; sorted = true)
    end
    seconds = time() - started
    return (;
        model = "CORPSE",
        cell_id,
        site,
        years = HISTORICAL_YEARS,
        initial_state_source = (;
            artifact = reference_artifact_hash,
            reference = bundle.reduced_history,
            boundary = "spin_continuation",
            bookkeeping = "rebased for historical stage",
        ),
        stages = (:historical,),
        output,
        report,
        diagnostics,
        comparison,
        provenance,
        passed,
        seconds,
        coverage = Dict(
            "scope_cells" => 1,
            "eligible_cells" => 1,
            "compared_cells" => 1,
            "eligibility_gaps" => Any[],
        ),
    )
end

"Run one historical CASA--CORPSE site without spinup or Fortran execution."
function run_historical_corpse_site(; cell_id = 10997, output_dir, workers = 1)
    forcing_root, forcing_hash = artifact_root("representative_forcing")
    reference_root, reference_hash = artifact_root(
        "representative_corpse_reference",
    )
    executor = (output_root; kwargs...) -> execute_historical_site(
        output_root;
        kwargs...,
        forcing_artifact_hash = forcing_hash,
        reference_artifact_hash = reference_hash,
    )
    return PinnedAdapter.run_pinned_corpse(
        output_dir;
        scope_manifest = REPRESENTATIVE_SCOPE,
        forcing_artifact_root = forcing_root,
        reference_artifact_root = reference_root,
        workers,
        cell_ids = [Int(cell_id)],
        executor,
    )
end

HistoricalSite.register_historical_site_adapter!(
    "CORPSE",
    run_historical_corpse_site,
)

end
