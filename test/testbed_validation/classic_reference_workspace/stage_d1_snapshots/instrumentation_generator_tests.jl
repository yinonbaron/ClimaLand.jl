using Test
import SHA
import TOML

include("generate_fortran_instrumentation.jl")
using .GenerateStageD1FortranInstrumentation

const PINNED_STAGE_C_DRIVER = "/gpfs01/work/yinonmb/classic-v2-reference/replaceable/extracted/issue-108-stage-c-instrumented-v1/CLASSIC/src/base/ctemDriver.F90"
const PINNED_N_PROCESSES = "/gpfs01/work/yinonmb/classic-v2-reference/replaceable/extracted/issue-108-stage-c-instrumented-v1/CLASSIC/src/base/n_processes.f90"

@testset "Stage D1 instrumentation preserves Stage C and extends capture through nitrogen" begin
    mktempdir() do directory
        output_a = joinpath(directory, "a")
        output_b = joinpath(directory, "b")
        driver_before = read(PINNED_STAGE_C_DRIVER)
        nitrogen_before = read(PINNED_N_PROCESSES)
        receipt_a = generate_fortran_instrumentation(
            PINNED_STAGE_C_DRIVER,
            PINNED_N_PROCESSES,
            joinpath(@__DIR__, "schema.toml"),
            output_a;
            source_commit = "7dd82c9a48a7c8beb6455a229888c90ba20d8eff",
        )
        receipt_b = generate_fortran_instrumentation(
            PINNED_STAGE_C_DRIVER,
            PINNED_N_PROCESSES,
            joinpath(@__DIR__, "schema.toml"),
            output_b;
            source_commit = "7dd82c9a48a7c8beb6455a229888c90ba20d8eff",
        )

        @test read(PINNED_STAGE_C_DRIVER) == driver_before
        @test read(PINNED_N_PROCESSES) == nitrogen_before
        @test receipt_a["contract_version"] == "stage_d1_v1"
        @test receipt_a["field_count"] == 332
        @test receipt_a["driver_source_sha256"] ==
              bytes2hex(SHA.sha256(driver_before))
        @test receipt_a["n_processes_source_sha256"] ==
              bytes2hex(SHA.sha256(nitrogen_before))
        @test receipt_a["ordered_schema_sha256"] ==
              bytes2hex(SHA.sha256(read(joinpath(@__DIR__, "schema.toml"))))
        @test receipt_a["driver_patch_sha256"] ==
              receipt_b["driver_patch_sha256"]
        @test receipt_a["n_processes_patch_sha256"] ==
              receipt_b["n_processes_patch_sha256"]

        apply_root = joinpath(directory, "apply")
        mkpath(joinpath(apply_root, "src", "base"))
        driver_copy = joinpath(apply_root, "src", "base", "ctemDriver.F90")
        nitrogen_copy = joinpath(apply_root, "src", "base", "n_processes.f90")
        write(driver_copy, driver_before)
        write(nitrogen_copy, nitrogen_before)
        driver_patch_path = joinpath(output_a, "ctemDriver-stage-d1.patch")
        nitrogen_patch_path = joinpath(output_a, "n_processes-stage-d1.patch")
        run(Cmd(`git apply --whitespace=nowarn --check $driver_patch_path`; dir = apply_root))
        run(Cmd(`git apply --whitespace=nowarn --check $nitrogen_patch_path`; dir = apply_root))
        run(Cmd(`git apply --whitespace=nowarn $driver_patch_path`; dir = apply_root))
        run(Cmd(`git apply --whitespace=nowarn $nitrogen_patch_path`; dir = apply_root))
        schema_fields = TOML.parsefile(joinpath(@__DIR__, "schema.toml"))["field"]
        @test read(driver_copy, String) == instrument_driver(String(copy(driver_before)))
        @test read(nitrogen_copy, String) ==
              instrument_n_processes(String(copy(nitrogen_before)), schema_fields[102:end])

        driver_patch =
            read(joinpath(output_a, "ctemDriver-stage-d1.patch"), String)
        nitrogen_patch =
            read(joinpath(output_a, "n_processes-stage-d1.patch"), String)
        schema = TOML.parsefile(joinpath(@__DIR__, "schema.toml"))
        names = [field["name"] for field in schema["field"]]
        combined = driver_patch * nitrogen_patch
        @test all(name -> occursin("'$name'", combined), names)
        @test occursin("CLASSIC_STAGE_D1_CAPTURE_MODE", driver_patch)
        @test occursin("CLASSIC_STAGE_D1_CAPTURE_MAX_EVENTS", driver_patch)
        @test occursin("CLASSIC_STAGE_D1_SNAPSHOT_ROOT", driver_patch)
        @test !occursin("CLASSIC_STAGE_C_", added_patch_lines(driver_patch))

        added_driver = added_patch_lines(driver_patch)
        @test occursin("bsratesc_g", added_driver)
        @test occursin("bsratesc_peat", added_driver)
        @test occursin("bsratesc_moss", added_driver)
        @test !occursin("bsratesd1_g", added_driver)
        @test !occursin("bsratesd1_peat", added_driver)
        @test !occursin("bsratesd1_moss", added_driver)
        embedded_sc_tokens = unique(
            match.match for match in
            eachmatch(r"\\b[A-Za-z][A-Za-z0-9]*sc_[A-Za-z0-9_]*\\b", String(copy(driver_before)))
        )
        @test all(token -> occursin(token, added_driver), embedded_sc_tokens)
        n_call = only(findall("call n_processes", added_driver))
        commit = only(findall("call sd1_commit_daily_snapshot", added_driver))
        @test first(n_call) < first(commit)
        @test !occursin(
            "call sd1_commit_daily_snapshot",
            added_driver[1:(first(n_call) - 1)],
        )
        @test count("sd1_active = 0", added_driver) == 3
        @test occursin("integer, save :: sd1_active = 0", added_driver)
        @test count("\n    sd1_active = 0\n", added_driver) == 1
        @test count("\n        sd1_active = 0\n", added_driver) == 1
        @test count(
            "sd1_active = 0",
            added_driver[first(n_call):end],
        ) == 1

        added_nitrogen = added_patch_lines(nitrogen_patch)
        @test source_order(
            added_nitrogen,
            (
                "'pre.nlitr_nitrogen'",
                "'intermediate.after_nitrogen_initialization_nlitr_nitrogen'",
                "'intermediate.after_environmental_processes_soil_nitrogen'",
                "'intermediate.after_plant_exchange_plant_green_leaf_nitrogen'",
                "'intermediate.after_organic_transformations_nlitr_nitrogen'",
                "'post.nlitr_nitrogen'",
            ),
        )
        @test occursin(
            "character(*), intent(in) :: sd1_directory",
            added_nitrogen,
        )
        @test_throws ErrorException generate_fortran_instrumentation(
            PINNED_STAGE_C_DRIVER,
            PINNED_N_PROCESSES,
            joinpath(@__DIR__, "schema.toml"),
            output_a;
            source_commit = "7dd82c9a48a7c8beb6455a229888c90ba20d8eff",
        )
    end
end

@testset "Stage D1 instrumentation builds and links a separate executable" begin
    get(ENV, "CLASSIC_STAGE_D1_COMPILE_TEST", "false") == "true" ||
        return @test_skip "set CLASSIC_STAGE_D1_COMPILE_TEST=true for full build"
    source_root = get(ENV, "CLASSIC_STAGE_D1_SOURCE_ROOT", "")
    isempty(source_root) && error("CLASSIC_STAGE_D1_SOURCE_ROOT is required")
    mktempdir() do directory
        report = build_instrumented_executable(
            source_root,
            joinpath(@__DIR__, "schema.toml"),
            directory;
            source_commit = "7dd82c9a48a7c8beb6455a229888c90ba20d8eff",
        )
        @test report.status == "pass"
        @test report.toolchain_container_sha256 ==
              "dcb327e1702e56f2c08f597d402d03d67efd99b5e7264639d9ac33ca89446b3e"
        @test report.sealed_build_log_sha256 ==
              "31690588545c85403edbf8dccc0ac1cc5fd33e0d759d40d478a3fbbe2e19aa15"
        @test report.ordered_schema_sha256 ==
              "1c533173f3270bba0c5f21cb24a1fccd604a37e9fef9d2bce5ea7532b75b8539"
        @test report.source_commit ==
              "7dd82c9a48a7c8beb6455a229888c90ba20d8eff"
        @test report.build_mode == "serial"
        @test report.active_gating ==
              "all n_processes writes require explicit sd1_capture_state > 0"
        @test length(report.executable_sha256) == 64
        @test isfile(report.executable)
        @test report.executable != joinpath(source_root, "bin", "CLASSIC")
    end
end
