module ClassicStageCArchiveConsumer

import SHA
import TOML
import Tar

const StageCCapture = Main.ClassicStageCRealSiteCapture
const Bundle = Main.ClassicTrajectoryBundle
const Adapter = Main.ClassicStageCCallbackAdapter
const Replay = Main.ClassicStageCFreeReplay
const Contract = Main.ClassicStageCToleranceContract

export consume_stage_c_archive, validate_stage_c_archive_headers

sha256_file(path) = bytes2hex(open(SHA.sha256, path))

function safe_member_path(path)
    return !isabspath(path) &&
           all(component -> component ∉ ("", ".", ".."), splitpath(path))
end

function allowed_stage_c_file(path)
    path in ("manifest.toml", "capture_receipt.toml", "field_activity.toml") &&
        return true
    occursin(r"^payloads/fixed/[^/]+[.]bin$", path) && return true
    occursin(r"^payloads/step_[0-9]{8}/[^/]+[.]bin$", path) && return true
    return path in (
        "evidence/capture_receipt.toml",
        "evidence/completion_ledger.raw",
        "evidence/execution_receipt.toml",
        "evidence/netcdf_time_receipt.toml",
        "evidence/nonperturbation_receipt.toml",
        "evidence/replay_receipt.toml",
        "evidence/sealed_event_index.toml",
        "evidence/snapshot_index.toml",
    )
end

function validate_stage_c_archive_headers(path)
    isfile(path) && !islink(path) && filesize(path) > 0 ||
        throw(ArgumentError("Stage C site archive is missing or unsafe"))
    headers = try
        Tar.list(path; strict = true)
    catch error
        throw(
            ArgumentError(
                "unreadable Stage C archive: $(sprint(showerror, error))",
            ),
        )
    end
    paths = getproperty.(headers, :path)
    length(unique(paths)) == length(paths) ||
        throw(ArgumentError("Stage C archive contains duplicate members"))
    all(
        header ->
            header.type in (:file, :directory) &&
                isempty(header.link) &&
                safe_member_path(header.path),
        headers,
    ) || throw(ArgumentError("Stage C archive contains an unsafe member"))
    files = Set(header.path for header in headers if header.type == :file)
    Set(("manifest.toml", "capture_receipt.toml", "field_activity.toml")) ⊆
    files || throw(ArgumentError("Stage C archive lacks required controls"))
    all(allowed_stage_c_file, files) ||
        throw(ArgumentError("Stage C archive contains an unexpected payload"))
    return headers
end

function consume_stage_c_archive(
    archive,
    outer_receipt_path,
    site,
    schema_path,
    tolerance_path,
    evidence_root,
)
    isfile(outer_receipt_path) && !islink(outer_receipt_path) ||
        throw(ArgumentError("Stage C outer receipt is missing or unsafe"))
    outer = TOML.parsefile(outer_receipt_path)
    get(outer, "site", nothing) == site ||
        throw(ArgumentError("Stage C outer receipt site differs"))
    get(outer, "archive_sha256", nothing) == sha256_file(archive) ||
        throw(ArgumentError("Stage C outer archive SHA-256 differs"))
    get(outer, "archive_bytes", nothing) == filesize(archive) ||
        throw(ArgumentError("Stage C outer archive size differs"))
    validate_stage_c_archive_headers(archive)
    return mktempdir() do root
        Tar.extract(archive, root)
        StageCCapture.validate_capture_root(root)
        embedded_path = joinpath(root, "capture_receipt.toml")
        embedded = StageCCapture.validate_stage_c_capture_receipt(
            embedded_path,
            site,
            sha256_file(schema_path),
        )
        get(outer, "capture_receipt_sha256", nothing) ==
        sha256_file(embedded_path) ||
            throw(ArgumentError("Stage C embedded receipt SHA-256 differs"))
        report = Bundle.validate_bundle(root, schema_path)
        report.ok || throw(
            ArgumentError(
                "Stage C bundle validation failed: $(join(report.issues, "; "))",
            ),
        )
        replay = Bundle.open_replay(root, schema_path)
        tolerances = Contract.load_stage_c_tolerance_contract(
            tolerance_path,
            schema_path;
            evidence_root,
        )
        transition = Adapter.stage_c_callback_transition(replay)
        replay_report = Replay.stage_c_free_replay(replay, transition)
        evaluation = Contract.evaluate_stage_c_replay(replay_report, tolerances)
        evaluation.ok ||
            throw(ArgumentError("Stage C strict replay failed for $site"))
        replay_receipt_path = joinpath(root, "evidence", "replay_receipt.toml")
        replay_receipt = TOML.parsefile(replay_receipt_path)
        get(replay_receipt, "status", nothing) == "pass" ||
            throw(ArgumentError("embedded Stage C replay receipt did not pass"))
        get(replay_receipt, "bundle_manifest_sha256", nothing) ==
        sha256_file(joinpath(root, "manifest.toml")) ||
            throw(ArgumentError("embedded replay manifest SHA-256 differs"))
        get(replay_receipt, "tolerance_contract_sha256", nothing) ==
        tolerances.sha256 ||
            throw(ArgumentError("embedded replay tolerance SHA-256 differs"))
        get(embedded["provenance"], "replay_receipt_sha256", nothing) ==
        sha256_file(replay_receipt_path) ||
            throw(ArgumentError("capture replay receipt SHA-256 differs"))
        return (;
            site,
            ok = true,
            step_count = replay_report.step_count,
            max_state_error = replay_report.max_state_error,
            max_checkpoint_error = replay_report.max_checkpoint_error,
            max_flux_error = replay_report.max_flux_error,
            accumulated_drift = replay_report.accumulated_drift,
            tolerance_contract_sha256 = tolerances.sha256,
            archive_sha256 = sha256_file(archive),
            outer_receipt_sha256 = sha256_file(outer_receipt_path),
        )
    end
end

end
