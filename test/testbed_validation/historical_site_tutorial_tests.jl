using Test

if !isdefined(@__MODULE__, :TestbedHistoricalSiteTutorial)
    include(joinpath(@__DIR__, "historical_site_tutorial.jl"))
end

const HistoricalTutorial = TestbedHistoricalSiteTutorial

function run_with_late_bound_runner(directory)
    Core.eval(
        @__MODULE__,
        quote
            function late_bound_historical_runner(
                model;
                cell_id,
                output_dir,
                workers,
            )
                return (;
                    model,
                    cell_id,
                    site = (; longitude = -75.0, latitude = 8.53, pft = 14),
                    years = 1901:2014,
                    initial_state_source = (;
                        artifact = "pinned-test-artifact",
                        boundary = "post_spinup",
                    ),
                    stages = (:historical,),
                    provenance = Dict(
                        "fortran_executed" => false,
                        "spinup_executed" => false,
                    ),
                    passed = true,
                )
            end
        end,
    )
    runner =
        Base.invokelatest(getfield, @__MODULE__, :late_bound_historical_runner)
    return HistoricalTutorial.run_models(
        directory;
        models = ("CASA-C",),
        runner,
    )
end

@testset "historical tutorial documentation preview" begin
    results = HistoricalTutorial.documentation_preview_results()

    @test getproperty.(results, :model) == collect(HistoricalTutorial.MODELS)
    @test all(result.cell_id == 10997 for result in results)
    @test all(result.years == 1901:2014 for result in results)
    @test all(result.stages == (:historical,) for result in results)
    @test all(result.passed for result in results)
    @test all(
        result.initial_state_source.boundary ==
        HistoricalTutorial.BOUNDARIES[result.model] for result in results
    )
    @test HistoricalTutorial.is_documentation_build(
        joinpath("docs", "src", "generated", "integrated"),
    )
    rows = HistoricalTutorial.fortran_comparison_rows(results)
    agreement = HistoricalTutorial.fortran_agreement_summary(rows)
    @test length(rows) == 2 * length(HistoricalTutorial.MODELS) - 1
    @test all(result.passed for result in agreement)
    casa_c = only(filter(result -> result.model == "CASA-C", agreement))
    @test casa_c.evidence == "boundary"
    @test all(
        result.evidence == "annual + boundary" for
        result in agreement if result.model != "CASA-C"
    )
end

@testset "historical tutorial accepts a late-bound adapter" begin
    mktempdir() do directory
        result = only(run_with_late_bound_runner(directory))
        @test result.model == "CASA-C"
    end
end

@testset "historical site tutorial entry point" begin
    api = HistoricalTutorial.historical_site_api()
    @test Set(api.available_historical_site_models()) ==
          Set(HistoricalTutorial.MODELS)

    calls = NamedTuple[]
    function fake_runner(model; cell_id, output_dir, workers)
        push!(calls, (; model, cell_id, output_dir, workers))
        series =
            (; values = ones(114), units = "kg C m-2", aggregation = "annual")
        return (;
            model,
            cell_id,
            site = (; longitude = -75.0, latitude = 8.53, pft = 14),
            years = 1901:2014,
            initial_state_source = (;
                artifact = "pinned-test-artifact",
                boundary = "post_spinup",
            ),
            stages = (:historical,),
            output = joinpath(output_dir, "historical.nc"),
            report = joinpath(output_dir, "comparison.toml"),
            diagnostics = Dict(
                "plant_carbon" => series,
                "soil_carbon" => series,
                "gpp" => series,
                "autotrophic_respiration" => series,
                "heterotrophic_respiration" => series,
                "model_specific" => Dict("pool" => series),
            ),
            comparison = Dict(
                "fresh_fortran" => Dict(
                    "retained" => Dict(
                        "maximum_absolute_error" => 1.0e-8,
                        "maximum_relative_error" => 1.0e-9,
                        "atol" => 2.0e-8,
                        "rtol" => 1.0e-6,
                        "compared_values" => 114,
                        "failed_values" => 0,
                        "all_match" => true,
                    ),
                ),
            ),
            provenance = Dict(
                "fortran_executed" => false,
                "spinup_executed" => false,
            ),
            passed = true,
        )
    end

    mktempdir() do directory
        plotted = Ref(false)
        agreement_plotted = Ref(false)
        plotter(output, results, summaries) = begin
            plotted[] = true
            @test output == directory
            @test length(results) == 5
            @test all(
                length(summary.common["gpp"]) == 114 for summary in summaries
            )
            (; common_path = "common.png")
        end
        agreement_plotter(output, agreement) = begin
            agreement_plotted[] = true
            @test output == directory
            @test length(agreement) == 5
            @test all(result.passed for result in agreement)
            "fortran.png"
        end
        table_writer(path, rows) = begin
            @test length(rows) == 5
            @test all(row.passed for row in rows)
            path
        end
        result = HistoricalTutorial.main(
            ["--output", directory, "--workers", "2"];
            runner = fake_runner,
            plotter,
            agreement_plotter,
            table_writer,
            execution_setup = () -> nothing,
        )

        @test plotted[]
        @test agreement_plotted[]
        @test getproperty.(calls, :model) == collect(HistoricalTutorial.MODELS)
        @test all(call.cell_id == 10997 for call in calls)
        @test all(call.workers == 2 for call in calls)
        @test all(run.stages == (:historical,) for run in result.results)
        @test all(
            !run.provenance["fortran_executed"] &&
                !run.provenance["spinup_executed"] for run in result.results
        )
    end
end
