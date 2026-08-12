using Test
using Dates: DateTime, Day
import SHA
import TOML
import Tar

include("stage_c_archive_consumer.jl")
using .ClassicStageCArchiveConsumer: validate_stage_c_archive_headers

stage_c_consumer_test_sha(path) = bytes2hex(open(SHA.sha256, path))

const STAGE_C_CONSUMER_TEST_REPOSITORY_ROOT =
    normpath(joinpath(@__DIR__, "..", "..", "..", ".."))

stage_c_consumer_test_head() = readchomp(
    Cmd([
        "git",
        "-C",
        STAGE_C_CONSUMER_TEST_REPOSITORY_ROOT,
        "rev-parse",
        "HEAD",
    ]),
)

@testset "Stage C archive consumer interface is documented" begin
    for name in (
        :consume_stage_c_archive,
        :consume_stage_c_campaign,
        :validate_stage_c_archive_headers,
    )
        binding = Docs.Binding(ClassicStageCArchiveConsumer, name)
        @test haskey(Docs.meta(ClassicStageCArchiveConsumer), binding)
    end
    for (name, signature) in (
        (
            :consume_stage_c_archive,
            "consume_stage_c_archive(archive, outer_receipt_path, site, schema_path,",
        ),
        (
            :consume_stage_c_campaign,
            "consume_stage_c_campaign(config_path, output_receipt;",
        ),
        (
            :validate_stage_c_archive_headers,
            "validate_stage_c_archive_headers(path)",
        ),
    )
        documentation = string(
            Docs.meta(ClassicStageCArchiveConsumer)[Docs.Binding(
                ClassicStageCArchiveConsumer,
                name,
            )],
        )
        @test occursin(signature, documentation)
        for section in ("# Arguments", "# Returns", "# Examples")
            @test occursin(section, documentation)
        end
        @test occursin("See also", documentation)
        @test !occursin("# See also", documentation)
        if name == :consume_stage_c_campaign
            @test occursin("# Keyword Arguments", documentation)
        else
            @test !occursin("# Keyword Arguments", documentation)
        end
    end
    for (name, signature, caller) in (
        (
            :canonical_stage_c_policy,
            "canonical_stage_c_policy()",
            "validate_stage_c_plan_policy",
        ),
        (
            :validate_stage_c_plan_policy,
            "validate_stage_c_plan_policy(plan, plan_sites)",
            "consume_stage_c_campaign",
        ),
        (
            :validate_stage_c_field_activity,
            "validate_stage_c_field_activity(path, schema_path, site)",
            "consume_stage_c_archive",
        ),
        (
            :stage_c_pathway_coverage,
            "stage_c_pathway_coverage(results)",
            "consume_stage_c_campaign",
        ),
        (
            :stage_c_git_output,
            "stage_c_git_output(repository_root, arguments...)",
            "stage_c_source_manifest",
        ),
        (
            :stage_c_source_manifest,
            "stage_c_source_manifest(repository_root, producer_commit)",
            "consume_stage_c_campaign",
        ),
        (
            :validate_stage_c_package_inventory,
            "validate_stage_c_package_inventory(archive_root, summary, sites,",
            "consume_stage_c_campaign",
        ),
        (
            :allowed_stage_c_file,
            "allowed_stage_c_file(path)",
            "validate_stage_c_archive_headers",
        ),
        (
            :validate_stage_c_member_inventory,
            "validate_stage_c_member_inventory(root, headers, manifest)",
            "consume_stage_c_archive",
        ),
    )
        text = string(
            Docs.meta(ClassicStageCArchiveConsumer)[Docs.Binding(
                ClassicStageCArchiveConsumer,
                name,
            )],
        )
        @test occursin(signature, text)
        @test occursin(caller, text)
    end
    for (name, signature, caller) in (
        (
            :required_stage_c_file,
            "required_stage_c_file(path, label)",
            "consume_stage_c_campaign",
        ),
        (
            :required_stage_c_directory,
            "required_stage_c_directory(path, label)",
            "consume_stage_c_campaign",
        ),
        (
            :resolved_stage_c_path,
            "resolved_stage_c_path(path)",
            "stage_c_path_within",
        ),
        (
            :stage_c_path_within,
            "stage_c_path_within(path, root)",
            "consume_stage_c_campaign",
        ),
        (
            :write_stage_c_consumer_receipt,
            "write_stage_c_consumer_receipt(path, receipt)",
            "consume_stage_c_campaign",
        ),
    )
        text = string(
            Docs.meta(ClassicStageCArchiveConsumer)[Docs.Binding(
                ClassicStageCArchiveConsumer,
                name,
            )],
        )
        @test occursin(signature, text)
        @test occursin(caller, text)
    end
    consistency_module = ClassicStageCArchiveConsumer.InactiveConsistency
    for name in (:SharedInventory, :PackageRecord, :ConsistencyContext)
        text = string(
            Docs.meta(consistency_module)[Docs.Binding(
                consistency_module,
                name,
            )],
        )
        @test occursin("# Fields", text)
    end
    for (name, signature, caller) in (
        (
            :stage_b_shared_inventory,
            "stage_b_shared_inventory(root, site, stage_c_schema_path,",
            "verify_site_consistency",
        ),
        (
            :stage_b_extra_evidence_files,
            "stage_b_extra_evidence_files(root, capture)",
            "expected_stage_b_files",
        ),
        (
            :extract_stage_b_archive,
            "extract_stage_b_archive(callback, archive)",
            "verify_site_consistency",
        ),
        (
            :inactive_lineage,
            "inactive_lineage(context)",
            "consume_stage_c_campaign",
        ),
    )
        text = string(
            Docs.meta(consistency_module)[Docs.Binding(
                consistency_module,
                name,
            )],
        )
        @test occursin(signature, text)
        @test occursin(caller, text)
    end
    for (name, signature, caller) in (
        (:required_file, "required_file(path, label)", "authority"),
        (
            :canonical_archive_inventory,
            "canonical_archive_inventory(records)",
            "load_consistency_context",
        ),
        (
            :package_inventory_sha256,
            "package_inventory_sha256(records)",
            "load_consistency_context",
        ),
        (
            :validate_report_site,
            "validate_report_site(record, expected_site)",
            "load_consistency_context",
        ),
        (:record_map, "record_map(records, label)", "bundle_inventory"),
        (:record_line, "record_line(coordinate, record)", "bundle_inventory"),
        (
            :stage_b_source_name,
            "stage_b_source_name(name)",
            "validate_schema_relation",
        ),
        (
            :schema_shape,
            "schema_shape(field, schema)",
            "validate_schema_relation",
        ),
        (
            :validate_schema_relation,
            "validate_schema_relation(stage_c_schema_path)",
            "stage_b_shared_inventory",
        ),
        (
            :bundle_inventory,
            "bundle_inventory(root, schema_path, site, side, mappings, stage_c,",
            "shared-inventory",
        ),
        (
            :expected_stage_b_files,
            "expected_stage_b_files(root, manifest)",
            "validate_stage_b_member_inventory",
        ),
        (
            :validate_stage_b_member_inventory,
            "validate_stage_b_member_inventory(root, headers, validation)",
            "extract_stage_b_archive",
        ),
        (
            :validate_site_pathways,
            "validate_site_pathways(context, site, inventory, observed_pathways)",
            "consume_stage_c_campaign",
        ),
    )
        text = string(
            Docs.meta(consistency_module)[Docs.Binding(
                consistency_module,
                name,
            )],
        )
        @test occursin(signature, text)
        @test occursin(caller, text)
    end
    archive_module = ClassicStageCArchiveConsumer.ArchiveInventory
    for (name, signature, caller) in (
        (
            :safe_member_path,
            "safe_member_path(path)",
            "validate_archive_headers",
        ),
        (
            :declared_evidence_paths!,
            "declared_evidence_paths!(paths, document, label)",
            "expected_archive_files",
        ),
        (
            :validate_archive_headers,
            "validate_archive_headers(headers, label;",
            "validate_stage_c_archive_headers",
        ),
        (
            :expected_archive_files,
            "expected_archive_files(manifest, controls, label;",
            "Stage B and Stage C",
        ),
        (
            :validate_exact_archive_inventory,
            "validate_exact_archive_inventory(root, headers, expected, label)",
            "Stage B and Stage C",
        ),
    )
        text = string(
            Docs.meta(archive_module)[Docs.Binding(archive_module, name)],
        )
        @test occursin(signature, text)
        @test occursin(caller, text)
    end
end

function write_stage_c_consumer_toml(path, table)
    open(path, "w") do io
        TOML.print(io, table; sorted = true)
    end
    return path
end

function stage_c_consumer_stage_b_inventory_sha256(records)
    lines = [
        join(
            (
                record["site"],
                record["archive_sha256"],
                record["archive_receipt_sha256"],
            ),
            '\t',
        ) for record in records
    ]
    return bytes2hex(SHA.sha256(join(lines, "\n") * "\n"))
end

function stage_c_consumer_campaign_fixture(directory)
    policy_path = normpath(
        joinpath(@__DIR__, "..", "all_sites", "site_policy_inventory.toml"),
    )
    policy = TOML.parsefile(policy_path)
    sites = [site["name"] for site in policy["site"]]
    length(sites) == 59 || error("test policy inventory differs")
    schema_path = normpath(
        joinpath(@__DIR__, "..", "stage_c_trajectory_bundle", "schema.toml"),
    )
    tolerance_path = normpath(
        joinpath(
            @__DIR__,
            "..",
            "stage_c_trajectory_bundle",
            "tolerances.toml",
        ),
    )
    plan_path = write_stage_c_consumer_toml(
        joinpath(directory, "plan.toml"),
        Dict(
            "schema_version" => 1,
            "site_count" => 59,
            "real_acceptance" => true,
            "policy_inventory_sha256" =>
                stage_c_consumer_test_sha(policy_path),
            "trajectory_schema_sha256" =>
                stage_c_consumer_test_sha(schema_path),
            "site" => [
                merge(copy(site), Dict("artifact_policy" => "external_only")) for site in policy["site"]
            ],
        ),
    )
    archive_root = joinpath(directory, "archives")
    stage_b_root = joinpath(directory, "stage-b-archives")
    evidence_root = joinpath(directory, "tolerance-evidence")
    mkpath.((archive_root, stage_b_root, evidence_root))
    summary_sites = Dict{String, Any}[]
    for site in sites
        write(joinpath(archive_root, site * ".tar"), site * " archive")
        write(joinpath(archive_root, site * ".receipt.toml"), site * " receipt")
        push!(
            summary_sites,
            Dict(
                "name" => site,
                "status" => "packed",
                "issues" => String[],
                "missing_fields" => String[],
                "inactive_fields" => String[],
            ),
        )
    end
    stage_b_records = Dict{String, Any}[]
    for site in sites
        status = site in ("CA-Mer", "CA-WP1") ? "inactive" : "active"
        archive = joinpath(stage_b_root, site * ".tar")
        write(archive, site * " Stage B archive")
        receipt = write_stage_c_consumer_toml(
            joinpath(stage_b_root, site * ".receipt.toml"),
            Dict(
                "schema_version" => 1,
                "site" => site,
                "status" => "complete",
                "reference_kind" => "fresh_local_fortran",
                "oracle_contract" => "stage_b_v5",
                "synthetic_data_used" => false,
                "stage_b_status" => status,
                "archive_path" => abspath(archive),
                "archive_sha256" => stage_c_consumer_test_sha(archive),
                "trajectory_schema_sha256" => stage_c_consumer_test_sha(
                    normpath(
                        joinpath(
                            @__DIR__,
                            "..",
                            "trajectory_bundle",
                            "schema.toml",
                        ),
                    ),
                ),
            ),
        )
        record = Dict{String, Any}(
            "site" => site,
            "stage_b_status" => status,
            "evidence_complete" => true,
            "stage_b_parity_observed" => status == "active",
            "replay_claimed" => status == "active",
            "archive_path" => abspath(archive),
            "archive_sha256" => stage_c_consumer_test_sha(archive),
            "archive_receipt_path" => abspath(receipt),
            "archive_receipt_sha256" => stage_c_consumer_test_sha(receipt),
            "activity" => Dict(
                "active_pathways" =>
                    status == "active" ? ["turbation"] : String[],
            ),
        )
        status == "inactive" && (record["deferred_issue"] = 108)
        push!(stage_b_records, record)
    end
    stage_b_report = Dict{String, Any}(
        "schema_version" => 1,
        "report_kind" => "all_site_stage_b_acceptance",
        "status" => "complete",
        "approval_status" => "direct_user_approval_recorded",
        "scientific_status" => "accepted",
        "seasonal_parity_claimed" => true,
        "checksum_status" => "promoted",
        "source_draft_sha256" => repeat("a", 64),
        "approved_draft_sha256" => repeat("a", 64),
        "policy_inventory_sha256" => stage_c_consumer_test_sha(policy_path),
        "archive_inventory_sha256" =>
            stage_c_consumer_stage_b_inventory_sha256(stage_b_records),
        "site_count" => 59,
        "active_site_count" => 57,
        "inactive_site_count" => 2,
        "site" => stage_b_records,
    )
    stage_b_report_path = write_stage_c_consumer_toml(
        joinpath(directory, "stage-b-acceptance.toml"),
        stage_b_report,
    )
    config_path = write_stage_c_consumer_toml(
        joinpath(directory, "campaign-config.toml"),
        Dict(
            "schema_version" => 1,
            "contract_version" => "stage_c_v1",
            "stop_on_failure" => true,
            "repository_commit" => stage_c_consumer_test_head(),
            "repository_root" => STAGE_C_CONSUMER_TEST_REPOSITORY_ROOT,
            "plan_path" => plan_path,
            "archive_root" => archive_root,
            "trajectory_schema_path" => schema_path,
            "tolerance_contract_path" => tolerance_path,
            "tolerance_evidence_root" => evidence_root,
            "stage_b_acceptance_report_path" => stage_b_report_path,
            "stage_b_acceptance_report_sha256" =>
                stage_c_consumer_test_sha(stage_b_report_path),
        ),
    )
    packages = [
        Dict(
            "site" => site,
            "archive_sha256" => stage_c_consumer_test_sha(
                joinpath(archive_root, site * ".tar"),
            ),
            "archive_bytes" =>
                filesize(joinpath(archive_root, site * ".tar")),
            "receipt_sha256" => stage_c_consumer_test_sha(
                joinpath(archive_root, site * ".receipt.toml"),
            ),
            "receipt_bytes" =>
                filesize(joinpath(archive_root, site * ".receipt.toml")),
            "evidence_classification" => "active",
        ) for site in sites
    ]
    inventory_path = write_stage_c_consumer_toml(
        joinpath(archive_root, "campaign_package_inventory.toml"),
        Dict(
            "schema_version" => 1,
            "status" => "complete",
            "full_coverage" => true,
            "site_count" => 59,
            "plan_sha256" => stage_c_consumer_test_sha(plan_path),
            "campaign_config_sha256" =>
                stage_c_consumer_test_sha(config_path),
            "producer_repository_commit" => stage_c_consumer_test_head(),
            "package" => packages,
        ),
    )
    summary_path = write_stage_c_consumer_toml(
        joinpath(archive_root, "campaign_extraction_receipt.toml"),
        Dict(
            "schema_version" => 1,
            "status" => "complete",
            "full_coverage" => true,
            "site_count" => 59,
            "packed_count" => 59,
            "failed_count" => 0,
            "real_acceptance" => true,
            "plan_sha256" => stage_c_consumer_test_sha(plan_path),
            "campaign_config_sha256" =>
                stage_c_consumer_test_sha(config_path),
            "producer_repository_commit" => stage_c_consumer_test_head(),
            "package_count" => 59,
            "package" => packages,
            "package_inventory_path" => abspath(inventory_path),
            "package_inventory_sha256" =>
                stage_c_consumer_test_sha(inventory_path),
            "site" => summary_sites,
        ),
    )
    return (;
        sites,
        policy_path,
        config_path,
        plan_path,
        archive_root,
        inventory_path,
        summary_path,
        stage_b_root,
        stage_b_report_path,
        schema_path,
        tolerance_path,
    )
end

function stage_c_consumer_test_result(
    archive,
    outer_receipt,
    site,
    schema_path,
    tolerance_path,
    evidence_root,
)
    configuration =
        site == "CA-Mer" ?
        ClassicStageCArchiveConsumer.InactiveConsistency.SiteConfiguration(
            1,
            1,
            0,
            1,
        ) :
        site == "CA-WP1" ?
        ClassicStageCArchiveConsumer.InactiveConsistency.SiteConfiguration(
            2,
            1,
            0,
            1,
        ) :
        ClassicStageCArchiveConsumer.InactiveConsistency.SiteConfiguration(
            0,
            0,
            1,
            1,
        )
    shared = ClassicStageCArchiveConsumer.InactiveConsistency.SharedInventory(
        site,
        66,
        365,
        13_170,
        bytes2hex(SHA.sha256("$site chronology")),
        bytes2hex(SHA.sha256("$site shared inventory")),
        configuration,
    )
    return (;
        site,
        ok = true,
        step_count = 365,
        max_state_error = 0.0,
        max_checkpoint_error = 0.0,
        max_flux_error = 0.0,
        accumulated_drift = 0.0,
        max_compensated_carbon_closure = 0.0,
        maximum_daily_roundoff_bound = 0.0,
        maximum_daily_roundoff_ratio = 0.0,
        drift_roundoff_bound = 0.0,
        drift_roundoff_ratio = 0.0,
        active_pathways = site in ("CA-Mer", "CA-WP1") ? ["moss", "peat"] :
                          ["mineral_turbation"],
        activity_report_sha256 = stage_c_consumer_test_sha(outer_receipt),
        tolerance_contract_sha256 = stage_c_consumer_test_sha(tolerance_path),
        archive_sha256 = stage_c_consumer_test_sha(archive),
        outer_receipt_sha256 = stage_c_consumer_test_sha(outer_receipt),
        stage_c_shared_inventory = shared,
        trusted_stage_b_inventory = shared,
    )
end

function stage_c_consumer_test_error(callback)
    try
        callback()
    catch error
        return error
    end
    return nothing
end

function write_stage_c_consistency_bundle(root, schema_path, site)
    schema = Main.ClassicTrajectoryBundle.load_bundle_schema(schema_path)
    dimensions = Dict(
        String(name) => Int(value) for (name, value) in schema["dimensions"]
    )
    function record(field, suffix)
        shape = [dimensions[name] for name in field["dimensions"]]
        type = field["dtype"] == "int32" ? Int32 : Float64
        values = fill(type(1), Tuple(shape))
        relative = joinpath(
            "payloads",
            suffix,
            replace(field["name"], "." => "_") * ".bin",
        )
        path = joinpath(root, relative)
        mkpath(dirname(path))
        write(path, values)
        return merge(
            Dict(String(key) => value for (key, value) in field),
            Dict(
                "shape" => shape,
                "path" => relative,
                "bytes" => filesize(path),
                "sha256" => stage_c_consumer_test_sha(path),
            ),
        )
    end
    fixed_fields = filter(
        field -> field["section"] in ("static_data", "initial_state"),
        schema["field"],
    )
    step_fields = filter(
        field -> field["section"] in
        ("drivers", "reference_state", "audit_diagnostics"),
        schema["field"],
    )
    start = DateTime(2001, 1, 1)
    steps = [
        Dict(
            "index" => index,
            "time_start" => string(start + Day(index - 1)),
            "time_end" => string(start + Day(index)),
            "duration_days" => 1.0,
            "field" => [
                record(field, "step_$(lpad(index, 8, '0'))") for
                field in step_fields
            ],
        ) for index in 1:2
    ]
    manifest = Dict(
        "schema_version" => 1,
        "storage_order" => "fortran_column_major",
        "endianness" => "little",
        "trajectory" => Dict(
            "site" => site,
            "calendar" => "proleptic_gregorian",
            "time_standard" => "UTC",
            "timestamp_format" => "ISO-8601",
            "evidence_status" => "synthetic",
        ),
        "provenance" => Dict(
            "source_archive_sha256" => repeat("a", 64),
            "source_commit" => repeat("b", 40),
            "source_tree_sha256" => repeat("a", 64),
            "executable_sha256" => repeat("a", 64),
            "parameter_namelist_sha256" => repeat("a", 64),
            "job_options_sha256" => repeat("a", 64),
            "initial_condition_sha256" => repeat("a", 64),
            "instrumentation_patch_sha256" => repeat("a", 64),
            "schema_sha256" => stage_c_consumer_test_sha(schema_path),
        ),
        "dimensions" => dimensions,
        "field" => [record(field, "fixed") for field in fixed_fields],
        "step" => steps,
    )
    write_stage_c_consumer_toml(joinpath(root, "manifest.toml"), manifest)
    return manifest
end

function write_stage_b_extra_evidence(root)
    evidence_root = joinpath(root, "evidence")
    mkpath(evidence_root)
    provenance = Dict{String, Any}()
    for (key, name) in (
        ("command_sha256", "command.txt"),
        ("run_log_sha256", "run.log"),
        ("resource_time_sha256", "resource_time.txt"),
        ("oracle_output_manifest_sha256", "oracle_outputs.sha256"),
        ("oracle_receipt_sha256", "oracle_receipt.toml"),
    )
        path = joinpath(evidence_root, name)
        write(path, name * "\n")
        provenance[key] = stage_c_consumer_test_sha(path)
    end
    write_stage_c_consumer_toml(
        joinpath(root, "capture_receipt.toml"),
        Dict(
            "schema_version" => 1,
            "stage_b_status" => "active",
            "provenance" => provenance,
        ),
    )
    write_stage_c_consumer_toml(
        joinpath(root, "field_activity.toml"),
        Dict("schema_version" => 1),
    )
end

function refresh_stage_c_consumer_report_binding!(fixture)
    config = TOML.parsefile(fixture.config_path)
    config["stage_b_acceptance_report_sha256"] =
        stage_c_consumer_test_sha(fixture.stage_b_report_path)
    write_stage_c_consumer_toml(fixture.config_path, config)
    inventory = TOML.parsefile(fixture.inventory_path)
    inventory["campaign_config_sha256"] =
        stage_c_consumer_test_sha(fixture.config_path)
    write_stage_c_consumer_toml(fixture.inventory_path, inventory)
    summary = TOML.parsefile(fixture.summary_path)
    summary["campaign_config_sha256"] =
        stage_c_consumer_test_sha(fixture.config_path)
    summary["package_inventory_sha256"] =
        stage_c_consumer_test_sha(fixture.inventory_path)
    write_stage_c_consumer_toml(fixture.summary_path, summary)
end

@testset "Stage C campaign binds promoted Stage B applicability authority" begin
    for mutation in (:classification, :substituted_site, :approval)
        mktempdir() do directory
            fixture = stage_c_consumer_campaign_fixture(directory)
            report = TOML.parsefile(fixture.stage_b_report_path)
            if mutation == :classification
                mineral = first(
                    filter(
                        site -> site["stage_b_status"] == "active",
                        report["site"],
                    ),
                )
                mineral["stage_b_status"] = "inactive"
                mineral["stage_b_parity_observed"] = false
                mineral["replay_claimed"] = false
                mineral["deferred_issue"] = 108
            elseif mutation == :substituted_site
                report["site"][1]["site"] = "ZZ-Fake"
            else
                report["scientific_status"] = "not_promoted"
            end
            report["archive_inventory_sha256"] =
                stage_c_consumer_stage_b_inventory_sha256(report["site"])
            write_stage_c_consumer_toml(fixture.stage_b_report_path, report)
            refresh_stage_c_consumer_report_binding!(fixture)
            output = joinpath(directory, "stage-b-authority-$mutation.toml")
            @test_throws ArgumentError ClassicStageCArchiveConsumer.consume_stage_c_campaign(
                fixture.config_path,
                output;
                consume_archive = stage_c_consumer_test_result,
            )
            @test !ispath(output)
        end
    end
end

@testset "Stage C campaign consumer binds canonical policy authority" begin
    mktempdir() do directory
        fixture = stage_c_consumer_campaign_fixture(directory)
        plan = TOML.parsefile(fixture.plan_path)
        plan["policy_inventory_sha256"] = repeat("f", 64)
        write_stage_c_consumer_toml(fixture.plan_path, plan)
        summary = TOML.parsefile(fixture.summary_path)
        summary["plan_sha256"] = stage_c_consumer_test_sha(fixture.plan_path)
        write_stage_c_consumer_toml(fixture.summary_path, summary)
        output = joinpath(directory, "policy-mismatch.toml")
        error = stage_c_consumer_test_error() do
            ClassicStageCArchiveConsumer.consume_stage_c_campaign(
                fixture.config_path,
                output;
                consume_archive = stage_c_consumer_test_result,
            )
        end
        @test error isa ArgumentError
        @test occursin(
            "policy inventory SHA-256 differs",
            sprint(showerror, error),
        )
        @test !ispath(output)
    end

    mktempdir() do directory
        fixture = stage_c_consumer_campaign_fixture(directory)
        original = first(fixture.sites)
        substitute = "ZZ-Zzz"
        plan = TOML.parsefile(fixture.plan_path)
        first(plan["site"])["name"] = substitute
        write_stage_c_consumer_toml(fixture.plan_path, plan)
        summary = TOML.parsefile(fixture.summary_path)
        first(summary["site"])["name"] = substitute
        summary["plan_sha256"] = stage_c_consumer_test_sha(fixture.plan_path)
        write_stage_c_consumer_toml(fixture.summary_path, summary)
        mv(
            joinpath(fixture.archive_root, original * ".tar"),
            joinpath(fixture.archive_root, substitute * ".tar"),
        )
        mv(
            joinpath(fixture.archive_root, original * ".receipt.toml"),
            joinpath(fixture.archive_root, substitute * ".receipt.toml"),
        )
        output = joinpath(directory, "substituted-site.toml")
        error = stage_c_consumer_test_error() do
            ClassicStageCArchiveConsumer.consume_stage_c_campaign(
                fixture.config_path,
                output;
                consume_archive = stage_c_consumer_test_result,
            )
        end
        @test error isa ArgumentError
        @test occursin(
            "canonical site inventory differs",
            sprint(showerror, error),
        )
        @test !ispath(output)
    end
end

@testset "Stage C campaign consumer binds producer control hashes" begin
    for key in ("plan_sha256", "campaign_config_sha256")
        mktempdir() do directory
            fixture = stage_c_consumer_campaign_fixture(directory)
            summary = TOML.parsefile(fixture.summary_path)
            summary[key] = repeat("f", 64)
            write_stage_c_consumer_toml(fixture.summary_path, summary)
            output = joinpath(directory, key * ".toml")
            error = stage_c_consumer_test_error() do
                ClassicStageCArchiveConsumer.consume_stage_c_campaign(
                    fixture.config_path,
                    output;
                    consume_archive = stage_c_consumer_test_result,
                )
            end
            @test error isa ArgumentError
            @test occursin(key, sprint(showerror, error))
            @test !ispath(output)
        end
    end

    for control in (:summary, :inventory)
        mktempdir() do directory
            fixture = stage_c_consumer_campaign_fixture(directory)
            path =
                control == :summary ? fixture.summary_path :
                fixture.inventory_path
            document = TOML.parsefile(path)
            document["producer_repository_commit"] = repeat("f", 40)
            write_stage_c_consumer_toml(path, document)
            if control == :inventory
                summary = TOML.parsefile(fixture.summary_path)
                summary["package_inventory_sha256"] =
                    stage_c_consumer_test_sha(fixture.inventory_path)
                write_stage_c_consumer_toml(fixture.summary_path, summary)
            end
            output = joinpath(directory, "producer-commit-$control.toml")
            error = stage_c_consumer_test_error() do
                ClassicStageCArchiveConsumer.consume_stage_c_campaign(
                    fixture.config_path,
                    output;
                    consume_archive = stage_c_consumer_test_result,
                )
            end
            @test error isa ArgumentError
            @test occursin(
                "producer_repository_commit",
                sprint(showerror, error),
            )
            @test !ispath(output)
        end
    end
end

@testset "Stage C campaign consumer binds package inventory" begin
    mktempdir() do directory
        fixture = stage_c_consumer_campaign_fixture(directory)
        summary = TOML.parsefile(fixture.summary_path)
        summary["package_inventory_sha256"] = repeat("f", 64)
        write_stage_c_consumer_toml(fixture.summary_path, summary)
        output = joinpath(directory, "inventory-summary-hash.toml")
        error = stage_c_consumer_test_error() do
            ClassicStageCArchiveConsumer.consume_stage_c_campaign(
                fixture.config_path,
                output;
                consume_archive = stage_c_consumer_test_result,
            )
        end
        @test error isa ArgumentError
        @test occursin("package_inventory_sha256", sprint(showerror, error))
        @test !ispath(output)
    end

    mktempdir() do directory
        fixture = stage_c_consumer_campaign_fixture(directory)
        inventory = TOML.parsefile(fixture.inventory_path)
        first(inventory["package"])["archive_sha256"] = repeat("f", 64)
        write_stage_c_consumer_toml(fixture.inventory_path, inventory)
        summary = TOML.parsefile(fixture.summary_path)
        summary["package_inventory_sha256"] =
            stage_c_consumer_test_sha(fixture.inventory_path)
        write_stage_c_consumer_toml(fixture.summary_path, summary)
        output = joinpath(directory, "inventory-package-hash.toml")
        error = stage_c_consumer_test_error() do
            ClassicStageCArchiveConsumer.consume_stage_c_campaign(
                fixture.config_path,
                output;
                consume_archive = stage_c_consumer_test_result,
            )
        end
        @test error isa ArgumentError
        @test occursin(
            "package archive SHA-256 differs",
            sprint(showerror, error),
        )
        @test !ispath(output)
    end
end

@testset "Stage C campaign requires exact Stage B shared mineral evidence" begin
    for mutation in (:site, :payload, :date)
        mktempdir() do directory
            fixture = stage_c_consumer_campaign_fixture(directory)
            mineral_site = first(
                site for site in fixture.sites if site ∉ ("CA-Mer", "CA-WP1")
            )
            output = joinpath(directory, "shared-$mutation.toml")
            changed_consumer = function (args...)
                result = stage_c_consumer_test_result(args...)
                result.site == mineral_site || return result
                inventory = result.stage_c_shared_inventory
                changed =
                    ClassicStageCArchiveConsumer.InactiveConsistency.SharedInventory(
                        mutation == :site ? "ZZ-Fake" : inventory.site,
                        inventory.field_count,
                        inventory.step_count,
                        inventory.comparison_count,
                        mutation == :date ? repeat("d", 64) :
                        inventory.chronology_sha256,
                        mutation == :payload ? repeat("e", 64) :
                        inventory.inventory_sha256,
                        inventory.configuration,
                    )
                return merge(result, (; stage_c_shared_inventory = changed))
            end
            error = stage_c_consumer_test_error() do
                ClassicStageCArchiveConsumer.consume_stage_c_campaign(
                    fixture.config_path,
                    output;
                    consume_archive = changed_consumer,
                )
            end
            @test error isa ArgumentError
            @test occursin(
                mutation == :site ? "inventory identity differs" :
                mutation == :date ? "chronology differs" : "payload differs",
                sprint(showerror, error),
            )
            @test !ispath(output)
        end
    end
end

@testset "Stage B shared inventory compares exact payloads and dates" begin
    mktempdir() do directory
        stage_b_schema = normpath(
            joinpath(@__DIR__, "..", "trajectory_bundle", "schema.toml"),
        )
        stage_c_schema = normpath(
            joinpath(
                @__DIR__,
                "..",
                "stage_c_trajectory_bundle",
                "schema.toml",
            ),
        )
        stage_b_root = joinpath(directory, "stage-b")
        stage_c_root = joinpath(directory, "stage-c")
        mkpath.((stage_b_root, stage_c_root))
        write_stage_c_consistency_bundle(stage_b_root, stage_b_schema, "AU-Tum")
        write_stage_c_consistency_bundle(stage_c_root, stage_c_schema, "AU-Tum")
        stage_b =
            ClassicStageCArchiveConsumer.InactiveConsistency.stage_b_shared_inventory(
                stage_b_root,
                "AU-Tum",
                stage_c_schema,
            )
        stage_c =
            ClassicStageCArchiveConsumer.InactiveConsistency.stage_c_shared_inventory(
                stage_c_root,
                "AU-Tum",
                stage_c_schema,
            )
        @test stage_b.field_count == stage_c.field_count == 66
        @test stage_b.comparison_count == stage_c.comparison_count
        @test stage_b.chronology_sha256 == stage_c.chronology_sha256
        @test stage_b.inventory_sha256 == stage_c.inventory_sha256

        manifest_path = joinpath(stage_c_root, "manifest.toml")
        manifest = TOML.parsefile(manifest_path)
        changed = only(
            filter(
                field -> field["name"] == "forcing.tbar",
                first(manifest["step"])["field"],
            ),
        )
        payload = joinpath(stage_c_root, changed["path"])
        write(payload, zeros(UInt8, changed["bytes"]))
        changed["sha256"] = stage_c_consumer_test_sha(payload)
        write_stage_c_consumer_toml(manifest_path, manifest)
        changed_payload =
            ClassicStageCArchiveConsumer.InactiveConsistency.stage_c_shared_inventory(
                stage_c_root,
                "AU-Tum",
                stage_c_schema,
            )
        @test changed_payload.inventory_sha256 != stage_b.inventory_sha256

        manifest = TOML.parsefile(manifest_path)
        for (index, step) in enumerate(manifest["step"])
            step["time_start"] = string(DateTime(2002, 1, 1) + Day(index - 1))
            step["time_end"] = string(DateTime(2002, 1, 1) + Day(index))
        end
        write_stage_c_consumer_toml(manifest_path, manifest)
        changed_date =
            ClassicStageCArchiveConsumer.InactiveConsistency.stage_c_shared_inventory(
                stage_c_root,
                "AU-Tum",
                stage_c_schema,
            )
        @test changed_date.chronology_sha256 != stage_b.chronology_sha256
    end
end

@testset "Stage B archive extraction supports the production callback" begin
    mktempdir() do directory
        root = joinpath(directory, "bundle")
        mkpath(root)
        stage_b_schema = normpath(
            joinpath(@__DIR__, "..", "trajectory_bundle", "schema.toml"),
        )
        write_stage_c_consistency_bundle(root, stage_b_schema, "AU-Tum")
        write_stage_b_extra_evidence(root)
        archive = joinpath(directory, "stage-b.tar")
        Tar.create(root, archive)

        called = Ref(false)
        result =
            ClassicStageCArchiveConsumer.InactiveConsistency.extract_stage_b_archive(
                archive,
            ) do extracted, validation
                called[] = true
                @test validation.ok
                @test isfile(joinpath(extracted, "manifest.toml"))
                return :validated
            end
        @test called[]
        @test result == :validated
    end
end

@testset "Stage B archive extraction verifies canonical evidence hashes" begin
    mktempdir() do directory
        root = joinpath(directory, "bundle")
        mkpath(root)
        stage_b_schema = normpath(
            joinpath(@__DIR__, "..", "trajectory_bundle", "schema.toml"),
        )
        write_stage_c_consistency_bundle(root, stage_b_schema, "AU-Tum")
        write_stage_b_extra_evidence(root)
        write(joinpath(root, "evidence", "command.txt"), "tampered\n")
        archive = joinpath(directory, "tampered-evidence.tar")
        Tar.create(root, archive)

        error = stage_c_consumer_test_error() do
            ClassicStageCArchiveConsumer.InactiveConsistency.extract_stage_b_archive(
                identity,
                archive,
            )
        end
        @test error isa ArgumentError
        @test occursin(
            "command.txt evidence hash differs",
            sprint(showerror, error),
        )
    end
end

@testset "Stage B consistency rejects duplicate TAR members before extraction" begin
    mktempdir() do directory
        root = joinpath(directory, "root")
        mkpath(root)
        write(joinpath(root, "manifest.toml"), "schema_version = 1\n")
        archive = joinpath(directory, "duplicate.tar")
        run(Cmd(["tar", "-cf", archive, "-C", root, "manifest.toml"]))
        run(Cmd(["tar", "-rf", archive, "-C", root, "manifest.toml"]))
        @test_throws ArgumentError ClassicStageCArchiveConsumer.InactiveConsistency.extract_stage_b_archive(
            identity,
            archive,
        )
    end
end

@testset "Stage B consistency rejects unreferenced payload members" begin
    for relative in (
        joinpath("payloads", "fixed", "unreferenced.bin"),
        joinpath("payloads", "step_00000001", "unreferenced.bin"),
    )
        mktempdir() do directory
            root = joinpath(directory, "bundle")
            mkpath(root)
            stage_b_schema = normpath(
                joinpath(@__DIR__, "..", "trajectory_bundle", "schema.toml"),
            )
            write_stage_c_consistency_bundle(root, stage_b_schema, "AU-Tum")
            write_stage_b_extra_evidence(root)
            path = joinpath(root, relative)
            mkpath(dirname(path))
            write(path, UInt8[0x01])
            archive = joinpath(directory, "unreferenced.tar")
            Tar.create(root, archive)
            @test_throws ArgumentError ClassicStageCArchiveConsumer.InactiveConsistency.extract_stage_b_archive(
                identity,
                archive,
            )
        end
    end
end

@testset "Stage C campaign rejects pathway activation at the wrong site" begin
    mktempdir() do directory
        fixture = stage_c_consumer_campaign_fixture(directory)
        mineral_site =
            first(site for site in fixture.sites if site ∉ ("CA-Mer", "CA-WP1"))
        misplaced = function (args...)
            result = stage_c_consumer_test_result(args...)
            result.site == mineral_site || return result
            return merge(
                result,
                (; active_pathways = ["mineral_turbation", "peat"]),
            )
        end
        output = joinpath(directory, "misplaced-pathway.toml")
        error = stage_c_consumer_test_error() do
            ClassicStageCArchiveConsumer.consume_stage_c_campaign(
                fixture.config_path,
                output;
                consume_archive = misplaced,
            )
        end
        @test error isa ArgumentError
        @test occursin("pathway activation differs", sprint(showerror, error))
        @test !ispath(output)
    end

    mktempdir() do directory
        fixture = stage_c_consumer_campaign_fixture(directory)
        wrong_configuration = function (args...)
            result = stage_c_consumer_test_result(args...)
            result.site == "CA-Mer" || return result
            inventory = result.stage_c_shared_inventory
            changed =
                ClassicStageCArchiveConsumer.InactiveConsistency.SharedInventory(
                    inventory.site,
                    inventory.field_count,
                    inventory.step_count,
                    inventory.comparison_count,
                    inventory.chronology_sha256,
                    inventory.inventory_sha256,
                    ClassicStageCArchiveConsumer.InactiveConsistency.SiteConfiguration(
                        2,
                        1,
                        0,
                        1,
                    ),
                )
            return merge(result, (; stage_c_shared_inventory = changed))
        end
        output = joinpath(directory, "wrong-ca-mer-configuration.toml")
        error = stage_c_consumer_test_error() do
            ClassicStageCArchiveConsumer.consume_stage_c_campaign(
                fixture.config_path,
                output;
                consume_archive = wrong_configuration,
            )
        end
        @test error isa ArgumentError
        @test occursin(
            "CA-Mer Stage C Bog/Sphagnum configuration differs",
            sprint(showerror, error),
        )
        @test !ispath(output)
    end
end

@testset "Stage C campaign consumer requires active pathway coverage" begin
    mktempdir() do directory
        fixture = stage_c_consumer_campaign_fixture(directory)
        output = joinpath(directory, "missing-pathways.toml")
        inactive_consumer = function (args...)
            result = stage_c_consumer_test_result(args...)
            return merge(result, (; active_pathways = String[]))
        end
        error = stage_c_consumer_test_error() do
            ClassicStageCArchiveConsumer.consume_stage_c_campaign(
                fixture.config_path,
                output;
                consume_archive = inactive_consumer,
            )
        end
        @test error isa ArgumentError
        @test occursin("pathway activation differs", sprint(showerror, error))
        @test !ispath(output)
    end
end

@testset "Stage C field activity parser is exact and measured" begin
    mktempdir() do directory
        schema_path = normpath(
            joinpath(
                @__DIR__,
                "..",
                "stage_c_trajectory_bundle",
                "schema.toml",
            ),
        )
        schema = TOML.parsefile(schema_path)
        active = Set((
            "audit.peat_soil_respiration",
            "audit.moss_litter_respiration",
            "audit.turbation_delta_litter",
        ))
        fields = [
            Dict(
                "name" => field["name"],
                "present" => true,
                "active" => field["name"] in active,
                "nonzero_count" => field["name"] in active ? 1 : 0,
                "maximum_absolute_value" =>
                    field["name"] in active ? 1.0 : 0.0,
            ) for field in schema["field"]
        ]
        report = Dict(
            "schema_version" => 1,
            "site" => "CA-Mer",
            "field_count" => 105,
            "field" => fields,
        )
        path = joinpath(directory, "field_activity.toml")
        write_stage_c_consumer_toml(path, report)
        parsed = ClassicStageCArchiveConsumer.validate_stage_c_field_activity(
            path,
            schema_path,
            "CA-Mer",
        )
        @test parsed.active_pathways == ["mineral_turbation", "moss", "peat"]
        @test parsed.sha256 == stage_c_consumer_test_sha(path)

        pop!(report["field"])
        write_stage_c_consumer_toml(path, report)
        @test_throws ArgumentError ClassicStageCArchiveConsumer.validate_stage_c_field_activity(
            path,
            schema_path,
            "CA-Mer",
        )
    end
end

@testset "Stage C campaign consumer keeps producer archives read-only" begin
    mktempdir() do directory
        fixture = stage_c_consumer_campaign_fixture(directory)
        output = joinpath(fixture.archive_root, "strict-consumer-receipt.toml")
        called = Ref(false)
        consume_archive = function (
            archive,
            outer_receipt,
            site,
            schema_path,
            tolerance_path,
            evidence_root,
        )
            called[] = true
            error("consumer must not start")
        end
        @test_throws ArgumentError ClassicStageCArchiveConsumer.consume_stage_c_campaign(
            fixture.config_path,
            output;
            consume_archive,
        )
        @test !called[]
        @test !ispath(output)
    end
end

@testset "Stage C campaign consumer leaves no partial acceptance" begin
    mktempdir() do directory
        fixture = stage_c_consumer_campaign_fixture(directory)
        output = joinpath(directory, "strict-consumer-receipt.toml")
        failed_consumer = function (args...)
            result = stage_c_consumer_test_result(args...)
            return merge(result, (; ok = false))
        end
        @test_throws ArgumentError ClassicStageCArchiveConsumer.consume_stage_c_campaign(
            fixture.config_path,
            output;
            consume_archive = failed_consumer,
        )
        @test !ispath(output)

        write(joinpath(fixture.archive_root, "unexpected"), "unexpected")
        called = Ref(false)
        unexpected_consumer = function (args...)
            called[] = true
            return stage_c_consumer_test_result(args...)
        end
        @test_throws ArgumentError ClassicStageCArchiveConsumer.consume_stage_c_campaign(
            fixture.config_path,
            output;
            consume_archive = unexpected_consumer,
        )
        @test !called[]
        @test !ispath(output)
    end
end

@testset "Stage C archive headers are exact and safe" begin
    mktempdir() do directory
        root = joinpath(directory, "root")
        mkpath.(joinpath.(Ref(root), ("evidence", "payloads/fixed")))
        for name in
            ("manifest.toml", "capture_receipt.toml", "field_activity.toml")
            write(joinpath(root, name), name)
        end
        write(joinpath(root, "evidence", "replay_receipt.toml"), "replay")
        write(joinpath(root, "payloads", "fixed", "state.bin"), UInt8[0x01])
        archive = joinpath(directory, "valid.tar")
        Tar.create(root, archive)
        @test !isempty(validate_stage_c_archive_headers(archive))

        write(joinpath(root, "unexpected.txt"), "unexpected")
        unexpected = joinpath(directory, "unexpected.tar")
        Tar.create(root, unexpected)
        @test_throws ArgumentError validate_stage_c_archive_headers(unexpected)

        rm(joinpath(root, "unexpected.txt"))
        symlink("manifest.toml", joinpath(root, "linked"))
        linked = joinpath(directory, "linked.tar")
        Tar.create(root, linked)
        @test_throws ArgumentError validate_stage_c_archive_headers(linked)
    end
end

@testset "Stage C archive rejects unreferenced payload members" begin
    schema_path = normpath(
        joinpath(@__DIR__, "..", "stage_c_trajectory_bundle", "schema.toml"),
    )
    for relative in (
        "payloads/fixed/unreferenced.bin",
        "payloads/step_00000001/unreferenced.bin",
    )
        mktempdir() do directory
            root = joinpath(directory, "root")
            mkpath(root)
            write_stage_c_consistency_bundle(root, schema_path, "AU-Tum")
            write(
                joinpath(root, "capture_receipt.toml"),
                "schema_version = 1\n",
            )
            write(joinpath(root, "field_activity.toml"), "schema_version = 1\n")
            replay_path = joinpath(root, "evidence", "replay_receipt.toml")
            mkpath(dirname(replay_path))
            write(replay_path, "schema_version = 1\n")
            path = joinpath(root, relative)
            mkpath(dirname(path))
            write(path, UInt8[0x01])
            archive = joinpath(directory, "unreferenced.tar")
            Tar.create(root, archive)
            headers = validate_stage_c_archive_headers(archive)
            report =
                Main.ClassicTrajectoryBundle.validate_bundle(root, schema_path)
            @test report.ok
            @test_throws ArgumentError ClassicStageCArchiveConsumer.validate_stage_c_member_inventory(
                root,
                headers,
                report.manifest,
            )
        end
    end
end

@testset "Stage C campaign consumer proves exact all-site coverage" begin
    mktempdir() do directory
        fixture = stage_c_consumer_campaign_fixture(directory)
        output = joinpath(directory, "strict-consumer-receipt.toml")
        observed = String[]
        consume_archive = function (
            archive,
            outer_receipt,
            site,
            schema_path,
            tolerance_path,
            evidence_root,
        )
            push!(observed, site)
            @test archive == joinpath(fixture.archive_root, site * ".tar")
            @test outer_receipt ==
                  joinpath(fixture.archive_root, site * ".receipt.toml")
            @test schema_path == fixture.schema_path
            @test tolerance_path == fixture.tolerance_path
            return stage_c_consumer_test_result(
                archive,
                outer_receipt,
                site,
                schema_path,
                tolerance_path,
                evidence_root,
            )
        end
        receipt = ClassicStageCArchiveConsumer.consume_stage_c_campaign(
            fixture.config_path,
            output;
            consume_archive,
        )
        @test observed == fixture.sites
        @test receipt["status"] == "pass"
        @test receipt["full_coverage"] === true
        @test receipt["site_count"] == 59
        @test receipt["passed_count"] == 59
        @test receipt["failed_count"] == 0
        @test receipt["campaign_config_sha256"] ==
              stage_c_consumer_test_sha(fixture.config_path)
        @test receipt["extraction_plan_sha256"] ==
              stage_c_consumer_test_sha(fixture.plan_path)
        @test receipt["campaign_extraction_receipt_sha256"] ==
              stage_c_consumer_test_sha(fixture.summary_path)
        @test receipt["trajectory_schema_sha256"] ==
              stage_c_consumer_test_sha(fixture.schema_path)
        @test receipt["tolerance_contract_sha256"] ==
              stage_c_consumer_test_sha(fixture.tolerance_path)
        @test receipt["consumer_source_sha256"] == stage_c_consumer_test_sha(
            joinpath(@__DIR__, "stage_c_archive_consumer.jl"),
        )
        @test receipt["producer_repository_commit"] ==
              stage_c_consumer_test_head()
        @test receipt["consumer_repository_commit"] ==
              stage_c_consumer_test_head()
        @test length(receipt["consumer_source"]) > 10
        source_ids = [source["id"] for source in receipt["consumer_source"]]
        @test length(source_ids) == length(unique(source_ids))
        @test "test/testbed_validation/classic_reference_workspace/stage_c_all_sites/run_stage_c_archive_consumer.jl" in
              source_ids
        @test "test/testbed_validation/classic_reference_workspace/stage_c_all_sites/stage_c_inactive_stage_b_consistency.jl" in
              source_ids
        @test "test/testbed_validation/classic_reference_workspace/stage_c_all_sites/archive_inventory_validation.jl" in
              source_ids
        @test "src/standalone/Soil/Biogeochemistry/classic.jl" in source_ids
        @test ".buildkite/Manifest.toml" in source_ids
        @test occursin(
            r"^[0-9a-f]{64}$",
            receipt["consumer_source_manifest_sha256"],
        )
        @test receipt["maximum_state_error"] == 0.0
        @test receipt["maximum_checkpoint_error"] == 0.0
        @test receipt["maximum_flux_error"] == 0.0
        @test receipt["maximum_absolute_accumulated_drift"] == 0.0
        @test receipt["maximum_compensated_carbon_closure"] == 0.0
        @test receipt["maximum_daily_roundoff_bound"] == 0.0
        @test receipt["maximum_daily_roundoff_ratio"] == 0.0
        @test receipt["maximum_drift_roundoff_bound"] == 0.0
        @test receipt["maximum_drift_roundoff_ratio"] == 0.0
        @test receipt["stage_b_acceptance_report_sha256"] ==
              stage_c_consumer_test_sha(fixture.stage_b_report_path)
        @test receipt["stage_b_consistency_site_count"] == 57
        @test receipt["stage_b_consistency_shared_field_count"] == 66
        @test receipt["stage_b_consistency_comparison_count"] == 57 * 13_170
        @test receipt["stage_b_consistency_maximum_absolute_error"] == 0.0
        @test receipt["stage_b_consistency_exact"] === true
        @test length(receipt["stage_b_consistency"]) == 57
        @test all(
            site["field_count"] == 66 &&
            site["maximum_absolute_error"] == 0.0 &&
            site["exact"] === true for site in receipt["stage_b_consistency"]
        )
        @test Set(getindex.(receipt["stage_b_inactive_lineage"], "site")) ==
              Set(("CA-Mer", "CA-WP1"))
        @test occursin(
            r"^[0-9a-f]{64}$",
            receipt["stage_b_consistency_package_inventory_sha256"],
        )
        @test [path["name"] for path in receipt["pathway"]] == ["mineral_turbation", "moss", "peat"]
        pathway_counts = Dict(
            path["name"] => path["site_count"] for path in receipt["pathway"]
        )
        @test pathway_counts ==
              Dict("mineral_turbation" => 57, "moss" => 2, "peat" => 2)
        @test all(
            occursin(r"^[0-9a-f]{64}$", path["coverage_sha256"]) for
            path in receipt["pathway"]
        )
        @test length(receipt["site"]) == 59
        for site in receipt["site"]
            @test length(site["pathway"]) == 3
            @test all(
                path["expected_active"] == path["observed_active"] &&
                path["status"] == "match" for path in site["pathway"]
            )
        end
        @test isfile(output)
        @test TOML.parsefile(output) == receipt
    end
end
