include("raw_evidence_validator.jl")
include("evidence_seal.jl")
using .StageD1EvidenceSeal

const REFERENCE_ROOT = "/gpfs01/work/yinonmb/classic-v2-reference/replaceable"
const BUILD_ROOT = joinpath(
    REFERENCE_ROOT,
    "builds",
    "issue-111-stage-d1-instrumented-v2",
)
const PRISTINE_BUILD_ROOT = joinpath(
    REFERENCE_ROOT,
    "builds",
    "issue-111-stage-d1-pristine-v2",
)
const PRISTINE_SOURCE_ROOT = joinpath(
    REFERENCE_ROOT,
    "extracted",
    "issue-111-stage-d1-pristine-v2",
    "CLASSIC",
)
const INSTRUMENTED_SOURCE_ROOT = joinpath(
    REFERENCE_ROOT,
    "extracted",
    "issue-111-stage-d1-instrumented-v2",
    "CLASSIC",
)
const PRISTINE_RUN_ROOT = joinpath(
    REFERENCE_ROOT,
    "runs",
    "issue-111-stage-d1-de-hai-pristine-v2",
)
const INSTRUMENTED_RUN_ROOT = joinpath(
    REFERENCE_ROOT,
    "runs",
    "issue-111-stage-d1-de-hai-instrumented-v2",
)

receipt = record_d1_evidence_receipt(
    joinpath(BUILD_ROOT, "evidence-seal.toml");
    capture_root = joinpath(INSTRUMENTED_RUN_ROOT, "stage_d1_snapshots"),
    schema_path = joinpath(@__DIR__, "schema.toml"),
    instrumentation_receipt_path =
        joinpath(BUILD_ROOT, "instrumentation", "receipt.toml"),
    driver_patch_path = joinpath(
        BUILD_ROOT,
        "instrumentation",
        "ctemDriver-stage-d1.patch",
    ),
    n_processes_patch_path = joinpath(
        BUILD_ROOT,
        "instrumentation",
        "n_processes-stage-d1.patch",
    ),
    correction_patch_path =
        joinpath(@__DIR__, "d1_disabled_forcing_initialization.patch"),
    pristine_source_path = joinpath(
        PRISTINE_SOURCE_ROOT,
        "src",
        "base",
        "ctemStateVars.f90",
    ),
    instrumented_source_path = joinpath(
        INSTRUMENTED_SOURCE_ROOT,
        "src",
        "base",
        "ctemStateVars.f90",
    ),
    raw_validator_path = joinpath(@__DIR__, "raw_evidence_validator.jl"),
    comparator_path =
        joinpath(@__DIR__, "..", "de_hai", "compare_de_hai_output.jl"),
    raw_validation_report_path =
        joinpath(BUILD_ROOT, "raw-evidence-validation.log"),
    nonperturbation_report_path =
        joinpath(BUILD_ROOT, "nonperturbation-report.log"),
    pristine_root = PRISTINE_RUN_ROOT,
    instrumented_root = INSTRUMENTED_RUN_ROOT,
    pristine_executable =
        joinpath(PRISTINE_SOURCE_ROOT, "bin", "CLASSIC_serial"),
    instrumented_executable =
        joinpath(INSTRUMENTED_SOURCE_ROOT, "bin", "CLASSIC_serial"),
    pristine_make_clean_log_path =
        joinpath(PRISTINE_BUILD_ROOT, "make-clean.log"),
    pristine_make_log_path = joinpath(PRISTINE_BUILD_ROOT, "make.log"),
    instrumented_make_clean_log_path = joinpath(BUILD_ROOT, "make-clean.log"),
    instrumented_make_log_path = joinpath(BUILD_ROOT, "make.log"),
    container_image_path = joinpath(
        INSTRUMENTED_SOURCE_ROOT,
        "tools",
        "apptainerContainerRecipe",
        "CLASSIC_container.sif",
    ),
    expected_events = 366,
    expected_fields = 332,
    expected_outputs = 91,
    source_commit = "7dd82c9a48a7c8beb6455a229888c90ba20d8eff",
)

println(
    (
        status = receipt["status"],
        events = receipt["event_count"],
        fields = receipt["field_count"],
        capture_files = receipt["capture_file_count"],
        outputs = receipt["pristine"]["output_file_count"],
    ),
)
