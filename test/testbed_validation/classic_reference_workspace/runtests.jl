include("workspace_tests.jl")
include("all_sites/campaign_tests.jl")
include("all_sites/campaign_cli_tests.jl")
run(`bash $(joinpath(@__DIR__, "all_sites", "runner_tests.sh"))`)
include("all_sites/policy_inventory_tests.jl")
include("all_sites/extraction_tests.jl")
include("all_sites/extraction_runner_tests.jl")
include("all_sites/fresh_control_binding_tests.jl")
include("all_sites/resume_tests.jl")
include("all_sites/stop_on_failure_tests.jl")
include("all_sites/failure_receipt_tests.jl")
include("all_sites/extraction_archive_safety_tests.jl")
include("all_sites/extraction_evidence_pack_tests.jl")
include("all_sites/extraction_summary_safety_tests.jl")
include("all_sites/extraction_path_safety_tests.jl")
include("all_sites/inactive_stage_b_tests.jl")
include("all_sites/real_capture_tests.jl")
include("all_sites/site_execution_tests.jl")
include("all_sites/run_real_campaign_tests.jl")
include("stage_b_snapshots/runtests.jl")
include("stage_c_snapshots/runtests.jl")
include("stage_c_trajectory_bundle/runtests.jl")
isdefined(Main, :StageD1RawEvidenceValidator) ||
    Base.include(
        Main,
        joinpath(@__DIR__, "stage_d1_snapshots", "raw_evidence_validator.jl"),
    )
module StageD1SnapshotTests
using Main.StageD1RawEvidenceValidator
include("stage_d1_snapshots/runtests.jl")
end
module StageD1TrajectoryBundleTests
include("stage_d1_trajectory_bundle/runtests.jl")
end
include("stage_c_all_sites/runtests.jl")
include("trajectory_bundle/runtests.jl")
include("process_stress_matrix/runtests.jl")
include("all_site_parity/runtests.jl")
