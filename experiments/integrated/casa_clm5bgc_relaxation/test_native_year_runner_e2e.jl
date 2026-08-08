using Test

import JSON
using ClimaLand

include("native_year_runner.jl")
using .CASACLM5BGCNativeYearRunner

function initialize_test_state!(Y, model)
    FT = eltype(Y)
    Y.soil.ϑ_l .= FT(0.22)
    Y.soil.θ_i .= zero(FT)
    heat_capacity = @. ClimaLand.Soil.volumetric_heat_capacity(
        Y.soil.ϑ_l,
        Y.soil.θ_i,
        model.soil.parameters.ρc_ds,
        model.soil.parameters.earth_param_set,
    )
    @. Y.soil.ρe_int = ClimaLand.Soil.volumetric_internal_energy(
        Y.soil.θ_i,
        heat_capacity,
        FT(278),
        model.soil.parameters.earth_param_set,
    )
    Y.casa_plant.c_leaf .= FT(0.09)
    Y.casa_plant.c_wood .= FT(0.37)
    Y.casa_plant.c_fine_root .= FT(0.14)
    Y.casa_plant.c_labile .= FT(0.01)
    for (index, name) in enumerate(CASACLM5BGCNativeYearRunner.DEPTH_POOLS)
        getproperty(Y.clm5bgc_soil, Symbol(name)) .= FT(index) * FT(0.01)
    end
    Y.clm5bgc_soil.c_truncation .= zero(FT)
    Y.clm5bgc_active_layer.current_year_maximum_active_layer_depth .= zero(FT)
    Y.clm5bgc_active_layer.previous_year_maximum_active_layer_depth .= zero(FT)
    return Y
end

function write_initial_checkpoint(provider, site, forcing, restart_directory)
    setup = provider(Symbol(site), forcing, "")
    try
        Y, p, _ = ClimaLand.initialize(setup.model)
        initialize_test_state!(Y, setup.model)
        ClimaLand.make_set_initial_cache(setup.model)(p, Y, 0.0)
        site_directory = joinpath(restart_directory, site)
        mkpath(site_directory)
        ClimaLand.save_checkpoint(Y, 0.0, site_directory; model = setup.model)
        checkpoint = only(
            filter(
                path -> endswith(path, ".hdf5"),
                readdir(site_directory; join = true),
            ),
        )
        return checkpoint
    finally
        if hasproperty(setup, :close!)
            Base.invokelatest(getproperty(setup, :close!))
        end
    end
end

@testset "real Julia year artifacts satisfy the workflow contract" begin
    mktempdir() do directory
        provider_path = joinpath(@__DIR__, "test_native_site_provider.jl")
        provider = CASACLM5BGCNativeYearRunner.load_provider(provider_path)
        forcing = joinpath(directory, "forcing.json")
        close_log = joinpath(directory, "provider_close.log")
        write_json(
            forcing,
            Dict(
                "schema" => FORCING_SCHEMA,
                "calendar" => "365_day",
                "day_count" => 365,
                "site_order" => collect(SITES),
                "test_close_log" => close_log,
                "site_provider" => Dict(
                    "path" => provider_path,
                    "sha256" => sha256sum(provider_path),
                ),
            ),
        )
        annual = joinpath(directory, "accepted_annual_report.toml")
        write(annual, "schema = \"test-only-prerequisite\"\naccepted = true\n")
        restart_directory = joinpath(directory, "initial")
        restart_entries = Dict{String, Any}[]
        for site in SITES
            checkpoint = Base.invokelatest(
                write_initial_checkpoint,
                provider,
                site,
                forcing,
                restart_directory,
            )
            push!(
                restart_entries,
                Dict(
                    "site" => site,
                    "path" => relpath(checkpoint, restart_directory),
                    "sha256" => sha256sum(checkpoint),
                ),
            )
        end
        restart_bundle = joinpath(restart_directory, "restart_bundle.json")
        write_json(
            restart_bundle,
            Dict(
                "schema" => CASACLM5BGCNativeYearRunner.RESTART_SCHEMA,
                "site_order" => collect(SITES),
                "time_seconds" => 0,
                "representation" => "standard ClimaLand HDF5 prognostic FieldVector per site",
                "contains_active_layer_memory" => true,
                "site_restart" => restart_entries,
            ),
        )
        config = joinpath(directory, "config.json")
        write_json(
            config,
            Dict(
                "schema" => CASACLM5BGCNativeYearRunner.CONFIG_SCHEMA,
                "annual_hybrid_evidence" =>
                    Dict("path" => annual, "sha256" => sha256sum(annual)),
                "forcing_cycle_manifest" =>
                    Dict("path" => forcing, "sha256" => sha256sum(forcing)),
                "model_policy" => MODEL_POLICY,
                "active_layer_policy" => ACTIVE_LAYER_POLICY,
                "scientific_policy" => SCIENTIFIC_POLICY,
                "quality_criteria" => Dict(
                    "minimum_pool_tolerance_kgC_m3" => -1e-6,
                    "daily_budget_absolute_tolerance_kgC_m2" => 1e-6,
                    "annual_budget_absolute_tolerance_kgC_m2" => 1e-5,
                ),
            ),
        )
        output = joinpath(directory, "output")
        arguments = parse_cli([
            "--config",
            config,
            "--phase",
            "production",
            "--year",
            "1",
            "--input-restart",
            restart_bundle,
            "--input-restart-sha256",
            sha256sum(restart_bundle),
            "--start-time-seconds",
            "0",
            "--output",
            output,
        ])
        closes_before = count(_ -> true, eachline(close_log))
        CASACLM5BGCNativeYearRunner.run(arguments)
        @test count(_ -> true, eachline(close_log)) ==
              closes_before + length(SITES)
        @test isfile(joinpath(output, "year_manifest.json"))
        @test all(
            entry ->
                read(joinpath(output, entry["path"]), 8) ==
                CASACLM5BGCNativeYearRunner.HDF5_SIGNATURE,
            JSON.parsefile(joinpath(output, "restart_bundle.json"))["site_restart"],
        )

        python = get(ENV, "CLM5BGC_PYTHON", "python3")
        validation_source = """
import os, sys
sys.path.insert(0, $(repr(@__DIR__)))
import workflow
config_path = $(repr(config))
output = $(repr(output))
config = workflow.load_json(config_path)
workflow.validate_year_manifest(
    os.path.join(output, "year_manifest.json"), config_path, config,
    "production", 1, $(repr(sha256sum(restart_bundle))),
    $(repr(sha256sum(annual))), $(repr(sha256sum(forcing))), 0,
)
"""
        run(`$python -c $validation_source`)
    end
end
