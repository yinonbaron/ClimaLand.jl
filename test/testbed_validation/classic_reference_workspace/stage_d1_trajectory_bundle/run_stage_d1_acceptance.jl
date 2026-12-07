#!/usr/bin/env julia

include(joinpath(@__DIR__, "run_stage_d1_measurement.jl"))
include(joinpath(@__DIR__, "stage_d1_tolerance_contract_v2.jl"))
include(joinpath(@__DIR__, "stage_d1_acceptance_receipt.jl"))

const Tolerance = Main.ClassicStageD1ToleranceContractV2
const FinalReceipt = Main.ClassicStageD1AcceptanceReceipt

function validate_acceptance_bindings(authorities, tolerances)
    authorities == tolerances.authority || throw(
        ArgumentError("D1 acceptance authority differs from measurement"),
    )
    return nothing
end

function validate_acceptance_postflight(
    before,
    after,
    authorities,
    post_authorities,
)
    before == after ||
        throw(ArgumentError("D1 evidence identities changed during acceptance"))
    authorities == post_authorities || throw(
        ArgumentError("D1 implementation authorities changed during acceptance"),
    )
    return nothing
end

function run_stage_d1_acceptance(
    output,
    bundle_root,
    schema_path,
    publication_receipt_path,
    pipeline_manifest_path,
    classic_manifest_path,
    tolerance_path,
    evidence_root,
)
    ispath(output) &&
        throw(ArgumentError("D1 acceptance output already exists"))
    before = validate_measurement_inputs(
        bundle_root,
        schema_path,
        publication_receipt_path,
    )
    authorities = Authority.measurement_authorities(
        D1_DIRECTORY,
        bundle_root,
        schema_path,
        publication_receipt_path,
        pipeline_manifest_path,
        classic_manifest_path,
    )
    tolerances = Tolerance.load_stage_d1_tolerance_contract(
        tolerance_path,
        schema_path;
        evidence_root,
    )
    validate_acceptance_bindings(authorities, tolerances)
    report = Replay.stage_d1_free_replay(
        bundle_root,
        schema_path;
        expected_events = 366,
    )
    evaluation = Tolerance.evaluate_stage_d1_replay(report, tolerances)
    evaluation.ok ||
        throw(ArgumentError("D1 replay exceeds the tolerance contract"))
    after = validate_measurement_inputs(
        bundle_root,
        schema_path,
        publication_receipt_path,
    )
    post_authorities = Authority.measurement_authorities(
        D1_DIRECTORY,
        bundle_root,
        schema_path,
        publication_receipt_path,
        pipeline_manifest_path,
        classic_manifest_path,
    )
    validate_acceptance_postflight(
        before,
        after,
        authorities,
        post_authorities,
    )
    written = FinalReceipt.write_stage_d1_acceptance_receipt(
        output,
        report,
        evaluation,
        tolerances,
        authorities,
        before,
    )
    FinalReceipt.verify_stage_d1_acceptance_receipt(
        written,
        tolerances,
        authorities,
        before,
    )
    return written
end

function acceptance_main(args)
    length(args) == 8 || error(
        "usage: run_stage_d1_acceptance.jl OUTPUT BUNDLE_ROOT SCHEMA " *
        "PUBLICATION_RECEIPT PIPELINE_MANIFEST CLASSIC_MODEL_MANIFEST " *
        "TOLERANCE_CONTRACT EVIDENCE_ROOT",
    )
    run_stage_d1_acceptance(args...)
end

abspath(PROGRAM_FILE) == (@__FILE__) && acceptance_main(ARGS)
