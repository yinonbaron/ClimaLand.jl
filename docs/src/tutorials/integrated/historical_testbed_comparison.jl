# # Historical coupled biogeochemistry at a Representative site

# ClimaLand's testbed couples CASA vegetation to several soil
# biogeochemistry models. This tutorial runs five coupled configurations at
# one Representative grid cell and compares the Julia trajectories with
# retained Fortran evidence:
#
# - CASA-C and CASA-CN,
# - MIMICS-C and MIMICS-CN, and
# - CORPSE-C.
#
# We use Representative cell 10997, at 8.53 degrees north and 75 degrees
# west, with plant functional type 14. Each model starts from its immutable
# post-spinup boundary and advances only the 1901--2014 historical period.
# The workflow does not execute Fortran or repeat spinup.
#
# The focus of this tutorial is the sequence used to restore, run, compare,
# and plot the coupled models. For artifact hashes, comparison tolerances,
# units, and limitations, see
# [Historical coupled-biogeochemistry comparison at cell 10997](@ref).

# # Preliminary setup

# From the repository root, instantiate the simulation environment once:
#
# ```sh
# julia --project=.buildkite -e 'using Pkg; Pkg.instantiate()'
# ```
#
# Run this tutorial with one Julia thread because the pinned CORPSE
# comparison is single-threaded:
#
# ```sh
# julia --threads=1 --project=.buildkite \
#   docs/src/tutorials/integrated/historical_testbed_comparison.jl
# ```
#
# The support module contains artifact verification, model adapters,
# diagnostic reductions, and plotting helpers. Keeping those details behind
# one interface lets the tutorial show the scientific workflow directly.

const TESTBED_DIRECTORY = normpath(
    joinpath(@__DIR__, "..", "..", "..", "..", "test", "testbed_validation"),
)
include(joinpath(TESTBED_DIRECTORY, "historical_site_tutorial.jl"))
using .TestbedHistoricalSiteTutorial

const Tutorial = TestbedHistoricalSiteTutorial;

# Building the manual uses deterministic illustrative series so that
# documentation CI remains fast. Running this file directly uses the pinned
# artifacts and performs all five 114-year simulations.
documentation_build = Tutorial.is_documentation_build(@__DIR__)
documentation_build || Tutorial.configure_execution()
arguments = documentation_build ? String[] : ARGS
options = Tutorial.parse_arguments(arguments)
output_directory = documentation_build ? pwd() : options.output_directory;

# # Select the site and coupled models

# The site is already part of the immutable Representative scope. It was
# chosen because all five coupled configurations are eligible there, so the
# same forcing and vegetation type can be used for every comparison.

site =
    (; cell_id = Tutorial.CELL_ID, latitude = 8.53, longitude = -75.0, pft = 14)
models = Tutorial.MODELS
historical_years = Tutorial.YEARS
site_setup = (; site, models, historical_years)
site_setup

# The restart boundary is model-specific:
#
# | Configuration | Restored boundary |
# |:--|:--|
# | CASA-C | `normal_spin` |
# | CASA-CN | `normal_spin` |
# | MIMICS-C | `spin` |
# | MIMICS-CN | `spin_continuation` |
# | CORPSE-C | `spin_continuation` |
#
# Every adapter verifies the artifact manifest and payload checksum before
# restoring its boundary. Only the `historical` stage is passed to the native
# Julia runner.

# # Run the historical simulations

# `run_models` runs the configurations serially and checks that every result
# used cell 10997, covered 1901--2014, executed only `:historical`, and did not
# start Fortran or spinup. The documentation build follows the same result
# interface with clearly illustrative data.

results = if documentation_build
    Tutorial.documentation_preview_results()
else
    Tutorial.run_models(output_directory; models, workers = options.workers)
end;

run_summary = [
    (;
        model = result.model,
        boundary = result.initial_state_source.boundary,
        years = "$(first(result.years))-$(last(result.years))",
        stages = join(string.(result.stages), ", "),
        status = result.passed ? "passed" : "failed",
    ) for result in results
]
run_summary

# # Reduce comparable diagnostics

# Pool variables are reduced to annual means, while daily flux rates are
# integrated to annual totals. The common diagnostics are plant carbon, total
# soil carbon, gross primary production, autotrophic respiration, and
# heterotrophic respiration. CASA-CN and MIMICS-CN also expose plant, soil,
# and mineral nitrogen. Individual soil pools remain model-specific.

summaries = Tutorial.diagnostic_summary.(results);
common_diagnostics = sort!(collect(keys(first(summaries).common)))
@show common_diagnostics

# # Compare with retained Fortran evidence

# Each adapter compares the Julia output with the retained Fortran oracle and
# applies the published absolute and relative tolerances. We retain only
# checks whose source is fresh Fortran evidence, excluding native-Julia
# restart checks. The detailed table keeps model-specific variable and
# reducer names rather than treating unlike soil pools as equivalent.
# CORPSE uses the fresh Representative evidence as authoritative; its older
# legacy mean is informational only.

comparison_rows = Tutorial.fortran_comparison_rows(results)
agreement = Tutorial.fortran_agreement_summary(comparison_rows)
soil_carbon_series = if documentation_build
    Tutorial.documentation_preview_soil_carbon_comparison(results)
else
    Tutorial.soil_carbon_comparison_series(results)
end
soil_carbon_summary =
    Tutorial.soil_carbon_comparison_summary(soil_carbon_series)
comparison_table = Tutorial.write_comparison_table(
    joinpath(output_directory, "julia_fortran_comparison.tsv"),
    comparison_rows,
)
all_passed = all(result.passed for result in results)
all_fortran_checks_passed = all(result.passed for result in agreement)
comparison_status = (;
    all_passed,
    all_fortran_checks_passed,
    agreement,
    soil_carbon_summary,
    table = comparison_table,
)
comparison_status

# When run from the command line, print the model-by-model evidence counts and
# stop immediately if any retained Fortran comparison fails.

if !documentation_build
    for result in agreement
        println(
            "$(result.model): $(result.passed_checks)/$(result.checks) ",
            "Fortran checks passed across $(result.checked_values) values",
        )
    end
    for result in soil_carbon_summary
        println(
            "$(result.model): maximum annual-mean soil C difference = ",
            result.maximum_absolute_error,
            " kg C m^-2",
        )
    end
    all_fortran_checks_passed || error("retained Fortran comparison failed")
end

# Each comparison check represents one variable/reducer pair and can cover
# many annual, sampled-daily, or boundary values. A translation is accepted
# only when every checked value satisfies its model-specific tolerance.
#
# The figure below directly overlays annual-mean total soil carbon from Julia
# and retained Fortran for every model with a complete 1901--2014 series. The
# total uses the same model-specific litter, microbial, and protected or slow
# pools on both sides. Dashed Julia curves and markers are drawn over solid
# Fortran curves; the bottom panel exposes their differences. CASA-C is absent
# because its fresh-Fortran artifact retains the final boundary but no
# historical time series. Its boundary comparison remains in the detailed
# table above.

fortran_figure = Tutorial.plot_fortran_soil_carbon_timeseries(
    output_directory,
    soil_carbon_series,
);

# ![](fortran_soil_carbon_timeseries.png)

# # Plotting results

# The first figure places common carbon pools and fluxes on comparable axes.
# The second keeps the soil pools separated by model. The third shows the
# nitrogen diagnostics for the two CN configurations.

figures = Tutorial.plot_summaries(output_directory, results, summaries);

# ![](common_diagnostics.png)

# ![](model_specific_pools.png)

# ![](nitrogen_diagnostics.png)

# The output directory now contains the model NetCDF files, TOML comparison
# reports, four figures, and the detailed Julia--Fortran comparison table.

output_files =
    (; directory = output_directory, figures, fortran_figure, comparison_table)
output_files
