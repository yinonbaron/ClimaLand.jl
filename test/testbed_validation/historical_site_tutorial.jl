module TestbedHistoricalSiteTutorial

using LinearAlgebra
using Printf

import NCDatasets
import TOML

const CELL_ID = 10997
const MODELS = ("CASA-C", "CASA-CN", "MIMICS-C", "MIMICS-CN", "CORPSE")
const YEARS = 1901:2014
const BOUNDARIES = Dict(
    "CASA-C" => "normal_spin",
    "CASA-CN" => "normal_spin",
    "MIMICS-C" => "spin",
    "MIMICS-CN" => "spin_continuation",
    "CORPSE" => "spin_continuation",
)
const TESTBED_DIRECTORY = @__DIR__

function configure_execution()
    Threads.nthreads() == 1 || error(
        "the pinned CORPSE comparison requires one Julia thread; " *
        "rerun with --threads=1",
    )
    LinearAlgebra.BLAS.set_num_threads(1)
    return nothing
end

# ## Load and verify the workflow
#
# The entry point loads only the native Julia historical adapters. Those
# adapters resolve the pinned `representative-linux-v1` artifacts, verify
# their manifests and payload hashes, select cell 10997 from the immutable
# Representative scope, and restore the model-specific historical boundary.

function historical_site_api()
    if isdefined(Main, :TestbedHistoricalSiteComparison)
        return getfield(Main, :TestbedHistoricalSiteComparison)
    end
    if !isdefined(@__MODULE__, :TestbedHistoricalSiteComparison)
        include(joinpath(TESTBED_DIRECTORY, "historical_site_entrypoint.jl"))
    end
    return Base.invokelatest(
        getfield,
        @__MODULE__,
        :TestbedHistoricalSiteComparison,
    )
end

function run_models(
    output_directory;
    models = MODELS,
    workers = 1,
    runner = nothing,
)
    mkpath(output_directory)
    active_runner = if isnothing(runner)
        Base.invokelatest(getfield, historical_site_api(), :run_historical_site)
    else
        runner
    end
    results = map(models) do model
        result = Base.invokelatest(
            active_runner,
            model;
            cell_id = CELL_ID,
            output_dir = joinpath(output_directory, lowercase(model)),
            workers,
        )
        result.cell_id == CELL_ID ||
            error("adapter selected the wrong cell")
        result.years == YEARS ||
            error("adapter selected the wrong forcing period")
        result.stages == (:historical,) ||
            error("adapter attempted a non-historical stage")
        get(result.provenance, "fortran_executed", true) == false ||
            error("historical tutorial must not execute Fortran")
        get(result.provenance, "spinup_executed", true) == false ||
            error("historical tutorial must not execute spinup")
        latitude = result.site.latitude
        longitude = result.site.longitude
        latitude_label = latitude < 0 ? "$(-latitude)°S" : "$(latitude)°N"
        longitude_label =
            longitude < 0 ? "$(-longitude)°W" : "$(longitude)°E"
        println(
            "$(result.model): site=$(result.cell_id) ",
            "($latitude_label, $longitude_label, ",
            "PFT $(result.site.pft)); " *
            "boundary=$(result.initial_state_source.boundary); ",
            "artifact=$(result.initial_state_source.artifact); ",
            "stage=$(only(result.stages)) " *
            "$(first(result.years))-$(last(result.years)); ",
            "passed=$(result.passed)",
        )
        return result
    end
    return results
end

# ## Read comparable diagnostics
#
# Pools are reduced to annual means. Daily flux rates are integrated to
# annual totals. Plant respiration is GPP minus NPP; soil respiration uses the
# model-specific heterotrophic-respiration diagnostic. Soil-pool totals are
# useful across models, while individual soil pools remain model-specific.

annual_mean(values) = [
    sum(@view values[((year - 1) * 365 + 1):(year * 365)]) / 365 for
    year in 1:length(YEARS)
]

annual_total(values) = [
    sum(@view values[((year - 1) * 365 + 1):(year * 365)]) * 86400 for
    year in 1:length(YEARS)
]

function read_daily(dataset, name)
    haskey(dataset, name) || return nothing
    values = vec(Float64.(Array(dataset[name][:])))
    length(values) == length(YEARS) * 365 || return nothing
    return values
end

function sum_daily(dataset, names)
    available = filter(name -> !isnothing(read_daily(dataset, name)), names)
    isempty(available) && return nothing
    total = zeros(length(YEARS) * 365)
    for name in available
        total .+= read_daily(dataset, name)
    end
    return total
end

function soil_carbon_names(dataset, model)
    prefix =
        startswith(model, "CASA") ? "casa_soil__c_" :
        startswith(model, "MIMICS") ? "mimics_soil__c_" : "corpse_soil__"
    names = filter(name -> startswith(name, prefix), String.(keys(dataset)))
    if model == "CORPSE"
        names = filter(names) do name
            any(
                    occursin(token, name) for token in (
                        "unprotected",
                        "protected",
                        "living_microbe",
                        "c_litter_cwd",
                    )
                ) &&
                !occursin("original", name) &&
                !occursin("cumulative", name)
        end
    end
    return names
end

function soil_nitrogen_names(dataset, model)
    prefix = startswith(model, "CASA") ? "casa_soil__n_" : "mimics_soil__n_"
    return filter(name -> startswith(name, prefix), String.(keys(dataset)))
end

diagnostic_values(series) =
    Float64.(series isa AbstractDict ? series["values"] : series.values)

function diagnostic_summary(result)
    if result.diagnostics isa AbstractDict &&
       haskey(result.diagnostics, "plant_carbon")
        common_names = (
            "plant_carbon",
            "soil_carbon",
            "gpp",
            "autotrophic_respiration",
            "heterotrophic_respiration",
        )
        nitrogen_names = ("plant_nitrogen", "soil_nitrogen", "mineral_nitrogen")
        common = Dict(
            name => diagnostic_values(result.diagnostics[name]) for
            name in common_names if haskey(result.diagnostics, name)
        )
        model_specific = Dict(
            name => diagnostic_values(series) for (name, series) in
            get(result.diagnostics, "model_specific", Dict{String, Any}())
        )
        nitrogen = Dict(
            name => diagnostic_values(result.diagnostics[name]) for
            name in nitrogen_names if haskey(result.diagnostics, name)
        )
        return (; common, model_specific, nitrogen)
    end
    return NCDatasets.NCDataset(result.output) do dataset
        plant_carbon = sum_daily(
            dataset,
            [
                "casa_plant__c_labile",
                "casa_plant__c_leaf",
                "casa_plant__c_wood",
                "casa_plant__c_fine_root",
            ],
        )
        soil_carbon =
            sum_daily(dataset, soil_carbon_names(dataset, result.model))
        gpp = read_daily(dataset, "diagnostic__cgpp")
        npp = read_daily(dataset, "diagnostic__cnpp")
        heterotrophic =
            let candidates = (
                    "diagnostic__cresp",
                    "diagnostic__mimics_respiration",
                    "diagnostic__corpse_respiration",
                )
                name = findfirst(
                    candidate -> haskey(dataset, candidate),
                    candidates,
                )
                isnothing(name) ? nothing :
                read_daily(dataset, candidates[name])
            end
        common = Dict{String, Any}()
        isnothing(plant_carbon) ||
            (common["plant_carbon"] = annual_mean(plant_carbon))
        isnothing(soil_carbon) ||
            (common["soil_carbon"] = annual_mean(soil_carbon))
        isnothing(gpp) || (common["gpp"] = annual_total(gpp))
        if !isnothing(gpp) && !isnothing(npp)
            common["autotrophic_respiration"] = annual_total(gpp .- npp)
        end
        isnothing(heterotrophic) ||
            (common["heterotrophic_respiration"] = annual_total(heterotrophic))

        model_specific = Dict{String, Vector{Float64}}()
        for name in first(soil_carbon_names(dataset, result.model), 6)
            values = read_daily(dataset, name)
            isnothing(values) || (model_specific[name] = annual_mean(values))
        end

        nitrogen = Dict{String, Vector{Float64}}()
        if endswith(result.model, "CN")
            plant_nitrogen = sum_daily(
                dataset,
                [
                    "casa_plant__n_leaf",
                    "casa_plant__n_wood",
                    "casa_plant__n_fine_root",
                ],
            )
            soil_nitrogen =
                sum_daily(dataset, soil_nitrogen_names(dataset, result.model))
            isnothing(plant_nitrogen) ||
                (nitrogen["plant_nitrogen"] = annual_mean(plant_nitrogen))
            isnothing(soil_nitrogen) ||
                (nitrogen["soil_nitrogen"] = annual_mean(soil_nitrogen))
            mineral =
                startswith(result.model, "CASA") ? "casa_soil__n_mineral" :
                "mimics_soil__n_mineral"
            mineral_values = read_daily(dataset, mineral)
            isnothing(mineral_values) ||
                (nitrogen["mineral_nitrogen"] = annual_mean(mineral_values))
        end
        return (; common, model_specific, nitrogen)
    end
end

# ## Retained Julia--Fortran evidence
#
# The comparison table keeps each model's own variable and reducer names. It
# therefore reports errors side by side without treating unlike pools as
# equivalent. The `atol` and `rtol` values come directly from the published
# calibration policy packaged with the repository.

function comparison_rows!(rows, model, value, path = String[])
    value isa AbstractDict || return rows
    metric_keys = ("maximum_absolute_error", "atol", "rtol", "all_match")
    if all(key -> haskey(value, key), metric_keys)
        push!(
            rows,
            (;
                model,
                comparison = join(path, "."),
                maximum_absolute_error = Float64(
                    value["maximum_absolute_error"],
                ),
                atol = Float64(value["atol"]),
                rtol = Float64(value["rtol"]),
                maximum_relative_error = Float64(
                    get(value, "maximum_relative_error", NaN),
                ),
                compared_values = Int(
                    get(value, "compared_values", get(value, "values", 1)),
                ),
                failed_values = Int(
                    get(value, "failed_values", get(value, "failure_count", 0)),
                ),
                passed = Bool(value["all_match"]),
            ),
        )
        return rows
    end
    for key in sort!(String.(collect(keys(value))))
        comparison_rows!(rows, model, value[key], [path; key])
    end
    return rows
end

function comparison_rows(results)
    rows = NamedTuple[]
    for result in results
        comparison_rows!(rows, result.model, result.comparison)
    end
    return rows
end

function is_fortran_comparison(row)
    if startswith(row.model, "CASA")
        return occursin("fresh_fortran", row.comparison)
    elseif startswith(row.model, "MIMICS")
        return !occursin("native_julia", row.comparison)
    elseif row.model == "CORPSE"
        return occursin("fresh_fortran", row.comparison)
    end
    return occursin("fresh_fortran", row.comparison)
end

fortran_comparison_rows(results) =
    filter(is_fortran_comparison, comparison_rows(results))

function fortran_agreement_summary(rows; models = MODELS)
    return map(models) do model
        selected = filter(row -> row.model == model, rows)
        isempty(selected) && error("no retained Fortran checks for $model")
        passed_checks = count(row -> row.passed, selected)
        checked_values = sum(row.compared_values for row in selected)
        failed_values = sum(row.failed_values for row in selected)
        paths = getproperty.(selected, :comparison)
        annual = any(path -> occursin("annual", path), paths)
        historical = any(path -> occursin("historical", path), paths)
        boundary =
            any(path -> occursin("boundary", path), paths) ||
            any(path -> occursin("final_state", path), paths)
        evidence = if annual && boundary
            "annual + boundary"
        elseif annual
            "annual"
        elseif historical && boundary
            "historical samples + boundary"
        elseif historical
            "historical samples"
        else
            "boundary"
        end
        return (;
            model,
            evidence,
            passed_checks,
            checks = length(selected),
            checked_values,
            failed_values,
            passed = passed_checks == length(selected) && failed_values == 0,
        )
    end
end

function select_flattened_site_series(values, cell_ids, cell_id, years)
    length(values) == length(cell_ids) * length(years) ||
        error("retained annual series has incompatible dimensions")
    position = findfirst(==(cell_id), cell_ids)
    isnothing(position) && error("retained annual series omits cell $cell_id")
    matrix = reshape(Float64.(values), length(cell_ids), length(years))
    return vec(matrix[position, :])
end

const CASA_SOIL_CARBON_REFERENCE = (
    "casa_soil.c_litter_metabolic",
    "casa_soil.c_litter_structural",
    "casa_soil.c_litter_cwd",
    "casa_soil.c_soil_microbial",
    "casa_soil.c_soil_slow",
    "casa_soil.c_soil_passive",
)
const MIMICS_SOIL_CARBON_REFERENCE = (
    "mimics_soil.c_litter_metabolic",
    "mimics_soil.c_litter_structural",
    "mimics_soil.c_litter_cwd",
    "mimics_soil.c_microbe_r",
    "mimics_soil.c_microbe_k",
    "mimics_soil.c_soil_available",
    "mimics_soil.c_soil_chemical",
    "mimics_soil.c_soil_physical",
)
const CORPSE_SOIL_CARBON_REFERENCE = (
    "clitcwd",
    "LitterLayer_C1",
    "LitterLayer_C2",
    "LitterLayer_C3",
    "LitterLayer_LiveMicrobeC",
    "Soil_C1",
    "Soil_C2",
    "Soil_C3",
    "SoilProtected_C1",
    "SoilProtected_C2",
    "SoilProtected_C3",
    "Soil_LiveMicrobeC",
)

function toml_fortran_soil_carbon(result)
    reference = result.initial_state_source.reference
    data = TOML.parsefile(reference)
    annual = if result.model == "CASA-CN"
        data["configuration"]["carbon_nitrogen"]["fresh_fortran"]["annual"]
    else
        data["oracle"]["annual"]
    end
    years = Int.(annual["years"])
    years == collect(result.years) ||
        error("retained Fortran years differ for $(result.model)")
    pool_names =
        result.model == "CASA-CN" ? CASA_SOIL_CARBON_REFERENCE :
        MIMICS_SOIL_CARBON_REFERENCE
    annual_mean = annual["annual_mean"]
    all(name -> haskey(annual_mean, name), pool_names) ||
        error("retained Fortran soil-carbon pools differ for $(result.model)")
    total = zeros(length(years))
    for name in pool_names
        total .+= select_flattened_site_series(
            annual_mean[name],
            Int.(data["cell_ids"]),
            result.cell_id,
            years,
        )
    end
    return total
end

function corpse_fortran_soil_carbon(result)
    reference = result.initial_state_source.reference
    return NCDatasets.NCDataset(reference) do dataset
        years = Int.(dataset["year"][:])
        years == collect(result.years) ||
            error("retained Fortran years differ for CORPSE")
        cell_ids = Int.(dataset["cell_id"][:])
        position = findfirst(==(result.cell_id), cell_ids)
        isnothing(position) &&
            error("retained CORPSE series omits cell $(result.cell_id)")
        total = zeros(length(years))
        for name in CORPSE_SOIL_CARBON_REFERENCE
            variable = dataset["annual_mean__$name"]
            get(variable.attrib, "units", nothing) == "g C m-2" ||
                error("retained CORPSE soil-carbon units differ for $name")
            total .+= vec(Float64.(variable[position, :]))
        end
        return total ./ 1000
    end
end

function soil_carbon_comparison_series(results)
    return map(filter(result -> result.model != "CASA-C", results)) do result
        julia = diagnostic_values(result.diagnostics["soil_carbon"])
        fortran =
            result.model == "CORPSE" ? corpse_fortran_soil_carbon(result) :
            toml_fortran_soil_carbon(result)
        length(julia) == length(result.years) ||
            error("Julia soil-carbon series has incompatible dimensions")
        length(fortran) == length(result.years) ||
            error("Fortran soil-carbon series has incompatible dimensions")
        return (;
            model = result.model,
            years = collect(result.years),
            julia,
            fortran,
            units = "kg C m-2",
            source = "representative-linux-v1 retained Fortran",
        )
    end
end

function soil_carbon_comparison_summary(series)
    return map(series) do result
        residual = result.julia .- result.fortran
        return (;
            model = result.model,
            years = "$(first(result.years))-$(last(result.years))",
            values = length(result.years),
            maximum_absolute_error = maximum(abs, residual),
        )
    end
end

function write_comparison_table(path, rows)
    open(path, "w") do io
        println(
            io,
            "model\tcomparison\tmaximum_absolute_error\t" *
            "maximum_relative_error\tatol\trtol\t" *
            "compared_values\tfailed_values\tpassed",
        )
        for row in rows
            @printf(
                io,
                "%s\t%s\t%.8e\t%.8e\t%.8e\t%.8e\t%d\t%d\t%s\n",
                row.model,
                row.comparison,
                row.maximum_absolute_error,
                row.maximum_relative_error,
                row.atol,
                row.rtol,
                row.compared_values,
                row.failed_values,
                row.passed,
            )
        end
    end
    return path
end

function render_fortran_soil_carbon_timeseries(output_directory, series)
    length(series) == 4 ||
        error("expected four retained Fortran soil-carbon series")
    colors = (:dodgerblue3, :darkorange2, :seagreen3, :mediumpurple3)
    figure = CairoMakie.Figure(size = (1250, 1100))
    for (index, result) in enumerate(series)
        residual = result.julia .- result.fortran
        maximum_error = maximum(abs, residual)
        axis = CairoMakie.Axis(
            figure[(index - 1) ÷ 2 + 1, (index - 1) % 2 + 1];
            title = @sprintf(
                "%s: max |Julia - Fortran| = %.2e",
                result.model,
                maximum_error,
            ),
            xlabel = "Year",
            ylabel = "Annual mean soil C (kg C m^-2)",
        )
        CairoMakie.lines!(
            axis,
            result.years,
            result.fortran;
            color = :black,
            linewidth = 3,
            label = "Fortran",
        )
        CairoMakie.lines!(
            axis,
            result.years,
            result.julia;
            color = colors[index],
            linewidth = 2,
            linestyle = :dash,
            label = "Julia",
        )
        sample = 1:8:length(result.years)
        CairoMakie.scatter!(
            axis,
            result.years[sample],
            result.julia[sample];
            color = colors[index],
            markersize = 7,
        )
        CairoMakie.axislegend(axis; position = :lt)
    end

    residual_axis = CairoMakie.Axis(
        figure[3, 1:2];
        title = "Translation residual",
        xlabel = "Year",
        ylabel = "Julia - Fortran soil C (kg C m^-2)",
    )
    CairoMakie.hlines!(residual_axis, [0.0]; color = :gray60)
    for (index, result) in enumerate(series)
        CairoMakie.lines!(
            residual_axis,
            result.years,
            result.julia .- result.fortran;
            color = colors[index],
            linewidth = 2,
            label = result.model,
        )
    end
    CairoMakie.axislegend(residual_axis; position = :lt)
    CairoMakie.Label(
        figure[4, 1:2],
        "CASA-C is absent because its fresh-Fortran artifact retains " *
        "the final boundary, but no historical time series.";
        tellwidth = false,
    )
    path = joinpath(output_directory, "fortran_soil_carbon_timeseries.png")
    CairoMakie.save(path, figure)
    return path
end

function plot_fortran_soil_carbon_timeseries(output_directory, series)
    @eval import CairoMakie
    return Base.invokelatest(
        render_fortran_soil_carbon_timeseries,
        output_directory,
        series,
    )
end

# ## Figures

function render_summaries(output_directory, results, summaries)
    labels = Dict(
        "plant_carbon" => "Plant C (kg C m^-2)",
        "soil_carbon" => "Total soil C (kg C m^-2)",
        "gpp" => "GPP (kg C m^-2 year^-1)",
        "autotrophic_respiration" =>
            "Autotrophic respiration (kg C m^-2 year^-1)",
        "heterotrophic_respiration" =>
            "Heterotrophic respiration (kg C m^-2 year^-1)",
    )
    common_figure = CairoMakie.Figure(size = (1000, 900))
    for (index, name) in enumerate((
        "plant_carbon",
        "soil_carbon",
        "gpp",
        "autotrophic_respiration",
        "heterotrophic_respiration",
    ))
        axis = CairoMakie.Axis(
            common_figure[(index - 1) ÷ 2 + 1, (index - 1) % 2 + 1],
            xlabel = "Year",
            ylabel = labels[name],
        )
        plotted = false
        for (result, summary) in zip(results, summaries)
            haskey(summary.common, name) || continue
            CairoMakie.lines!(
                axis,
                YEARS,
                summary.common[name];
                label = result.model,
            )
            plotted = true
        end
        plotted && CairoMakie.axislegend(axis; position = :rb)
    end
    common_path = joinpath(output_directory, "common_diagnostics.png")
    CairoMakie.save(common_path, common_figure)

    pool_figure = CairoMakie.Figure(size = (1100, 900))
    for (index, (result, summary)) in enumerate(zip(results, summaries))
        axis = CairoMakie.Axis(
            pool_figure[(index - 1) ÷ 2 + 1, (index - 1) % 2 + 1],
            title = result.model,
            xlabel = "Year",
            ylabel = "Model-specific soil C (kg C m^-2)",
        )
        for (name, values) in summary.model_specific
            CairoMakie.lines!(
                axis,
                YEARS,
                values;
                label = replace(name, "__" => "."),
            )
        end
        isempty(summary.model_specific) || CairoMakie.axislegend(axis)
    end
    pool_path = joinpath(output_directory, "model_specific_pools.png")
    CairoMakie.save(pool_path, pool_figure)

    nitrogen_figure = CairoMakie.Figure(size = (1000, 700))
    for (index, name) in
        enumerate(("plant_nitrogen", "soil_nitrogen", "mineral_nitrogen"),)
        axis = CairoMakie.Axis(
            nitrogen_figure[index, 1],
            xlabel = "Year",
            ylabel = replace(name, "_" => " ") * " (kg N m^-2)",
        )
        plotted = false
        for (result, summary) in zip(results, summaries)
            haskey(summary.nitrogen, name) || continue
            CairoMakie.lines!(
                axis,
                YEARS,
                summary.nitrogen[name];
                label = result.model,
            )
            plotted = true
        end
        plotted && CairoMakie.axislegend(axis)
    end
    nitrogen_path = joinpath(output_directory, "nitrogen_diagnostics.png")
    CairoMakie.save(nitrogen_path, nitrogen_figure)
    return (; common_path, pool_path, nitrogen_path)
end

function plot_summaries(output_directory, results, summaries)
    @eval import CairoMakie
    return Base.invokelatest(
        render_summaries,
        output_directory,
        results,
        summaries,
    )
end

function parse_arguments(args)
    isempty(args) && return (;
        output_directory = abspath("historical_site_comparison_output"),
        workers = 1,
    )
    length(args) in (2, 4) || error(
        "usage: historical_testbed_comparison.jl " *
        "[--output PATH] [--workers N]",
    )
    values = Dict{String, String}()
    for index in 1:2:length(args)
        args[index] in ("--output", "--workers") ||
            error("unknown option $(args[index])")
        values[args[index]] = args[index + 1]
    end
    workers = parse(Int, get(values, "--workers", "1"))
    workers > 0 || error("workers must be positive")
    return (;
        output_directory = abspath(
            get(values, "--output", "historical_site_comparison_output"),
        ),
        workers,
    )
end

function main(
    args = String[];
    runner = nothing,
    summarizer = diagnostic_summary,
    plotter = plot_summaries,
    comparison_series_builder = soil_carbon_comparison_series,
    comparison_plotter = plot_fortran_soil_carbon_timeseries,
    table_writer = write_comparison_table,
    execution_setup = configure_execution,
)
    execution_setup()
    options = parse_arguments(args)
    results =
        run_models(options.output_directory; workers = options.workers, runner)
    summaries = summarizer.(results)
    figures = plotter(options.output_directory, results, summaries)
    rows = fortran_comparison_rows(results)
    agreement = fortran_agreement_summary(rows)
    comparison_series = comparison_series_builder(results)
    comparison_figure =
        comparison_plotter(options.output_directory, comparison_series)
    table = table_writer(
        joinpath(options.output_directory, "julia_fortran_comparison.tsv"),
        rows,
    )
    println("Historical comparison outputs: ", options.output_directory)
    return (;
        results,
        summaries,
        figures,
        agreement,
        comparison_series,
        comparison_figure,
        rows,
        table,
    )
end

# ## Documentation-build smoke preview
#
# Building the manual exercises the plotting and table path with deterministic
# illustrative data, so documentation CI stays fast and never masquerades as
# a scientific validation run. The one-command invocation above is the path
# that restores the artifacts and executes all five 114-year simulations.
#
# ![Illustrative common-diagnostic rendering](common_diagnostics.png)
#
# ![Illustrative model-specific-pool rendering](model_specific_pools.png)
#
# ![Illustrative CN nitrogen rendering](nitrogen_diagnostics.png)
#
# ![Illustrative Julia--Fortran soil-carbon rendering](fortran_soil_carbon_timeseries.png)

function documentation_preview_results()
    year_index = collect(0:(length(YEARS) - 1))
    preview_series(values, units, aggregation) = (; values, units, aggregation)
    results = map(enumerate(MODELS)) do (index, model)
        common = Dict(
            "plant_carbon" => preview_series(
                1 .+ index / 4 .+ 0.05 .* sin.(year_index ./ 8),
                "kg C m-2",
                "annual_mean",
            ),
            "soil_carbon" => preview_series(
                4 .+ index .+ 0.2 .* cos.(year_index ./ 10),
                "kg C m-2",
                "annual_mean",
            ),
            "gpp" => preview_series(
                2 .+ index / 5 .+ 0.1 .* sin.(year_index ./ 6),
                "kg C m-2 yr-1",
                "annual_total",
            ),
            "autotrophic_respiration" => preview_series(
                0.8 .+ index / 10 .+ 0.03 .* sin.(year_index ./ 6),
                "kg C m-2 yr-1",
                "annual_total",
            ),
            "heterotrophic_respiration" => preview_series(
                0.7 .+ index / 12 .+ 0.02 .* cos.(year_index ./ 7),
                "kg C m-2 yr-1",
                "annual_total",
            ),
            "model_specific" => Dict(
                "illustrative_pool" => preview_series(
                    0.5 .+ index / 8 .+ 0.01 .* year_index,
                    "kg C m-2",
                    "annual_mean",
                ),
            ),
        )
        if endswith(model, "CN")
            for name in ("plant_nitrogen", "soil_nitrogen", "mineral_nitrogen")
                common[name] = preview_series(
                    0.02 .* index .+ 0.001 .* sin.(year_index ./ 9),
                    "kg N m-2",
                    "annual_mean",
                )
            end
        end
        annual_comparison = Dict(
            "illustrative_retained_pair" => Dict(
                "maximum_absolute_error" => index * 1.0e-7,
                "maximum_relative_error" => index * 1.0e-8,
                "atol" => 1.0e-6,
                "rtol" => 1.0e-5,
                "compared_values" => 114,
                "failed_values" => 0,
                "all_match" => true,
            ),
        )
        boundary_comparison = Dict(
            "illustrative_retained_pair" => Dict(
                "maximum_absolute_error" => index * 1.0e-9,
                "maximum_relative_error" => index * 1.0e-10,
                "atol" => 1.0e-7,
                "rtol" => 1.0e-6,
                "compared_values" => 1,
                "failed_values" => 0,
                "all_match" => true,
            ),
        )
        comparison = Dict{String, Any}(
            "final_state" => Dict(
                "source" => Dict("fresh_fortran" => boundary_comparison),
            ),
        )
        if model != "CASA-C"
            comparison["historical"] = Dict(
                "annual" => Dict(
                    "source" => Dict("fresh_fortran" => annual_comparison),
                ),
            )
        end
        return (;
            model,
            cell_id = CELL_ID,
            site = (; longitude = -75.0, latitude = 8.53, pft = 14),
            years = YEARS,
            initial_state_source = (;
                artifact = "illustrative-documentation-preview",
                boundary = BOUNDARIES[model],
            ),
            stages = (:historical,),
            diagnostics = common,
            comparison,
            passed = true,
            provenance = Dict(
                "fortran_executed" => false,
                "spinup_executed" => false,
            ),
        )
    end
    return results
end

function documentation_preview_soil_carbon_comparison(results)
    selected = filter(result -> result.model != "CASA-C", results)
    return map(enumerate(selected)) do (index, result)
        julia = diagnostic_values(result.diagnostics["soil_carbon"])
        deviation = index * 1.0e-8 .* sin.(collect(eachindex(julia)) ./ 9)
        return (;
            model = result.model,
            years = collect(result.years),
            julia,
            fortran = julia .- deviation,
            units = "kg C m-2",
            source = "illustrative documentation preview",
        )
    end
end

function documentation_build_preview(output_directory = pwd())
    results = documentation_preview_results()
    summaries = diagnostic_summary.(results)
    figures = plot_summaries(output_directory, results, summaries)
    rows = fortran_comparison_rows(results)
    agreement = fortran_agreement_summary(rows)
    comparison_series = documentation_preview_soil_carbon_comparison(results)
    comparison_figure =
        plot_fortran_soil_carbon_timeseries(output_directory, comparison_series)
    table = write_comparison_table(
        joinpath(output_directory, "julia_fortran_comparison.tsv"),
        rows,
    )
    return (; figures, agreement, comparison_series, comparison_figure, table)
end

is_documentation_build(directory = @__DIR__) =
    occursin(joinpath("docs", "src", "generated"), abspath(directory))

end
