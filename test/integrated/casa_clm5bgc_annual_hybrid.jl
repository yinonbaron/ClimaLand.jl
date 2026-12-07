using Test

import TOML

include(
    joinpath(@__DIR__, "../clm5bgc_reference/casa_hybrid_annual/workflow.jl"),
)

using .CASACLM5BGCHybridAnnual

function synthetic_annual_series(site)
    layers = 2
    records = 365 * 48
    thickness = [0.4, 0.6]
    reference_pools = zeros(Float64, length(POOL_NAMES), layers, records)
    actual_pools = similar(reference_pools)
    for pool in eachindex(POOL_NAMES), layer in 1:layers, record in 1:records
        seasonal = 1e-4 * sinpi(2 * record / records)
        reference_pools[pool, layer, record] =
            0.01 * pool + 0.001 * layer + seasonal
        actual_pools[pool, layer, record] =
            reference_pools[pool, layer, record] +
            POOL_TOLERANCES[pool] / 2 * sin(record)
    end
    reference_respiration = fill(2e-8, layers, records)
    actual_respiration = copy(reference_respiration)
    for record in 1:records
        actual_respiration[:, record] .+= 5e-15 * cos(record)
    end
    transported_input = fill(1e-9, layers, length(POOL_NAMES), records)
    budget_residual = zeros(Float64, length(BUDGET_NAMES), records)
    for budget in eachindex(BUDGET_NAMES), record in 1:records
        budget_residual[budget, record] =
            budget == 2 ? -2e-9 / (1800 * records) :
            1e-18 * sin(record + budget)
    end
    return AnnualSiteSeries(
        site,
        thickness,
        actual_pools,
        reference_pools,
        actual_respiration,
        reference_respiration,
        transported_input,
        budget_residual,
        2.0001e-9,
    )
end

@testset "annual hybrid no-leap reductions" begin
    series = synthetic_annual_series(first(REFERENCE_SITES))
    reductions = annual_reductions(series)
    @test length(reductions.daily) == 365
    @test length(reductions.monthly) == 12
    @test reductions.daily[1]["first_record"] == 1
    @test reductions.daily[end]["last_record"] == 365 * 48
    @test reductions.monthly[2]["first_day"] == 32
    @test reductions.monthly[2]["last_day"] == 59
    @test reductions.monthly[end]["last_day"] == 365
    @test length(reductions.annual["pool"]) == length(POOL_NAMES)
    @test all(
        haskey(reductions.annual, key) for key in (
            "heterotrophic_respiration_actual_kgC_m2",
            "transported_input_kgC_m2",
            "end_actual_inventory_kgC_m2",
            "minimum_actual_pool_kgC_m3",
            "budget",
        )
    )
    acceptance = annual_acceptance(series)
    @test acceptance.accepted
    @test acceptance.respiration_maximum <= 1e-14
    @test acceptance.maximum_inventory_error <= acceptance.inventory_tolerance
    @test acceptance.minimum_pool > 0
    @test acceptance.maximum_budget_residual <= BUDGET_TOLERANCE
    @test abs(acceptance.cumulative_soil_budget_residual) >
          SOIL_BUDGET_TOLERANCE
    @test acceptance.reconciled_soil_budget_absolute_error <=
          SOIL_BUDGET_TOLERANCE
end

@testset "annual hybrid report and provenance schema" begin
    series = [synthetic_annual_series(site) for site in REFERENCE_SITES]
    mktempdir() do directory
        input_directory = joinpath(directory, "inputs")
        output_directory = joinpath(directory, "output")
        mkpath(input_directory)
        annual_manifest = joinpath(input_directory, "annual_manifest.json")
        litter_manifest =
            joinpath(input_directory, "casa_litter_tape_manifest.toml")
        gate_report = joinpath(
            input_directory,
            "casa_clm5bgc_ten_day_acceptance_report.json",
        )
        input_receipt =
            joinpath(input_directory, "validated_input_receipt.toml")
        forcing_provenance =
            joinpath(input_directory, "forcing_provenance.toml")
        reference_provenance =
            joinpath(input_directory, "reference_provenance.json")
        for path in (
            annual_manifest,
            litter_manifest,
            gate_report,
            input_receipt,
            forcing_provenance,
            reference_provenance,
        )
            open(path, "w") do io
                write(io, basename(path), "\n")
            end
        end
        report_path = write_annual_report(
            output_directory,
            series;
            annual_manifest_path = annual_manifest,
            litter_manifest_path = litter_manifest,
            gate_report_path = gate_report,
            input_receipt_path = input_receipt,
            restart_sha256 = repeat("a", 64),
            casa_site_provenance = [
                Dict(
                    "site" => site,
                    "initial_checkpoint" => Dict(
                        "source" => "checkpoints/$site.hdf5",
                        "sha256" => repeat(string(index), 64),
                    ),
                    "forcing" => [
                        Dict(
                            "source" => "forcing/$site.nc",
                            "sha256" => repeat(string(index + 4), 64),
                        ),
                    ],
                    "calendar_alignment" => "no-leap record endpoints",
                ) for (index, site) in enumerate(REFERENCE_SITES)
            ],
            forcing_provenance_path = forcing_provenance,
            forcing_provenance_sha256 = sha256sum(forcing_provenance),
            reference_run_provenance_path = reference_provenance,
            reference_run_provenance_sha256 = sha256sum(reference_provenance),
            independent_casa_source = "validated pre-historical CASA checkpoint and pinned forcing",
        )
        report = TOML.parsefile(report_path)
        @test basename(report_path) == HYBRID_ANNUAL_REPORT_NAME
        @test report["schema"] == HYBRID_ANNUAL_SCHEMA
        @test report["accepted"]
        @test report["calendar"] == "365_day"
        @test report["day_count"] == 365
        @test report["record_count"] == 365 * 48
        @test report["validation_claim"] == HYBRID_ANNUAL_CLAIM
        @test occursin("independently generated CASA", HYBRID_ANNUAL_CLAIM)
        @test occursin("unchanged", report["tolerance_source"])
        @test report["accepted_restart_sha256"] == repeat("a", 64)
        @test getindex.(report["casa_site_provenance"], "site") ==
              collect(REFERENCE_SITES)
        @test length(
            Set(
                record["initial_checkpoint"]["sha256"] for
                record in report["casa_site_provenance"]
            ),
        ) == length(REFERENCE_SITES)
        @test !haskey(report, "casa_initial_checkpoint_sha256")
        shared_provenance = [
            Dict(
                "site" => site,
                "initial_checkpoint" => Dict(
                    "source" => "checkpoints/shared.hdf5",
                    "sha256" => repeat("d", 64),
                ),
                "forcing" => [
                    Dict(
                        "source" => "forcing/shared.nc",
                        "sha256" => repeat("e", 64),
                    ),
                ],
                "calendar_alignment" => "no-leap record endpoints",
            ) for site in REFERENCE_SITES
        ]
        shared_path = write_annual_report(
            joinpath(directory, "shared"),
            series;
            annual_manifest_path = annual_manifest,
            litter_manifest_path = litter_manifest,
            gate_report_path = gate_report,
            input_receipt_path = input_receipt,
            restart_sha256 = repeat("a", 64),
            casa_site_provenance = shared_provenance,
            forcing_provenance_path = forcing_provenance,
            forcing_provenance_sha256 = sha256sum(forcing_provenance),
            reference_run_provenance_path = reference_provenance,
            reference_run_provenance_sha256 = sha256sum(reference_provenance),
            independent_casa_source = "validated shared CASA checkpoint",
        )
        shared_report = TOML.parsefile(shared_path)
        @test shared_report["casa_provenance_scope"] == "shared"
        @test shared_report["casa_initial_checkpoint_sha256"] == repeat("d", 64)
        for (path_key, sha_key) in (
            ("annual_manifest", "annual_manifest_sha256"),
            ("litter_manifest", "litter_manifest_sha256"),
            ("ten_day_gate_report", "ten_day_gate_report_sha256"),
            ("input_receipt", "input_receipt_sha256"),
            ("forcing_provenance_source", "forcing_provenance_sha256"),
            (
                "reference_run_provenance_source",
                "reference_run_provenance_sha256",
            ),
        )
            packaged = joinpath(dirname(report_path), report[path_key])
            @test isfile(packaged)
            @test sha256sum(packaged) == report[sha_key]
        end
        @test getindex.(report["site"], "site") == collect(REFERENCE_SITES)
        @test all(getindex.(report["site"], "accepted"))
        @test all(length(site["daily"]) == 365 for site in report["site"])
        @test all(length(site["monthly"]) == 12 for site in report["site"])
        @test all(
            isapprox(
                site["soil_budget_raw_residual_kgC_m2"] +
                site["cumulative_numerical_transport_adjustment_kgC_m2"],
                site["soil_budget_reconciled_absolute_error_kgC_m2"],
            ) for site in report["site"]
        )
        @test all(
            Set(keys(site["seasonal_and_cumulative"]["budget"])) ==
            Set(BUDGET_NAMES) for site in report["site"]
        )
        tampered = TOML.parsefile(report_path)
        tampered["site"][1]["soil_budget_reconciled_absolute_error_kgC_m2"] +=
            1e-6
        open(report_path, "w") do io
            TOML.print(io, tampered; sorted = true)
        end
        @test_throws ErrorException validate_annual_report(report_path)
    end
end

@testset "annual hybrid rejects incomplete chronology" begin
    valid = synthetic_annual_series(first(REFERENCE_SITES))
    @test_throws ErrorException AnnualSiteSeries(
        valid.site,
        valid.layer_thickness,
        valid.actual_pools[:, :, 1:(end - 1)],
        valid.reference_pools[:, :, 1:(end - 1)],
        valid.actual_respiration[:, 1:(end - 1)],
        valid.reference_respiration[:, 1:(end - 1)],
        valid.transported_input[:, :, 1:(end - 1)],
        valid.budget_residuals[:, 1:(end - 1)],
        valid.raw_soil_budget_residual,
    )
end

@testset "annual hybrid rejects nonfinite raw soil budget" begin
    valid = synthetic_annual_series(first(REFERENCE_SITES))
    @test_throws ErrorException AnnualSiteSeries(
        valid.site,
        valid.layer_thickness,
        valid.actual_pools,
        valid.reference_pools,
        valid.actual_respiration,
        valid.reference_respiration,
        valid.transported_input,
        valid.budget_residuals,
        NaN,
    )
end
