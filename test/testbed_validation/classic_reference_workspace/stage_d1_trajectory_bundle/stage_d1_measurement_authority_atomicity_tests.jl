using Test

include("stage_d1_measurement_authority.jl")

const AtomicAuthority = Main.ClassicStageD1MeasurementAuthority
const ATOMIC_REPOSITORY_ROOT =
    normpath(joinpath(@__DIR__, "..", "..", "..", ".."))

@testset "D1 authority inventories cover physical and transitive sources" begin
    source_root = joinpath(
        ATOMIC_REPOSITORY_ROOT,
        "src",
        "standalone",
        "Soil",
        "Biogeochemistry",
    )
    physical = sort!(map(
        path -> replace(relpath(path, ATOMIC_REPOSITORY_ROOT), '\\' => '/'),
        filter(
            path -> startswith(basename(path), "classic") &&
                    endswith(path, ".jl") &&
                    isfile(path) &&
                    !islink(path),
            readdir(source_root; join = true),
        ),
    ))
    @test physical == collect(AtomicAuthority.CLASSIC_MODEL_PATHS)
    reference_root =
        "test/testbed_validation/classic_reference_workspace/"
    @test reference_root *
          "trajectory_bundle/trajectory_bundle.jl" in
          AtomicAuthority.PIPELINE_PATHS
    @test reference_root *
          "stage_d1_snapshots/raw_evidence_validator.jl" in
          AtomicAuthority.PIPELINE_PATHS
    @test reference_root *
          "stage_d1_snapshots/evidence_seal.jl" in
          AtomicAuthority.PIPELINE_PATHS
    @test reference_root *
          "stage_c_trajectory_bundle/stage_c_callback_adapter.jl" in
          AtomicAuthority.PIPELINE_PATHS
end

@testset "D1 authority pair publication is recoverably atomic" begin
    mktempdir() do directory
        pipeline_path = joinpath(directory, "pipeline.toml")
        blocker = joinpath(directory, "not-a-directory")
        write(blocker, "blocked\n")
        blocked_classic_path = joinpath(blocker, "classic.toml")
        @test_throws Exception AtomicAuthority.write_measurement_authority_manifests(
            pipeline_path,
            blocked_classic_path,
            @__DIR__,
            ATOMIC_REPOSITORY_ROOT,
        )
        @test !ispath(pipeline_path)
        classic_path = joinpath(directory, "classic.toml")
        result = AtomicAuthority.write_measurement_authority_manifests(
            pipeline_path,
            classic_path,
            @__DIR__,
            ATOMIC_REPOSITORY_ROOT,
        )
        @test isfile(result.pipeline.path)
        @test isfile(result.classic_model.path)
    end
end
