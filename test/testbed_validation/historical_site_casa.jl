if !isdefined(@__MODULE__, :TestbedHistoricalSiteComparison)
    include(joinpath(@__DIR__, "historical_site_comparison.jl"))
end
if !isdefined(@__MODULE__, :TestbedSelectedCASAWorkflow)
    include(joinpath(@__DIR__, "selected_casa_workflow.jl"))
end
if !isdefined(@__MODULE__, :TestbedNativeCASACNReconstruction)
    include(joinpath(@__DIR__, "native_casa_cn_reconstruction.jl"))
end

module TestbedHistoricalSiteCASA

import Pkg
import SHA
import TOML

import NCDatasets

historical_sites() =
    getfield(parentmodule(@__MODULE__), :TestbedHistoricalSiteComparison)
selected_casa() =
    getfield(parentmodule(@__MODULE__), :TestbedSelectedCASAWorkflow)
reference_cells() =
    getfield(parentmodule(@__MODULE__), :TestbedReferenceCellComparisons)
native_workflow() = getfield(parentmodule(@__MODULE__), :TestbedNativeWorkflow)

const VALIDATION_ARTIFACTS = joinpath(@__DIR__, "validation", "Artifacts.toml")
const FORCING_BINDING = "representative_forcing"
const REFERENCE_BINDINGS = Dict(
    "CASA-C" => "representative_casa_c_reference",
    "CASA-CN" => "representative_casa_cn_reference",
)
const CONFIGURATIONS =
    Dict("CASA-C" => :carbon_only, "CASA-CN" => :carbon_nitrogen)
const COMMON_DIAGNOSTICS = Set((
    "plant_carbon",
    "soil_carbon",
    "gpp",
    "autotrophic_respiration",
    "heterotrophic_respiration",
))
const CN_DIAGNOSTICS =
    Set(("plant_nitrogen", "soil_nitrogen", "mineral_nitrogen"))
const HISTORICAL_STAGE =
    native_workflow().NativeStage(:historical, 114 * 365, 1)

sha256sum(path) = open(path) do io
    bytes2hex(SHA.sha256(io))
end

function artifact_directory(binding)
    hash = Pkg.Artifacts.artifact_hash(binding, VALIDATION_ARTIFACTS)
    isnothing(hash) && error("Pinned artifact binding $binding is missing")
    if !Pkg.Artifacts.artifact_exists(hash)
        Pkg.Artifacts.ensure_artifact_installed(binding, VALIDATION_ARTIFACTS)
    end
    Pkg.Artifacts.artifact_exists(hash) ||
        error("Pinned artifact $binding could not be installed")
    return Pkg.Artifacts.artifact_path(hash), string(hash)
end

function artifact_payload(directory, role)
    manifest_path = joinpath(directory, "manifest.toml")
    manifest = TOML.parsefile(manifest_path)
    payload = get(get(manifest, "payload", Dict{String, Any}()), role, nothing)
    payload isa String ||
        error("Pinned artifact does not declare its $role payload")
    path = joinpath(directory, payload)
    isfile(path) || error("Pinned artifact $role payload is missing")
    expected = get(
        get(manifest, "files", Dict{String, Any}()),
        payload,
        nothing,
    )
    expected == sha256sum(path) ||
        error("Pinned artifact $role payload failed SHA-256 verification")
    return path, manifest_path
end

function pinned_inputs(model)
    forcing_root, forcing_hash = artifact_directory(FORCING_BINDING)
    fixture_manifest, forcing_manifest =
        artifact_payload(forcing_root, "fixture_manifest")
    reference_root, reference_hash =
        artifact_directory(REFERENCE_BINDINGS[model])
    reference, reference_manifest = artifact_payload(reference_root, "oracle")
    return (;
        fixture_manifest,
        reference,
        forcing_hash,
        reference_hash,
        forcing_manifest,
        reference_manifest,
    )
end

function site_metadata(setup, collection)
    point = only(setup.grid)
    cell = only(collection.cells)
    return (;
        longitude =
            point.longitude > 180 ? point.longitude - 360 : point.longitude,
        latitude = point.latitude,
        pft = point.pft,
        reasons = copy(cell.reasons),
    )
end

series(values, units, aggregation) = (; values, units, aggregation)

function comparison_passed(comparison)
    retained = all(
        get(comparison[name], "all_match", false) for
        name in ("restart", "historical", "final_state")
    )
    budgets = get(comparison, "budget", Dict{String, Any}())
    budget_close =
        !isempty(budgets) && all(
            get(budget, "all_close", false) for budget in values(budgets)
        )
    return retained && budget_close
end

function assemble_result(;
    model,
    cell_id,
    site,
    initial_state_source,
    output,
    report,
    diagnostics,
    comparison,
    provenance,
)
    return (;
        model,
        cell_id,
        site,
        years = 1901:2014,
        initial_state_source,
        stages = (:historical,),
        output,
        report,
        diagnostics,
        comparison,
        provenance,
        passed = comparison["all_match"],
    )
end

function annual_mean(output, names)
    return [
        sum(
            sum(
                output[name][
                    1,
                    ((year - 1) * 365 + 1):(365year),
                ],
            ) for name in names
        ) / 365 for year in 1:114
    ]
end

function annual_total(output, name)
    day_seconds = 86400.0
    return [
        sum(output[name][1, ((year - 1) * 365 + 1):(365year)]) *
        day_seconds for year in 1:114
    ]
end

function annual_diagnostics(path, configuration)
    return NCDatasets.NCDataset(path) do output
        gpp = annual_total(output, "diagnostic__cgpp")
        npp = annual_total(output, "diagnostic__cnpp")
        soil_pool_names = (
            "casa_soil__c_litter_metabolic",
            "casa_soil__c_litter_structural",
            "casa_soil__c_litter_cwd",
            "casa_soil__c_soil_microbial",
            "casa_soil__c_soil_slow",
            "casa_soil__c_soil_passive",
        )
        diagnostics = Dict{String, Any}(
            "plant_carbon" => series(
                annual_mean(
                    output,
                    (
                        "casa_plant__c_leaf",
                        "casa_plant__c_wood",
                        "casa_plant__c_fine_root",
                        "casa_plant__c_labile",
                    ),
                ),
                "kg C m-2",
                "annual_mean",
            ),
            "soil_carbon" => series(
                annual_mean(
                    output,
                    soil_pool_names,
                ),
                "kg C m-2",
                "annual_mean",
            ),
            "gpp" => series(gpp, "kg C m-2 yr-1", "annual_total"),
            "autotrophic_respiration" => series(
                gpp .- npp,
                "kg C m-2 yr-1",
                "annual_total",
            ),
            "heterotrophic_respiration" => series(
                annual_total(output, "diagnostic__cresp"),
                "kg C m-2 yr-1",
                "annual_total",
            ),
            "model_specific" => Dict(
                replace(name, "casa_soil__" => "") => series(
                    annual_mean(output, (name,)),
                    "kg C m-2",
                    "annual_mean",
                ) for name in soil_pool_names
            ),
        )
        if configuration == :carbon_nitrogen
            diagnostics["plant_nitrogen"] = series(
                annual_mean(
                    output,
                    (
                        "casa_plant__n_leaf",
                        "casa_plant__n_wood",
                        "casa_plant__n_fine_root",
                    ),
                ),
                "kg N m-2",
                "annual_mean",
            )
            diagnostics["soil_nitrogen"] = series(
                annual_mean(
                    output,
                    (
                        "casa_soil__n_litter_metabolic",
                        "casa_soil__n_litter_structural",
                        "casa_soil__n_litter_cwd",
                        "casa_soil__n_soil_microbial",
                        "casa_soil__n_soil_slow",
                        "casa_soil__n_soil_passive",
                    ),
                ),
                "kg N m-2",
                "annual_mean",
            )
            diagnostics["mineral_nitrogen"] = series(
                annual_mean(output, ("casa_soil__n_mineral",)),
                "kg N m-2",
                "annual_mean",
            )
        end
        COMMON_DIAGNOSTICS ⊆ Set(keys(diagnostics)) ||
            error("CASA historical diagnostics are incomplete")
        if configuration == :carbon_nitrogen
            CN_DIAGNOSTICS ⊆ Set(keys(diagnostics)) ||
                error("CASA-CN historical diagnostics are incomplete")
        end
        return diagnostics
    end
end

function run_casa_historical_site(
    model;
    cell_id,
    output_dir,
    workers,
    inputs = pinned_inputs(model),
)
    configuration = CONFIGURATIONS[model]
    collection = reference_cells().selected_cell_collection(
        "representative historical site",
        (cell_id,);
        manifest_path = inputs.fixture_manifest,
    )
    setup = selected_casa().load_setup(configuration; collection)
    reference = selected_casa().workflow_reference(
        configuration,
        collection;
        path = inputs.reference,
    )
    initial_state = selected_casa().restart_state!(
        setup.initial_state,
        reference,
        cell_id;
        source = "native_julia",
        boundary = "normal_spin",
    )
    diagnostics = selected_casa().default_diagnostics(configuration, setup)
    result = selected_casa().run_selected_case(
        output_dir;
        configuration,
        collection,
        concurrency_budget = reference_cells().ConcurrencyBudget(workers),
        stages = (HISTORICAL_STAGE,),
        reference_path = inputs.reference,
        diagnostics,
        initial_state,
        restart_source = "native_julia",
        restart_boundary = "normal_spin",
        setup_override = setup,
    )
    report = TOML.parsefile(result.report)
    comparison = Dict(
        "restart" => get(
            report,
            "initialization_comparison",
            Dict{String, Any}(),
        ),
        "historical" => get(
            report,
            "historical_comparison",
            Dict{String, Any}(),
        ),
        "final_state" => get(
            get(report, "boundary_comparison", Dict{String, Any}()),
            "historical",
            Dict{String, Any}(),
        ),
        "budget" => Dict(
            "carbon" => get(
                report,
                "carbon_budget",
                Dict{String, Any}(),
            ),
        ),
    )
    if model == "CASA-CN"
        comparison["budget"]["nitrogen"] = get(
            report,
            "nitrogen_budget",
            Dict{String, Any}(),
        )
    end
    comparison["all_match"] = comparison_passed(comparison)
    historical = comparison["historical"]
    comparison["fortran_coverage"] = Dict(
        "fixed_daily_samples" => haskey(
            get(historical, "source", Dict{String, Any}()),
            "fresh_fortran",
        ),
        "annual_summaries" => haskey(
            get(
                get(historical, "annual", Dict{String, Any}()),
                "source",
                Dict{String, Any}(),
            ),
            "fresh_fortran",
        ),
        "final_state" => haskey(
            get(comparison["final_state"], "source", Dict{String, Any}()),
            "fresh_fortran",
        ),
    )
    initial_state_source = (;
        artifact = inputs.reference_hash,
        reference = inputs.reference,
        reference_sha256 = sha256sum(inputs.reference),
        source = "native_julia",
        boundary = "normal_spin",
    )
    provenance = Dict(
        "forcing_artifact" => inputs.forcing_hash,
        "forcing_manifest" => inputs.forcing_manifest,
        "forcing_manifest_sha256" => sha256sum(inputs.forcing_manifest),
        "reference_artifact" => inputs.reference_hash,
        "reference_manifest" => inputs.reference_manifest,
        "reference_manifest_sha256" => sha256sum(inputs.reference_manifest),
        "fortran_executed" => false,
        "spinup_executed" => false,
    )
    return assemble_result(;
        model,
        cell_id,
        site = site_metadata(setup, collection),
        initial_state_source,
        output = result.output,
        report = result.report,
        diagnostics = annual_diagnostics(result.output, configuration),
        comparison,
        provenance,
    )
end

struct CASAAdapter
    model::String
end

(adapter::CASAAdapter)(; cell_id, output_dir, workers) =
    run_casa_historical_site(
        adapter.model;
        cell_id,
        output_dir,
        workers,
    )

for model in keys(REFERENCE_BINDINGS)
    historical_sites().register_historical_site_adapter!(
        model,
        CASAAdapter(model),
    )
end

end
