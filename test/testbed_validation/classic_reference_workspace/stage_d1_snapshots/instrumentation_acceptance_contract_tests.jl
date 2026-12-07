using Test
import TOML

if !isdefined(Main, :GenerateStageD1FortranInstrumentation)
    include("generate_fortran_instrumentation.jl")
end
using .GenerateStageD1FortranInstrumentation

const ACCEPTANCE_DRIVER = "/gpfs01/work/yinonmb/classic-v2-reference/replaceable/extracted/issue-108-stage-c-instrumented-v1/CLASSIC/src/base/ctemDriver.F90"
const ACCEPTANCE_N_PROCESSES = "/gpfs01/work/yinonmb/classic-v2-reference/replaceable/extracted/issue-108-stage-c-instrumented-v1/CLASSIC/src/base/n_processes.f90"
const ACCEPTANCE_SOURCE_COMMIT = "7dd82c9a48a7c8beb6455a229888c90ba20d8eff"
const ACCEPTANCE_SCHEMA_SHA256 =
    "1c533173f3270bba0c5f21cb24a1fccd604a37e9fef9d2bce5ea7532b75b8539"
const ACCEPTANCE_DRIVER_SHA256 =
    "1d48aff0af32ae7ebda77d759ce07d7c8c5ac44d60eba2a7a206b8fd008a34ad"
const ACCEPTANCE_N_PROCESSES_SHA256 =
    "7e3bcbcabc05a88221c83e30d26dd0755046a56ab4d30a64c402799a6ab49922"
const ACCEPTANCE_STAGE_C_RECEIPT_SHA256 =
    "46e91fd10cff490287bb5ca4c428edf7727014cf0095c06f16890590eadaa037"

@testset "D1 capture remains inert with a stale nonempty directory" begin
    mktempdir() do directory
        output = joinpath(directory, "instrumentation")
        receipt = generate_fortran_instrumentation(
            ACCEPTANCE_DRIVER,
            ACCEPTANCE_N_PROCESSES,
            joinpath(@__DIR__, "schema.toml"),
            output;
            source_commit = ACCEPTANCE_SOURCE_COMMIT,
        )
        driver = added_patch_lines(
            read(joinpath(output, "ctemDriver-stage-d1.patch"), String),
        )
        nitrogen = added_patch_lines(
            read(joinpath(output, "n_processes-stage-d1.patch"), String),
        )

        @test occursin("sd1_directory, sd1_active", driver)
        @test occursin("integer, intent(in) :: sd1_capture_state", nitrogen)
        @test !occursin("if (len_trim(sd1_directory) > 0)", nitrogen)
        @test count("if (sd1_capture_state > 0)", nitrogen) == 6
        @test receipt["active_gating"] ==
              "all n_processes writes require explicit sd1_capture_state > 0"
        @test receipt["stale_directory_semantics"] ==
              "inactive sparse-following and post-max days perform zero writes"
    end
end

@testset "D1 classification and integer payloads fail closed" begin
    mktempdir() do directory
        output = joinpath(directory, "instrumentation")
        generate_fortran_instrumentation(
            ACCEPTANCE_DRIVER,
            ACCEPTANCE_N_PROCESSES,
            joinpath(@__DIR__, "schema.toml"),
            output;
            source_commit = ACCEPTANCE_SOURCE_COMMIT,
        )
        nitrogen = added_patch_lines(
            read(joinpath(output, "n_processes-stage-d1.patch"), String),
        )
        @test occursin(
            "reshape([1, 3, 6, 8, 11, 2, 5, 7, 10, 12], [5, 2])",
            nitrogen,
        )
        @test occursin("any(reindexPFTs /= sd1_reindex_codebook)", nitrogen)
        @test occursin("if (storage_size(value) /= 32)", nitrogen)
        @test count("if (storage_size(value) /= 32)", nitrogen) == 4
    end
end

@testset "D1 instrumentation rejects every provenance mismatch" begin
    schema = joinpath(@__DIR__, "schema.toml")
    mktempdir() do directory
        @test_throws ErrorException generate_fortran_instrumentation(
            ACCEPTANCE_DRIVER,
            ACCEPTANCE_N_PROCESSES,
            schema,
            joinpath(directory, "wrong-commit");
            source_commit = repeat("b", 40),
        )

        wrong_driver = joinpath(directory, "ctemDriver.F90")
        write(wrong_driver, read(ACCEPTANCE_DRIVER, String) * "\n")
        @test_throws ErrorException generate_fortran_instrumentation(
            wrong_driver,
            ACCEPTANCE_N_PROCESSES,
            schema,
            joinpath(directory, "wrong-driver");
            source_commit = ACCEPTANCE_SOURCE_COMMIT,
        )

        wrong_nitrogen = joinpath(directory, "n_processes.f90")
        write(wrong_nitrogen, read(ACCEPTANCE_N_PROCESSES, String) * "\n")
        @test_throws ErrorException generate_fortran_instrumentation(
            ACCEPTANCE_DRIVER,
            wrong_nitrogen,
            schema,
            joinpath(directory, "wrong-nitrogen");
            source_commit = ACCEPTANCE_SOURCE_COMMIT,
        )

        wrong_schema = joinpath(directory, "schema.toml")
        write(wrong_schema, read(schema, String) * "\n")
        @test_throws ErrorException generate_fortran_instrumentation(
            ACCEPTANCE_DRIVER,
            ACCEPTANCE_N_PROCESSES,
            wrong_schema,
            joinpath(directory, "wrong-schema");
            source_commit = ACCEPTANCE_SOURCE_COMMIT,
        )

        good = joinpath(directory, "good")
        receipt = generate_fortran_instrumentation(
            ACCEPTANCE_DRIVER,
            ACCEPTANCE_N_PROCESSES,
            schema,
            good;
            source_commit = ACCEPTANCE_SOURCE_COMMIT,
        )
        @test receipt["source_commit"] == ACCEPTANCE_SOURCE_COMMIT
        @test receipt["ordered_schema_sha256"] == ACCEPTANCE_SCHEMA_SHA256
        @test receipt["driver_source_sha256"] == ACCEPTANCE_DRIVER_SHA256
        @test receipt["n_processes_source_sha256"] == ACCEPTANCE_N_PROCESSES_SHA256
        @test receipt["stage_c_receipt_sha256"] == ACCEPTANCE_STAGE_C_RECEIPT_SHA256
    end
end
