#!/usr/bin/env julia

import SHA
import TOML

if !isdefined(Main, :ClassicStageCToleranceContract)
    include(joinpath(@__DIR__, "stage_c_tolerance_contract.jl"))
end

stage_c_derivation_sha(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

function stage_c_evidence_identifier(root, path)
    isabspath(root) || throw(ArgumentError("evidence root must be absolute"))
    isdir(root) && !islink(root) ||
        throw(ArgumentError("evidence root must be a regular directory"))
    root = realpath(root)
    isfile(path) && !islink(path) ||
        throw(ArgumentError("measurement receipt must be a regular file"))
    relative = relpath(realpath(path), root)
    outside =
        relative == ".." ||
        startswith(relative, ".." * Base.Filesystem.path_separator)
    outside && throw(ArgumentError("measurement receipt escapes evidence root"))
    relative == normpath(relative) ||
        throw(ArgumentError("measurement evidence identifier is not canonical"))
    return relative
end

function stage_c_maximum_fields(receipts, key)
    names = Set(keys(first(receipts)[key]))
    all(Set(keys(receipt[key])) == names for receipt in receipts) ||
        throw(ArgumentError("measurement per-field inventories differ"))
    return Dict(
        name => maximum(receipt[key][name] for receipt in receipts) for
        name in names
    )
end

function stage_c_tolerance_records(
    family,
    maxima,
    safety_factor,
    stage_b_candidates,
)
    return [
        if haskey(stage_b_candidates, name)
            stage_c_ceiling = observed * safety_factor
            stage_b = stage_b_candidates[name]
            Dict(
                "family" => family,
                "name" => name,
                "observed_maximum_absolute_error" => observed,
                "safety_factor" => safety_factor,
                "stage_b_field" => stage_b.stage_b_field,
                "stage_c_calibration_absolute_tolerance" => stage_c_ceiling,
                "stage_b_absolute_tolerance" => stage_b.absolute_tolerance,
                "selected_tolerance_source" =>
                    Main.ClassicStageCToleranceContract.selected_tolerance_source(
                        stage_c_ceiling,
                        stage_b.absolute_tolerance,
                    ),
                "absolute_tolerance" =>
                    max(stage_c_ceiling, stage_b.absolute_tolerance),
            )
        else
            Dict(
                "family" => family,
                "name" => name,
                "observed_maximum_absolute_error" => observed,
                "safety_factor" => safety_factor,
                "absolute_tolerance" => observed * safety_factor,
            )
        end for (name, observed) in sort!(collect(maxima); by = first)
    ]
end

function derive_stage_c_tolerances(
    output,
    evidence_root,
    schema_path,
    receipt_paths;
    safety_factor = 10.0,
    stage_b_tolerance_path = Main.ClassicStageCToleranceContract.CHECKED_STAGE_B_TOLERANCE_PATH,
    stage_b_acceptance_report_path = nothing,
)
    ispath(output) &&
        throw(ArgumentError("Stage C tolerance output already exists"))
    safety_factor > 1 || throw(ArgumentError("safety factor must exceed one"))
    receipts = TOML.parsefile.(receipt_paths)
    sites = get.(receipts, "site", nothing)
    Set(sites) == Set(("BR-Sa1", "CA-Mer", "CA-WP1", "GF-Guy")) &&
        length(sites) == 4 ||
        throw(ArgumentError("Stage C calibration site inventory differs"))
    states = stage_c_maximum_fields(receipts, "max_state_errors")
    checkpoints = stage_c_maximum_fields(receipts, "max_checkpoint_errors")
    fluxes = stage_c_maximum_fields(receipts, "max_flux_errors")
    formulas = unique(get.(receipts, "roundoff_bound_formula", nothing))
    assumptions = unique(get.(receipts, "roundoff_bound_assumptions", nothing))
    length(formulas) == 1 && only(formulas) isa AbstractString ||
        throw(ArgumentError("measurement roundoff formulas differ"))
    length(assumptions) == 1 && only(assumptions) isa AbstractString ||
        throw(ArgumentError("measurement roundoff assumptions differ"))
    stage_b_candidates =
        Main.ClassicStageCToleranceContract.stage_b_tolerance_candidates(
            stage_b_tolerance_path,
        )
    if !isnothing(stage_b_acceptance_report_path)
        isfile(stage_b_acceptance_report_path) &&
            !islink(stage_b_acceptance_report_path) || throw(
            ArgumentError(
                "promoted Stage B acceptance report must be a regular file",
            ),
        )
        stage_c_derivation_sha(stage_b_acceptance_report_path) ==
        Main.ClassicStageCToleranceContract.REQUIRED_STAGE_B_ACCEPTANCE_SHA256 ||
            throw(
                ArgumentError(
                    "promoted Stage B acceptance report SHA-256 differs",
                ),
            )
    end
    measurements = [
        Dict(
            "site" => receipt["site"],
            "evidence_id" =>
                stage_c_evidence_identifier(evidence_root, path),
            "sha256" => stage_c_derivation_sha(path),
            "bundle_manifest_sha256" => receipt["bundle_manifest_sha256"],
            "step_count" => receipt["step_count"],
        ) for (path, receipt) in zip(receipt_paths, receipts)
    ]
    sort!(measurements; by = measurement -> measurement["site"])
    contract = Dict(
        "schema_version" => 1,
        "oracle_contract" => "stage_c_v1",
        "trajectory_schema_sha256" => stage_c_derivation_sha(schema_path),
        "stage_b_tolerance_contract_sha256" =>
            Main.ClassicStageCToleranceContract.REQUIRED_STAGE_B_TOLERANCE_SHA256,
        "stage_b_acceptance_report_sha256" =>
            Main.ClassicStageCToleranceContract.REQUIRED_STAGE_B_ACCEPTANCE_SHA256,
        "rationale" => "Stage-C-only per-field absolute ceilings are ten times the largest measured Float64 error across the accepted BR-Sa1, CA-Mer, CA-WP1, and GF-Guy seasonal Stage C replays; fields measured exactly remain exact. For the 21 shared Stage B state and flux fields, the ceiling is the maximum of that four-site Stage C calibration ceiling and the mapped accepted Stage B contract ceiling. The four sites remain the final frozen Stage C calibration set; inheritance is limited to the accepted Stage B shared-field authority. Carbon closure and seasonal drift use the checked compensated-roundoff analytic bound without a fixed floor.",
        "budget_policy" => "compensated_roundoff_bound",
        "roundoff_bound_formula" => only(formulas),
        "roundoff_bound_assumptions" => only(assumptions),
        "measurement_receipt" => measurements,
        "field" => vcat(
            stage_c_tolerance_records(
                "state",
                states,
                safety_factor,
                stage_b_candidates,
            ),
            stage_c_tolerance_records(
                "checkpoint",
                checkpoints,
                safety_factor,
                stage_b_candidates,
            ),
            stage_c_tolerance_records(
                "flux",
                fluxes,
                safety_factor,
                stage_b_candidates,
            ),
        ),
    )
    mkpath(dirname(output))
    mktemp(dirname(output)) do temporary, io
        TOML.print(io, contract; sorted = true)
        close(io)
        Main.ClassicStageCToleranceContract.load_stage_c_tolerance_contract(
            temporary,
            schema_path;
            evidence_root,
        )
        mv(temporary, output)
    end
    return output
end

function stage_c_tolerance_derivation_main(args)
    length(args) == 9 || error(
        "usage: derive_stage_c_tolerances.jl OUTPUT EVIDENCE_ROOT SCHEMA STAGE_B_TOLERANCE_CONTRACT STAGE_B_ACCEPTANCE_REPORT CA_MER_RECEIPT CA_WP1_RECEIPT GF_GUY_RECEIPT BR_SA1_RECEIPT",
    )
    derive_stage_c_tolerances(
        args[1],
        args[2],
        args[3],
        args[6:9];
        stage_b_tolerance_path = args[4],
        stage_b_acceptance_report_path = args[5],
    )
end

abspath(PROGRAM_FILE) == (@__FILE__) && stage_c_tolerance_derivation_main(ARGS)
