import SHA
import TOML

include("trajectory_generator.jl")
include("trajectory_bundle_validator.jl")
include("trajectory_publication_receipt.jl")
using .ClassicStageD1TrajectoryGenerator
using .ClassicStageD1TrajectoryBundleValidator
using .ClassicStageD1TrajectoryPublicationReceipt

const D1_REFERENCE_ROOT =
    "/gpfs01/work/yinonmb/classic-v2-reference/replaceable"
const D1_BUILD_ROOT = joinpath(
    D1_REFERENCE_ROOT,
    "builds",
    "issue-111-stage-d1-instrumented-v2",
)
const D1_RUN_ROOT = joinpath(
    D1_REFERENCE_ROOT,
    "runs",
    "issue-111-stage-d1-de-hai-instrumented-v2",
)
const D1_CAPTURE_ROOT = joinpath(D1_RUN_ROOT, "stage_d1_snapshots")
const D1_EVIDENCE_SEAL = joinpath(D1_BUILD_ROOT, "evidence-seal.toml")
const D1_EVIDENCE_SEAL_SHA256 =
    "f4609a100cd6f73f14127d4f714b15e7c3bab05290bc718ebc44d0929b5a18a8"

sha256sum(path) = bytes2hex(open(SHA.sha256, path))

length(ARGS) == 2 || error(
    "usage: generate_accepted.jl OUTPUT_ROOT PUBLICATION_RECEIPT",
)
output_root, publication_receipt = ARGS
ispath(publication_receipt) && error("D1 publication receipt already exists")
sha256sum(D1_EVIDENCE_SEAL) == D1_EVIDENCE_SEAL_SHA256 ||
    error("accepted Stage D1 evidence seal hash differs")
seal = TOML.parsefile(D1_EVIDENCE_SEAL)
get(seal, "site", nothing) == "DE-Hai" || error("accepted D1 site differs")
get(seal, "year", nothing) == 2000 || error("accepted D1 year differs")
get(seal, "event_count", nothing) == 366 ||
    error("accepted D1 event count differs")
get(seal, "status", nothing) == "sealed" ||
    error("accepted D1 evidence is not sealed")
schema_path = joinpath(@__DIR__, "schema.toml")

generate_stage_d1_trajectory_bundle(
    output_root,
    D1_CAPTURE_ROOT,
    schema_path,
    joinpath(@__DIR__, "..", "stage_d1_snapshots", "schema.toml"),
    D1_EVIDENCE_SEAL,
)
report = validate_stage_d1_trajectory_bundle(
    output_root,
    schema_path;
    expected_events = 366,
)
report.ok || error(
    "moved D1 bundle failed independent validation: $(join(report.issues, "; "))",
)
record_publication_receipt(
    publication_receipt,
    output_root,
    schema_path,
    D1_EVIDENCE_SEAL,
    report,
)
verification = verify_publication_receipt(publication_receipt)
verification.ok || error(
    "D1 publication receipt verification failed: $(join(verification.issues, "; "))",
)

