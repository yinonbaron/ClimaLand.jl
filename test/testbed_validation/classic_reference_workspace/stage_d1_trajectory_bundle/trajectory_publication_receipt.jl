module ClassicStageD1TrajectoryPublicationReceipt

import SHA
import TOML

export record_publication_receipt, verify_publication_receipt

sha256sum(path) = bytes2hex(open(SHA.sha256, path))

function tree_record(root)
    isdir(root) || error("D1 publication bundle is missing")
    islink(root) && error("D1 publication bundle is linked")
    inventory = String[]
    input = IOBuffer()
    for (directory, directories, files) in walkdir(root; follow_symlinks = false)
        any(name -> islink(joinpath(directory, name)), directories) &&
            error("D1 publication bundle contains a linked directory")
        for name in files
            path = joinpath(directory, name)
            (!isfile(path) || islink(path)) &&
                error("D1 publication bundle contains a non-regular file")
            relative = replace(relpath(path, root), '\\' => '/')
            push!(inventory, relative)
        end
    end
    sort!(inventory)
    for relative in inventory
        path = joinpath(root, split(relative, '/')...)
        println(input, relative, " ", filesize(path), " ", sha256sum(path))
    end
    return Dict(
        "path" => abspath(root),
        "file_count" => length(inventory),
        "sha256" => bytes2hex(SHA.sha256(take!(input))),
    )
end

function record_publication_receipt(
    destination,
    bundle_root,
    schema_path,
    evidence_seal_path,
    validation_report,
)
    ispath(destination) && error("D1 publication receipt already exists")
    validation_report.ok || error("D1 moved bundle validation failed")
    manifest_path = joinpath(bundle_root, "manifest.toml")
    manifest = TOML.parsefile(manifest_path)
    receipt = Dict(
        "schema_version" => 1,
        "kind" => "classic_stage_d1_trajectory_publication_receipt",
        "status" => "sealed",
        "contract_version" => "stage_d1_v1",
        "site" => manifest["trajectory"]["site"],
        "year" => manifest["trajectory"]["year"],
        "event_count" => length(manifest["step"]),
        "fixed_record_count" => manifest["fixed_record_count"],
        "per_step_record_count" => manifest["per_step_record_count"],
        "total_payload_count" => manifest["total_payload_count"],
        "bundle" => tree_record(bundle_root),
        "manifest_sha256" => sha256sum(manifest_path),
        "schema_sha256" => sha256sum(schema_path),
        "evidence_seal_sha256" => sha256sum(evidence_seal_path),
    )
    parent = dirname(abspath(destination))
    mkpath(parent)
    temporary, io = mktemp(parent)
    try
        TOML.print(io, receipt; sorted = true)
        close(io)
        mv(temporary, destination)
    catch
        isopen(io) && close(io)
        ispath(temporary) && rm(temporary)
        rethrow()
    end
    return receipt
end

function verify_publication_receipt(path)
    issues = String[]
    if !isfile(path) || islink(path)
        return (; ok = false, issues = ["D1 publication receipt is missing or linked"])
    end
    receipt = TOML.parsefile(path)
    get(receipt, "schema_version", nothing) == 1 ||
        push!(issues, "D1 publication receipt schema differs")
    get(receipt, "kind", nothing) ==
    "classic_stage_d1_trajectory_publication_receipt" ||
        push!(issues, "D1 publication receipt kind differs")
    get(receipt, "status", nothing) == "sealed" ||
        push!(issues, "D1 publication receipt is not sealed")
    bundle = get(receipt, "bundle", Dict{String,Any}())
    root = get(bundle, "path", "")
    if isdir(root) && !islink(root)
        current = tree_record(root)
        for key in ("file_count", "sha256")
            get(bundle, key, nothing) == current[key] ||
                push!(issues, "D1 publication bundle $key differs")
        end
        manifest_path = joinpath(root, "manifest.toml")
        isfile(manifest_path) || push!(issues, "D1 publication manifest is missing")
        if isfile(manifest_path)
            sha256sum(manifest_path) == get(receipt, "manifest_sha256", nothing) ||
                push!(issues, "D1 publication manifest hash differs")
        end
    else
        push!(issues, "D1 publication bundle is missing or linked")
    end
    return (; ok = isempty(issues), issues, receipt)
end

end
