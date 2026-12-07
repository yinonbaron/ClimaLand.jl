using Dates
using Test
import SHA
import TOML

if !isdefined(Main, :ClassicTrajectoryBundle)
    include(
        joinpath(@__DIR__, "..", "trajectory_bundle", "trajectory_bundle.jl"),
    )
end
if !isdefined(Main, :StageD1RawEvidenceValidator)
    include(
        joinpath(
            @__DIR__,
            "..",
            "stage_d1_snapshots",
            "raw_evidence_validator.jl",
        ),
    )
end
if !isdefined(Main, :StageD1EvidenceSeal)
    include(
        joinpath(@__DIR__, "..", "stage_d1_snapshots", "evidence_seal.jl"),
    )
end
include("trajectory_generator.jl")
using .ClassicStageD1TrajectoryGenerator

const D1_RAW_SCHEMA =
    joinpath(@__DIR__, "..", "stage_d1_snapshots", "schema.toml")
const D1_TRAJECTORY_SCHEMA = joinpath(@__DIR__, "schema.toml")
const D1_ZERO_FIELDS = Set((
    "forcing.fertilizer_nitrogen",
    "forcing.deposition_nitrogen",
    "audit.appl_fert",
    "audit.ndep_nh4",
    "audit.ndep_no3",
))

d1_test_sha(path) = bytes2hex(open(SHA.sha256, path))

function d1_test_file(root, name, contents = name)
    path = joinpath(root, name)
    mkpath(dirname(path))
    write(path, contents)
    return path
end

function write_d1_test_event(root, schema, event_index; overrides = Dict{String,Any}())
    event = joinpath(root, "daily", "event_$(lpad(event_index, 8, '0')).raw")
    mkpath(event)
    for field in schema["field"]
        name = field["name"]
        shape = Int.(field["shape"])
        count = prod(shape; init = 1)
        type = field["dtype"] == "int32" ? Int32 : Float64
        values = zeros(type, count)
        name == "forcing.day_of_year" && (values .= Int32(event_index))
        name == "static.sort" && (values .= Int32.(1:count))
        name == "static.deltat" && (values .= 1.0)
        name == "static.spinfast" && (values .= Int32(1))
        name == "static.mineral_mask" && (values .= Int32(1))
        name in D1_ZERO_FIELDS && (values .= 0.0)
        if haskey(overrides, name)
            override = overrides[name]
            values .= override isa Function ? override(event_index) : override
        end
        write(joinpath(event, name * ".bin"), values)
        write(
            joinpath(event, name * ".shape"),
            isempty(shape) ? "" : join(shape, " ") * "\n",
        )
    end
    return event
end

function write_d1_test_capture(root, schema; events = 2, overrides = Dict{String,Any}())
    for event_index in 1:events
        write_d1_test_event(root, schema, event_index; overrides)
    end
    lines = [
        "schema_version=1 capture_mode=all_daily max_events=$events",
        [
            "$index $index daily/event_$(lpad(index, 8, '0')).raw" for
            index in 1:events
        ]...,
        "capture_complete events=$events max_events=$events",
    ]
    write(joinpath(root, "daily", "event_ledger.raw"), join(lines, "\n") * "\n")
    return root
end

function d1_test_run(root)
    output = joinpath(root, "outputFiles", "DE-Hai", "netCDF")
    mkpath(output)
    write(joinpath(output, "one.nc"), "scientific-output")
    d1_test_file(root, "run.log", "complete\n")
    d1_test_file(root, joinpath("DE-Hai", "DE-Hai_init.nc"), "initial")
    d1_test_file(root, joinpath("DE-Hai", "job_options_file.txt"), "options")
    d1_test_file(root, "model_params.nml", "parameters")
    d1_test_file(root, joinpath("DE-Hai", "rsfile.nc"), "restart")
    return root
end

function d1_test_seal(root; events = 2, overrides = Dict{String,Any}())
    schema = TOML.parsefile(D1_RAW_SCHEMA)
    capture = write_d1_test_capture(
        joinpath(root, "capture"),
        schema;
        events,
        overrides,
    )
    driver_patch = d1_test_file(root, "driver.patch")
    n_processes_patch = d1_test_file(root, "n_processes.patch")
    source_commit = repeat("a", 40)
    instrumentation = joinpath(root, "instrumentation.toml")
    open(instrumentation, "w") do io
        TOML.print(
            io,
            Dict(
                "contract_version" => "stage_d1_v1",
                "field_count" => length(schema["field"]),
                "source_commit" => source_commit,
                "driver_patch_sha256" => d1_test_sha(driver_patch),
                "n_processes_patch_sha256" =>
                    d1_test_sha(n_processes_patch),
                "stage_c_receipt_sha256" => repeat("b", 64),
                "scientific_scope" => "spinfast=1 mineral/no-moss acceptance; moss budget deferred",
                "supplemental_caveat_sha256" => repeat("f", 64),
            );
            sorted = true,
        )
    end
    comparison = d1_test_file(
        root,
        "nonperturbation.log",
        "NetCDF inventory: reference=1 candidate=1 modeled_reference=1 modeled_candidate=1 compared=1\n" *
        "one.nc: PASS variable=one\n",
    )
    correction_patch = d1_test_file(root, "correction.patch")
    pristine_source = d1_test_file(root, "pristine-ctemStateVars.f90", "corrected")
    instrumented_source =
        d1_test_file(root, "instrumented-ctemStateVars.f90", "corrected")
    pristine = d1_test_run(joinpath(root, "pristine"))
    instrumented = d1_test_run(joinpath(root, "instrumented"))
    authority = joinpath(root, "base-source-authority.toml")
    open(authority, "w") do io
        TOML.print(
            io,
            Dict(
                "schema_version" => 1,
                "kind" => "classic_stage_d1_base_source_authority",
                "status" => "accepted",
                "source_commit" => source_commit,
                "source_archive_sha256" => repeat("c", 64),
                "source_tree_sha256" => repeat("d", 64),
                "stage_c_receipt_sha256" => repeat("b", 64),
            );
            sorted = true,
        )
    end
    seal = joinpath(root, "evidence-seal.toml")
    StageD1EvidenceSeal.record_d1_evidence_receipt(
        seal;
        capture_root = capture,
        schema_path = D1_RAW_SCHEMA,
        instrumentation_receipt_path = instrumentation,
        driver_patch_path = driver_patch,
        n_processes_patch_path = n_processes_patch,
        correction_patch_path = correction_patch,
        pristine_source_path = pristine_source,
        instrumented_source_path = instrumented_source,
        raw_validator_path = joinpath(
            @__DIR__,
            "..",
            "stage_d1_snapshots",
            "raw_evidence_validator.jl",
        ),
        comparator_path = d1_test_file(root, "comparator.jl"),
        raw_validation_report_path = d1_test_file(root, "validation.log", "pass\n"),
        nonperturbation_report_path = comparison,
        pristine_root = pristine,
        instrumented_root = instrumented,
        pristine_executable = d1_test_file(root, "pristine.exe"),
        instrumented_executable = d1_test_file(root, "instrumented.exe"),
        pristine_make_clean_log_path = d1_test_file(root, "pristine-clean.log"),
        pristine_make_log_path = d1_test_file(root, "pristine-make.log"),
        instrumented_make_clean_log_path =
            d1_test_file(root, "instrumented-clean.log"),
        instrumented_make_log_path = d1_test_file(root, "instrumented-make.log"),
        container_authority_path = d1_test_file(root, "container-authority.toml"),
        expected_events = events,
        expected_fields = length(schema["field"]),
        expected_outputs = 1,
        source_commit,
        year = 2000,
    )
    return (; seal, capture, correction_patch, authority)
end

function generate_d1_test_bundle(
    output,
    capture,
    trajectory_schema,
    raw_schema,
    seal;
    base_source_authority_path = ClassicStageD1TrajectoryGenerator.DEFAULT_BASE_SOURCE_AUTHORITY,
)
    receipt = TOML.parsefile(seal)
    return ClassicStageD1TrajectoryGenerator._generate_stage_d1_trajectory_bundle(
        output,
        capture,
        trajectory_schema,
        raw_schema,
        seal;
        base_source_authority_path,
        expected_authority_sha256 = d1_test_sha(base_source_authority_path),
        expected_schema_sha256 = d1_test_sha(trajectory_schema),
        expected_site = get(receipt, "site", "DE-Hai"),
        expected_year = get(receipt, "year", 2000),
        expected_events = get(receipt, "event_count", 2),
        require_complete = false,
    )
end

@testset "Stage D1 trajectory generator seals a replayable 342-field bundle" begin
    mktempdir() do directory
        fixture = d1_test_seal(directory)
        @test StageD1EvidenceSeal.verify_d1_evidence_receipt(fixture.seal).ok
        output = joinpath(directory, "bundle")

        generate_d1_test_bundle(
            output,
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )

        report = ClassicTrajectoryBundle.validate_bundle(
            output,
            D1_TRAJECTORY_SCHEMA,
        )
        @test report.ok
        @test report.manifest["contract_version"] == "stage_d1_v1"
        @test report.manifest["provenance"]["evidence_seal_sha256"] ==
              d1_test_sha(fixture.seal)
        @test report.manifest["evidence"]["event_count"] == 2
        @test report.manifest["evidence"]["field_count"] == 332
        @test report.manifest["trajectory"]["evidence_status"] == "partial"
        @test length(report.manifest["field"]) == 103
        @test length(report.manifest["step"][1]["field"]) == 239
        @test length(report.manifest["field"]) +
              length(report.manifest["step"][1]["field"]) == 342

        replay = ClassicTrajectoryBundle.open_replay(
            output,
            D1_TRAJECTORY_SCHEMA,
        )
        @test length(replay.steps) == 2
        @test replay.steps[1].time_start == DateTime(2000, 1, 1)
        @test replay.steps[2].time_end == DateTime(2000, 1, 3)
        @test haskey(replay.initial_state, "pre.ammonium_nitrogen")
        @test haskey(
            replay.steps[1].drivers,
            "forcing.plant_green_leaf_nitrogen",
        )
        @test haskey(
            replay.steps[1].audit_diagnostics,
            "audit.coupled_nitrogen_budget_residual",
        )

        @test_throws ArgumentError generate_d1_test_bundle(
            output,
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )

        stale_schema = joinpath(directory, "stale-raw-schema.toml")
        write(stale_schema, read(D1_RAW_SCHEMA, String) * "\n")
        @test_throws ArgumentError generate_d1_test_bundle(
            joinpath(directory, "stale-schema-bundle"),
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            stale_schema,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )

        write(fixture.correction_patch, "mutated")
        @test_throws ArgumentError generate_d1_test_bundle(
            joinpath(directory, "mutated-seal-bundle"),
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )
    end
end

@testset "Stage D1 trajectory generation rejects an unsealed authority" begin
    mktempdir() do directory
        output = joinpath(directory, "bundle")
        seal = joinpath(directory, "evidence-seal.toml")
        write(
            seal,
            "schema_version = 1\n" *
            "kind = \"classic_stage_d1_raw_evidence_seal\"\n" *
            "status = \"unsealed\"\n",
        )
        @test_throws ArgumentError generate_d1_test_bundle(
            output,
            joinpath(directory, "capture"),
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            seal,
        )
        @test !ispath(output)
    end
end



function d1_worked_budget_overrides()
    pft_and_bare(values...) = [values...; zeros(13 - length(values))]
    pft(values...) = [values...; zeros(12 - length(values))]
    return Dict{String,Any}(
        "forcing.fcancmx" => pft(0.5),
        "intermediate.after_nitrogen_initialization_ammonium_nitrogen" =>
            pft_and_bare(10.0, zeros(11)..., 20.0),
        "post.ammonium_nitrogen" =>
            pft_and_bare(15.0, zeros(11)..., 26.25),
        "intermediate.after_nitrogen_initialization_nitrate_nitrogen" =>
            pft_and_bare(5.0, zeros(11)..., 10.0),
        "post.nitrate_nitrogen" =>
            pft_and_bare(7.0, zeros(11)..., 14.75),
        "intermediate.after_nitrogen_initialization_nlitr_nitrogen" =>
            pft_and_bare(7.0),
        "intermediate.after_nitrogen_initialization_soil_nitrogen" =>
            pft_and_bare(8.0),
        "post.nlitr_nitrogen" => pft_and_bare(10.0),
        "post.soil_nitrogen" => pft_and_bare(12.0),
        "intermediate.after_nitrogen_initialization_plant_green_leaf_nitrogen" =>
            pft(1.0),
        "intermediate.after_nitrogen_initialization_plant_brown_leaf_nitrogen" =>
            pft(1.0),
        "intermediate.after_nitrogen_initialization_plant_stem_nitrogen" =>
            pft(1.0),
        "intermediate.after_nitrogen_initialization_plant_root_nitrogen" =>
            pft(1.0),
        "post.plant_green_leaf_nitrogen" => pft(10.0),
        "audit.nvolveg" => pft_and_bare(1.0, zeros(11)..., 1.0),
        "audit.nitrifveg" => pft_and_bare(2.0, zeros(11)..., 3.0),
        "audit.no_nitveg" => pft_and_bare(0.5, zeros(11)..., 0.25),
        "audit.n2o_nitveg" => pft_and_bare(0.25, zeros(11)..., 0.5),
        "audit.nmineralveg_litr" =>
            pft_and_bare(4.0, zeros(11)..., 5.0),
        "audit.nmineralveg_humus" =>
            pft_and_bare(2.0, zeros(11)..., 1.0),
        "audit.nimmobilveg_nh4" =>
            pft_and_bare(1.0, zeros(11)..., 2.0),
        "audit.nimmobilveg_no3" =>
            pft_and_bare(0.25, zeros(11)..., 0.5),
        "audit.nuptakeveg_p_nh4" => pft(0.5),
        "audit.nuptakeveg_a_actl_nh4" => pft(0.25),
        "audit.nuptakeveg_p_no3" => pft(0.2),
        "audit.nuptakeveg_a_actl_no3" => pft(0.3),
        "audit.denitveg" => pft_and_bare(1.0, zeros(11)..., 0.5),
        "audit.nleachveg" => pft_and_bare(0.5, zeros(11)..., 1.0),
        "audit.bnf_nat" => pft(1.0),
        "audit.bnf_ant" => pft(2.0),
        "audit.nlitrveg_l" => pft(0.5),
        "audit.nlitrveg_s" => pft(0.25),
        "audit.nlitrveg_r" => pft(0.25),
        "audit.bnf_free" => pft_and_bare(2.0),
        "audit.bnf_tot" => pft_and_bare(5.0),
    )
end

@testset "Stage D1 trajectory derives independent nitrogen budgets" begin
    mktempdir() do directory
        fixture = d1_test_seal(
            directory;
            events = 1,
            overrides = d1_worked_budget_overrides(),
        )
        output = joinpath(directory, "budget-bundle")
        generate_d1_test_bundle(
            output,
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )
        replay =
            ClassicTrajectoryBundle.open_replay(output, D1_TRAJECTORY_SCHEMA)
        audits = only(replay.steps).audit_diagnostics

        @test vec(audits["audit.ammonium_nitrogen_budget_residual"])[
            [1, 13]
        ] == [4.5, 7.0]
        @test vec(audits["audit.nitrate_nitrogen_budget_residual"])[
            [1, 13]
        ] == [2.25, 3.75]
        @test audits["audit.plant_nitrogen_budget_residual"][1, 1] == 2.75
        @test vec(audits["audit.organic_nitrogen_budget_residual"])[
            [1, 13]
        ] == [8.75, 3.5]
        @test only(audits["audit.coupled_nitrogen_budget_residual"]) == 16.25
        @test all(
            iszero,
            audits["audit.ammonium_nitrogen_budget_residual"][1, 2:12],
        )
        @test all(
            iszero,
            audits["audit.nitrate_nitrogen_budget_residual"][1, 2:12],
        )
    end
end





@testset "Stage D1 trajectory generator fails closed on chronology and state drift" begin
    mktempdir() do directory
        fixture = d1_test_seal(directory)
        day = joinpath(
            fixture.capture,
            "daily",
            "event_00000002.raw",
            "forcing.day_of_year.bin",
        )
        write(day, Int32[1])
        @test_throws ArgumentError generate_d1_test_bundle(
            joinpath(directory, "duplicate-day-bundle"),
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )
    end

    mktempdir() do directory
        fixture = d1_test_seal(directory)
        pre = joinpath(
            fixture.capture,
            "daily",
            "event_00000002.raw",
            "pre.ammonium_nitrogen.bin",
        )
        values = read(pre)
        values[1] = 0x01
        write(pre, values)
        @test_throws ArgumentError generate_d1_test_bundle(
            joinpath(directory, "discontinuous-state-bundle"),
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )
    end

    mktempdir() do directory
        fixture = d1_test_seal(directory)
        authority = TOML.parsefile(fixture.authority)
        authority["stage_c_receipt_sha256"] = repeat("e", 64)
        open(fixture.authority, "w") do io
            TOML.print(io, authority; sorted = true)
        end
        @test_throws ArgumentError generate_d1_test_bundle(
            joinpath(directory, "stale-authority-bundle"),
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )
    end
end



@testset "Stage D1 trajectory generator enforces acceptance configuration" begin
    mutations = (
        ("static.spinfast", Int32(0)),
        ("static.peatland_type", Int32(1)),
        ("static.moss_type", Int32(1)),
        ("static.mineral_mask", Int32(0)),
        ("static.deltat", 0.5),
        ("forcing.fcancmx", -0.1),
        ("forcing.fcancmx", NaN),
        ("forcing.fcancmx", 0.1),
    )
    for (name, value) in mutations
        mktempdir() do directory
            override =
                name == "forcing.fcancmx" && value == 0.1 ?
                fill(0.1, 12) : value
            fixture = d1_test_seal(
                directory;
                overrides = Dict{String,Any}(name => override),
            )
            @test_throws ArgumentError generate_d1_test_bundle(
                joinpath(directory, "invalid-config-bundle"),
                fixture.capture,
                D1_TRAJECTORY_SCHEMA,
                D1_RAW_SCHEMA,
                fixture.seal;
                base_source_authority_path = fixture.authority,
            )
        end
    end
end



@testset "Stage D1 exact-bit invariants use sealed fixtures" begin
    for (name, override) in (
        ("static.zero", event -> event == 1 ? 0.0 : -0.0),
        ("initial.delzw", event -> event == 1 ? 0.0 : -0.0),
    )
        mktempdir() do directory
            fixture = d1_test_seal(
                directory;
                overrides = Dict{String,Any}(name => override),
            )
            @test StageD1EvidenceSeal.verify_d1_evidence_receipt(fixture.seal).ok
            @test_throws ArgumentError generate_d1_test_bundle(
                joinpath(directory, "bit-drift-bundle"),
                fixture.capture,
                D1_TRAJECTORY_SCHEMA,
                D1_RAW_SCHEMA,
                fixture.seal;
                base_source_authority_path = fixture.authority,
            )
        end
    end
end

@testset "Stage D1 preserves nonzero inherited Stage C audits" begin
    mktempdir() do directory
        schema = TOML.parsefile(D1_RAW_SCHEMA)
        by_name = Dict(field["name"] => field for field in schema["field"])
        overrides = Dict{String,Any}(
            "pre.litrmass" => fill(-1.0, prod(by_name["pre.litrmass"]["shape"])),
            "pre.soilcmas" => fill(-1.0, prod(by_name["pre.soilcmas"]["shape"])),
            "audit.turbation_delta_litter" =>
                ones(prod(by_name["audit.turbation_delta_litter"]["shape"])),
            "audit.turbation_delta_soil" =>
                ones(prod(by_name["audit.turbation_delta_soil"]["shape"])),
        )
        fixture = d1_test_seal(directory; events = 1, overrides)
        output = joinpath(directory, "stage-c-audits")
        generate_d1_test_bundle(
            output,
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )
        audits = only(
            ClassicTrajectoryBundle.open_replay(output, D1_TRAJECTORY_SCHEMA).steps,
        ).audit_diagnostics
        for name in (
            "audit.litter_clamp_correction",
            "audit.soil_clamp_correction",
            "audit.turbation_litter_column_residual",
            "audit.turbation_soil_column_residual",
        )
            @test any(!iszero, audits[name])
        end
    end
end

@testset "Stage D1 public seam cannot inject synthetic authority" begin
    mktempdir() do directory
        fixture = d1_test_seal(directory)
        @test_throws ArgumentError generate_stage_d1_trajectory_bundle(
            joinpath(directory, "public-bundle"),
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal,
        )
    end
end






@testset "Stage D1 recurrent continuity is exact-bit on sealed input" begin
    mktempdir() do directory
        zero13(event) = event == 1 ? zeros(13) : fill(-0.0, 13)
        fixture = d1_test_seal(
            directory;
            overrides = Dict{String,Any}(
                "post.ammonium_nitrogen" => (_ -> zeros(13)),
                "pre.ammonium_nitrogen" => zero13,
            ),
        )
        @test StageD1EvidenceSeal.verify_d1_evidence_receipt(fixture.seal).ok
        @test_throws ArgumentError generate_d1_test_bundle(
            joinpath(directory, "recurrent-bit-drift"),
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )
    end
end

@testset "Stage D1-specific bundle verifier rejects publication mutations" begin
    mktempdir() do directory
        fixture = d1_test_seal(directory; events = 1)
        output = joinpath(directory, "verified-bundle")
        generate_d1_test_bundle(
            output,
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )
        validate() =
            ClassicStageD1TrajectoryBundleValidator.validate_stage_d1_trajectory_bundle(
                output,
                D1_TRAJECTORY_SCHEMA;
                expected_events = 1,
            )
        @test validate().ok

        index_path = joinpath(output, "evidence", "sealed_event_index.toml")
        index_bytes = read(index_path)
        write(index_path, [index_bytes; UInt8('\n')])
        @test !validate().ok
        write(index_path, index_bytes)

        manifest_path = joinpath(output, "manifest.toml")
        manifest_bytes = read(manifest_path)
        manifest = TOML.parse(String(manifest_bytes))
        manifest["oracle_kind"] = "forged"
        open(manifest_path, "w") do io
            TOML.print(io, manifest; sorted = true)
        end
        @test !validate().ok
        write(manifest_path, manifest_bytes)

        write(joinpath(output, "payloads", "extra.bin"), UInt8[0x00])
        @test !validate().ok
    end
end



@testset "Stage D1 verifier binds fixed records and site/year semantics" begin
    mktempdir() do directory
        fixture = d1_test_seal(directory; events = 1)
        output = joinpath(directory, "semantic-bundle")
        generate_d1_test_bundle(
            output,
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )
        validate() =
            ClassicStageD1TrajectoryBundleValidator.validate_stage_d1_trajectory_bundle(
                output,
                D1_TRAJECTORY_SCHEMA;
                expected_events = 1,
            )
        @test validate().ok
        index_path = joinpath(output, "evidence", "sealed_event_index.toml")
        manifest_path = joinpath(output, "manifest.toml")

        index = TOML.parsefile(index_path)
        index["fixed_direct_field_sha256"] = repeat("0", 64)
        open(index_path, "w") do io
            TOML.print(io, index; sorted = true)
        end
        manifest = TOML.parsefile(manifest_path)
        manifest["evidence"]["sealed_event_index_sha256"] = d1_test_sha(index_path)
        open(manifest_path, "w") do io
            TOML.print(io, manifest; sorted = true)
        end
        @test !validate().ok

        index["fixed_direct_field_sha256"] =
            ClassicStageD1TrajectoryBundleValidator.direct_field_digest(
                manifest["field"],
            )
        index["site"] = "CA-Mer"
        open(index_path, "w") do io
            TOML.print(io, index; sorted = true)
        end
        manifest["evidence"]["sealed_event_index_sha256"] = d1_test_sha(index_path)
        open(manifest_path, "w") do io
            TOML.print(io, manifest; sorted = true)
        end
        @test !validate().ok

        index["site"] = "DE-Hai"
        open(index_path, "w") do io
            TOML.print(io, index; sorted = true)
        end
        manifest["evidence"]["sealed_event_index_sha256"] = d1_test_sha(index_path)
        manifest["trajectory"]["year"] = 1999
        open(manifest_path, "w") do io
            TOML.print(io, manifest; sorted = true)
        end
        @test !validate().ok
    end
end



@testset "Stage D1 verifier anchors coordinated fixed mutations to raw event 1" begin
    mktempdir() do directory
        fixture = d1_test_seal(directory; events = 1)
        output = joinpath(directory, "fixed-mutation-bundle")
        generate_d1_test_bundle(
            output,
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )
        manifest_path = joinpath(output, "manifest.toml")
        index_path = joinpath(output, "evidence", "sealed_event_index.toml")
        manifest = TOML.parsefile(manifest_path)
        record = first(manifest["field"])
        payload = joinpath(output, record["path"])
        bytes = read(payload)
        bytes[1] = xor(bytes[1], 0x01)
        write(payload, bytes)
        record["sha256"] = d1_test_sha(payload)
        index = TOML.parsefile(index_path)
        index["fixed_direct_field_sha256"] =
            ClassicStageD1TrajectoryBundleValidator.direct_field_digest(
                manifest["field"],
            )
        open(index_path, "w") do io
            TOML.print(io, index; sorted = true)
        end
        manifest["evidence"]["sealed_event_index_sha256"] = d1_test_sha(index_path)
        open(manifest_path, "w") do io
            TOML.print(io, manifest; sorted = true)
        end
        report =
            ClassicStageD1TrajectoryBundleValidator.validate_stage_d1_trajectory_bundle(
                output,
                D1_TRAJECTORY_SCHEMA;
                expected_events = 1,
            )
        @test !report.ok
        seal = TOML.parsefile(joinpath(output, "evidence", "evidence-seal.toml"))
        raw_schema = TOML.parsefile(seal["validation"]["schema"]["path"])
        @test index["fixed_direct_field_sha256"] !=
              ClassicStageD1TrajectoryBundleValidator.raw_fixed_digest(
            seal["validation"]["capture_path"],
            raw_schema,
            manifest["field"],
        )
    end
end





@testset "Stage D1 trajectory derives and applies the exact inter-call litter-N transfer" begin
    mktempdir() do directory
        event_value(event) = begin
            values = zeros(13)
            values[4] = event == 1 ? 1.0 : nextfloat(1.0)
            values
        end
        fixture = d1_test_seal(
            directory;
            overrides = Dict{String,Any}(
                "pre.nlitr_nitrogen" => event_value,
                "post.nlitr_nitrogen" => event_value,
            ),
        )
        output = joinpath(directory, "intercall-bundle")
        generate_d1_test_bundle(
            output,
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )
        replay = ClassicTrajectoryBundle.open_replay(output, D1_TRAJECTORY_SCHEMA)
        name = "forcing.intercall_nlitr_nitrogen_delta"
        first_delta = replay.steps[1].drivers[name]
        second_delta = replay.steps[2].drivers[name]
        @test all(iszero, first_delta)
        @test all(!signbit, first_delta)
        @test count(!iszero, second_delta) == 1
        @test vec(second_delta)[4] == nextfloat(1.0) - 1.0
        @test reinterpret(UInt64, 1.0 + vec(second_delta)[4]) ==
              reinterpret(UInt64, nextfloat(1.0))
        manifest = TOML.parsefile(joinpath(output, "manifest.toml"))
        @test manifest["intercall_transfer"]["recurrent_state_replacement"] == false
        @test manifest["intercall_transfer"]["application_phase"] ==
              "outer_class_between_d1_calls"
    end
end






@testset "Stage D1 verifier anchors coordinated inter-call mutations to raw evidence" begin
    mktempdir() do directory
        event_value(event) = begin
            values = zeros(13)
            values[4] = event == 1 ? 1.0 : nextfloat(1.0)
            values
        end
        fixture = d1_test_seal(
            directory;
            overrides = Dict{String,Any}(
                "pre.nlitr_nitrogen" => event_value,
                "post.nlitr_nitrogen" => event_value,
            ),
        )
        output = joinpath(directory, "mutated-intercall-bundle")
        generate_d1_test_bundle(
            output,
            fixture.capture,
            D1_TRAJECTORY_SCHEMA,
            D1_RAW_SCHEMA,
            fixture.seal;
            base_source_authority_path = fixture.authority,
        )
        manifest_path = joinpath(output, "manifest.toml")
        index_path = joinpath(output, "evidence", "sealed_event_index.toml")
        manifest = TOML.parsefile(manifest_path)
        second = manifest["step"][2]
        record = only(filter(
            field -> field["name"] == "forcing.intercall_nlitr_nitrogen_delta",
            second["field"],
        ))
        payload = joinpath(output, record["path"])
        values = reinterpret(Float64, read(payload))
        values[4] = 0.0
        write(payload, values)
        record["sha256"] = d1_test_sha(payload)
        index = TOML.parsefile(index_path)
        index["event"][2]["copied_direct_field_sha256"] =
            ClassicStageD1TrajectoryBundleValidator.direct_field_digest(
                second["field"],
            )
        open(index_path, "w") do io
            TOML.print(io, index; sorted = true)
        end
        manifest["evidence"]["sealed_event_index_sha256"] = d1_test_sha(index_path)
        open(manifest_path, "w") do io
            TOML.print(io, manifest; sorted = true)
        end
        report =
            ClassicStageD1TrajectoryBundleValidator.validate_stage_d1_trajectory_bundle(
                output,
                D1_TRAJECTORY_SCHEMA;
                expected_events = 2,
            )
        @test !report.ok
        @test any(
            issue -> occursin("inter-call transfer", issue),
            report.issues,
        )
    end
end



