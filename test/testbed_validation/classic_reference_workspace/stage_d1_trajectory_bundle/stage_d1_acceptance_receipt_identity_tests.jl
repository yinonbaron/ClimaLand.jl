include("stage_d1_acceptance_receipt_tests.jl")

function final_identity()
    return (;
        manifest_sha = repeat("4", 64),
        schema_sha = repeat("3", 64),
        publication_sha = repeat("5", 64),
        bundle_tree_sha = repeat("6", 64),
        evidence_seal_sha = repeat("7", 64),
        oracle_kind = "fresh_local_fortran",
        published_output_parity_claimed = false,
        site = "DE-Hai",
        year = 2000,
        event_count = 366,
    )
end

@testset "D1 acceptance receipt binds validated evidence scope" begin
    mktempdir() do directory
        fixture = final_fixture_v3()
        identity = final_identity()
        output = joinpath(directory, "acceptance.toml")
        D1FinalReceiptV3.write_stage_d1_acceptance_receipt(
            output,
            fixture.report,
            fixture.evaluation,
            fixture.tolerance,
            fixture.authorities,
            identity,
        )
        receipt = TOML.parsefile(output)
        @test receipt["oracle_kind"] == "fresh_local_fortran"
        @test receipt["published_output_parity_claimed"] == false
        @test receipt["site"] == "DE-Hai"
        @test receipt["year"] == 2000
        @test receipt["event_count"] == 366
        @test receipt["scope_caveat"] ==
              "DE-Hai/2000 fresh-local oracle parity is not published-output parity"
        @test receipt["evidence"] == Dict(
            "manifest_sha256" => identity.manifest_sha,
            "trajectory_schema_sha256" => identity.schema_sha,
            "publication_receipt_sha256" => identity.publication_sha,
            "bundle_tree_sha256" => identity.bundle_tree_sha,
            "evidence_seal_sha256" => identity.evidence_seal_sha,
        )

        for mutation in (
            merge(identity, (; oracle_kind = "published_output")),
            merge(identity, (; published_output_parity_claimed = true)),
            merge(identity, (; site = "CA-Mer")),
            merge(identity, (; year = 2001)),
            merge(identity, (; event_count = 365)),
            merge(identity, (; evidence_seal_sha = "invalid")),
        )
            @test_throws ArgumentError D1FinalReceiptV3.write_stage_d1_acceptance_receipt(
                joinpath(directory, "rejected-$(hash(mutation)).toml"),
                fixture.report,
                fixture.evaluation,
                fixture.tolerance,
                fixture.authorities,
                mutation,
            )
        end
    end
end
