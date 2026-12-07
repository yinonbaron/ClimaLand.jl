using Test

import TOML
import ClimaLand

include(joinpath(@__DIR__, "casa_checkpoint_production.jl"))

using .CASACheckpointProduction

const CHECKPOINT_SITES = (
    ("temperate_freezethaw", 10630, 12, 111, 70),
    ("semiarid_drydown", 152, 10, 2, 56),
    ("wet_tropical", 11568, 2, 121, 48),
    ("boreal_permafrost", 3923, 7, 41, 83),
)

function write_checkpoint_config(path, directory; stage = "normal_spin")
    sites = [
        Dict(
            "id" => site_id,
            "cell_id" => cell_id,
            "pft" => pft,
            "grid_i" => grid_i,
            "grid_j" => grid_j,
        ) for (site_id, cell_id, pft, grid_i, grid_j) in CHECKPOINT_SITES
    ]
    config = Dict(
        "schema" => "climaland-casa-prehistorical-checkpoints",
        "schema_version" => 1,
        "source_root" => joinpath(directory, "source"),
        "source_commit" => "27ae1a0b673411642cd780ecad66d1c8f84e6a58",
        "data_root" => joinpath(directory, "data"),
        "output_directory" => joinpath(directory, "output"),
        "fortran_reference_directory" =>
            joinpath(directory, "fortran_reference"),
        "handoff_stage" => stage,
        "driver_archive" => Dict(
            "filename" => "INPUT_GSWP3_CLM5dev110_hist.tar.gz",
            "bytes" => 13399060965,
            "md5" => "7b2a438bf095e1133fdf966327167171",
        ),
        "site" => sites,
    )
    open(path, "w") do io
        TOML.print(io, config; sorted = true)
    end
    return path
end

function write_fortran_boundary(path, values)
    header = [
        "iYrCnt",
        "npt",
        "casapool%clabile",
        "casapool%cplant(LEAF)",
        "casapool%cplant(WOOD)",
        "casapool%cplant(FROOT)",
    ]
    rows = [
        join(
            [
                "9980",
                string(index),
                string(value.c_labile),
                string(value.c_leaf),
                string(value.c_wood),
                string(value.c_fine_root),
            ],
            ',',
        ) for (index, value) in enumerate(values)
    ]
    write(path, join([join(header, ','); rows], '\n') * "\n")
    return path
end

@testset "pre-historical checkpoint production contract" begin
    mktempdir() do directory
        path = write_checkpoint_config(
            joinpath(directory, "checkpoint_production.toml"),
            directory,
        )
        config = load_checkpoint_config(path)
        @test config.handoff_stage == :normal_spin
        @test getproperty.(config.sites, :site_id) ==
              collect(first.(CHECKPOINT_SITES))
        @test getproperty.(config.sites, :cell_id) ==
              collect(getindex.(CHECKPOINT_SITES, 2))
        @test complete_schedule() == (
            (:prespin, 365, 100),
            (:accelerated_spin, 7300, 499),
            (:normal_spin, 7300, 499),
            (:historical, 41610, 1),
        )

        wrong_stage = write_checkpoint_config(
            joinpath(directory, "wrong_stage.toml"),
            directory;
            stage = "historical",
        )
        @test_throws ArgumentError load_checkpoint_config(wrong_stage)
    end
end

@testset "Fortran spin stages read the staged CASA restart" begin
    mktempdir() do directory
        for stage in CASACheckpointProduction.FORTRAN_STAGES
            path = CASACheckpointProduction.write_fortran_stage_control(
                directory,
                4,
                stage,
            )
            control = CASACheckpointProduction.Harness.parse_control(path)
            @test control[:casa_initial] == "casa_initial.csv"
        end
    end
end


@testset "independent Fortran handoff comparison" begin
    model = CASACheckpointProduction.checkpoint_plant_model(
        CASACheckpointProduction.SelectedCASA.native_casa().read_pft_parameters(
            joinpath(
                @__DIR__,
                "..",
                "..",
                "testbed_validation",
                "fixtures",
                "selected_cells",
                "pftlookup_igbp_updated4_exud0.csv",
            ),
        )[2],
    )
    state, _, _ = ClimaLand.initialize(model)
    state.casa_plant.c_labile .= 0.01
    state.casa_plant.c_leaf .= 0.02
    state.casa_plant.c_wood .= 0.03
    state.casa_plant.c_fine_root .= 0.04
    expected = [
        (;
            c_labile = 10.0,
            c_leaf = 20.0,
            c_wood = 30.0,
            c_fine_root = 40.0,
        ),
    ]
    mktempdir() do directory
        boundary = write_fortran_boundary(
            joinpath(directory, "casa_final.csv"),
            expected,
        )
        report = CASACheckpointProduction.compare_plant_boundary(state, boundary)
        @test report["all_match"]
        @test report["points"] == 1
        @test all(
            metric["failed_values"] == 0 for
            metric in values(report["variable"])
        )

        expected[1] = merge(expected[1], (; c_leaf = 21.0))
        write_fortran_boundary(boundary, expected)
        mismatch =
            CASACheckpointProduction.compare_plant_boundary(state, boundary)
        @test !mismatch["all_match"]
        @test mismatch["variable"]["casapool%cplant(LEAF)"]["failed_values"] ==
              1
    end
end

@testset "bundle manifest requires every exact checkpoint" begin
    mktempdir() do directory
        path = write_checkpoint_config(
            joinpath(directory, "checkpoint_production.toml"),
            directory,
        )
        config = load_checkpoint_config(path)
        fixture_manifest = joinpath(directory, "fixture.toml")
        write(fixture_manifest, "schema_version = 1\n")
        validation_report = joinpath(directory, "fortran_validation.toml")
        workflow_manifest = joinpath(directory, "normal_spin_workflow.toml")
        write(workflow_manifest, "stage = \"normal_spin\"\n")
        source_checkpoint = joinpath(directory, "four_point.hdf5")
        write(source_checkpoint, "four-point checkpoint\n")
        records = Dict{String, Any}()
        for (site_id, cell_id, pft, grid_i, grid_j) in CHECKPOINT_SITES
            checkpoint = joinpath(directory, "$site_id.hdf5")
            write(checkpoint, "checkpoint for $site_id\n")
            records[site_id] = (;
                checkpoint,
                source_checkpoint,
                workflow_manifest,
                checkpoint_roundtrip_verified = true,
            )
        end
        open(validation_report, "w") do io
            TOML.print(
                io,
                Dict(
                    "accepted" => true,
                    "source_commit" =>
                        "27ae1a0b673411642cd780ecad66d1c8f84e6a58",
                    "checkpoint" => abspath(source_checkpoint),
                    "checkpoint_sha256" =>
                        CASACheckpointProduction.sha256sum(source_checkpoint),
                    "workflow_manifest" => abspath(workflow_manifest),
                    "workflow_manifest_sha256" =>
                        CASACheckpointProduction.sha256sum(workflow_manifest),
                ),
            )
        end

        manifest =
            write_checkpoint_bundle_manifest(
                config,
                fixture_manifest,
                records,
                validation_report,
            )
        parsed = TOML.parsefile(manifest)
        @test parsed["status"] == "complete"
        @test parsed["handoff_stage"] == "normal_spin"
        @test getindex.(parsed["site"], "cell_id") ==
              collect(getindex.(CHECKPOINT_SITES, 2))
        @test all(
            record -> length(record["checkpoint_sha256"]) == 64,
            parsed["site"],
        )

        validation = TOML.parsefile(validation_report)
        validation["workflow_manifest"] = abspath(fixture_manifest)
        open(validation_report, "w") do io
            TOML.print(io, validation)
        end
        @test_throws ArgumentError write_checkpoint_bundle_manifest(
            config,
            fixture_manifest,
            records,
            validation_report,
        )

        delete!(records, "wet_tropical")
        @test_throws ArgumentError write_checkpoint_bundle_manifest(
            config,
            fixture_manifest,
            records,
            validation_report,
        )
    end
end

@testset "emitted checkpoints use a fixed-interval point CASA plant" begin
    parameter_path = joinpath(
        @__DIR__,
        "..",
        "..",
        "testbed_validation",
        "fixtures",
        "selected_cells",
        "pftlookup_igbp_updated4_exud0.csv",
    )
    parameters =
        CASACheckpointProduction.SelectedCASA.native_casa().read_pft_parameters(
            parameter_path,
        )[2]
    model = CASACheckpointProduction.checkpoint_plant_model(parameters)
    @test model.domain isa ClimaLand.Domains.Point
    @test model.temporal_mode isa ClimaLand.Vegetation.CASA.FixedInterval
    @test ClimaLand.Vegetation.CASA.transition_interval(model.temporal_mode) ==
          1800
    Y, _, _ = ClimaLand.initialize(model)
    Y.casa_plant.c_leaf .= 0.09
    mktempdir() do directory
        ClimaLand.save_checkpoint(Y, 0.0, directory; model)
        path = only(filter(endswith(".hdf5"), readdir(directory; join = true)))
        restored, time = ClimaLand.read_checkpoint(path; model)
        @test time == 0.0
        @test restored.casa_plant.c_leaf[] == 0.09
        @test propertynames(restored) == (:casa_plant,)
    end
end
