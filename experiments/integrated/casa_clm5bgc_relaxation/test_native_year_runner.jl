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
