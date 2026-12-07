function d1_test_authorities(schema_sha = repeat("c", 64))
    hashes = Dict(
        "bundle_manifest_sha256" => repeat("a", 64),
        "evidence_seal_sha256" => repeat("b", 64),
        "trajectory_schema_sha256" => schema_sha,
        "publication_receipt_sha256" => repeat("2", 64),
        "pipeline_manifest_sha256" => repeat("3", 64),
        "pipeline_tree_sha256" => repeat("4", 64),
        "classic_model_manifest_sha256" => repeat("5", 64),
        "classic_model_tree_sha256" => repeat("6", 64),
        "project_toml_sha256" => repeat("d", 64),
        "manifest_toml_sha256" => repeat("e", 64),
        "git_dirty_diff_sha256" => repeat("7", 64),
        "git_status_sha256" => repeat("8", 64),
        "julia_executable_sha256" => repeat("9", 64),
    )
    return merge(
        hashes,
        Dict(
            "pipeline_file_count" => 16,
            "classic_model_file_count" => 34,
            "git_commit" => repeat("a", 40),
            "julia_executable" => "/test/julia",
            "julia_version" => "1.11.2",
        ),
    )
end
