using Test
import TOML

include("trajectory_publication_receipt.jl")
using .ClassicStageD1TrajectoryPublicationReceipt

@testset "Stage D1 publication receipt independently seals the moved tree" begin
    mktempdir() do directory
        bundle = joinpath(directory, "bundle")
        mkpath(bundle)
        manifest_path = joinpath(bundle, "manifest.toml")
        open(manifest_path, "w") do io
            TOML.print(
                io,
                Dict(
                    "trajectory" => Dict("site" => "DE-Hai", "year" => 2000),
                    "step" => [Dict("index" => 1)],
                    "fixed_record_count" => 103,
                    "per_step_record_count" => 239,
                    "total_payload_count" => 342,
                );
                sorted = true,
            )
        end
        schema = joinpath(directory, "schema.toml")
        seal = joinpath(directory, "evidence-seal.toml")
        write(schema, "schema_version = 1\n")
        write(seal, "status = \"sealed\"\n")
        receipt = joinpath(directory, "publication-receipt.toml")
        report = (; ok = true)

        record_publication_receipt(receipt, bundle, schema, seal, report)
        verification = verify_publication_receipt(receipt)
        @test verification.ok
        @test verification.receipt["status"] == "sealed"
        @test verification.receipt["site"] == "DE-Hai"
        @test verification.receipt["year"] == 2000
        @test verification.receipt["fixed_record_count"] == 103
        @test verification.receipt["per_step_record_count"] == 239
        @test verification.receipt["total_payload_count"] == 342
        @test_throws ErrorException record_publication_receipt(
            receipt,
            bundle,
            schema,
            seal,
            report,
        )

        write(joinpath(bundle, "unexpected"), "mutation")
        @test !verify_publication_receipt(receipt).ok
    end
end

