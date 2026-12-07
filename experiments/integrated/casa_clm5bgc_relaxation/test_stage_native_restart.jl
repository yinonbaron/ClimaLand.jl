using Test

import JSON
import ClimaUtilities.TimeManager: ITime

include("stage_native_restart.jl")

@testset "restart output directory publishes atomically" begin
    mktempdir() do directory
        output = joinpath(directory, "restart")
        staging = begin_atomic_output(output)
        write(joinpath(staging, "partial"), "incomplete")
        @test !ispath(output)
        @test isfile(joinpath(output * ".tmp", "partial"))
        @test_throws ErrorException begin_atomic_output(output)
        @test_throws ErrorException validate_progress_path(
            joinpath(output, "progress.jsonl"),
            output,
        )
        @test_throws ErrorException validate_progress_path(
            joinpath(output * ".tmp", "progress.jsonl"),
            output,
        )
        @test publish_atomic_output(staging, output) == output
        @test isfile(joinpath(output, "partial"))
        @test !ispath(output * ".tmp")
        @test_throws ErrorException begin_atomic_output(output)
    end
end

@testset "restart stager crosses the dynamic-provider world-age boundary" begin
    mktempdir() do directory
        provider = joinpath(@__DIR__, "test_native_site_provider.jl")
        forcing = joinpath(directory, "forcing.json")
        write_json(
            forcing,
            Dict(
                "schema" => "test-only-native-forcing",
                "site_provider" =>
                    Dict("path" => provider, "sha256" => sha256sum(provider)),
            ),
        )
        output = joinpath(directory, "restart")
        @test main(["--forcing-manifest", forcing, "--output", output]) == 0

        bundle_path = joinpath(output, "native_restart_bundle.json")
        @test isfile(bundle_path)
        bundle = JSON.parsefile(bundle_path)
        @test bundle["schema"] == RESTART_SCHEMA
        @test Tuple(bundle["site_order"]) == SITES
        @test bundle["time_seconds"] == 0
        @test bundle["contains_active_layer_memory"] === true
        receipt = bundle["initialization_receipt"]
        @test receipt["schema"] ==
              "climaland-casa-clm5bgc-native-initialization-receipt-v1"
        @test receipt["policy"] ==
              "exact-clm-phase-mass-native-parameter-relaxation-v1"
        @test Tuple(record["site"] for record in receipt["site"]) == SITES
        @test Tuple(entry["site"] for entry in bundle["site_restart"]) == SITES
        for entry in bundle["site_restart"]
            checkpoint = joinpath(output, entry["path"])
            @test isfile(checkpoint)
            @test sha256sum(checkpoint) == entry["sha256"]
            open(checkpoint) do io
                @test read(io, 8) ==
                      UInt8[0x89, 0x48, 0x44, 0x46, 0x0d, 0x0a, 0x1a, 0x0a]
            end
        end
    end
end

@testset "main failure remains outside the published output" begin
    mktempdir() do directory
        provider = joinpath(@__DIR__, "test_native_site_provider.jl")
        forcing = joinpath(directory, "forcing.json")
        write_json(
            forcing,
            Dict(
                "schema" => "test-only-native-forcing",
                "site_provider" =>
                    Dict("path" => provider, "sha256" => sha256sum(provider)),
            ),
        )
        output = joinpath(directory, "restart")
        progress = joinpath(directory, "progress.jsonl")
        failure(phase, site) =
            phase == "site_staged" && error("injected failure after $site")
        @test_throws ErrorException main(
            [
                "--forcing-manifest",
                forcing,
                "--output",
                output,
                "--progress-log",
                progress,
            ];
            after_phase! = failure,
        )
        @test !ispath(output)
        @test isdir(output * ".tmp")
        @test isfile(joinpath(output * ".tmp", SITES[1], "day0.0.hdf5"))
        records = JSON.parse.(readlines(progress))
        @test [record["phase"] for record in records] == [
            "preflight_accepted",
            "staging_directory_created",
            "provider_loaded",
            "site_staged",
            "failure",
        ]
        @test [record["status"] for record in records] == ["completed", "completed", "completed", "completed", "failed"]
        @test [record["sequence"] for record in records] == collect(1:5)
        @test records[end]["site"] === nothing
        @test records[end]["error"]["after_site"] == SITES[1]
        @test records[end]["memory"]["process_rss_kib"] > 0
        @test records[end]["memory"]["process_peak_rss_kib"] > 0
        @test records[end]["memory"]["cgroup_memory_events"] isa AbstractDict
        @test records[end]["run"]["julia_version"] == string(VERSION)
        @test records[end]["run"]["julia_project"] == Base.active_project()
        @test records[end]["run"]["julia_project_sha256"] ==
              sha256sum(Base.active_project())
        @test records[end]["run"]["input_sha256"] == Dict(
            "forcing_manifest" => sha256sum(forcing),
            "predecessor_bundle" => nothing,
            "predecessor_provider_source" => nothing,
        )
        @test records[end]["run"]["command"][(end - 5):end] == [
            "--forcing-manifest",
            forcing,
            "--output",
            output,
            "--progress-log",
            progress,
        ]
        @test_throws ErrorException main([
            "--forcing-manifest",
            forcing,
            "--output",
            output,
            "--progress-log",
            progress,
        ])
    end
end

@testset "versioned restart preserves predecessor prognostics bitwise" begin
    mktempdir() do directory
        provider = joinpath(@__DIR__, "test_native_site_provider.jl")
        forcing = joinpath(directory, "forcing.json")
        write_json(
            forcing,
            Dict(
                "schema" => "climaland-casa-clm5bgc-native-forcing-cycle-v2",
                "precipitation_sign_conversion" =>
                    Dict("policy" => Dict("conversion_count" => 1)),
                "site_provider" =>
                    Dict("path" => provider, "sha256" => sha256sum(provider)),
            ),
        )
        predecessor_output = joinpath(directory, "predecessor")
        @test main([
            "--forcing-manifest",
            forcing,
            "--output",
            predecessor_output,
        ]) == 0
        predecessor = joinpath(predecessor_output, "native_restart_bundle.json")
        predecessor_provider = joinpath(directory, "predecessor-provider.jl")
        cp(provider, predecessor_provider)
        output = joinpath(directory, "versioned")
        @test main([
            "--forcing-manifest",
            forcing,
            "--predecessor-bundle",
            predecessor,
            "--predecessor-provider-source",
            predecessor_provider,
            "--output",
            output,
        ]) == 0
        @test !ispath(output * ".tmp")
        @test isfile(joinpath(output, "native_restart_bundle.json"))
        bundle = JSON.parsefile(joinpath(output, "native_restart_bundle.json"))
        @test bundle["schema"] ==
              "climaland-casa-clm5bgc-native-restart-bundle-v2"
        @test bundle["predecessor_restart_bundle"] == Dict(
            "path" => abspath(predecessor),
            "sha256" => sha256sum(predecessor),
        )
        @test bundle["precipitation_sign_conversion"] ==
              JSON.parsefile(forcing)["precipitation_sign_conversion"]
        @test bundle["cache_policy"] == Dict(
            "checkpoint_contents" => "prognostic_state_only",
            "cache_restore" => "rebuilt_from_prognostic_state_and_v2_forcing",
            "forcing_independent_cache_fields" => "must_remain_bitwise_equal",
            "approved_cache_difference" => "precipitation_driver_and_atmospheric_top_boundary_sign_only",
            "predecessor_model_source_sha256" =>
                sha256sum(predecessor_provider),
            "comparison_implementation_sha256" => sha256sum(provider),
        )
        predecessor_bundle = JSON.parsefile(predecessor)
        @test bundle["predecessor_forcing_manifest"] ==
              predecessor_bundle["forcing_manifest"]
        @test bundle["predecessor_site_provider_receipt"] ==
              predecessor_bundle["site_provider"]
        recovered = bundle["recovered_exact_predecessor_source"]
        @test recovered["archive"] == Dict(
            "path" => joinpath(
                abspath(output),
                "evidence",
                "predecessor_native_site_provider.jl",
            ),
            "sha256" => sha256sum(predecessor_provider),
        )
        @test recovered["recovered_source"] == Dict(
            "path" => abspath(predecessor_provider),
            "sha256" => sha256sum(predecessor_provider),
        )
        @test sha256sum(recovered["archive"]["path"]) ==
              sha256sum(predecessor_provider)
        @test recovered["expected_legacy_receipt"] ==
              predecessor_bundle["site_provider"]
        @test recovered["legacy_manifest_unmodified"] === true
        @test bundle["initialization_receipt_predecessor_equal"] === true
        @test bundle["initialization_receipt"]["site"] ==
              predecessor_bundle["initialization_receipt"]["site"]
        @test length(bundle["rebuilt_cache_comparison"]) == length(SITES)
        for comparison in bundle["rebuilt_cache_comparison"]
            @test comparison["time_seconds"] == 0
            @test comparison["prognostic_state_bitwise_equal"] === true
            @test comparison["boundary_formula_receipt"] == Dict(
                "accepted" => true,
                "certified_changed_leaf_paths" => String[],
                "status" => "not_applicable_bitwise_equal_cache",
            )
            @test isempty(comparison["different_leaf_paths"])
            @test isempty(comparison["difference"])
            @test !isempty(comparison["equal_leaf_paths"])
            @test length(comparison["equal_leaf"]) ==
                  length(comparison["equal_leaf_paths"])
            @test all(
                record["path"] in comparison["equal_leaf_paths"] &&
                occursin(r"^[0-9a-f]{64}$", record["sha256"]) for
                record in comparison["equal_leaf"]
            )
            @test occursin(
                r"^[0-9a-f]{64}$",
                comparison["predecessor_cache_sha256"],
            )
            @test comparison["predecessor_cache_sha256"] ==
                  comparison["versioned_cache_sha256"]
            @test Set(comparison["approved_difference_paths"]) ==
                  APPROVED_CACHE_DIFFERENCE_PATHS
        end
        old = Dict(
            record["site"] => record for
            record in JSON.parsefile(predecessor)["site_restart"]
        )
        for record in bundle["site_restart"]
            @test record["predecessor"] == Dict(
                "path" => abspath(
                    joinpath(predecessor_output, old[record["site"]]["path"]),
                ),
                "sha256" => old[record["site"]]["sha256"],
            )
            @test record["bitwise_initial_state_equal"] === true
            @test record["initialization_receipt_equal"] === true
            @test occursin(r"^[0-9a-f]{64}$", record["state_canonical_sha256"])
            @test record["state_canonical_sha256"] ==
                  old[record["site"]]["state_canonical_sha256"]
        end
        @test_throws ErrorException main([
            "--forcing-manifest",
            forcing,
            "--predecessor-bundle",
            predecessor,
            "--predecessor-provider-source",
            predecessor_provider,
            "--output",
            output,
        ])
        for mutation in (
            bundle -> (bundle["site_order"] = reverse(bundle["site_order"])),
            bundle -> (bundle["initialization_receipt"]["schema"] = "stale"),
            bundle -> (bundle["initialization_receipt"]["policy"] = "stale"),
            bundle -> push!(bundle["site_restart"], bundle["site_restart"][1]),
        )
            mutated = JSON.parsefile(predecessor)
            mutation(mutated)
            path = joinpath(directory, "mutated-$(rand(UInt)).json")
            write_json(path, mutated)
            @test_throws ErrorException validated_predecessor(path)
        end
        mutated = JSON.parsefile(predecessor)
        mutated["site_restart"][1]["sha256"] = "0"^64
        path = joinpath(directory, "mutated-checkpoint.json")
        write_json(path, mutated)
        @test_throws ErrorException validated_predecessor(path)

        corrupted_provider = joinpath(directory, "corrupted-provider.jl")
        write(corrupted_provider, "changed")
        @test_throws ErrorException recovered_predecessor_provider(
            predecessor_bundle,
            corrupted_provider,
            joinpath(directory, "corrupted-output"),
            joinpath(directory, "published-corrupted-output"),
        )

        targets = vcat(
            [("site_staged", site) for site in SITES],
            [("predecessor_provider_archived", nothing)],
            [("state_equality_verified", site) for site in SITES],
            [("cache_compared", site) for site in SITES],
            [("bundle_validated", nothing)],
        )
        for (target, target_site) in targets
            suffix = isnothing(target_site) ? target : "$target-$target_site"
            failed_output = joinpath(directory, "failed-$suffix")
            progress = joinpath(directory, "failed-$suffix.jsonl")
            function inject(phase, site)
                phase == target &&
                    site == target_site &&
                    error("injected failure after $suffix")
                return nothing
            end
            arguments = [
                "--forcing-manifest",
                forcing,
                "--predecessor-bundle",
                predecessor,
                "--predecessor-provider-source",
                predecessor_provider,
                "--output",
                failed_output,
                "--progress-log",
                progress,
            ]
            @test_throws ErrorException main(arguments; after_phase! = inject)
            @test !ispath(failed_output)
            @test isdir(failed_output * ".tmp")
            progress_records = JSON.parse.(readlines(progress))
            @test progress_records[end - 1]["phase"] == target
            @test progress_records[end - 1]["site"] == target_site
            @test progress_records[end - 1]["status"] == "completed"
            @test progress_records[end]["phase"] == "failure"
            @test progress_records[end]["status"] == "failed"
            @test progress_records[end]["error"]["type"] == "ErrorException"
            @test progress_records[end]["error"]["after_phase"] == target
            @test progress_records[end]["error"]["after_site"] == target_site
            if target == "bundle_validated"
                @test isfile(
                    joinpath(
                        failed_output * ".tmp",
                        "native_restart_bundle.json",
                    ),
                )
            else
                @test !isfile(
                    joinpath(
                        failed_output * ".tmp",
                        "native_restart_bundle.json",
                    ),
                )
            end
            @test_throws ErrorException main(arguments)
        end
    end
end

@testset "cache comparison rejects an unapproved changed leaf" begin
    equal = Dict("p.allowed" => Dict("sha256" => "1"^64, "values" => [1.0]))
    result = compare_cache_leaf_records(equal, deepcopy(equal))
    @test result["predecessor_cache_sha256"] == result["versioned_cache_sha256"]
    changed = deepcopy(equal)
    changed["p.allowed"]["sha256"] = "2"^64
    changed["p.allowed"]["values"] = [2.0]
    equal["p.second"] = Dict("sha256" => "3"^64, "values" => [3.0, 4.0])
    changed["p.second"] = Dict("sha256" => "4"^64, "values" => [5.0, 6.0])
    failure = try
        compare_cache_leaf_records(equal, changed)
        nothing
    catch error
        error
    end
    @test failure isa ErrorException
    prefix = "versioned forcing changed an unapproved cache field: "
    @test startswith(failure.msg, prefix)
    evidence = JSON.parse(chopprefix(failure.msg, prefix))
    @test evidence["unapproved_difference_paths"] == ["p.allowed", "p.second"]
    @test evidence["unapproved_difference"] == [
        Dict(
            "path" => "p.allowed",
            "predecessor" => Dict("sha256" => "1"^64, "values" => [1.0]),
            "versioned" => Dict("sha256" => "2"^64, "values" => [2.0]),
        ),
        Dict(
            "path" => "p.second",
            "predecessor" => Dict("sha256" => "3"^64, "values" => [3.0, 4.0]),
            "versioned" => Dict("sha256" => "4"^64, "values" => [5.0, 6.0]),
        ),
    ]
end

@testset "structured cache boundary fields retain component identity" begin
    Fields = ClimaLand.ClimaCore.Fields
    point = ClimaLand.Domains.Point(; z_sfc = 0.0)
    space = point.space.surface
    scalar = Fields.zeros(space)
    scalar .= 7.0
    top_bc_wvec =
        Fields.Field(ClimaLand.ClimaCore.Geometry.WVector{Float64}, space)
    top_bc_wvec .= Ref(ClimaLand.ClimaCore.Geometry.WVector(3.25))
    top_bc = Fields.Field(
        NamedTuple{(:water, :heat), Tuple{Float64, Float64}},
        space,
    )
    top_bc .= Ref((water = 1.25, heat = 9.5))
    records = cache_leaf_records((
        soil = (scalar = scalar, top_bc = top_bc, top_bc_wvec = top_bc_wvec),
    ),)
    @test sort(collect(keys(records))) == [
        "p.soil.scalar",
        "p.soil.top_bc.heat",
        "p.soil.top_bc.water",
        "p.soil.top_bc_wvec",
    ]
    @test !haskey(records, "p.soil.top_bc")
    @test records["p.soil.scalar"]["values"] == [7.0]
    @test records["p.soil.scalar"]["sha256"] == canonical_values_sha256([7.0])
    @test records["p.soil.top_bc.water"]["values"] == [1.25]
    @test records["p.soil.top_bc.water"]["sha256"] ==
          canonical_values_sha256([1.25])
    @test records["p.soil.top_bc.heat"]["values"] == [9.5]
    @test records["p.soil.top_bc.heat"]["sha256"] ==
          canonical_values_sha256([9.5])
    @test records["p.soil.top_bc_wvec"]["values"] == [3.25]
    @test records["p.soil.top_bc_wvec"]["sha256"] ==
          canonical_values_sha256([3.25])

    changed_top_bc = copy(top_bc)
    changed_top_bc .= Ref((water = -2.5, heat = 8.75))
    changed = cache_leaf_records((
        soil = (
            scalar = scalar,
            top_bc = changed_top_bc,
            top_bc_wvec = top_bc_wvec,
        ),
    ),)
    comparison = compare_cache_leaf_records(records, changed)
    @test comparison["different_leaf_paths"] ==
          ["p.soil.top_bc.heat", "p.soil.top_bc.water"]
    @test comparison["equal_leaf_paths"] ==
          ["p.soil.scalar", "p.soil.top_bc_wvec"]
end

@testset "wet top boundary components follow infiltration sign only" begin
    T_air = 296.7581241005347
    earth = ClimaLand.Parameters.LandParameters(
        ClimaLand.Parameters.create_toml_dict(Float64),
    )
    liquid_internal_energy =
        ClimaLand.Soil.volumetric_internal_energy_liq(T_air, earth)
    @test liquid_internal_energy == 9.866375686433548e7

    predecessor_common = (
        vapor = 3.3503626839935863e-8,
        net_radiation = 43.31695611880528,
        latent_heat_flux = 83.78587000131161,
        sensible_heat_flux = 25.474603889425936,
    )
    versioned_common = (
        vapor = 3.3503626839935863e-8,
        net_radiation = 43.31695611880528,
        latent_heat_flux = 83.78587000131161,
        sensible_heat_flux = 25.474603889425936,
    )
    @test isequal(predecessor_common, versioned_common)
    predecessor_infiltration = 1.5682524450226572e-7
    versioned_infiltration = -1.5682524450226572e-7
    predecessor_common_heat =
        predecessor_common.net_radiation +
        predecessor_common.latent_heat_flux +
        predecessor_common.sensible_heat_flux
    versioned_common_heat =
        versioned_common.net_radiation +
        versioned_common.latent_heat_flux +
        versioned_common.sensible_heat_flux
    @test isequal(predecessor_common_heat, versioned_common_heat)

    predecessor_water = predecessor_infiltration + predecessor_common.vapor
    versioned_water = versioned_infiltration + versioned_common.vapor
    predecessor_heat =
        predecessor_common_heat +
        predecessor_infiltration * liquid_internal_energy
    versioned_heat =
        versioned_common_heat + versioned_infiltration * liquid_internal_energy

    @test predecessor_water == 1.903288713422016e-7
    @test versioned_water == -1.2332161766232985e-7
    @test predecessor_heat == 168.05039780330432
    @test versioned_heat == 137.1044622157813
    @test versioned_water - predecessor_water ==
          versioned_infiltration - predecessor_infiltration
    @test versioned_heat ==
          predecessor_heat +
          (versioned_infiltration - predecessor_infiltration) *
          liquid_internal_energy
end

@testset "cache differences require a boundary formula receipt" begin
    record(values) = Dict(
        "values" => Float64.(values),
        "sha256" => canonical_values_sha256(Float64.(values)),
    )
    predecessor = Dict(
        "p.drivers.P_liq" => record([2.0]),
        "p.drivers.P_snow" => record([0.0]),
        "p.soil.infiltration" => record([1.5]),
        "p.soil.R_s" => record([0.5]),
        "p.soil.top_bc.water" => record([1.75]),
        "p.soil.top_bc.heat" => record([21.0]),
        "p.soil.turbulent_fluxes.vapor_flux_liq" => record([0.25]),
        "p.soil.R_n" => record([1.0]),
        "p.soil.turbulent_fluxes.lhf" => record([2.0]),
        "p.soil.turbulent_fluxes.shf" => record([3.0]),
    )
    versioned = Dict(
        "p.drivers.P_liq" => record([-2.0]),
        "p.drivers.P_snow" => record([0.0]),
        "p.soil.infiltration" => record([-1.5]),
        "p.soil.R_s" => record([0.5]),
        "p.soil.top_bc.water" => record([-1.25]),
        "p.soil.top_bc.heat" => record([-9.0]),
        "p.soil.turbulent_fluxes.vapor_flux_liq" => record([0.25]),
        "p.soil.R_n" => record([1.0]),
        "p.soil.turbulent_fluxes.lhf" => record([2.0]),
        "p.soil.turbulent_fluxes.shf" => record([3.0]),
    )
    receipt =
        cache_boundary_formula_receipt(predecessor, versioned, [10.0], [10.0])
    @test receipt["accepted"] === true
    @test receipt["formula"] == Dict(
        "native_precipitation" => "source_zero ? +0.0 : -source",
        "surface_runoff" => "R_s = abs(P_liq - infiltration)",
        "top_boundary_water" => "water = infiltration + vapor_flux_liq",
        "top_boundary_heat" => "heat = R_n + lhf + shf + infiltration * liquid_internal_energy",
    )
    @test receipt["certified_changed_leaf_paths"] == [
        "p.drivers.P_liq",
        "p.soil.infiltration",
        "p.soil.top_bc.heat",
        "p.soil.top_bc.water",
    ]
    @test receipt["predecessor_liquid_internal_energy_J_m3"] == [10.0]
    @test receipt["versioned_liquid_internal_energy_J_m3"] == [10.0]
    @test receipt["predecessor"]["P_liq_m_s"] == [2.0]
    @test receipt["versioned"]["P_liq_m_s"] == [-2.0]
    @test receipt["predecessor"]["top_boundary_water_m_s"] == [1.75]
    @test receipt["versioned"]["top_boundary_water_m_s"] == [-1.25]
    @test receipt["predecessor"]["top_boundary_heat_W_m2"] == [21.0]
    @test receipt["versioned"]["top_boundary_heat_W_m2"] == [-9.0]
    @test receipt["delta"]["P_liq"] == [-4.0]
    @test receipt["delta"]["infiltration"] == [-3.0]
    @test receipt["delta"]["water"] == [-3.0]
    @test receipt["delta"]["heat"] == [-30.0]
    @test receipt["delta"]["vapor"] == [0.0]
    @test receipt["delta"]["radiation"] == [0.0]
    @test receipt["delta"]["latent"] == [0.0]
    @test receipt["delta"]["sensible"] == [0.0]
    @test receipt["delta"]["liquid_internal_energy"] == [0.0]

    for (path, value) in (
        ("p.drivers.P_liq", [-1.9]),
        ("p.soil.R_s", [0.4]),
        ("p.soil.top_bc.water", [-1.2]),
        ("p.soil.top_bc.heat", [-8.5]),
    )
        mutated = deepcopy(versioned)
        mutated[path] = record(value)
        @test_throws ErrorException cache_boundary_formula_receipt(
            predecessor,
            mutated,
            [10.0],
            [10.0],
        )
    end
    scratch_changed = deepcopy(versioned)
    scratch_changed["p.soil.top_bc_wvec"] = record([-9.0])
    predecessor_with_scratch = deepcopy(predecessor)
    predecessor_with_scratch["p.soil.top_bc_wvec"] = record([21.0])
    @test_throws ErrorException cache_boundary_formula_receipt(
        predecessor_with_scratch,
        scratch_changed,
        [10.0],
        [10.0],
    )
end

@testset "production provider preserves authoritative CLM interfaces" begin
    container = Module(gensym(:CASACLM5BGCNativeProviderGeometryTest))
    Base.include(container, joinpath(@__DIR__, "native_site_provider.jl"))
    provider_module = getfield(container, :CASACLM5BGCNativeSiteProvider)
    thickness = Float64[
        0.02,
        0.04,
        0.06,
        0.08,
        0.12,
        0.16,
        0.20,
        0.24,
        0.28,
        0.32,
        0.36,
        0.40,
        0.44,
        0.54,
        0.64,
        0.74,
        0.84,
        0.94,
        1.04,
        1.14,
    ]
    domain =
        Base.invokelatest(getfield(provider_module, :site_domain), thickness)
    CLM5BGC = ClimaLand.Soil.Biogeochemistry.CLM5BGC
    @test CLM5BGC.domain_layer_interfaces(domain) ==
          CLM5BGC.layer_interfaces(thickness)
    geometry = CLM5BGC.layer_geometry(thickness; bedrock_layer = 9)
    drivers = CLM5BGC.PrescribedDrivers(;
        soil_temperature = (z, t) -> 278.0,
        soil_matric_potential = (z, t) -> -0.1,
    )
    model = CLM5BGC.CLM5BGCSoilModel{Float64}(;
        domain,
        drivers,
        geometry,
        temporal_mode = ClimaLand.ContinuousRate(),
    )
    @test model.geometry === geometry
end

@testset "production provider forcing callbacks accept simulation ITime" begin
    container = Module(gensym(:CASACLM5BGCNativeProviderTimeTest))
    Base.include(container, joinpath(@__DIR__, "native_site_provider.jl"))
    provider_module = getfield(container, :CASACLM5BGCNativeSiteProvider)
    time_driver = getfield(provider_module, :time_driver)
    values = [11.0, 22.0]
    driver = Base.invokelatest(time_driver, values)

    @test Base.invokelatest(driver, ITime(0)) == 11.0
    @test Base.invokelatest(driver, ITime(1800)) == 22.0
    @test Base.invokelatest(driver, ITime(365 * 86400)) == 11.0
    @test_throws ErrorException Base.invokelatest(driver, ITime(-1))
end

@testset "initial energy uses the runtime liquid phase partition" begin
    provider_container = Module(gensym(:CASACLM5BGCNativeProviderEnergyTest))
    Base.include(
        provider_container,
        joinpath(@__DIR__, "native_site_provider.jl"),
    )
    provider_module =
        getfield(provider_container, :CASACLM5BGCNativeSiteProvider)
    initialize_soil_state! = getfield(provider_module, :initialize_soil_state!)

    test_container = Module(gensym(:CASACLM5BGCNativeTestProviderEnergyTest))
    Base.include(
        test_container,
        joinpath(@__DIR__, "test_native_site_provider.jl"),
    )
    test_provider = getfield(test_container, :native_year_site_setup)
    mktempdir() do directory
        forcing = joinpath(directory, "forcing.json")
        write_json(forcing, Dict{String, Any}())
        setup = Base.invokelatest(
            test_provider,
            :temperate_freezethaw,
            forcing,
            Dict{String, Any}(),
        )
        try
            model = setup.model
            Y, p, _ = ClimaLand.initialize(model)
            porosity = fill(
                Float64(model.soil.parameters.ν),
                length(vec(parent(Y.soil.ϑ_l))),
            )
            ice = porosity ./ 4
            augmented_liquid = porosity .+ 0.01
            source_temperature = fill(268.0, length(porosity))

            Base.invokelatest(
                initialize_soil_state!,
                Y,
                model,
                augmented_liquid,
                ice,
                source_temperature,
            )
            ClimaLand.make_set_initial_cache(model)(p, Y, 0.0)

            earth = model.soil.parameters.earth_param_set
            density_ratio =
                ClimaLand.Soil.LP.ρ_cloud_ice(earth) /
                ClimaLand.Soil.LP.ρ_cloud_liq(earth)
            stored_water =
                vec(Array(parent(Y.soil.ϑ_l))) .+
                density_ratio .* vec(Array(parent(Y.soil.θ_i)))
            @test stored_water == augmented_liquid .+ density_ratio .* ice
            @test all(augmented_liquid .> porosity .- ice)
            @test vec(Array(parent(p.soil.T))) ≈ source_temperature rtol = 0 atol =
                64eps(Float64)
        finally
            setup.close!()
        end
    end
end
