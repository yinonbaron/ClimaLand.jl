using Test

include(joinpath(@__DIR__, "run_annual_hybrid.jl"))

invoke_dynamic_driver(setup, value) = setup.driver(value)

@testset "annual runner invokes dynamically loaded provider lifecycle" begin
    mktempdir() do directory
        provider_path = joinpath(directory, "provider.jl")
        write(
            provider_path,
            """
            function annual_hybrid_site_setup(site, fixture)
                calls = Int[]
                return (;
                    site,
                    fixture,
                    driver = value -> push!(calls, value),
                    initialize_state! = value -> push!(calls, value),
                    set_record! = value -> push!(calls, value),
                    close! = () -> push!(calls, -1),
                    calls,
                )
            end
            """,
        )
        provider = @test_nowarn load_provider(provider_path)
        setup = provider(:wet_tropical, :fixture)
        @test setup.site == :wet_tropical
        @test setup.fixture == :fixture
        invoke_provider_callback(invoke_dynamic_driver, setup, 6)
        invoke_provider_callback(setup.initialize_state!, 7)
        invoke_provider_callback(setup.set_record!, 8)
        close_provider_setup!(setup)
        @test setup.calls == [6, 7, 8, -1]
        source = read(joinpath(@__DIR__, "run_annual_hybrid.jl"), String)
        @test occursin(
            "invoke_provider_callback(run_annual_site, setup, fixture, receipt)",
            source,
        )
    end
end

@testset "annual tape time is read from raw numeric storage" begin
    mktempdir() do directory
        path = joinpath(directory, "tape.nc")
        NCDatasets.NCDataset(path, "c") do dataset
            NCDatasets.defDim(dataset, "time", 2)
            time = NCDatasets.defVar(dataset, "time", Float64, ("time",))
            time.attrib["units"] = "seconds since 0021-01-01 00:00:00"
            time.attrib["calendar"] = "365_day"
            time[:] = [1800.0, 3600.0]
        end
        NCDatasets.NCDataset(path) do dataset
            @test canonical_variable(dataset, "time", ("time",); raw = true) ==
                  [1800.0, 3600.0]
        end
    end
end
