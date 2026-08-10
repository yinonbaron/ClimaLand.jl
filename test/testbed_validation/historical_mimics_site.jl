if !isdefined(@__MODULE__, :TestbedHistoricalSiteComparison)
    include(joinpath(@__DIR__, "historical_site_comparison.jl"))
end
if !isdefined(@__MODULE__, :TestbedReferenceCellComparisons)
    include(joinpath(@__DIR__, "reference_cell_comparisons.jl"))
end
if !isdefined(@__MODULE__, :TestbedSelectedMIMICSCWorkflow)
    include(joinpath(@__DIR__, "selected_mimics_c_workflow.jl"))
end
if !isdefined(@__MODULE__, :TestbedSelectedMIMICSCNWorkflow)
    include(joinpath(@__DIR__, "selected_mimics_cn_workflow.jl"))
end

module TestbedHistoricalMIMICSSite

import Pkg
import SHA
import Statistics
import TOML

import NCDatasets

historical_sites() =
    getfield(parentmodule(@__MODULE__), :TestbedHistoricalSiteComparison)
reference_cells() =
    getfield(parentmodule(@__MODULE__), :TestbedReferenceCellComparisons)
mimics_c() =
    getfield(parentmodule(@__MODULE__), :TestbedSelectedMIMICSCWorkflow)
mimics_cn() =
    getfield(parentmodule(@__MODULE__), :TestbedSelectedMIMICSCNWorkflow)
mimics_c_calibration() =
    getfield(parentmodule(@__MODULE__), :TestbedMIMICSCCalibration)
mimics_cn_calibration() =
    getfield(parentmodule(@__MODULE__), :TestbedMIMICSCNCalibration)

const VALIDATION_ARTIFACTS = joinpath(@__DIR__, "validation", "Artifacts.toml")
const SCOPE_MANIFEST =
    joinpath(@__DIR__, "validation", "scopes", "representative.toml")
const FORCING_BINDING = "representative_forcing"
const REFERENCE_BINDINGS = Dict(
    "MIMICS-C" => "representative_mimics_c_reference",
    "MIMICS-CN" => "representative_mimics_cn_reference",
)
const HISTORICAL_YEARS = 1901:2014
const DAY_SECONDS = 86400.0
const PLANT_CARBON = (
    "casa_plant__c_labile",
    "casa_plant__c_leaf",
    "casa_plant__c_wood",
    "casa_plant__c_fine_root",
)
const SOIL_CARBON = (
    "mimics_soil__c_litter_metabolic",
    "mimics_soil__c_litter_structural",
    "mimics_soil__c_litter_cwd",
    "mimics_soil__c_microbe_r",
    "mimics_soil__c_microbe_k",
    "mimics_soil__c_soil_available",
    "mimics_soil__c_soil_chemical",
    "mimics_soil__c_soil_physical",
)
const PLANT_NITROGEN = (
    "casa_plant__n_leaf",
    "casa_plant__n_wood",
    "casa_plant__n_fine_root",
)
const SOIL_NITROGEN = (
    "mimics_soil__n_litter_metabolic",
    "mimics_soil__n_litter_structural",
    "mimics_soil__n_litter_cwd",
    "mimics_soil__n_microbe_r",
    "mimics_soil__n_microbe_k",
    "mimics_soil__n_soil_available",
    "mimics_soil__n_soil_chemical",
    "mimics_soil__n_soil_physical",
)

sha256sum(path) = open(path) do io
    bytes2hex(SHA.sha256(io))
end

restart_boundary(model) =
    model == "MIMICS-C" ? "spin" :
    model == "MIMICS-CN" ? "spin_continuation" :
    throw(ArgumentError("unsupported MIMICS model $model"))

selected_workflow(model) =
    model == "MIMICS-C" ? mimics_c() :
    model == "MIMICS-CN" ? mimics_cn() :
    throw(ArgumentError("unsupported MIMICS model $model"))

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

function comparison_policy(model)
    prefix = model == "MIMICS-C" ? "mimics_c" : "mimics_cn"
    boundary = joinpath(
        @__DIR__,
        "validation",
        model == "MIMICS-C" ? "mimics_c_full_grid_calibration.toml" :
        "mimics_cn_boundary_calibration.toml",
    )
    historical = joinpath(
        @__DIR__,
        "validation",
        "$(prefix)_historical_calibration.toml",
    )
    return model == "MIMICS-C" ?
           mimics_c_calibration().comparison_policy(boundary, historical) :
           mimics_cn_calibration().comparison_policy(boundary, historical)
end

function representative_collection(fixture_manifest)
    scope = TOML.parsefile(SCOPE_MANIFEST)
    return reference_cells().selected_cell_collection(
        "representative",
        Int.(scope["cell_ids"]);
        manifest_path = fixture_manifest,
    )
end

function site_metadata(reference_path, cell_id)
    reference = TOML.parsefile(reference_path)
    record = only(
        filter(
            cell -> Int(cell["cell_id"]) == cell_id,
            reference["cell"],
        ),
    )
    longitude = Float64(record["longitude"])
    return (;
        longitude = longitude > 180 ? longitude - 360 : longitude,
        latitude = Float64(record["latitude"]),
        pft = Int(record["pft"]),
    )
end

function daily_values(output, name)
    values = Array(output[name][:, :])
    size(values, 1) == 1 ||
        error("historical site output must contain one cell")
    length(values) == length(HISTORICAL_YEARS) * 365 ||
        error("historical site output must span 1901--2014")
    return vec(Float64.(values))
end

function combined_daily_values(output, names)
    values = zeros(length(HISTORICAL_YEARS) * 365)
    for name in names
        values .+= daily_values(output, name)
    end
    return values
end

annual_mean(values) =
    vec(Statistics.mean(reshape(values, 365, :); dims = 1))
annual_total(values) =
    vec(sum(reshape(values, 365, :); dims = 1)) .* DAY_SECONDS
series(values, units; aggregation) = (; values, units, aggregation)

function annual_diagnostics(path, model)
    return NCDatasets.NCDataset(path) do output
        gpp = daily_values(output, "diagnostic__cgpp")
        npp = daily_values(output, "diagnostic__cnpp")
        diagnostics = Dict{String, Any}(
            "plant_carbon" => series(
                annual_mean(combined_daily_values(output, PLANT_CARBON)),
                "kg C m^-2",
                aggregation = "annual_mean",
            ),
            "soil_carbon" => series(
                annual_mean(combined_daily_values(output, SOIL_CARBON)),
                "kg C m^-2",
                aggregation = "annual_mean",
            ),
            "gpp" => series(
                annual_total(gpp),
                "kg C m^-2 yr^-1",
                aggregation = "annual_total",
            ),
            "autotrophic_respiration" => series(
                annual_total(gpp .- npp),
                "kg C m^-2 yr^-1",
                aggregation = "annual_total",
            ),
            "heterotrophic_respiration" => series(
                annual_total(
                    daily_values(output, "diagnostic__mimics_respiration"),
                ),
                "kg C m^-2 yr^-1",
                aggregation = "annual_total",
            ),
            "model_specific" => Dict(
                replace(name, "mimics_soil__" => "") => series(
                    annual_mean(daily_values(output, name)),
                    "kg C m^-2",
                    aggregation = "annual_mean",
                ) for name in SOIL_CARBON
            ),
        )
        if model == "MIMICS-CN"
            diagnostics["plant_nitrogen"] = series(
                annual_mean(combined_daily_values(output, PLANT_NITROGEN)),
                "kg N m^-2",
                aggregation = "annual_mean",
            )
            diagnostics["soil_nitrogen"] = series(
                annual_mean(combined_daily_values(output, SOIL_NITROGEN)),
                "kg N m^-2",
                aggregation = "annual_mean",
            )
            diagnostics["mineral_nitrogen"] = series(
                annual_mean(daily_values(output, "mimics_soil__n_mineral")),
                "kg N m^-2",
                aggregation = "annual_mean",
            )
        end
        return diagnostics
    end
end

function normalized_result(
    model,
    cell_id,
    result,
    report,
    diagnostics,
    site,
    inputs;
    digest = sha256sum,
)
    budgets = Dict{String, Any}(
        "carbon" => get(report, "carbon_budget", Dict{String, Any}()),
    )
    model == "MIMICS-CN" && (
        budgets["nitrogen"] =
            get(report, "nitrogen_budget", Dict{String, Any}())
    )
    boundary = get(report, "boundary_comparison", Dict{String, Any}())
    historical =
        get(report, "historical_comparison", Dict{String, Any}())
    final_state = get(boundary, "historical", Dict{String, Any}())
    boundary_passed = get(final_state, "all_match", false)
    historical_passed = get(historical, "all_match", false)
    carbon_passed = get(budgets["carbon"], "all_close", false)
    nitrogen_passed =
        model == "MIMICS-CN" ?
        get(budgets["nitrogen"], "all_close", false) : true
    passed =
        boundary_passed &&
        historical_passed &&
        carbon_passed &&
        nitrogen_passed
    comparison = Dict(
        "boundary" => boundary,
        "final_state" => final_state,
        "historical" => historical,
        "budget" => budgets,
        "all_match" => passed,
    )
    initial_state_source = (;
        artifact = inputs.reference_hash,
        reference = inputs.reference,
        reference_sha256 = digest(inputs.reference),
        source = "fresh_fortran_reduced_oracle",
        boundary = restart_boundary(model),
    )
    provenance = Dict(
        "forcing_artifact" => inputs.forcing_hash,
        "forcing_manifest" => inputs.forcing_manifest,
        "forcing_manifest_sha256" => digest(inputs.forcing_manifest),
        "reference_artifact" => inputs.reference_hash,
        "reference_manifest" => inputs.reference_manifest,
        "reference_manifest_sha256" => digest(inputs.reference_manifest),
        "fortran_executed" => false,
        "spinup_executed" => false,
    )
    return (;
        model,
        cell_id,
        site,
        years = HISTORICAL_YEARS,
        initial_state_source,
        stages = (:historical,),
        output = result.output,
        report = result.report,
        diagnostics,
        comparison,
        passed,
        provenance,
    )
end

function run_mimics_historical_site(
    model;
    cell_id,
    output_dir,
    workers,
    inputs = pinned_inputs(model),
)
    collection = representative_collection(inputs.fixture_manifest)
    policy = comparison_policy(model)
    workflow = selected_workflow(model)
    result = workflow.run_historical_case(
        output_dir;
        collection,
        cell_id,
        concurrency_budget = reference_cells().ConcurrencyBudget(workers),
        reference_path = inputs.reference,
        comparison_policy = policy,
        scope_manifest_path = SCOPE_MANIFEST,
    )
    report = TOML.parsefile(result.report)
    diagnostics = annual_diagnostics(result.output, model)
    site = site_metadata(inputs.reference, cell_id)
    return normalized_result(
        model,
        cell_id,
        result,
        report,
        diagnostics,
        site,
        inputs,
    )
end

for model in keys(REFERENCE_BINDINGS)
    historical_sites().register_historical_site_adapter!(
        model,
        (; cell_id, output_dir, workers) -> run_mimics_historical_site(
            model;
            cell_id,
            output_dir,
            workers,
        ),
    )
end

end
