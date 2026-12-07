#!/usr/bin/env julia

import SHA
import TOML

const D1_DIRECTORY = @__DIR__

include(joinpath(D1_DIRECTORY, "trajectory_bundle_validator.jl"))
include(joinpath(D1_DIRECTORY, "trajectory_publication_receipt.jl"))
include(joinpath(D1_DIRECTORY, "stage_d1_free_replay.jl"))
include(joinpath(D1_DIRECTORY, "stage_d1_measurement_authority.jl"))

const Validator = Main.ClassicStageD1TrajectoryBundleValidator
const Publication = Main.ClassicStageD1TrajectoryPublicationReceipt
const Replay = Main.ClassicStageD1FreeReplay
const Acceptance = Main.ClassicStageD1ReplayAcceptance
const Authority = Main.ClassicStageD1MeasurementAuthority

sha256sum(path) = bytes2hex(open(SHA.sha256, path))

function measurement_evidence_seal(table, label)
    table isa AbstractDict ||
        throw(ArgumentError("D1 $label table is missing"))
    value = get(table, "evidence_seal_sha256", nothing)
    value isa AbstractString && occursin(r"^[0-9a-f]{64}$", value) ||
        throw(ArgumentError("D1 $label evidence seal is invalid"))
    return String(value)
end

function validate_measurement_seal_concordance(manifest, publication)
    provenance = get(manifest, "provenance", nothing)
    manifest_seal = measurement_evidence_seal(
        provenance,
        "manifest provenance",
    )
    publication_seal = measurement_evidence_seal(
        publication,
        "publication",
    )
    manifest_seal == publication_seal ||
        throw(ArgumentError("D1 publication evidence seal differs"))
    return nothing
end

function validate_measurement_scope(manifest, publication)
    oracle_kind = get(manifest, "oracle_kind", nothing)
    oracle_kind == "fresh_local_fortran" ||
        throw(ArgumentError("D1 measurement oracle kind differs"))
    parity = get(manifest, "published_output_parity_claimed", nothing)
    parity === false ||
        throw(ArgumentError("D1 measurement parity claim differs"))
    site = get(publication, "site", nothing)
    year = get(publication, "year", nothing)
    event_count = get(publication, "event_count", nothing)
    site == "DE-Hai" && year == 2000 && event_count == 366 || throw(
        ArgumentError("D1 measurement site/year/event scope differs"),
    )
    return (;
        oracle_kind = String(oracle_kind),
        published_output_parity_claimed = parity,
        site = String(site),
        year = Int(year),
        event_count = Int(event_count),
    )
end

function validate_measurement_inputs(
    bundle_root,
    schema_path,
    publication_receipt_path,
)
    validation = Validator.validate_stage_d1_trajectory_bundle(
        bundle_root,
        schema_path;
        expected_events = 366,
    )
    validation.ok || throw(
        ArgumentError(
            "D1 bundle validation failed: $(join(validation.issues, "; "))",
        ),
    )
    publication = Publication.verify_publication_receipt(
        publication_receipt_path,
    )
    publication.ok || throw(
        ArgumentError(
            "D1 publication receipt failed: " *
            join(publication.issues, "; "),
        ),
    )
    receipt = publication.receipt
    manifest_path = joinpath(bundle_root, "manifest.toml")
    manifest = TOML.parsefile(manifest_path)
    validate_measurement_seal_concordance(manifest, receipt)
    scope = validate_measurement_scope(manifest, receipt)
    schema_sha = sha256sum(schema_path)
    manifest_sha = sha256sum(manifest_path)
    get(receipt, "manifest_sha256", nothing) == manifest_sha ||
        throw(ArgumentError("D1 publication manifest hash differs"))
    get(receipt, "schema_sha256", nothing) == schema_sha ||
        throw(ArgumentError("D1 publication schema hash differs"))
    get(receipt, "event_count", nothing) == 366 ||
        throw(ArgumentError("D1 publication event count differs"))
    get(receipt, "site", nothing) == "DE-Hai" ||
        throw(ArgumentError("D1 publication site differs"))
    get(receipt, "year", nothing) == 2000 ||
        throw(ArgumentError("D1 publication year differs"))
    return merge((;
        manifest_sha,
        schema_sha,
        publication_sha = sha256sum(publication_receipt_path),
        bundle_tree_sha = publication.receipt["bundle"]["sha256"],
        evidence_seal_sha = publication.receipt["evidence_seal_sha256"],
    ), scope)
end

function run_stage_d1_measurement(
    output,
    bundle_root,
    schema_path,
    publication_receipt_path,
    pipeline_manifest_path,
    classic_manifest_path,
)
    ispath(output) &&
        throw(ArgumentError("D1 measurement output already exists"))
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
    report = Replay.stage_d1_free_replay(
        bundle_root,
        schema_path;
        expected_events = 366,
    )
    after = validate_measurement_inputs(
        bundle_root,
        schema_path,
        publication_receipt_path,
    )
    before == after ||
        throw(ArgumentError("D1 evidence identities changed during replay"))
    post_authorities = Authority.measurement_authorities(
        D1_DIRECTORY,
        bundle_root,
        schema_path,
        publication_receipt_path,
        pipeline_manifest_path,
        classic_manifest_path,
    )
    authorities == post_authorities ||
        throw(ArgumentError("D1 implementation authorities changed during replay"))
    return Acceptance.write_measurement_receipt(
        output,
        report,
        authorities;
        site = "DE-Hai",
        year = 2000,
    )
end

function measurement_main(args)
    length(args) == 6 || error(
        "usage: run_stage_d1_measurement.jl OUTPUT BUNDLE_ROOT SCHEMA " *
        "PUBLICATION_RECEIPT PIPELINE_MANIFEST CLASSIC_MODEL_MANIFEST",
    )
    run_stage_d1_measurement(args...)
end

abspath(PROGRAM_FILE) == (@__FILE__) && measurement_main(ARGS)
