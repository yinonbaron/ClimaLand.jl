using Test

import ClimaTimeSteppers as CTS
using ClimaLand

include("native_year_runner.jl")
using .CASACLM5BGCNativeYearRunner

@testset "native year runner CLI and lifecycle contract" begin
    arguments = parse_cli([
        "--config",
        "config.json",
        "--phase",
        "relaxation",
        "--year",
        "3",
        "--input-restart",
        "restart_bundle.json",
        "--input-restart-sha256",
        repeat("a", 64),
        "--start-time-seconds",
        string(2 * YEAR_SECONDS),
        "--output",
        "year_003",
    ])
    @test arguments.phase == "relaxation"
    @test arguments.year == 3
    @test arguments.start_time_seconds == 2 * YEAR_SECONDS
    @test_throws ArgumentError parse_cli([
        "--config",
        "config.json",
        "--phase",
        "synthetic",
    ])

    algorithm = native_imex_algorithm()
    @test algorithm isa CTS.IMEXAlgorithm
end

@testset "per-step hydrology invariants" begin
    record = new_state_invariant_record(1800.0)
    update_state_invariant!(
        record,
        [100.0, 400.0],
        [-32eps(Float64), 0.3],
        [-64eps(Float64), 0.1],
        [1.0, -2.0],
    )
    @test record["checked_state_count"] == 1
    @test record["minimum_reconstructed_temperature_K"] == 100.0
    @test record["maximum_reconstructed_temperature_K"] == 400.0
    @test_throws ErrorException update_state_invariant!(
        record,
        [280.0],
        [-65eps(Float64)],
        [0.0],
        [1.0],
    )
    @test_throws ErrorException update_state_invariant!(
        record,
        [NaN],
        [0.2],
        [0.0],
        [1.0],
    )
end

@testset "hydrology invariant reconstructs the native model state" begin
    container = Module(gensym(:CASACLM5BGCInvariantProviderTest))
    Base.include(container, joinpath(@__DIR__, "test_native_site_provider.jl"))
    provider = getfield(container, :native_year_site_setup)
    mktempdir() do directory
        forcing = joinpath(directory, "forcing.json")
        write_json(forcing, Dict{String, Any}())
        setup = Base.invokelatest(
            provider,
            :temperate_freezethaw,
            forcing,
            Dict{String, Any}(),
        )
        try
            Y, _, _ = ClimaLand.initialize(setup.model)
            Base.invokelatest(setup.initialize!, Y)
            record = new_state_invariant_record(1800.0)
            update_state_invariant!(record, setup.model, Y)
            @test record["checked_state_count"] == 1
            @test record["minimum_reconstructed_temperature_K"] ≈ 278.0

            Y.soil.θ_i .= -1e-6
            @test_throws ErrorException update_state_invariant!(
                record,
                setup.model,
                Y,
            )
        finally
            setup.close!()
        end
    end
end

@testset "native provider is checksum pinned" begin
    mktempdir() do directory
        provider = joinpath(directory, "provider.jl")
        write(
            provider,
            "native_year_site_setup(site, forcing, config) = nothing\n",
        )
        manifest = joinpath(directory, "forcing.json")
        write_json(
            manifest,
            Dict(
                "schema" => FORCING_SCHEMA,
                "calendar" => "365_day",
                "day_count" => 365,
                "interval_seconds" => 1800,
                "site_order" => collect(SITES),
                "site_provider" => Dict(
                    "path" => basename(provider),
                    "sha256" => sha256sum(provider),
                ),
            ),
        )
        loaded_path, loaded_sha = checked_site_provider(manifest)
        @test loaded_path == provider
        @test loaded_sha == sha256sum(provider)

        open(provider, "a") do io
            println(io, "# changed")
        end
        @test_throws ErrorException checked_site_provider(manifest)
    end
end

@testset "versioned restart schema is explicit" begin
    bundle = "/work/yinonmb/climaland-casa-clm5bgc/issue93_native_inputs_precipitation_v2_retry2/initial_restart/native_restart_bundle.json"
    bundle_sha = "85cbeebecd757daf1aae4fa7b6a17013894a257ec4da3297326732712a75a651"
    @test_throws ErrorException CASACLM5BGCNativeYearRunner.validate_restart_bundle(
        bundle,
        bundle_sha,
        0,
    )
    receipt, restarts = CASACLM5BGCNativeYearRunner.validate_restart_bundle(
        bundle,
        bundle_sha,
        0;
        expected_schema = CASACLM5BGCNativeYearRunner.VERSIONED_RESTART_SCHEMA,
    )
    @test receipt["schema"] ==
          CASACLM5BGCNativeYearRunner.VERSIONED_RESTART_SCHEMA
    @test sort!(collect(keys(restarts))) == sort!(collect(SITES))
end

@testset "versioned forcing schema is explicit" begin
    forcing = "/work/yinonmb/climaland-casa-clm5bgc/issue93_native_inputs_precipitation_v2_retry2/native_forcing_cycle_manifest.json"
    @test_throws ErrorException CASACLM5BGCNativeYearRunner.checked_site_provider(
        forcing,
    )
    @test_throws ErrorException CASACLM5BGCNativeYearRunner.checked_site_provider(
        forcing;
        expected_schema = CASACLM5BGCNativeYearRunner.VERSIONED_FORCING_SCHEMA,
    )
    manifest = CASACLM5BGCNativeYearRunner.load_json(forcing)
    provider, provider_sha = CASACLM5BGCNativeYearRunner.checked_site_provider(
        forcing;
        expected_schema = CASACLM5BGCNativeYearRunner.VERSIONED_FORCING_SCHEMA,
        expected_precipitation_receipt = manifest["precipitation_sign_conversion"],
    )
    @test isfile(provider)
    @test provider_sha ==
          "ffb7da2c357f8bce8705fdf454d137114d6bd2a06906032e4fe67d612a4444cf"
end

@testset "dirty worktree provenance captures executed source state" begin
    mktempdir() do directory
        run(`git -C $directory init -q`)
        tracked = joinpath(directory, "model.jl")
        write(tracked, "value = 1\n")
        run(`git -C $directory add model.jl`)
        run(
            `git -C $directory -c user.name=Test -c user.email=test@example.invalid commit -qm initial`,
        )
        write(tracked, "value = 2\n")
        untracked = joinpath(directory, "provider.jl")
        write(untracked, "provider() = 3\n")
        write(joinpath(directory, "payload.bin"), "not scientific source\n")

        state = capture_git_source_state(directory)
        @test state["dirty"] === true
        @test occursin("model.jl", state["status_porcelain_v1"])
        @test occursin("value = 2", state["tracked_diff"])
        @test state["untracked_scientific_sources"] ==
              [Dict("path" => "provider.jl", "sha256" => sha256sum(untracked))]
    end
end
