using Test
import TOML

if !isdefined(Main, :StageD1RawEvidenceValidator)
    include("raw_evidence_validator.jl")
end
include("evidence_seal.jl")
using .StageD1EvidenceSeal

const SEAL_ZERO_FIELDS = (
    "forcing.fertilizer_nitrogen",
    "forcing.deposition_nitrogen",
    "audit.appl_fert",
    "audit.ndep_nh4",
    "audit.ndep_no3",
)

function seal_test_schema(path)
    fields = [
        Dict(
            "name" => "forcing.day_of_year",
            "dtype" => "int32",
            "shape" => [1],
        ),
        [
            Dict("name" => name, "dtype" => "float64", "shape" => [1]) for
            name in SEAL_ZERO_FIELDS
        ]...,
        Dict(
            "name" => "audit.unconstrained",
            "dtype" => "float64",
            "shape" => [1],
        ),
    ]
    open(path, "w") do io
        TOML.print(
            io,
            Dict("contract_version" => "stage_d1_v1", "field" => fields),
        )
    end
    return fields
end

function seal_test_capture(root, fields; events = 2)
    daily = joinpath(root, "daily")
    mkpath(daily)
    ledger =
        String["schema_version=1 capture_mode=all_daily max_events=$events"]
    for event_index in 1:events
        relative = "daily/event_$(lpad(event_index, 8, '0')).raw"
        event = joinpath(root, relative)
        mkdir(event)
        for field in fields
            name = field["name"]
            values =
                name == "forcing.day_of_year" ? Int32[event_index] :
                name in SEAL_ZERO_FIELDS ? [0.0] : [Float64(event_index)]
            write(joinpath(event, name * ".bin"), values)
            write(joinpath(event, name * ".shape"), "1\n")
        end
        push!(ledger, "$event_index $event_index $relative")
    end
    push!(ledger, "capture_complete events=$events max_events=$events")
    write(joinpath(daily, "event_ledger.raw"), join(ledger, "\n") * "\n")
    return root
end

write_test_file(root, name, content = name) = begin
    path = joinpath(root, name)
    mkpath(dirname(path))
    write(path, content)
    path
end

function seal_test_inputs(root)
    schema = joinpath(root, "schema.toml")
    fields = seal_test_schema(schema)
    capture = seal_test_capture(joinpath(root, "capture"), fields)
    driver_patch = write_test_file(root, "driver.patch")
    n_processes_patch = write_test_file(root, "n_processes.patch")
    instrumentation = joinpath(root, "instrumentation.toml")
    open(instrumentation, "w") do io
        TOML.print(
            io,
            Dict(
                "contract_version" => "stage_d1_v1",
                "field_count" => length(fields),
                "source_commit" => repeat("a", 40),
                "driver_patch_sha256" =>
                    StageD1EvidenceSeal.sha256sum(driver_patch),
                "n_processes_patch_sha256" =>
                    StageD1EvidenceSeal.sha256sum(n_processes_patch),
            ),
        )
    end
    validation = write_test_file(root, "raw-validation.log", "pass\n")
    comparison = write_test_file(
        root,
        "nonperturbation.log",
        "NetCDF inventory: reference=2 candidate=2 modeled_reference=2 modeled_candidate=2 compared=2\na.nc: PASS variable=a\nb.nc: PASS variable=b\n",
    )
    correction_patch = write_test_file(root, "correction.patch")
    raw_validator = write_test_file(root, "raw-validator.jl")
    comparator = write_test_file(root, "comparator.jl")
    pristine_source =
        write_test_file(root, "pristine-ctemStateVars.f90", "corrected")
    instrumented_source =
        write_test_file(root, "instrumented-ctemStateVars.f90", "corrected")
    pristine = joinpath(root, "pristine")
    instrumented = joinpath(root, "instrumented")
    for run in (pristine, instrumented)
        outputs = joinpath(run, "outputFiles", "DE-Hai", "netCDF")
        mkpath(outputs)
        write(joinpath(outputs, "a.nc"), "a")
        write(joinpath(outputs, "b.nc"), "b")
        write_test_file(run, "run.log", "complete\n")
        write_test_file(run, joinpath("DE-Hai", "DE-Hai_init.nc"), "initial")
        write_test_file(
            run,
            joinpath("DE-Hai", "job_options_file.txt"),
            "options",
        )
        write_test_file(run, "model_params.nml", "parameters")
        write_test_file(run, joinpath("DE-Hai", "rsfile.nc"), "restart")
    end
    return (;
        capture_root = capture,
        schema_path = schema,
        instrumentation_receipt_path = instrumentation,
        driver_patch_path = driver_patch,
        n_processes_patch_path = n_processes_patch,
        correction_patch_path = correction_patch,
        pristine_source_path = pristine_source,
        instrumented_source_path = instrumented_source,
        raw_validator_path = raw_validator,
        comparator_path = comparator,
        raw_validation_report_path = validation,
        nonperturbation_report_path = comparison,
        pristine_root = pristine,
        instrumented_root = instrumented,
        pristine_executable = write_test_file(root, "pristine.exe"),
        instrumented_executable = write_test_file(root, "instrumented.exe"),
        pristine_make_clean_log_path = write_test_file(
            root,
            "pristine-make-clean.log",
        ),
        pristine_make_log_path = write_test_file(root, "pristine-make.log"),
        instrumented_make_clean_log_path = write_test_file(
            root,
            "instrumented-make-clean.log",
        ),
        instrumented_make_log_path = write_test_file(
            root,
            "instrumented-make.log",
        ),
        container_authority_path = write_test_file(
            root,
            "container-authority.toml",
        ),
        expected_events = 2,
        expected_fields = length(fields),
        expected_outputs = 2,
        source_commit = repeat("a", 40),
    )
end

@testset "Stage D1 evidence seal binds complete accepted evidence" begin
    mktempdir() do directory
        inputs = seal_test_inputs(directory)
        destination = joinpath(directory, "evidence-seal.toml")
        receipt = record_d1_evidence_receipt(destination; inputs...)
        @test receipt["kind"] == "classic_stage_d1_raw_evidence_seal"
        @test receipt["status"] == "sealed"
        @test receipt["capture_file_count"] ==
              2 * 2 * inputs.expected_fields + 1
        @test receipt["pristine"]["output_inventory"] == ["a.nc", "b.nc"]
        @test receipt["pristine"]["output_tree_sha256"] ==
              receipt["instrumented"]["output_tree_sha256"]
        @test receipt["implementation"]["corrected_ctem_state_vars"]["sha256"] ==
              StageD1EvidenceSeal.sha256sum(inputs.pristine_source_path)
        @test receipt["container"]["kind"] == "checked_authority"
        @test verify_d1_evidence_receipt(destination).ok
        @test_throws ErrorException record_d1_evidence_receipt(
            destination;
            inputs...,
        )

        early = joinpath(
            inputs.capture_root,
            "daily",
            "event_00000001.raw",
            "audit.unconstrained.bin",
        )
        write(early, [99.0])
        @test "capture tree hash differs" in
              verify_d1_evidence_receipt(destination).issues
    end
end

@testset "Stage D1 evidence seal fails closed on authority drift" begin
    mutations = (
        (:instrumentation_receipt_path, "instrumentation receipt hash differs"),
        (:correction_patch_path, "correction patch hash differs"),
        (:raw_validator_path, "raw validator hash differs"),
        (:comparator_path, "comparator hash differs"),
        (
            :pristine_source_path,
            "corrected ctemStateVars source pristine hash differs",
        ),
        (:pristine_make_log_path, "pristine make log hash differs"),
        (
            :instrumented_make_clean_log_path,
            "instrumented make-clean log hash differs",
        ),
        (:pristine_executable, "pristine executable hash differs"),
    )
    for (field, expected_issue) in mutations
        mktempdir() do directory
            inputs = seal_test_inputs(directory)
            destination = joinpath(directory, "evidence-seal.toml")
            record_d1_evidence_receipt(destination; inputs...)
            write(getproperty(inputs, field), "changed")
            @test expected_issue in
                  verify_d1_evidence_receipt(destination).issues
        end
    end
end

@testset "Stage D1 evidence seal rejects inventory and comparator drift" begin
    mktempdir() do directory
        inputs = seal_test_inputs(directory)
        write(
            joinpath(
                inputs.instrumented_root,
                "outputFiles",
                "DE-Hai",
                "netCDF",
                "extra.nc",
            ),
            "extra",
        )
        @test_throws ErrorException record_d1_evidence_receipt(
            joinpath(directory, "evidence-seal.toml");
            inputs...,
        )
    end
    mktempdir() do directory
        inputs = seal_test_inputs(directory)
        write(inputs.nonperturbation_report_path, "a.nc: FAIL variable=a\n")
        @test_throws ErrorException record_d1_evidence_receipt(
            joinpath(directory, "evidence-seal.toml");
            inputs...,
        )
    end
end
