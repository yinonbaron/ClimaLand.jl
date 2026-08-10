#!/usr/bin/env julia

import SHA
import TOML

const STAGE_C_TRAJECTORY_DIRECTORY = @__DIR__
const TRAJECTORY_BUNDLE_DIRECTORY =
    joinpath(STAGE_C_TRAJECTORY_DIRECTORY, "..", "trajectory_bundle")

if !isdefined(Main, :ClassicTrajectoryBundle)
    include(joinpath(TRAJECTORY_BUNDLE_DIRECTORY, "trajectory_bundle.jl"))
end
if !isdefined(Main, :ClassicStageCCallbackAdapter)
    include(
        joinpath(STAGE_C_TRAJECTORY_DIRECTORY, "stage_c_callback_adapter.jl"),
    )
end
if !isdefined(Main, :ClassicStageCFreeReplay)
    include(joinpath(STAGE_C_TRAJECTORY_DIRECTORY, "stage_c_free_replay.jl"))
end
if !isdefined(Main, :ClassicStageCToleranceContract)
    include(
        joinpath(STAGE_C_TRAJECTORY_DIRECTORY, "stage_c_tolerance_contract.jl"),
    )
end

stage_c_acceptance_sha(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

function stage_c_acceptance_site(manifest)
    trajectory = get(manifest, "trajectory", nothing)
    trajectory isa AbstractDict ||
        throw(ArgumentError("Stage C bundle trajectory metadata is missing"))
    site = get(trajectory, "site", nothing)
    site isa AbstractString && !isempty(site) ||
        throw(ArgumentError("Stage C bundle site is missing"))
    return site
end

function run_stage_c_acceptance(
    bundle_root,
    schema_path,
    tolerance_path,
    evidence_root,
    output_path;
    site,
)
    manifest_path = joinpath(bundle_root, "manifest.toml")
    isfile(manifest_path) && !islink(manifest_path) ||
        throw(ArgumentError("Stage C bundle manifest is missing"))
    manifest = TOML.parsefile(manifest_path)
    stage_c_acceptance_site(manifest) == site ||
        throw(ArgumentError("Stage C bundle site differs"))
    tolerances =
        Main.ClassicStageCToleranceContract.load_stage_c_tolerance_contract(
            tolerance_path,
            schema_path;
            evidence_root,
        )
    calibration = only(
        receipt for
        receipt in tolerances.measurement_receipts if receipt.site == site
    )
    manifest_sha = stage_c_acceptance_sha(manifest_path)
    manifest_sha == calibration.bundle_manifest_sha256 ||
        throw(ArgumentError("Stage C bundle manifest SHA-256 differs"))
    replay = Main.ClassicTrajectoryBundle.open_replay(bundle_root, schema_path)
    length(replay.steps) == calibration.step_count ||
        throw(ArgumentError("Stage C replay season length differs"))
    transition =
        Main.ClassicStageCCallbackAdapter.stage_c_callback_transition(replay)
    report =
        Main.ClassicStageCFreeReplay.stage_c_free_replay(replay, transition)
    evaluation = Main.ClassicStageCToleranceContract.evaluate_stage_c_replay(
        report,
        tolerances,
    )
    Main.ClassicStageCFreeReplay.write_stage_c_replay_receipt(
        output_path,
        report,
        manifest_sha,
        stage_c_acceptance_sha(schema_path);
        site,
        evaluation,
        tolerances,
    )
    evaluation.ok || error("Stage C acceptance failed for $site")
    return (; report, evaluation, output_path)
end

function stage_c_acceptance_main(args)
    length(args) == 6 || error(
        "usage: run_stage_c_acceptance.jl BUNDLE SCHEMA TOLERANCE EVIDENCE_ROOT OUTPUT SITE",
    )
    run_stage_c_acceptance(
        args[1],
        args[2],
        args[3],
        args[4],
        args[5];
        site = args[6],
    )
end

abspath(PROGRAM_FILE) == (@__FILE__) && stage_c_acceptance_main(ARGS)
