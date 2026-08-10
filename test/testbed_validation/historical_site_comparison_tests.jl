using Test

@testset "historical site comparison public seam" begin
    module FakeHistoricalSiteAdapter
    function run(; cell_id, output_dir, workers)
        return (;
            model = "FAKE",
            cell_id,
            site = (; longitude = -75.0, latitude = 8.53, pft = 14),
            years = 1901:2014,
            initial_state_source = (; boundary = "normal_spin"),
            stages = (:historical,),
            output = joinpath(output_dir, "historical.nc"),
            report = joinpath(output_dir, "comparison.toml"),
            diagnostics = Dict(
                "plant_carbon" => (;
                    values = [1.0],
                    units = "kg C m-2",
                    aggregation = "end_of_year",
                ),
            ),
            comparison = Dict{String, Any}(),
            provenance = Dict{String, Any}(),
        )
    end
    end

    TestbedHistoricalSiteComparison.register_historical_site_adapter!(
        "FAKE",
        FakeHistoricalSiteAdapter.run,
    )
    try
        result = TestbedHistoricalSiteComparison.run_historical_site(
            "fake";
            output_dir = "relative-output",
            workers = 2,
        )

        @test result.model == "FAKE"
        @test result.cell_id == 10997
        @test result.years == 1901:2014
        @test result.stages == (:historical,)
        @test result.diagnostics["plant_carbon"].units == "kg C m-2"
        @test isabspath(dirname(result.output))
        @test_throws ArgumentError begin
            TestbedHistoricalSiteComparison.run_historical_site(
                "unknown";
                output_dir = "output",
            )
        end
        @test_throws ArgumentError begin
            TestbedHistoricalSiteComparison.run_historical_site(
                "fake";
                output_dir = "output",
                workers = 0,
            )
        end
    finally
        delete!(
            TestbedHistoricalSiteComparison.HISTORICAL_SITE_ADAPTERS,
            "FAKE",
        )
    end
end
