using Test
import SHA
import TOML

const STAGE_C_TOLERANCE_MODULE_PATH =
    joinpath(@__DIR__, "stage_c_tolerance_contract.jl")
isfile(STAGE_C_TOLERANCE_MODULE_PATH) &&
    !isdefined(Main, :ClassicStageCToleranceContract) &&
    include(STAGE_C_TOLERANCE_MODULE_PATH)

stage_c_contract_sha(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

function write_stage_c_contract_toml(path, table)
    open(path, "w") do io
        TOML.print(io, table; sorted = true)
    end
    return path
end

function stage_c_contract_fields(schema)
    state = Set((
        "post.litrmass",
        "post.soilcmas",
        "post.moss_litter",
        "post.upland_moss_soil_carbon",
        "post.moss_biomass",
        "post.peat_soil_carbon",
        "post.peat_depth",
        "post.delzw",
        "post.soil_depth",
    ),)
    checkpoint = Set(
        field["name"] for
        field in schema["field"] if field["section"] == "reference_state" &&
        startswith(field["name"], "intermediate.")
    )
    flux = Set(
        field["name"] for
        field in schema["field"] if field["section"] == "audit_diagnostics"
    )
    return (; state, checkpoint, flux)
end

function synthetic_stage_c_measurement(
    schema_path,
    site,
    scale,
    step_count,
    bundle_sha,
)
    schema = TOML.parsefile(schema_path)
    fields = stage_c_contract_fields(schema)
    state = Dict(name => scale for name in fields.state)
    checkpoint = Dict(name => 2 * scale for name in fields.checkpoint)
    flux = Dict(name => 3 * scale for name in fields.flux)
    return Dict(
        "schema_version" => 1,
        "contract_version" => "stage_c_v1",
        "site" => site,
        "status" => "measurement_complete",
        "measurement_only" => true,
        "bundle_manifest_sha256" => bundle_sha,
        "trajectory_schema_sha256" => stage_c_contract_sha(schema_path),
        "initialization_count" => 1,
        "recurrent_state_replacements" => 0,
        "step_count" => step_count,
        "state_ok" => false,
        "checkpoint_ok" => false,
        "flux_ok" => false,
        "budget_ok" => true,
        "max_state_error" => maximum(values(state)),
        "max_checkpoint_error" => maximum(values(checkpoint)),
        "max_flux_error" => maximum(values(flux)),
        "max_state_errors" => state,
        "max_checkpoint_errors" => checkpoint,
        "max_flux_errors" => flux,
        "max_compensated_carbon_closure" => 4 * scale,
        "accumulated_drift" => -5 * scale,
        "drift_roundoff_bound" => 100 * scale,
        "drift_roundoff_ratio" => 0.05,
        "roundoff_bound_formula" => "up((2u + gamma_(4n+1)^2) * S_upper)",
        "roundoff_bound_assumptions" => "IEEE binary64 compensated diagnostic over rounded terms",
        "step" => [
            Dict(
                "index" => index,
                "carbon_closure" => 6 * scale,
                "compensated_carbon_closure" => 4 * scale,
                "accumulated_drift" => 0.0,
                "roundoff_ok" => true,
                "roundoff_bound" => 100 * scale,
                "roundoff_ratio" => 0.04,
            ) for index in 1:step_count
        ],
    )
end

function synthetic_stage_c_contract(directory, schema_path)
    sites = (
        ("CA-Mer", 1.0e-15, 365),
        ("CA-WP1", 2.0e-15, 366),
        ("GF-Guy", 4.0e-15, 366),
        ("BR-Sa1", 5.0e-15, 365),
    )
    measurements = Dict{String, Any}[]
    for (index, (site, scale, step_count)) in enumerate(sites)
        bundle_sha = repeat(string(index), 64)
        receipt_path = joinpath(directory, "measurement_$index.toml")
        write_stage_c_contract_toml(
            receipt_path,
            synthetic_stage_c_measurement(
                schema_path,
                site,
                scale,
                step_count,
                bundle_sha,
            ),
        )
        push!(
            measurements,
            Dict(
                "site" => site,
                "evidence_id" => basename(receipt_path),
                "sha256" => stage_c_contract_sha(receipt_path),
                "bundle_manifest_sha256" => bundle_sha,
                "step_count" => step_count,
            ),
        )
    end
    schema = TOML.parsefile(schema_path)
    fields = stage_c_contract_fields(schema)
    records = Dict{String, Any}[]
    for (family, names, observed) in (
        ("state", fields.state, 5.0e-15),
        ("checkpoint", fields.checkpoint, 2 * 5.0e-15),
        ("flux", fields.flux, 3 * 5.0e-15),
    )
        append!(
            records,
            [
                Dict(
                    "family" => family,
                    "name" => name,
                    "observed_maximum_absolute_error" => observed,
                    "safety_factor" => 10.0,
                    "absolute_tolerance" => 10 * observed,
                ) for name in sort!(collect(names))
            ],
        )
    end
    contract = Dict(
        "schema_version" => 1,
        "oracle_contract" => "stage_c_v1",
        "trajectory_schema_sha256" => stage_c_contract_sha(schema_path),
        "rationale" => "Synthetic four-site Stage C tolerance contract.",
        "budget_policy" => "compensated_roundoff_bound",
        "roundoff_bound_formula" => "up((2u + gamma_(4n+1)^2) * S_upper)",
        "roundoff_bound_assumptions" => "IEEE binary64 compensated diagnostic over rounded terms",
        "measurement_receipt" => measurements,
        "field" => records,
    )
    path = joinpath(directory, "tolerances.toml")
    write_stage_c_contract_toml(path, contract)
    return path
end

@testset "checked Stage C tolerances bind the real measurements" begin
    path = joinpath(@__DIR__, "tolerances.toml")
    @test isfile(path)
    if isfile(path)
        contract = TOML.parsefile(path)
        @test contract["trajectory_schema_sha256"] ==
              "7533b45079ea6c7f6103a28e19a4b3781ed6e733eb7ed51953f575dba49724ec"
        measurements = Dict(
            measurement["site"] => measurement for
            measurement in contract["measurement_receipt"]
        )
        @test Set(keys(measurements)) ==
              Set(("BR-Sa1", "CA-Mer", "CA-WP1", "GF-Guy"))
        @test measurements["BR-Sa1"]["sha256"] ==
              "1d9e81792700d6627d1f7cf99dbc0a3fc19bbd8c9b6ffd3396d7b219216f7d83"
        @test measurements["CA-Mer"]["sha256"] ==
              "6ac21ceccb4d1745b4d11e4eb111784dd1f54c576993fcb2748d6abdfcda24c6"
        @test measurements["CA-WP1"]["sha256"] ==
              "7e7d3720222c2f04098f35694560d3d3bdbdaeacb3f51f438862fab42ab7bc89"
        @test measurements["GF-Guy"]["sha256"] ==
              "35910db836bd55f1c24f06941ed41b10086625949607830438c3de89b4e8b3b5"
        @test measurements["CA-Mer"]["bundle_manifest_sha256"] ==
              "69bfb95adbfe3018002dd6a45b80059119ea33deb709fd9e652dac8197171cf4"
        @test measurements["CA-WP1"]["bundle_manifest_sha256"] ==
              "a9c8e2105d793b27445e66b33fbbf24d12b218bb20e4899c818a664120ec2fcf"
        @test measurements["GF-Guy"]["bundle_manifest_sha256"] ==
              "a3348bd3c03b962c9c406edc1a7195b858ed3dfea91ee72baf2c8a452a195242"
        @test measurements["BR-Sa1"]["bundle_manifest_sha256"] ==
              "2032fb2c5c874879e58629a2e871a697ecd638e24888d3439c098a6f320a4d4f"
        @test length(contract["field"]) == 42
        fields = Dict(field["name"] => field for field in contract["field"])
        changed = Dict(
            "post.soilcmas" =>
                ("state", 8.881784197001252e-16, 8.881784197001252e-15),
            "intermediate.after_pool_update_soilcmas" => (
                "checkpoint",
                8.881784197001252e-16,
                8.881784197001252e-15,
            ),
            "intermediate.before_turbation_soilcmas" => (
                "checkpoint",
                8.881784197001252e-16,
                8.881784197001252e-15,
            ),
            "audit.hetrores" =>
                ("flux", 3.1086244689504383e-15, 3.108624468950438e-14),
            "audit.humiftrs" =>
                ("flux", 1.4432899320127035e-15, 1.4432899320127035e-14),
            "audit.litres" =>
                ("flux", 3.1086244689504383e-15, 3.108624468950438e-14),
            "audit.socres" =>
                ("flux", 3.3306690738754696e-16, 3.3306690738754696e-15),
            "audit.soilresp" =>
                ("flux", 3.469446951953614e-18, 3.469446951953614e-17),
            "audit.turbation_delta_soil" =>
                ("flux", 8.881784197001252e-16, 8.881784197001252e-15),
            "audit.turbation_litter_column_residual" =>
                ("flux", 1.3183898417423734e-16, 1.3183898417423734e-15),
            "audit.turbation_soil_column_residual" =>
                ("flux", 2.1094237467877974e-15, 2.1094237467877974e-14),
        )
        @test length(changed) == 11
        for (name, (family, observed, tolerance)) in changed
            @test fields[name] == Dict(
                "family" => family,
                "observed_maximum_absolute_error" => observed,
                "safety_factor" => 10.0,
                "name" => name,
                "absolute_tolerance" => tolerance,
            )
        end
        @test fields["audit.total_soil_respired_step"] == Dict(
            "family" => "flux",
            "observed_maximum_absolute_error" => 3.2526065174565133e-19,
            "safety_factor" => 10.0,
            "name" => "audit.total_soil_respired_step",
            "absolute_tolerance" => 3.2526065174565133e-18,
        )
        @test fields["audit.turbation_delta_litter"] == Dict(
            "family" => "flux",
            "observed_maximum_absolute_error" => 5.551115123125783e-17,
            "safety_factor" => 10.0,
            "name" => "audit.turbation_delta_litter",
            "absolute_tolerance" => 5.551115123125783e-16,
        )
        @test fields["audit.turbation_litter_column_residual"] == Dict(
            "family" => "flux",
            "observed_maximum_absolute_error" => 1.3183898417423734e-16,
            "safety_factor" => 10.0,
            "name" => "audit.turbation_litter_column_residual",
            "absolute_tolerance" => 1.3183898417423734e-15,
        )
    end
end

@testset "Stage C calibration documentation binds the final four-site contract" begin
    readme = read(joinpath(@__DIR__, "README.md"), String)
    @test occursin("Real four-site calibration", readme)
    @test occursin("Bog", readme)
    @test occursin("Fen", readme)
    @test occursin(r"active\s+mineral turbation", readme)
    @test occursin(
        "issue-110-gf-guy-stage-c-diagnostic-v2/measurement_replay_receipt.toml",
        readme,
    )
    @test occursin(
        "issue-110-br-sa1-stage-c-diagnostic-v3/measurement_replay_receipt.toml",
        readme,
    )
    @test occursin(
        "1d9e81792700d6627d1f7cf99dbc0a3fc19bbd8c9b6ffd3396d7b219216f7d83",
        readme,
    )
    @test occursin(
        "810c1a53f38aac6b2c732a2f36ef089b807a5818e66a4d41129c97faef42ee45",
        readme,
    )
    @test occursin(r"final frozen calibration set", readme)
    @test occursin(r"no further widening.*explicit scientific review"s, readme)
end

@testset "Stage C contract roundoff policy is receipt-bound" begin
    if isdefined(Main, :ClassicStageCToleranceContract)
        contract_module = Main.ClassicStageCToleranceContract
        schema_path = joinpath(@__DIR__, "schema.toml")
        mktempdir() do directory
            contract_path = synthetic_stage_c_contract(directory, schema_path)
            forged = TOML.parsefile(contract_path)
            forged["roundoff_bound_formula"] = "unchecked formula"
            write_stage_c_contract_toml(contract_path, forged)
            @test_throws ArgumentError contract_module.load_stage_c_tolerance_contract(
                contract_path,
                schema_path;
                evidence_root = directory,
            )
        end
    end
end

@testset "Stage C tolerances are loaded through a checked public seam" begin
    @test isfile(STAGE_C_TOLERANCE_MODULE_PATH)
    if isfile(STAGE_C_TOLERANCE_MODULE_PATH)
        @test isdefined(Main, :ClassicStageCToleranceContract)
        if isdefined(Main, :ClassicStageCToleranceContract)
            @test isdefined(
                Main.ClassicStageCToleranceContract,
                :load_stage_c_tolerance_contract,
            )
            @test isdefined(
                Main.ClassicStageCToleranceContract,
                :evaluate_stage_c_replay,
            )
        end
    end
end

@testset "Stage C tolerances bind four measurement receipts" begin
    if isdefined(Main, :ClassicStageCToleranceContract)
        contract_module = Main.ClassicStageCToleranceContract
        schema_path = joinpath(@__DIR__, "schema.toml")
        mktempdir() do directory
            contract_path = synthetic_stage_c_contract(directory, schema_path)
            loaded = contract_module.load_stage_c_tolerance_contract(
                contract_path,
                schema_path;
                evidence_root = directory,
            )
            @test Set(getindex.(loaded.measurement_receipts, :site)) ==
                  Set(("BR-Sa1", "CA-Mer", "CA-WP1", "GF-Guy"))
            @test length(loaded.state) == 9
            @test length(loaded.checkpoint) == 8
            @test length(loaded.flux) == 25
            @test loaded.sha256 == stage_c_contract_sha(contract_path)
        end
    end
end

@testset "Stage C measurement roundoff evidence fails closed" begin
    if isdefined(Main, :ClassicStageCToleranceContract)
        contract_module = Main.ClassicStageCToleranceContract
        schema_path = joinpath(@__DIR__, "schema.toml")
        mktempdir() do directory
            contract_path = synthetic_stage_c_contract(directory, schema_path)
            contract = TOML.parsefile(contract_path)
            measurement = first(contract["measurement_receipt"])
            receipt_path = joinpath(directory, measurement["evidence_id"])
            receipt = TOML.parsefile(receipt_path)
            first(receipt["step"])["roundoff_bound"] = -1.0
            write_stage_c_contract_toml(receipt_path, receipt)
            measurement["sha256"] = stage_c_contract_sha(receipt_path)
            write_stage_c_contract_toml(contract_path, contract)

            @test_throws ArgumentError contract_module.load_stage_c_tolerance_contract(
                contract_path,
                schema_path;
                evidence_root = directory,
            )
        end
    end
end

@testset "Stage C tolerances have a reproducible derivation seam" begin
    derivation_path = joinpath(@__DIR__, "derive_stage_c_tolerances.jl")
    @test isfile(derivation_path)
    if isfile(derivation_path)
        include(derivation_path)
        @test isdefined(Main, :derive_stage_c_tolerances)
        @test isdefined(Main, :stage_c_tolerance_derivation_main)
    end
end

@testset "Stage C tolerances derive from the four measurement maps" begin
    if isdefined(Main, :derive_stage_c_tolerances) &&
       isdefined(Main, :ClassicStageCToleranceContract)
        schema_path = joinpath(@__DIR__, "schema.toml")
        mktempdir() do directory
            source_path = synthetic_stage_c_contract(directory, schema_path)
            source = TOML.parsefile(source_path)
            receipt_paths = [
                joinpath(directory, measurement["evidence_id"]) for
                measurement in source["measurement_receipt"]
            ]
            output = joinpath(directory, "derived.toml")
            derive_stage_c_tolerances(
                output,
                directory,
                schema_path,
                receipt_paths;
                safety_factor = 10.0,
            )
            loaded =
                Main.ClassicStageCToleranceContract.load_stage_c_tolerance_contract(
                    output,
                    schema_path;
                    evidence_root = directory,
                )
            @test loaded.state["post.litrmass"] == 5.0e-15 * 10.0
            @test loaded.checkpoint["intermediate.after_pool_update_litrmass"] ==
                  (2 * 5.0e-15) * 10.0
            @test loaded.flux["audit.ltresveg"] == (3 * 5.0e-15) * 10.0
            derived = TOML.parsefile(output)
            @test all(
                !isabspath(measurement["evidence_id"]) for
                measurement in derived["measurement_receipt"]
            )
        end
    end
end

@testset "Stage C replay evaluation applies every per-field ceiling" begin
    if isdefined(Main, :ClassicStageCToleranceContract)
        contract_module = Main.ClassicStageCToleranceContract
        state = Dict("post.litrmass" => 1.0e-14)
        checkpoint = Dict("intermediate.after_pool_update_litrmass" => 2.0e-14)
        flux = Dict("audit.ltresveg" => 3.0e-14)
        tolerances = (;
            state,
            checkpoint,
            flux,
            sha256 = repeat("a", 64),
            budget_policy = "compensated_roundoff_bound",
        )
        step = (;
            index = 1,
            time_start = "2001-01-01T00:00:00",
            time_end = "2001-01-02T00:00:00",
            state_errors = Dict("post.litrmass" => 0.5e-14),
            checkpoint_errors = Dict(
                "intermediate.after_pool_update_litrmass" => 1.0e-14,
            ),
            flux_errors = Dict("audit.ltresveg" => 1.5e-14),
        )
        report = (;
            initialization_count = 1,
            recurrent_state_replacements = 0,
            max_state_errors = step.state_errors,
            max_checkpoint_errors = step.checkpoint_errors,
            max_flux_errors = step.flux_errors,
            budget_ok = true,
            steps = [step],
        )
        evaluated = contract_module.evaluate_stage_c_replay(report, tolerances)
        @test evaluated.ok
        @test evaluated.state_ok
        @test evaluated.checkpoint_ok
        @test evaluated.flux_ok
        @test evaluated.budget_ok
        @test evaluated.lifecycle_ok
        @test isempty(evaluated.failure_localization)
        @test evaluated.tolerance_contract_sha256 == repeat("a", 64)
    end
end
