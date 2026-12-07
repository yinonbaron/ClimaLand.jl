using Test
import SHA
import TOML

include("stage_d1_measurement_authority.jl")

const MeasurementAuthority = Main.ClassicStageD1MeasurementAuthority
const AUTHORITY_REPOSITORY_ROOT =
    normpath(joinpath(@__DIR__, "..", "..", "..", ".."))
const AUTHORITY_GIT_COMMIT = strip(
    read(`git -C $AUTHORITY_REPOSITORY_ROOT rev-parse HEAD`, String),
)

authority_sha256(path) = bytes2hex(open(SHA.sha256, path))

function write_authority_toml(path, table)
    open(path, "w") do io
        TOML.print(io, table; sorted = true)
    end
    return path
end

function verify_fixture(path, root; expected = ("a.txt",))
    return MeasurementAuthority.verify_measurement_authority_manifest(
        path,
        root,
        expected;
        kind = "fixture",
        repository_root_authority = repeat("a", 40),
    )
end

@testset "D1 measurement authority persists exact sealed manifests" begin
    pipeline_paths = MeasurementAuthority.PIPELINE_PATHS
    classic_paths = MeasurementAuthority.CLASSIC_MODEL_PATHS
    @test length(pipeline_paths) == 16
    @test length(classic_paths) == 34
    @test bytes2hex(SHA.sha256(join(pipeline_paths, "\n"))) ==
          "f1a9933b38a877ad5d07f18eefd895962e0540a4c1a4d42edaf9b842206d4dfc"
    @test bytes2hex(SHA.sha256(join(classic_paths, "\n"))) ==
          "27a103677c8da58969075fca2db448cd876da47d6fe6dfb2c37a2ee1cdc0e1cb"
    @test all(
        path -> !isabspath(path) && !(".." in splitpath(path)),
        pipeline_paths,
    )

    mktempdir() do directory
        pipeline_path = joinpath(directory, "stage-d1-pipeline-manifest.toml")
        classic_path = joinpath(directory, "classic-model-source-manifest.toml")
        result = MeasurementAuthority.write_measurement_authority_manifests(
            pipeline_path,
            classic_path,
            @__DIR__,
            AUTHORITY_REPOSITORY_ROOT,
        )
        pipeline = TOML.parsefile(pipeline_path)
        classic = TOML.parsefile(classic_path)
        @test Set(keys(pipeline)) == Set((
            "schema_version",
            "kind",
            "status",
            "repository_root_authority",
            "file_count",
            "tree_sha256",
            "file",
        ))
        @test pipeline["schema_version"] == 1
        @test pipeline["kind"] ==
              "classic_stage_d1_evidence_pipeline_source_manifest"
        @test pipeline["status"] == "sealed"
        @test pipeline["repository_root_authority"] == AUTHORITY_GIT_COMMIT
        @test pipeline["file_count"] == 16
        @test getindex.(pipeline["file"], "relative_path") ==
              collect(pipeline_paths)
        @test all(
            record -> Set(keys(record)) ==
                      Set(("relative_path", "size", "sha256")),
            pipeline["file"],
        )
        @test occursin(r"^[0-9a-f]{64}$", pipeline["tree_sha256"])
        @test classic["kind"] == "classic_stage_d1_model_source_manifest"
        @test classic["file_count"] == 34
        @test getindex.(classic["file"], "relative_path") ==
              collect(classic_paths)
        @test result.pipeline.sha256 == authority_sha256(pipeline_path)
        @test result.classic_model.sha256 == authority_sha256(classic_path)
        @test_throws ArgumentError MeasurementAuthority.write_measurement_authority_manifests(
            pipeline_path,
            classic_path,
            @__DIR__,
            AUTHORITY_REPOSITORY_ROOT,
        )
    end
end

@testset "D1 measurement authority verifier rejects every manifest mutation" begin
    mktempdir() do directory
        root = joinpath(directory, "source")
        mkpath(root)
        source_path = joinpath(root, "a.txt")
        target_path = joinpath(root, "target.txt")
        write(source_path, "alpha\n")
        write(target_path, "alpha\n")
        record = Dict(
            "relative_path" => "a.txt",
            "size" => 6,
            "sha256" =>
                "b6a98d9ce9a2d9149288fa3df42d377c3e42737afdcdaf714e33c0a100b51060",
        )
        manifest = Dict{String, Any}(
            "schema_version" => 1,
            "kind" => "fixture",
            "status" => "sealed",
            "repository_root_authority" => repeat("a", 40),
            "file_count" => 1,
            "tree_sha256" =>
                "eab685e8d8bb3024e9a6f31dac09e9e326d5836bc80ff090d95b40c1c0f88b4b",
            "file" => [record],
        )
        manifest_path = write_authority_toml(
            joinpath(directory, "manifest.toml"),
            manifest,
        )
        verified = verify_fixture(manifest_path, root)
        @test verified.file_count == 1
        @test verified.tree_sha256 == manifest["tree_sha256"]

        function rejected(table, label; expected = ("a.txt",))
            path = write_authority_toml(
                joinpath(directory, "mutation-$label.toml"),
                table,
            )
            @test_throws ArgumentError verify_fixture(path, root; expected)
        end

        missing = deepcopy(manifest)
        missing["file"] = Any[]
        missing["file_count"] = 0
        rejected(missing, "missing")
        extra = deepcopy(manifest)
        push!(
            extra["file"],
            merge(record, Dict("relative_path" => "target.txt")),
        )
        extra["file_count"] = 2
        rejected(extra, "extra")
        duplicate = deepcopy(extra)
        duplicate["file"][2] = copy(record)
        rejected(duplicate, "duplicate"; expected = ("a.txt", "target.txt"))
        reordered = deepcopy(extra)
        reverse!(reordered["file"])
        rejected(reordered, "reordered"; expected = ("a.txt", "target.txt"))

        for (label, changed_path) in (
            ("wrong-path", "wrong.txt"),
            ("absolute", abspath(source_path)),
            ("parent", "../a.txt"),
            ("nonnormal", "dir/../a.txt"),
        )
            changed = deepcopy(manifest)
            changed["file"][1]["relative_path"] = changed_path
            rejected(changed, label)
        end
        for (label, key, value) in (
            ("size", "size", 7),
            ("sha", "sha256", repeat("b", 64)),
        )
            changed = deepcopy(manifest)
            changed["file"][1][key] = value
            rejected(changed, label)
        end
        for (label, key, value) in (
            ("count", "file_count", 2),
            ("tree", "tree_sha256", repeat("b", 64)),
            ("schema", "schema_version", 2),
            ("kind", "kind", "other"),
            ("status", "status", "draft"),
            ("commit", "repository_root_authority", repeat("b", 40)),
        )
            changed = deepcopy(manifest)
            changed[key] = value
            rejected(changed, label)
        end

        rm(source_path)
        @test_throws ArgumentError verify_fixture(manifest_path, root)
        mkdir(source_path)
        @test_throws ArgumentError verify_fixture(manifest_path, root)
        rm(source_path)
        touch(source_path)
        @test_throws ArgumentError verify_fixture(manifest_path, root)
        rm(source_path)
        symlink(target_path, source_path)
        @test_throws ArgumentError verify_fixture(manifest_path, root)
        rm(source_path)
        write(source_path, "changed\n")
        @test_throws ArgumentError verify_fixture(manifest_path, root)
    end
end

@testset "D1 measurement authorities bind all persisted identities" begin
    mktempdir() do directory
        pipeline_path = joinpath(directory, "stage-d1-pipeline-manifest.toml")
        classic_path = joinpath(directory, "classic-model-source-manifest.toml")
        manifests = MeasurementAuthority.write_measurement_authority_manifests(
            pipeline_path,
            classic_path,
            @__DIR__,
            AUTHORITY_REPOSITORY_ROOT,
        )
        bundle_root = joinpath(directory, "bundle")
        mkpath(bundle_root)
        write_authority_toml(
            joinpath(bundle_root, "manifest.toml"),
            Dict("provenance" => Dict("evidence_seal_sha256" => repeat("a", 64))),
        )
        schema_path = joinpath(directory, "schema.toml")
        publication_path = joinpath(directory, "publication.toml")
        write(schema_path, "x = 1\n")
        write(publication_path, "x = 1\n")
        authorities = MeasurementAuthority.measurement_authorities(
            @__DIR__,
            bundle_root,
            schema_path,
            publication_path,
            pipeline_path,
            classic_path,
        )
        @test authorities["pipeline_manifest_sha256"] == authority_sha256(pipeline_path)
        @test authorities["pipeline_tree_sha256"] == manifests.pipeline.tree_sha256
        @test authorities["pipeline_file_count"] == 16
        @test authorities["classic_model_manifest_sha256"] == authority_sha256(classic_path)
        @test authorities["classic_model_tree_sha256"] ==
              manifests.classic_model.tree_sha256
        @test authorities["classic_model_file_count"] == 34
        @test authorities["project_toml_sha256"] == authority_sha256(
            joinpath(AUTHORITY_REPOSITORY_ROOT, ".buildkite", "Project.toml"),
        )
        @test authorities["manifest_toml_sha256"] == authority_sha256(
            joinpath(AUTHORITY_REPOSITORY_ROOT, ".buildkite", "Manifest.toml"),
        )
    end
end
