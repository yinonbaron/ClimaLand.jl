using Test

if !isdefined(Main, :GenerateStageD1FortranInstrumentation)
    include("generate_fortran_instrumentation.jl")
end
using .GenerateStageD1FortranInstrumentation

const SCIENTIFIC_PINNED_STAGE_C_DRIVER = "/gpfs01/work/yinonmb/classic-v2-reference/replaceable/extracted/issue-108-stage-c-instrumented-v1/CLASSIC/src/base/ctemDriver.F90"
const SCIENTIFIC_PINNED_N_PROCESSES = "/gpfs01/work/yinonmb/classic-v2-reference/replaceable/extracted/issue-108-stage-c-instrumented-v1/CLASSIC/src/base/n_processes.f90"

@testset "D1 instrumentation validates literal codes and never reads absent moss output" begin
    mktempdir() do directory
        output = joinpath(directory, "instrumentation")
        generate_fortran_instrumentation(
            SCIENTIFIC_PINNED_STAGE_C_DRIVER,
            SCIENTIFIC_PINNED_N_PROCESSES,
            joinpath(@__DIR__, "schema.toml"),
            output;
            source_commit = "7dd82c9a48a7c8beb6455a229888c90ba20d8eff",
        )
        nitrogen = added_patch_lines(
            read(joinpath(output, "n_processes-stage-d1.patch"), String),
        )
        @test occursin("sd1_ctem_pft_kind_code = [(j, j=1,icc)]", nitrogen)
        @test occursin("ctempfts(j) /= sd1_ctem_pft_codebook(j)", nitrogen)
        @test occursin("classpfts(j) /= sd1_class_pft_codebook(j)", nitrogen)
        @test occursin("sd1_nlitrveg_moss = 0.0", nitrogen)
        @test occursin("if (any(mossPresent /= 'None'))", nitrogen)
        @test occursin("sd1_nlitrveg_moss = nlitrveg_moss", nitrogen)
        zero_position = first(findfirst("sd1_nlitrveg_moss = 0.0", nitrogen))
        read_position = first(findfirst("sd1_nlitrveg_moss = nlitrveg_moss", nitrogen))
        @test zero_position < read_position
        @test occursin(
            "'audit.nlitrveg_moss', sd1_nlitrveg_moss",
            nitrogen,
        )
    end
end
