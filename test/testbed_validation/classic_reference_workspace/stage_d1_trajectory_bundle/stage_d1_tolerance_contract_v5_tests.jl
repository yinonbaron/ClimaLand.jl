include("stage_d1_tolerance_contract_v4_tests.jl")

@testset "D1 v2 rejects forged relative ULP and per-event witnesses" begin
    mktempdir() do directory
        fixture = v3_fixture(directory)

        receipt = TOML.parsefile(fixture.receipt_path)
        seasonal = only(
            record for record in receipt["state"] if
            record["name"] == "post.litrmass"
        )
        seasonal["maximum_relative_error"] = eps(1.0)
        @test_throws ArgumentError D1ContractV2.load_stage_d1_tolerance_contract(
            v2_rebound_contract(
                directory,
                fixture.contract_path,
                receipt,
                "relative-value",
            ),
            D1_SCHEMA_V2;
            evidence_root = directory,
        )

        receipt = TOML.parsefile(fixture.receipt_path)
        seasonal = only(
            record for record in receipt["state"] if
            record["name"] == "post.litrmass"
        )
        seasonal["maximum_ulp_error"] = "1"
        @test_throws ArgumentError D1ContractV2.load_stage_d1_tolerance_contract(
            v2_rebound_contract(
                directory,
                fixture.contract_path,
                receipt,
                "ulp-value",
            ),
            D1_SCHEMA_V2;
            evidence_root = directory,
        )

        receipt = TOML.parsefile(fixture.receipt_path)
        detail = receipt["step"][1]["state_details"]["post.litrmass"]
        detail["ulp_linear_index"] = 261
        @test_throws ArgumentError D1ContractV2.load_stage_d1_tolerance_contract(
            v2_rebound_contract(
                directory,
                fixture.contract_path,
                receipt,
                "step-index",
            ),
            D1_SCHEMA_V2;
            evidence_root = directory,
        )

        receipt = TOML.parsefile(fixture.receipt_path)
        detail = receipt["step"][1]["state_details"]["post.litrmass"]
        detail["absolute_reference"] = Inf
        @test_throws ArgumentError D1ContractV2.load_stage_d1_tolerance_contract(
            v2_rebound_contract(
                directory,
                fixture.contract_path,
                receipt,
                "nonfinite-reference",
            ),
            D1_SCHEMA_V2;
            evidence_root = directory,
        )
    end
end

@testset "D1 v2 exact-zero tolerance rejects signed-zero drift" begin
    schema = TOML.parsefile(D1_SCHEMA_V2)
    report = v2_report(schema)
    field = "post.litrmass"
    summary = (;
        maximum_absolute_error = 0.0,
        absolute_event = 2,
        absolute_linear_index = 1,
        absolute_actual = -0.0,
        absolute_reference = 0.0,
        maximum_relative_error = 0.0,
        relative_event = 2,
        relative_linear_index = 1,
        relative_actual = -0.0,
        relative_reference = 0.0,
        maximum_ulp_error = UInt64(1),
        ulp_event = 2,
        ulp_linear_index = 1,
        ulp_actual = -0.0,
        ulp_reference = 0.0,
        all_finite = true,
        all_bits_exact = false,
    )
    seasonal_summary = merge(summary, (;
        absolute_event = 1,
        absolute_actual = 0.0,
        absolute_reference = 0.0,
        relative_event = 1,
        relative_actual = 0.0,
        relative_reference = 0.0,
    ))
    steps = copy(report.steps)
    second = steps[2]
    state_summaries = copy(second.state_summaries)
    state_summaries[field] = summary
    steps[2] = merge(second, (; state_summaries))
    state_maxima = copy(report.state_maxima)
    state_maxima[field] = seasonal_summary
    drifted = merge(report, (; steps, state_maxima))
    fields = Main.ClassicStageD1ToleranceContract.field_inventories(schema)
    tolerances = (;
        state = Dict(name => 0.0 for name in fields.state),
        checkpoint = Dict(name => 0.0 for name in fields.checkpoint),
        audit = Dict(name => 0.0 for name in fields.audit),
        field_element_counts = D1ContractV2.field_element_counts(schema),
        sha256 = repeat("a", 64),
    )
    evaluation = D1ContractV2.evaluate_stage_d1_replay(
        drifted,
        tolerances,
    )
    @test !evaluation.ok
    failure = only(evaluation.failure_localization)
    @test failure["family"] == "state"
    @test failure["field"] == field
    @test failure["event"] == 2
    @test failure["linear_index"] == 1
end
