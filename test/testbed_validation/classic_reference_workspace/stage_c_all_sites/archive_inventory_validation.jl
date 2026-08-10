module ClassicArchiveInventoryValidation

"""
    safe_member_path(path)

Return whether a TAR member is root-relative with no empty, current, or parent
component. `validate_archive_headers` applies this before extraction.
"""
function safe_member_path(path)
    return !isabspath(path) &&
           all(component -> component ∉ ("", ".", ".."), splitpath(path))
end

"""
    declared_evidence_paths!(paths, document, label)

Add every recursively declared `*_path` value to `paths`, rejecting unsafe
members. `expected_archive_files` uses this for manifest and receipt evidence.
"""
function declared_evidence_paths!(paths, document, label)
    document isa AbstractDict || return paths
    for (key, value) in document
        if endswith(String(key), "_path") && value isa AbstractString
            safe_member_path(value) ||
                throw(ArgumentError("$label evidence path is unsafe"))
            push!(paths, normpath(value))
        elseif value isa AbstractDict
            declared_evidence_paths!(paths, value, label)
        end
    end
    return paths
end

"""
    validate_archive_headers(headers, label;
                             allowed_file = nothing,
                             required_files = ())

Reject duplicate, unsafe, linked, special, disallowed, or control-incomplete
TAR headers. Stage B extraction and `validate_stage_c_archive_headers` call
this before extraction.
"""
function validate_archive_headers(
    headers,
    label;
    allowed_file = nothing,
    required_files = (),
)
    paths = getproperty.(headers, :path)
    length(paths) == length(unique(paths)) ||
        throw(ArgumentError("$label contains duplicate members"))
    all(
        header ->
            header.type in (:file, :directory) &&
                isempty(header.link) &&
                safe_member_path(header.path),
        headers,
    ) || throw(ArgumentError("$label contains an unsafe member"))
    files =
        Set(normpath(header.path) for header in headers if header.type == :file)
    Set(required_files) ⊆ files ||
        throw(ArgumentError("$label lacks required controls"))
    isnothing(allowed_file) ||
        all(allowed_file, files) ||
        throw(ArgumentError("$label contains an unexpected payload"))
    return headers
end

"""
    expected_archive_files(manifest, controls, label;
                           evidence_documents = (), required_files = ())

Build the exact file set from controls, manifest payloads, recursively declared
evidence, and caller-required files. Stage B and Stage C member validators call
this only after checked-schema manifest validation.
"""
function expected_archive_files(
    manifest,
    controls,
    label;
    evidence_documents = (),
    required_files = (),
)
    expected = Set(normpath.(controls))
    for record in manifest["field"]
        push!(expected, normpath(record["path"]))
    end
    for step in manifest["step"], record in step["field"]
        push!(expected, normpath(record["path"]))
    end
    declared_evidence_paths!(expected, get(manifest, "evidence", Dict()), label)
    for document in evidence_documents
        declared_evidence_paths!(expected, document, label)
    end
    union!(expected, normpath.(required_files))
    return expected
end

"""
    validate_exact_archive_inventory(root, headers, expected, label)

Require TAR file headers and extracted regular files to equal `expected`, with
directory headers limited to expected parents. Stage B and Stage C member
validators call this after extraction and checked-schema validation.
"""
function validate_exact_archive_inventory(root, headers, expected, label)
    actual =
        Set(normpath(header.path) for header in headers if header.type == :file)
    actual == expected ||
        throw(ArgumentError("$label member inventory differs"))
    allowed_directories = Set{String}()
    for file in expected
        directory = dirname(file)
        while directory != "."
            push!(allowed_directories, directory)
            parent = dirname(directory)
            parent == directory && break
            directory = parent
        end
    end
    all(
        header ->
            header.type != :directory ||
                normpath(rstrip(header.path, '/')) in allowed_directories,
        headers,
    ) || throw(ArgumentError("$label directory inventory differs"))
    all(isfile(joinpath(root, path)) for path in expected) ||
        throw(ArgumentError("$label extracted member inventory differs"))
    return nothing
end

end
