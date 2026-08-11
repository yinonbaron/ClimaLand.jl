using Test
import TOML

@testset "CASA historical adapter registration and restart source" begin
    models = TestbedHistoricalSiteComparison.available_historical_site_models()
    @test "CASA-C" in models
    @test "CASA-CN" in models
    @test TestbedHistoricalSiteCASA.CONFIGURATIONS["CASA-C"] == :carbon_only
    @test TestbedHistoricalSiteCASA.CONFIGURATIONS["CASA-CN"] ==
          :carbon_nitrogen
    @test TestbedHistoricalSiteCASA.HISTORICAL_STAGE.name == :historical
    @test TestbedHistoricalSiteCASA.HISTORICAL_STAGE.forcing_days == 114 * 365
    @test TestbedHistoricalSiteCASA.HISTORICAL_STAGE.repeats == 1

    state = (;
        casa_plant = (; c_leaf = zeros(1), c_wood = zeros(1)),
        casa_soil = (; c_soil_slow = zeros(1),),
    )
    reference = (;
        indices = (; by_id = Dict(10997 => 2)),
        configuration = Dict(
            "native_julia" => Dict(
                "boundary" => Dict(
                    "normal_spin" => Dict(
                        "casa_plant.c_leaf" => [1.0, 2.0],
                        "casa_plant.c_wood" => [3.0, 4.0],
                        "casa_soil.c_soil_slow" => [5.0, 6.0],
                    ),
                ),
            ),
        ),
    )

    TestbedSelectedCASAWorkflow.restart_state!(state, reference, 10997)

    @test only(state.casa_plant.c_leaf) == 2.0
    @test only(state.casa_plant.c_wood) == 4.0
    @test only(state.casa_soil.c_soil_slow) == 6.0
end

@testset "CASA historical-only execution excludes spinup" begin
    core = TestbedReferenceCellComparisons.core_cell_collection()
    collection =
        TestbedReferenceCellComparisons.subset(core, (first(core.cells).id,))
    stage = TestbedNativeWorkflow.NativeStage(:historical, 2, 1)
    for configuration in (:carbon_only, :carbon_nitrogen)
        setup =
            TestbedSelectedCASAWorkflow.load_setup(configuration; collection)
        mktempdir() do output_dir
            result = TestbedSelectedCASAWorkflow.run_selected_case(
                output_dir;
                configuration,
                collection,
                stages = (stage,),
                compare_references = false,
                initial_state = setup.initial_state,
                setup_override = setup,
            )
            report = TOML.parsefile(result.report)

            @test getproperty.(result.stages, :name) == (:historical,)
            @test report["historical_output"]["records"] == 2
            @test Set(keys(report["carbon_budget"]["stage"])) ==
                  Set(("historical",))
            @test report["carbon_budget"]["all_close"]
            if configuration == :carbon_nitrogen
                @test Set(keys(report["nitrogen_budget"]["stage"])) ==
                      Set(("historical",))
                @test report["nitrogen_budget"]["all_close"]
            end
        end
    end
end

@testset "CASA historical comparison policy propagates failure" begin
    passing = Dict(
        "restart" => Dict("all_match" => true),
        "historical" => Dict("all_match" => true),
        "final_state" => Dict("all_match" => true),
        "budget" => Dict(
            "carbon" => Dict("all_close" => true),
            "nitrogen" => Dict("all_close" => true),
        ),
    )
    failing = deepcopy(passing)
    failing["historical"]["all_match"] = false
    failing_budget = deepcopy(passing)
    failing_budget["budget"]["nitrogen"]["all_close"] = false

    @test TestbedHistoricalSiteCASA.comparison_passed(passing)
    @test !TestbedHistoricalSiteCASA.comparison_passed(failing)
    @test !TestbedHistoricalSiteCASA.comparison_passed(failing_budget)

    result = TestbedHistoricalSiteCASA.assemble_result(;
        model = "CASA-C",
        cell_id = 10997,
        site = (;),
        initial_state_source = (;),
        output = "historical.nc",
        report = "comparison.toml",
        diagnostics = Dict{String, Any}(),
        comparison = merge(passing, Dict("all_match" => true)),
        provenance = Dict{String, Any}(),
    )
    @test result.passed
    @test result.stages == (:historical,)
end

@testset "CASA comparison report includes aggregate results" begin
    report = Dict(
        "initialization_comparison" => Dict("all_match" => true),
        "historical_comparison" => Dict("all_match" => true),
        "boundary_comparison" =>
            Dict("historical" => Dict("all_match" => true)),
        "carbon_budget" => Dict("all_close" => true),
    )

    comparison = TestbedHistoricalSiteCASA.comparison_report(report, "CASA-C")

    @test comparison["all_match"]
    @test comparison["fortran_coverage"] isa AbstractDict
end

@testset "CASA normalized diagnostic contract" begin
    required = Set((
        "plant_carbon",
        "soil_carbon",
        "gpp",
        "autotrophic_respiration",
        "heterotrophic_respiration",
    ))
    @test required == TestbedHistoricalSiteCASA.COMMON_DIAGNOSTICS
    @test TestbedHistoricalSiteCASA.CN_DIAGNOSTICS ==
          Set(("plant_nitrogen", "soil_nitrogen", "mineral_nitrogen"))
    example =
        TestbedHistoricalSiteCASA.series(zeros(114), "kg C m-2", "annual_mean")
    @test length(example.values) == 114
    @test example.units == "kg C m-2"
    @test example.aggregation == "annual_mean"
end
