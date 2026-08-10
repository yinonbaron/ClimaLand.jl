using Test

const HistoricalMIMICSSite = TestbedHistoricalMIMICSSite

@testset "MIMICS historical site adapters are registered" begin
    available =
        TestbedHistoricalSiteComparison.available_historical_site_models()
    @test "MIMICS-C" in available
    @test "MIMICS-CN" in available
end

@testset "MIMICS historical result exposes the tutorial contract" begin
    diagnostics = Dict(
        "plant_carbon" => (; values = ones(114), units = "kg C m^-2"),
        "soil_carbon" => (; values = ones(114), units = "kg C m^-2"),
        "gpp" => (; values = ones(114), units = "kg C m^-2 yr^-1"),
        "autotrophic_respiration" =>
            (; values = ones(114), units = "kg C m^-2 yr^-1"),
        "heterotrophic_respiration" =>
            (; values = ones(114), units = "kg C m^-2 yr^-1"),
        "model_specific" => Dict{String, Any}(),
    )
    report = Dict(
        "boundary_comparison" => Dict(
            "historical" => Dict("all_match" => true),
        ),
        "historical_comparison" => Dict("all_match" => true),
        "carbon_budget" => Dict("all_close" => true),
    )
    result = (; output = "/tmp/historical.nc", report = "/tmp/report.toml")
    inputs = (;
        reference_hash = "reference-tree",
        reference = "/tmp/oracle.toml",
        forcing_hash = "forcing-tree",
        forcing_manifest = "/tmp/forcing-manifest.toml",
        reference_manifest = "/tmp/reference-manifest.toml",
    )
    site = (; longitude = -75.0, latitude = 8.53, pft = 14)

    normalized = HistoricalMIMICSSite.normalized_result(
        "MIMICS-C",
        10997,
        result,
        report,
        diagnostics,
        site,
        inputs;
        digest = _ -> repeat("a", 64),
    )

    @test normalized.model == "MIMICS-C"
    @test normalized.cell_id == 10997
    @test normalized.years == 1901:2014
    @test normalized.stages == (:historical,)
    @test normalized.initial_state_source.boundary == "spin"
    @test normalized.provenance["fortran_executed"] == false
    @test normalized.provenance["spinup_executed"] == false
    @test Set(keys(normalized.diagnostics)) == Set((
        "plant_carbon",
        "soil_carbon",
        "gpp",
        "autotrophic_respiration",
        "heterotrophic_respiration",
        "model_specific",
    ))
    @test normalized.comparison["historical"]["all_match"]
    @test normalized.comparison["final_state"]["all_match"]
    @test normalized.comparison["budget"]["carbon"]["all_close"]
    @test normalized.comparison["all_match"]
    @test normalized.passed
end

@testset "MIMICS-CN historical result identifies its restart" begin
    @test HistoricalMIMICSSite.restart_boundary("MIMICS-C") == "spin"
    @test HistoricalMIMICSSite.restart_boundary("MIMICS-CN") ==
          "spin_continuation"
end
