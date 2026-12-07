using Test

import NCDatasets
import TOML
import ClimaComms
import ClimaLand
import Logging
ClimaComms.@import_required_backends

include(joinpath(@__DIR__, "casa_litter_tape.jl"))
include(joinpath(@__DIR__, "casa_litter_tape_provider.jl"))
include(joinpath(@__DIR__, "casa_checkpoint_production.jl"))
include(joinpath(@__DIR__, "casa_litter_tape_production.jl"))

const Tape = CASALitterTape
const Provider = CASALitterTapeProvider

function write_provider_grid(path)
    write(
        path,
        "ijcam,lat,lon,ivt_igbp,iso,landarea,ilat,ilon\n" *
        "11568,0.0,0.0,2,1,1.0,48,121\n",
    )
    return path
end

function write_provider_soil(path)
    write(
        path,
        "ijcam,lat,lon,clay,silt,wwilt,wfield,wsat\n" *
        "11568,0.0,0.0,0.3,0.2,0.1,0.3,0.45\n",
    )
    return path
end

function write_provider_forcing(path)
    NCDatasets.NCDataset(path, "c") do dataset
        NCDatasets.defDim(dataset, "time", 365)
        NCDatasets.defDim(dataset, "layer", 6)
        NCDatasets.defDim(dataset, "cell", 1)
        NCDatasets.defVar(dataset, "cellid", Int32, ("cell",))[:] = [11568]
        for (name, value) in (("xcgpp", 2.0), ("xtairk", 290.0), ("ndep", 0.0))
            NCDatasets.defVar(dataset, name, Float64, ("time", "cell"))[:, :] .=
                value
        end
        NCDatasets.defVar(dataset, "xtsoil", Float64, ("layer", "time", "cell"))[
            :,
            :,
            :,
        ] .= 285.0
        NCDatasets.defVar(dataset, "xmoist", Float64, ("layer", "time", "cell"))[
            :,
            :,
            :,
        ] .= 0.2
    end
    return path
end

function provider_asset(role, path)
    return (; role, path, sha256 = Tape.sha256sum(path))
end

function provider_file_record(path)
    return Dict("path" => abspath(path), "sha256" => Tape.sha256sum(path))
end

function write_provider_toml(path, document)
    open(path, "w") do io
        TOML.print(io, document; sorted = true)
    end
    return path
end

function provider_site(directory)
    fixture_root = joinpath(
        @__DIR__,
        "..",
        "..",
        "testbed_validation",
        "fixtures",
        "selected_cells",
    )
    grid = write_provider_grid(joinpath(directory, "grid.csv"))
    soil = write_provider_soil(joinpath(directory, "soil.csv"))
    forcing = write_provider_forcing(joinpath(directory, "forcing.nc"))
    parameter_path = joinpath(fixture_root, "pftlookup_igbp_updated4_exud0.csv")
    phenology = joinpath(fixture_root, "modis_phenology_wtundra.txt")
    parameters =
        CASACheckpointProduction.SelectedCASA.native_casa().read_pft_parameters(
            parameter_path,
        )[2]
    producer_model = CASACheckpointProduction.checkpoint_plant_model(parameters)
    producer_state, _, _ = ClimaLand.initialize(producer_model)
    producer_state.casa_plant.c_leaf .= 0.09
    producer_state.casa_plant.c_wood .= 0.37
    producer_state.casa_plant.c_fine_root .= 0.14
    checkpoint_directory = joinpath(directory, "checkpoint")
    mkpath(checkpoint_directory)
    ClimaLand.save_checkpoint(
        producer_state,
        0.0,
        checkpoint_directory;
        model = producer_model,
    )
    checkpoint = only(
        filter(endswith(".hdf5"), readdir(checkpoint_directory; join = true)),
    )

    fixture_manifest = joinpath(directory, "fixture.toml")
    fixture = Dict(
        "schema" => "climaland-casa-four-site-input-fixture",
        "schema_version" => 1,
        "audit" => Dict(
            "archive_members_match_extracted_sources" => true,
            "source_selection_exact" => true,
            "fixture_roundtrip_exact" => true,
            "repository_inputs_match_commit" => true,
        ),
        "file" => Dict(
            "forcing" => provider_file_record(forcing),
            "grid" => provider_file_record(grid),
            "soil" => provider_file_record(soil),
            "casa_c_parameters" => provider_file_record(parameter_path),
            "phenology" => provider_file_record(phenology),
        ),
    )
    open(fixture_manifest, "w") do io
        TOML.print(io, fixture; sorted = true)
    end

    workflow_manifest = joinpath(directory, "normal_spin_workflow.toml")
    write(workflow_manifest, "stage = \"normal_spin\"\n")
    fortran_boundary = joinpath(directory, "casa_final.csv")
    write(fortran_boundary, "four-site fresh Fortran boundary\n")
    fortran_metadata = joinpath(directory, "workflow_metadata.toml")
    write(fortran_metadata, "status = \"complete\"\n")
    validation_report = joinpath(directory, "fortran_validation.toml")
    validation = Dict(
        "schema" => "climaland-casa-fortran-handoff-validation",
        "schema_version" => 1,
        "accepted" => true,
        "source_commit" =>
            "27ae1a0b673411642cd780ecad66d1c8f84e6a58",
        "checkpoint" => abspath(checkpoint),
        "checkpoint_sha256" => Tape.sha256sum(checkpoint),
        "workflow_manifest" => abspath(workflow_manifest),
        "workflow_manifest_sha256" => Tape.sha256sum(workflow_manifest),
        "fortran_boundary" => abspath(fortran_boundary),
        "fortran_boundary_sha256" => Tape.sha256sum(fortran_boundary),
        "fortran_workflow_metadata" => abspath(fortran_metadata),
        "fortran_workflow_metadata_sha256" => Tape.sha256sum(fortran_metadata),
        "cell_ids" => [10630, 152, 11568, 3923],
        "comparison" => Dict("all_match" => true),
    )
    write_provider_toml(validation_report, validation)

    checkpoint_bundle = joinpath(directory, "checkpoint_bundle.toml")
    bundle = Dict(
        "schema" => "climaland-casa-prehistorical-checkpoints",
        "schema_version" => 1,
        "status" => "complete",
        "configuration" => "CASA carbon-only",
        "handoff_stage" => "normal_spin",
        "source_commit" => "27ae1a0b673411642cd780ecad66d1c8f84e6a58",
        "fixture_manifest" => abspath(fixture_manifest),
        "fixture_manifest_sha256" => Tape.sha256sum(fixture_manifest),
        "independent_fortran_validation" => Dict(
            "path" => abspath(validation_report),
            "sha256" => Tape.sha256sum(validation_report),
            "accepted" => true,
        ),
        "site" => [
            Dict(
                "id" => "wet_tropical",
                "cell_id" => 11568,
                "pft" => 2,
                "grid_i" => 121,
                "grid_j" => 48,
                "checkpoint" => abspath(checkpoint),
                "checkpoint_sha256" => Tape.sha256sum(checkpoint),
                "checkpoint_components" => ["casa_plant"],
                "source_four_point_checkpoint" => abspath(checkpoint),
                "source_four_point_checkpoint_sha256" =>
                    Tape.sha256sum(checkpoint),
                "workflow_manifest" => abspath(workflow_manifest),
                "workflow_manifest_sha256" =>
                    Tape.sha256sum(workflow_manifest),
            ),
        ],
    )
    open(checkpoint_bundle, "w") do io
        TOML.print(io, bundle; sorted = true)
    end

    return (;
        site_id = "wet_tropical",
        cell_id = 11568,
        pft = 2,
        grid_i = 121,
        grid_j = 48,
        coverage_grid = provider_asset("coverage_grid", grid),
        checkpoint = provider_asset("checkpoint", checkpoint),
        forcing = [
            provider_asset("meteorology", forcing),
            provider_asset("soil", soil),
            provider_asset("casa_c_parameters", parameter_path),
            provider_asset("phenology", phenology),
            provider_asset("fixture_manifest", fixture_manifest),
            provider_asset("checkpoint_bundle", checkpoint_bundle),
        ],
    )
end

@testset "concrete CASA litter-tape provider" begin
    mktempdir() do directory
        site = provider_site(directory)
        setup = Provider.build_site(site)
        @test setup.model.configuration isa
              ClimaLand.Soil.Biogeochemistry.CarbonOnly
        @test setup.model.temporal_mode isa
              ClimaLand.Vegetation.CASA.FixedInterval
        @test ClimaLand.Vegetation.CASA.transition_interval(
            setup.model.temporal_mode,
        ) == 1800
        @test length(setup.adapter.layer_thicknesses) == 20
        @test sum(setup.adapter.layer_thicknesses) ≈ 8.6
        @test setup.adapter.bedrock_layer == 20
        @test setup.adapter.parameters.leaf_efolding_depth == 10.0

        parameters = setup.selected_parameters
        @test setup.adapter.parameters.leaf_metabolic_fraction ==
              Provider.SelectedCASA.native_casa().metabolic_fraction(
            parameters,
            :leaf,
        )
        @test setup.adapter.parameters.root_metabolic_fraction ==
              Provider.SelectedCASA.native_casa().metabolic_fraction(
            parameters,
            :root,
        )
        @test setup.adapter.parameters.leaf_lignin_fraction ==
              parameters.lignin_leaf
        @test setup.adapter.parameters.root_lignin_fraction ==
              parameters.lignin_root
        @test setup.adapter.parameters.rooting_depth == parameters.root_depth

        Y, _, _ = ClimaLand.initialize(setup.model)
        @test_logs min_level = Logging.Warn CASALitterTapeProduction.initialize_from_checkpoint!(
            Y,
            setup.model,
            site.checkpoint,
        )
        @test Y.casa_plant.c_leaf[] == 0.09
        @test Y.casa_plant.c_wood[] == 0.37
        @test Y.casa_plant.c_fine_root[] == 0.14
        checkpoint = site.checkpoint.path

        output = joinpath(directory, "wet_tropical.nc")
        metadata = Tape.LitterTapeMetadata(;
            site_id = site.site_id,
            layer_geometry = setup.layer_geometry,
            bedrock_layer = setup.adapter.bedrock_layer,
            temporal_semantics = "start-state CASA turnover; end-of-interval record",
            receiver_policy = "CASA turnover enters CLM transported carbon input only",
        )
        provenance = Tape.LitterTapeProvenance(
            Tape.ProvenanceFile(checkpoint, Tape.sha256sum(checkpoint)),
            [Tape.ProvenanceFile(site.forcing[1].path, site.forcing[1].sha256)],
            "test-only no-leap alignment",
        )
        Tape.generate_litter_tape(
            output,
            setup.model,
            setup.adapter;
            metadata,
            provenance,
            nsteps = 2,
            initialize_state! = state ->
                CASALitterTapeProduction.initialize_from_checkpoint!(
                    state,
                    setup.model,
                    site.checkpoint,
                ),
            update_forcing! = _ -> setup.update_daily_forcing!(1),
        )
        @test Tape.validate_litter_tape(output).valid
        setup.close!()
    end
end

@testset "provider manifest linkage fails closed" begin
    mktempdir() do directory
        site = provider_site(directory)
        fixture_path = only(
            asset.path for
            asset in site.forcing if asset.role == "fixture_manifest"
        )
        fixture = TOML.parsefile(fixture_path)
        fixture["file"]["soil"]["sha256"] = repeat("0", 64)
        write_provider_toml(fixture_path, fixture)
        @test_throws ArgumentError Provider.build_site(site)
    end

    for mutation in (
        bundle -> (bundle["status"] = "partial"),
        bundle -> delete!(bundle, "independent_fortran_validation"),
        bundle -> (
            bundle["independent_fortran_validation"]["sha256"] =
                repeat("0", 64)
        ),
        bundle -> (bundle["fixture_manifest_sha256"] = repeat("0", 64)),
        bundle -> (bundle["site"][1]["cell_id"] = 1),
        bundle -> (bundle["site"][1]["checkpoint_sha256"] = repeat("0", 64)),
    )
        mktempdir() do directory
            site = provider_site(directory)
            bundle_path = only(
                asset.path for
                asset in site.forcing if asset.role == "checkpoint_bundle"
            )
            bundle = TOML.parsefile(bundle_path)
            mutation(bundle)
            write_provider_toml(bundle_path, bundle)
            @test_throws ArgumentError Provider.build_site(site)
        end
    end

    for mutation in (
        report -> (report["accepted"] = false),
        report -> (report["checkpoint_sha256"] = repeat("0", 64)),
        report -> (report["workflow_manifest_sha256"] = repeat("0", 64)),
        report -> (report["comparison"]["all_match"] = false),
    )
        mktempdir() do directory
            site = provider_site(directory)
            bundle_path = only(
                asset.path for
                asset in site.forcing if asset.role == "checkpoint_bundle"
            )
            bundle = TOML.parsefile(bundle_path)
            report_path = bundle["independent_fortran_validation"]["path"]
            report = TOML.parsefile(report_path)
            mutation(report)
            write_provider_toml(report_path, report)
            bundle["independent_fortran_validation"]["sha256"] =
                Tape.sha256sum(report_path)
            write_provider_toml(bundle_path, bundle)
            @test_throws ArgumentError Provider.build_site(site)
        end
    end
end

@testset "provider asset contract fails closed" begin
    mktempdir() do directory
        site = provider_site(directory)
        missing_soil = merge(
            site,
            (; forcing = filter(asset -> asset.role != "soil", site.forcing)),
        )
        @test_throws ArgumentError Provider.build_site(missing_soil)
        duplicate_meteorology =
            merge(site, (; forcing = [site.forcing; site.forcing[1]]))
        @test_throws ArgumentError Provider.build_site(duplicate_meteorology)
    end
end
