#!/usr/bin/env julia

import SHA
import TOML

include(joinpath(@__DIR__, "stage_d1_replay_acceptance.jl"))
include(joinpath(@__DIR__, "stage_d1_tolerance_contract.jl"))
include(joinpath(@__DIR__, "stage_d1_tolerance_contract_v2.jl"))

const Acceptance = Main.ClassicStageD1ReplayAcceptance
const Contract = Main.ClassicStageD1ToleranceContract
const ValidatedContract = Main.ClassicStageD1ToleranceContractV2

sha256sum(path) = bytes2hex(open(SHA.sha256, path))

function receipt_maxima(receipt, family)
    records = get(receipt, family, nothing)
    records isa AbstractVector ||
        throw(ArgumentError("D1 measurement $family inventory is missing"))
    names = getindex.(records, "name")
    length(names) == length(unique(names)) ||
        throw(ArgumentError("D1 measurement $family fields repeat"))
    return Dict(
        record["name"] => (;
            maximum_absolute_error =
                record["maximum_absolute_error"],
            maximum_ulp_error = parse(UInt64, record["maximum_ulp_error"]),
            all_bits_exact = record["all_bits_exact"],
        ) for record in records
    )
end

function derive_stage_d1_tolerances(
    output,
    evidence_root,
    schema_path,
    measurement_receipt_path;
    safety_factor = 10.0,
)
    ispath(output) &&
        throw(ArgumentError("D1 tolerance output already exists"))
    safety_factor == 10.0 ||
        throw(ArgumentError("D1 tolerance safety factor must equal ten"))
    receipt = TOML.parsefile(measurement_receipt_path)
    get(receipt, "status", nothing) == "measurement_complete" ||
        throw(ArgumentError("D1 measurement receipt is not complete"))
    get(receipt, "measurement_only", nothing) === true ||
        throw(ArgumentError("D1 tolerance input is not measurement-only"))
    authority = receipt["authority"]
    root = realpath(evidence_root)
    relative = relpath(realpath(measurement_receipt_path), root)
    (relative == ".." || startswith(relative, ".." * Base.Filesystem.path_separator)) &&
        throw(ArgumentError("D1 measurement receipt escapes evidence root"))
    contract = Dict(
        "schema_version" => 1,
        "oracle_contract" => "stage_d1_v1",
        "trajectory_schema_sha256" => sha256sum(schema_path),
        "rationale" => "Per-field absolute ceilings are ten times the largest measured Float64 error in the accepted 366-day DE-Hai Stage D1 replay; fields measured exactly remain exact. Relative and ULP maxima remain diagnostics in the bound measurement receipt and are not acceptance gates near zero.",
        "measurement_receipt" => [
            Dict(
                "site" => receipt["site"],
                "year" => receipt["year"],
                "event_count" => receipt["event_count"],
                "evidence_id" => relative,
                "sha256" => sha256sum(measurement_receipt_path),
                "authority" => authority,
            ),
        ],
        "field" => vcat(
            Acceptance.tolerance_records(
                "state",
                receipt_maxima(receipt, "state"),
                safety_factor,
            ),
            Acceptance.tolerance_records(
                "checkpoint",
                receipt_maxima(receipt, "checkpoint"),
                safety_factor,
            ),
            Acceptance.tolerance_records(
                "audit",
                receipt_maxima(receipt, "audit"),
                safety_factor,
            ),
        ),
    )
    mkpath(dirname(output))
    temporary, io = mktemp(dirname(output))
    try
        TOML.print(io, contract; sorted = true)
        close(io)
        ValidatedContract.load_stage_d1_tolerance_contract(
            temporary,
            schema_path;
            evidence_root = root,
        )
        mv(temporary, output)
    catch
        isopen(io) && close(io)
        ispath(temporary) && rm(temporary)
        rethrow()
    end
    return output
end

function derivation_main(args)
    length(args) == 4 || error(
        "usage: derive_stage_d1_tolerances.jl OUTPUT EVIDENCE_ROOT SCHEMA MEASUREMENT_RECEIPT",
    )
    derive_stage_d1_tolerances(args...)
end

abspath(PROGRAM_FILE) == (@__FILE__) && derivation_main(ARGS)
