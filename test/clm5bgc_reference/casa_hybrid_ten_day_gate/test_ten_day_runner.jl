using Test

import ClimaTimeSteppers as CTS
using ClimaLand

include(joinpath(@__DIR__, "run_ten_day_hybrid.jl"))
include(joinpath(@__DIR__, "../../integrated/casa_clm5bgc_test_utils.jl"))
using .CASACLM5BGCTenDayRunner

@testset "ten-day runner CLI fails closed" begin
    options = parse_cli([
        "--gate-root",
        ".",
        "--provider",
        "provider.jl",
        "--two-day-report",
        "two_day.toml",
        "--python",
        "python",
    ])
    @test options.gate_root == abspath(".")
    @test options.provider == abspath("provider.jl")
    @test options.python == "python"
    @test_throws ErrorException parse_cli(["--gate-root", "."])
    @test_throws ErrorException parse_cli(["--unsupported", "value"])
end

@testset "ten-day runner pins the driver and two-day contracts" begin
    mktempdir() do directory
        provider = joinpath(directory, "provider.jl")
        report = joinpath(directory, "two_day.toml")
        manifest = joinpath(directory, "ten_day_driver_manifest.json")
        write(provider, "hybrid_site_setup(site, reference) = nothing\n")
        open(report, "w") do io
            println(io, "schema = \"climaland-casa-clm5bgc-hybrid-parity-v1\"")
            println(io, "record_count = 96")
            println(io, "accepted = true")
            println(io, "violations = []")
            println(
                io,
                "tolerance_source = \"$(CASACLM5BGCTenDayRunner.TOLERANCE_SOURCE)\"",
            )
            for site in CASACLM5BGCTenDayRunner.SITES
                println(io, "[[site]]")
                println(io, "site = \"$site\"")
                println(io, "accepted = true")
                println(io, "violations = []")
            end
        end
        CASACLM5BGCTenDayRunner.write_json(
            manifest,
            Dict(
                "schema" => CASACLM5BGCTenDayRunner.DRIVER_SCHEMA,
                "interval_seconds" => 1800,
                "record_count" => 480,
                "site_order" => collect(CASACLM5BGCTenDayRunner.SITES),
                "restart_sha256" => repeat("a", 64),
            ),
        )
        path, parsed =
            CASACLM5BGCTenDayRunner.checked_inputs(directory, provider, report)
        @test path == manifest
        @test parsed["restart_sha256"] == repeat("a", 64)

        parsed["record_count"] = 479
        CASACLM5BGCTenDayRunner.write_json(manifest, parsed)
        @test_throws ErrorException CASACLM5BGCTenDayRunner.checked_inputs(
            directory,
            provider,
            report,
        )

        parsed["record_count"] = 480
        CASACLM5BGCTenDayRunner.write_json(manifest, parsed)
        open(report, "w") do io
            println(io, "schema = \"climaland-casa-clm5bgc-hybrid-parity-v1\"")
            println(io, "record_count = 96")
            println(io, "accepted = false")
            println(
                io,
                "violations = [\"temperate_freezethaw pool parity failed\"]",
            )
            println(
                io,
                "tolerance_source = \"$(CASACLM5BGCTenDayRunner.TOLERANCE_SOURCE)\"",
            )
        end
        @test_throws ErrorException CASACLM5BGCTenDayRunner.checked_inputs(
            directory,
            provider,
            report,
        )
        open(report, "w") do io
            println(io, "schema = \"climaland-casa-clm5bgc-hybrid-parity-v1\"")
            println(io, "record_count = 96")
            println(io, "accepted = true")
            println(io, "violations = []")
            println(
                io,
                "tolerance_source = \"$(CASACLM5BGCTenDayRunner.TOLERANCE_SOURCE)\"",
            )
            for (index, site) in enumerate(CASACLM5BGCTenDayRunner.SITES)
                println(io, "[[site]]")
                println(io, "site = \"$site\"")
                println(io, "accepted = $(index != 1)")
                violations =
                    index == 1 ?
                    "[\"temperate_freezethaw pool parity failed\"]" : "[]"
                println(io, "violations = $violations")
            end
        end
        @test_throws ErrorException CASACLM5BGCTenDayRunner.checked_inputs(
            directory,
            provider,
            report,
        )
    end
end


invoke_dynamic_driver(setup, value) = setup.driver(value)

@testset "ten-day runner invokes dynamically loaded providers" begin
    mktempdir() do directory
        provider = joinpath(directory, "provider.jl")
        write(
            provider,
            """
            function ten_day_hybrid_site_setup(site, reference)
                calls = Int[]
                return (;
                    site,
                    reference,
                    driver = value -> push!(calls, value),
                    initialize_state! = state -> push!(calls, state),
                    set_record! = record -> push!(calls, record),
                    close! = () -> push!(calls, -1),
                    calls,
                )
            end
            """,
        )
        provider_setup = CASACLM5BGCTenDayRunner.load_provider(provider)
        setup = provider_setup(:wet_tropical, :fixture)
        @test setup.site == :wet_tropical
        @test setup.reference == :fixture
        CASACLM5BGCTenDayRunner.invoke_provider_callback(
            invoke_dynamic_driver,
            setup,
            6,
        )
        @test occursin(
            "invoke_provider_callback(run_site, setup, fixture, restart_sha)",
            read(joinpath(@__DIR__, "run_ten_day_hybrid.jl"), String),
        )
        CASACLM5BGCTenDayRunner.invoke_provider_callback(
            setup.initialize_state!,
            7,
        )
        CASACLM5BGCTenDayRunner.invoke_provider_callback(setup.set_record!, 8)
        CASACLM5BGCTenDayRunner.close_provider_setup!(setup)
        @test setup.calls == [6, 7, 8, -1]
    end
end

function recorded_fixture(setup)
    runner = CASACLM5BGCTenDayRunner
    model = setup.model
    Y, p, _ = ClimaLand.initialize(model)
    setup.initialize_state!(Y)
    ClimaLand.make_set_initial_cache(model)(p, Y, 0.0)
    tendency! = ClimaLand.make_exp_tendency(model)
    dY = similar(Y)
    layers = 20
    records = runner.RECORDS
    pools = zeros(Float64, length(runner.POOLS), layers, records)
    respiration = zeros(Float64, layers, records)
    transported = zeros(Float64, layers, length(runner.POOLS), records)
    soil_temperature = zeros(Float64, layers, records)
    soil_matric_potential = zeros(Float64, layers, records)
    anoxia = zeros(Float64, layers, records)
    immobilization_fraction = zeros(Float64, layers, records)
    sand_fraction = zeros(Float64, layers, records)
    diffusivity = zeros(Float64, layers + 1, records)
    for record in 1:records
        setup.set_record!(record)
        tendency!(dY, Y, p, (record - 1) * runner.INTERVAL)
        transported[:, :, record] .=
            Array(parent(p.clm5bgc_soil.transported_carbon_input))
        respiration[:, record] .=
            vec(Array(parent(p.clm5bgc_soil.heterotrophic_respiration)))
        soil_temperature[:, record] .=
            vec(Array(parent(p.clm5bgc_soil.soil_temperature)))
        soil_matric_potential[:, record] .=
            vec(Array(parent(p.clm5bgc_soil.soil_matric_potential)))
        anoxia[:, record] .= vec(Array(parent(p.clm5bgc_soil.anoxia_modifier)))
        immobilization_fraction[:, record] .=
            vec(Array(parent(p.clm5bgc_soil.immobilization_fraction)))
        sand_fraction[:, record] .=
            vec(Array(parent(p.clm5bgc_soil.sand_fraction)))
        diffusivity[:, record] .=
            ClimaLand.Soil.Biogeochemistry.CLM5BGC.driven_layer_diffusivity(
                model.clm5bgc_soil,
                record * runner.INTERVAL,
            )
        runner.advance_euler!(Y, dY, model)
        for (pool, variable) in enumerate(runner.POOLS)
            pools[pool, :, record] .= runner.state_pool(model, Y, variable)
        end
    end
    return (;
        site = :temperate_freezethaw,
        pools,
        respiration,
        transported,
        soil_temperature,
        soil_matric_potential,
        anoxia,
        immobilization_fraction,
        sand_fraction,
        diffusivity,
    )
end

@testset "ten-day public-model replay and HDF5 midpoint" begin
    model = coupled_model(
        Float64;
        layer_thicknesses = fill(0.1, 20),
        bedrock_layer = 20,
    )
    setup = (;
        model,
        initialize_state! = Y -> set_coupled_initial_state!(Y, Float64),
        set_record! = _ -> nothing,
        accepted_restart_sha256 = repeat("a", 64),
    )
    fixture = recorded_fixture(setup)
    result = CASACLM5BGCTenDayRunner.run_site(setup, fixture, repeat("a", 64))
    @test result["record_count"] == 480
    @test length(result["daily_handoffs"]) == 10
    @test result["checkpoint_restart"]["exact"]
    @test result["checkpoint_restart"]["maximum_state_error"] == 0
    @test all(
        maximum(values(record["pool_absolute_error_kgC_m3"])) == 0 for
        record in result["records"]
    )
end
