module CASACLM5BGCHybridAnnual

import SHA
import TOML

export AnnualSiteSeries,
    BUDGET_NAMES,
    BUDGET_TOLERANCE,
    HYBRID_ANNUAL_CLAIM,
    HYBRID_ANNUAL_REPORT_NAME,
    HYBRID_ANNUAL_SCHEMA,
    MONTH_LENGTHS,
    POOL_NAMES,
    POOL_TOLERANCES,
    REFERENCE_SITES,
    SOIL_BUDGET_TOLERANCE,
    annual_acceptance,
    annual_reductions,
    sha256sum,
    validate_annual_series,
    validate_annual_report,
    write_annual_report

const REFERENCE_SITES = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)
const POOL_NAMES = (
    "c_litter_metabolic",
    "c_litter_cellulose",
    "c_litter_lignin",
    "c_cwd",
    "c_soil_active",
    "c_soil_slow",
    "c_soil_passive",
)
const POOL_TOLERANCES = (1e-11, 5e-11, 2e-11, 5e-11, 3e-11, 3e-11, 5e-13)
const RESPIRATION_TOLERANCE = 1e-14
const BUDGET_NAMES = ("plant", "soil", "coupled")
const BUDGET_TOLERANCE = 1e-15
const SOIL_BUDGET_TOLERANCE = 1e-12
const INTERVAL_SECONDS = 1800.0
const STEPS_PER_DAY = 48
const DAYS_PER_YEAR = 365
const RECORD_COUNT = STEPS_PER_DAY * DAYS_PER_YEAR
const MONTH_LENGTHS = (31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)
const MONTH_NAMES = (
    "January",
    "February",
    "March",
    "April",
    "May",
    "June",
    "July",
    "August",
    "September",
    "October",
    "November",
    "December",
)
const HYBRID_ANNUAL_SCHEMA = "climaland-casa-clm5bgc-hybrid-annual-v1"
const HYBRID_ANNUAL_REPORT_NAME = "casa_clm5bgc_hybrid_annual_report.toml"
const HYBRID_ANNUAL_CLAIM = "hybrid-model validation using an independently generated CASA litter boundary and the downstream CLM5BGC component; not coupled-equilibrium validation"

struct AnnualSiteSeries{FT <: AbstractFloat}
    site::String
    layer_thickness::Vector{FT}
    actual_pools::Array{FT, 3}
    reference_pools::Array{FT, 3}
    actual_respiration::Matrix{FT}
    reference_respiration::Matrix{FT}
    transported_input::Array{FT, 3}
    budget_residuals::Matrix{FT}
    raw_soil_budget_residual::FT

    function AnnualSiteSeries{FT}(
        site,
        layer_thickness,
        actual_pools,
        reference_pools,
        actual_respiration,
        reference_respiration,
        transported_input,
        budget_residuals,
        raw_soil_budget_residual,
    ) where {FT}
        return new{FT}(
            site,
            layer_thickness,
            actual_pools,
            reference_pools,
            actual_respiration,
            reference_respiration,
            transported_input,
            budget_residuals,
            raw_soil_budget_residual,
        )
    end
end

function AnnualSiteSeries(
    site,
    layer_thickness,
    actual_pools,
    reference_pools,
    actual_respiration,
    reference_respiration,
    transported_input,
    budget_residual,
    raw_soil_budget_residual,
)
    FT = promote_type(
        eltype(layer_thickness),
        eltype(actual_pools),
        eltype(reference_pools),
        eltype(actual_respiration),
        eltype(reference_respiration),
        eltype(transported_input),
        eltype(budget_residual),
        typeof(float(raw_soil_budget_residual)),
    )
    FT <: AbstractFloat || error("annual series must use floating-point data")
    series = AnnualSiteSeries{FT}(
        String(site),
        collect(FT, layer_thickness),
        Array{FT, 3}(actual_pools),
        Array{FT, 3}(reference_pools),
        Matrix{FT}(actual_respiration),
        Matrix{FT}(reference_respiration),
        Array{FT, 3}(transported_input),
        Matrix{FT}(budget_residual),
        FT(raw_soil_budget_residual),
    )
    validate_annual_series(series)
    return series
end

function validate_annual_series(series::AnnualSiteSeries)
    series.site in REFERENCE_SITES || error("annual series has an unknown site")
    layers = length(series.layer_thickness)
    all(x -> isfinite(x) && x > 0, series.layer_thickness) ||
        error("annual layer thicknesses must be finite and positive")
    size(series.actual_pools) == (length(POOL_NAMES), layers, RECORD_COUNT) ||
        error("annual actual-pool dimensions are invalid")
    size(series.reference_pools) == size(series.actual_pools) ||
        error("annual reference-pool dimensions are invalid")
    size(series.actual_respiration) == (layers, RECORD_COUNT) ||
        error("annual actual-respiration dimensions are invalid")
    size(series.reference_respiration) == size(series.actual_respiration) ||
        error("annual reference-respiration dimensions are invalid")
    size(series.transported_input) ==
    (layers, length(POOL_NAMES), RECORD_COUNT) ||
        error("annual transported-input dimensions are invalid")
    size(series.budget_residuals) == (length(BUDGET_NAMES), RECORD_COUNT) ||
        error("annual budget-residual dimensions are invalid")
    isfinite(series.raw_soil_budget_residual) ||
        error("annual raw soil-budget residual must be finite")
    for values in (
        series.actual_pools,
        series.reference_pools,
        series.actual_respiration,
        series.reference_respiration,
        series.transported_input,
        series.budget_residuals,
    )
        all(isfinite, values) || error("annual series contains nonfinite data")
    end
    return series
end

function record_range(first_day, last_day)
    return ((first_day - 1) * STEPS_PER_DAY + 1):(last_day * STEPS_PER_DAY)
end

function month_ranges()
    first_day = 1
    return map(enumerate(MONTH_LENGTHS)) do (month, length_days)
        last_day = first_day + length_days - 1
        result = (; month, first_day, last_day)
        first_day = last_day + 1
        result
    end
end

function pool_inventory(pools, pool, record, thickness)
    return sum(view(pools, pool, :, record) .* thickness)
end

function total_inventory(pools, record, thickness)
    return sum(
        pool_inventory(pools, pool, record, thickness) for
        pool in eachindex(POOL_NAMES)
    )
end

function reduction_record(series, records, label)
    thickness = series.layer_thickness
    final_record = last(records)
    pool_records = map(eachindex(POOL_NAMES)) do pool
        errors =
            abs.(
                view(series.actual_pools, pool, :, records) .-
                view(series.reference_pools, pool, :, records),
            )
        maximum_error, local_index = findmax(errors)
        layer, record_offset = Tuple(local_index)
        Dict(
            "pool" => POOL_NAMES[pool],
            "maximum_absolute_error_kgC_m3" => maximum_error,
            "maximum_error_record" => first(records) + record_offset - 1,
            "maximum_error_layer" => layer,
            "cumulative_depth_integrated_absolute_error_kgC_s_m2" =>
                INTERVAL_SECONDS * sum(errors .* reshape(thickness, :, 1)),
            "end_actual_inventory_kgC_m2" => pool_inventory(
                series.actual_pools,
                pool,
                final_record,
                thickness,
            ),
            "end_reference_inventory_kgC_m2" => pool_inventory(
                series.reference_pools,
                pool,
                final_record,
                thickness,
            ),
            "minimum_actual_pool_kgC_m3" =>
                minimum(view(series.actual_pools, pool, :, records)),
        )
    end
    respiration_actual =
        INTERVAL_SECONDS * sum(
            view(series.actual_respiration, :, records) .*
            reshape(thickness, :, 1),
        )
    respiration_reference =
        INTERVAL_SECONDS * sum(
            view(series.reference_respiration, :, records) .*
            reshape(thickness, :, 1),
        )
    transported =
        INTERVAL_SECONDS * sum(
            view(series.transported_input, :, :, records) .*
            reshape(thickness, :, 1, 1),
        )
    actual_inventory =
        total_inventory(series.actual_pools, final_record, thickness)
    reference_inventory =
        total_inventory(series.reference_pools, final_record, thickness)
    return Dict(
        "label" => label,
        "first_record" => first(records),
        "last_record" => final_record,
        "pool" => pool_records,
        "heterotrophic_respiration_actual_kgC_m2" => respiration_actual,
        "heterotrophic_respiration_reference_kgC_m2" => respiration_reference,
        "heterotrophic_respiration_error_kgC_m2" =>
            respiration_actual - respiration_reference,
        "transported_input_kgC_m2" => transported,
        "end_actual_inventory_kgC_m2" => actual_inventory,
        "end_reference_inventory_kgC_m2" => reference_inventory,
        "end_inventory_error_kgC_m2" => actual_inventory - reference_inventory,
        "minimum_actual_pool_kgC_m3" =>
            minimum(view(series.actual_pools, :, :, records)),
        "budget" => Dict(
            name => Dict(
                "maximum_absolute_residual_kgC_m2_s" => maximum(
                    abs,
                    view(series.budget_residuals, index, records),
                ),
                "cumulative_residual_kgC_m2" =>
                    INTERVAL_SECONDS *
                    sum(view(series.budget_residuals, index, records)),
            ) for (index, name) in enumerate(BUDGET_NAMES)
        ),
    )
end

function annual_reductions(series::AnnualSiteSeries)
    validate_annual_series(series)
    daily = map(1:DAYS_PER_YEAR) do day
        reduction_record(series, record_range(day, day), "day_$(lpad(day, 3, '0'))")
    end
    monthly = map(month_ranges()) do range
        record = reduction_record(
            series,
            record_range(range.first_day, range.last_day),
            MONTH_NAMES[range.month],
        )
        record["month"] = range.month
        record["first_day"] = range.first_day
        record["last_day"] = range.last_day
        record
    end
    annual = reduction_record(series, 1:RECORD_COUNT, "annual")
    return (; daily, monthly, annual)
end

function annual_acceptance(series::AnnualSiteSeries)
    pool_maximum = map(eachindex(POOL_NAMES)) do pool
        maximum(
            abs.(
                view(series.actual_pools, pool, :, :) .-
                view(series.reference_pools, pool, :, :),
            ),
        )
    end
    respiration_maximum =
        maximum(abs.(series.actual_respiration .- series.reference_respiration))
    minimum_pool = minimum(series.actual_pools)
    inventory_tolerance = sum(POOL_TOLERANCES) * sum(series.layer_thickness)
    maximum_inventory_error = maximum(1:RECORD_COUNT) do record
        abs(
            total_inventory(
                series.actual_pools,
                record,
                series.layer_thickness,
            ) - total_inventory(
                series.reference_pools,
                record,
                series.layer_thickness,
            ),
        )
    end
    maximum_budget_residual = maximum(abs, series.budget_residuals)
    cumulative_soil_budget_residual =
        INTERVAL_SECONDS * sum(view(series.budget_residuals, 2, :))
    reconciled_soil_budget_residual =
        series.raw_soil_budget_residual + cumulative_soil_budget_residual
    return (
        pool_maximum = Dict(
            POOL_NAMES[index] => pool_maximum[index] for
            index in eachindex(POOL_NAMES)
        ),
        respiration_maximum,
        maximum_inventory_error,
        inventory_tolerance,
        minimum_pool,
        maximum_budget_residual,
        cumulative_soil_budget_residual,
        raw_soil_budget_residual = series.raw_soil_budget_residual,
        reconciled_soil_budget_absolute_error = abs(
            reconciled_soil_budget_residual,
        ),
        accepted = all(pool_maximum .<= POOL_TOLERANCES) &&
                   respiration_maximum <= RESPIRATION_TOLERANCE &&
                   maximum_inventory_error <= inventory_tolerance &&
                   minimum_pool >= -maximum(POOL_TOLERANCES) &&
                   maximum_budget_residual <= BUDGET_TOLERANCE &&
                   abs(reconciled_soil_budget_residual) <= SOIL_BUDGET_TOLERANCE,
    )
end

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

function finite_report_number(value, label)
    value isa Real || error("annual report  must be numeric")
    result = Float64(value)
    isfinite(result) || error("annual report  must be finite")
    return result
end

function validate_annual_report(path)
    report = TOML.parsefile(path)
    report["schema"] == HYBRID_ANNUAL_SCHEMA ||
        error("annual report schema is invalid")
    sites = report["site"]
    getindex.(sites, "site") == collect(REFERENCE_SITES) ||
        error("annual report site order is invalid")
    for site in sites
        label = site["site"]
        raw = finite_report_number(
            site["soil_budget_raw_residual_kgC_m2"],
            " raw soil budget",
        )
        raw_absolute = finite_report_number(
            site["soil_budget_absolute_error_kgC_m2"],
            " absolute soil budget",
        )
        raw_absolute == abs(raw) || error(" raw soil-budget fields disagree")
        adjustment = finite_report_number(
            site["cumulative_numerical_transport_adjustment_kgC_m2"],
            " numerical transport adjustment",
        )
        reconciled = finite_report_number(
            site["soil_budget_reconciled_absolute_error_kgC_m2"],
            " reconciled soil budget",
        )
        reconciled == abs(raw + adjustment) ||
            error(" reconciled soil-budget fields disagree")
        maximum_budget = finite_report_number(
            site["maximum_budget_residual_kgC_m2_s"],
            " maximum per-step budget residual",
        )
        accepted =
            maximum_budget <= BUDGET_TOLERANCE &&
            reconciled <= SOIL_BUDGET_TOLERANCE
        site["accepted"] &&
            !accepted &&
            error(" accepted report exceeds a soil-budget tolerance")
    end
    report["accepted"] == all(site -> site["accepted"], sites) ||
        error("annual report aggregate acceptance is inconsistent")
    return report
end

function package_annual_evidence(output_directory, artifacts)
    evidence_directory = joinpath(output_directory, "evidence")
    mkpath(evidence_directory)
    return Dict(
        key => begin
            isfile(source) || error("annual evidence artifact is missing")
            destination =
                joinpath(evidence_directory, "$(key)_$(basename(source))")
            abspath(source) == abspath(destination) ||
                cp(source, destination; force = true)
            digest = sha256sum(source)
            sha256sum(destination) == digest ||
                error("annual evidence artifact changed while packaging")
            (path = relpath(destination, output_directory), sha256 = digest)
        end for (key, source) in pairs(artifacts)
    )
end

function validate_casa_site_provenance(records, restart_sha256)
    records = collect(records)
    getindex.(records, "site") == collect(REFERENCE_SITES) ||
        error("annual CASA provenance sites must be in canonical order")
    normalized = map(records) do record
        site = record["site"]
        checkpoint = record["initial_checkpoint"]
        checkpoint_source = String(checkpoint["source"])
        isempty(checkpoint_source) &&
            error("$site CASA initial-checkpoint source is absent")
        checkpoint_sha = lowercase(String(checkpoint["sha256"]))
        occursin(r"^[0-9a-f]{64}$", checkpoint_sha) ||
            error("$site CASA initial-checkpoint SHA-256 is invalid")
        checkpoint_sha != lowercase(String(restart_sha256)) || error(
            "$site CASA checkpoint must be independent of the accepted CLM restart",
        )
        forcing = map(record["forcing"]) do item
            source = String(item["source"])
            isempty(source) && error("$site CASA forcing source is absent")
            digest = lowercase(String(item["sha256"]))
            occursin(r"^[0-9a-f]{64}$", digest) ||
                error("$site CASA forcing SHA-256 is invalid")
            Dict("source" => source, "sha256" => digest)
        end
        isempty(forcing) && error("$site CASA forcing provenance is absent")
        alignment = String(record["calendar_alignment"])
        isempty(alignment) &&
            error("$site CASA calendar alignment is absent")
        Dict(
            "site" => site,
            "initial_checkpoint" => Dict(
                "source" => checkpoint_source,
                "sha256" => checkpoint_sha,
            ),
            "forcing" => forcing,
            "calendar_alignment" => alignment,
        )
    end
    return normalized
end

function write_annual_report(
    output_directory,
    series_by_site;
    annual_manifest_path,
    litter_manifest_path,
    gate_report_path,
    input_receipt_path,
    restart_sha256,
    casa_site_provenance,
    forcing_provenance_path,
    forcing_provenance_sha256,
    reference_run_provenance_path,
    reference_run_provenance_sha256,
    independent_casa_source,
)
    series = collect(series_by_site)
    getproperty.(series, :site) == collect(REFERENCE_SITES) ||
        error("annual report sites must be in canonical four-site order")
    occursin(r"^[0-9a-f]{64}$", lowercase(String(restart_sha256))) ||
        error("annual restart SHA-256 is invalid")
    casa_provenance =
        validate_casa_site_provenance(casa_site_provenance, restart_sha256)
    provenance_scope =
        all(
            record ->
                record["initial_checkpoint"] ==
                first(casa_provenance)["initial_checkpoint"] &&
                    record["forcing"] == first(casa_provenance)["forcing"] &&
                    record["calendar_alignment"] ==
                    first(casa_provenance)["calendar_alignment"],
            casa_provenance,
        ) ? "shared" : "site"
    for (label, digest) in (
        ("forcing provenance", forcing_provenance_sha256),
        ("reference-run provenance", reference_run_provenance_sha256),
    )
        occursin(r"^[0-9a-f]{64}$", lowercase(String(digest))) ||
            error("annual $label SHA-256 is invalid")
    end
    mkpath(output_directory)
    evidence = package_annual_evidence(
        output_directory,
        (
            annual_manifest = annual_manifest_path,
            litter_manifest = litter_manifest_path,
            ten_day_gate_report = gate_report_path,
            input_receipt = input_receipt_path,
            forcing_provenance = forcing_provenance_path,
            reference_run_provenance = reference_run_provenance_path,
        ),
    )
    evidence[:forcing_provenance].sha256 ==
    lowercase(String(forcing_provenance_sha256)) ||
        error("forcing provenance checksum changed before report packaging")
    evidence[:reference_run_provenance].sha256 ==
    lowercase(String(reference_run_provenance_sha256)) || error(
        "reference-run provenance checksum changed before report packaging",
    )
    isempty(String(independent_casa_source)) &&
        error("independent CASA source must be recorded")
    site_reports = map(series) do site_series
        reductions = annual_reductions(site_series)
        acceptance = annual_acceptance(site_series)
        Dict(
            "site" => site_series.site,
            "accepted" => acceptance.accepted,
            "pool_maximum_absolute_error_kgC_m3" => acceptance.pool_maximum,
            "respiration_maximum_absolute_error_kgC_m3_s" =>
                acceptance.respiration_maximum,
            "inventory_maximum_absolute_error_kgC_m2" =>
                acceptance.maximum_inventory_error,
            "inventory_absolute_tolerance_kgC_m2" =>
                acceptance.inventory_tolerance,
            "minimum_pool_kgC_m3" => acceptance.minimum_pool,
            "maximum_budget_residual_kgC_m2_s" =>
                acceptance.maximum_budget_residual,
            "cumulative_soil_budget_residual_kgC_m2" =>
                acceptance.cumulative_soil_budget_residual,
            "soil_budget_raw_residual_kgC_m2" =>
                acceptance.raw_soil_budget_residual,
            "soil_budget_absolute_error_kgC_m2" =>
                abs(acceptance.raw_soil_budget_residual),
            "cumulative_numerical_transport_adjustment_kgC_m2" =>
                acceptance.cumulative_soil_budget_residual,
            "soil_budget_reconciled_absolute_error_kgC_m2" =>
                acceptance.reconciled_soil_budget_absolute_error,
            "daily" => reductions.daily,
            "monthly" => reductions.monthly,
            "seasonal_and_cumulative" => reductions.annual,
        )
    end
    report = Dict(
        "schema" => HYBRID_ANNUAL_SCHEMA,
        "issue" => 89,
        "accepted" => all(report -> report["accepted"], site_reports),
        "validation_claim" => HYBRID_ANNUAL_CLAIM,
        "calendar" => "365_day",
        "interval_seconds" => INTERVAL_SECONDS,
        "day_count" => DAYS_PER_YEAR,
        "record_count" => RECORD_COUNT,
        "site_order" => collect(REFERENCE_SITES),
        "independent_casa_source" => String(independent_casa_source),
        "annual_manifest" => evidence[:annual_manifest].path,
        "annual_manifest_sha256" => evidence[:annual_manifest].sha256,
        "litter_manifest" => evidence[:litter_manifest].path,
        "litter_manifest_sha256" => evidence[:litter_manifest].sha256,
        "ten_day_gate_report" => evidence[:ten_day_gate_report].path,
        "ten_day_gate_report_sha256" =>
            evidence[:ten_day_gate_report].sha256,
        "input_receipt" => evidence[:input_receipt].path,
        "input_receipt_sha256" => evidence[:input_receipt].sha256,
        "accepted_restart_sha256" => lowercase(String(restart_sha256)),
        "casa_provenance_scope" => provenance_scope,
        "casa_site_provenance" => casa_provenance,
        "forcing_provenance_source" => evidence[:forcing_provenance].path,
        "forcing_provenance_sha256" =>
            lowercase(String(forcing_provenance_sha256)),
        "reference_run_provenance_source" =>
            evidence[:reference_run_provenance].path,
        "reference_run_provenance_sha256" =>
            lowercase(String(reference_run_provenance_sha256)),
        "tolerance_source" => "test/standalone/Soil/Biogeochemistry/clm5bgc_parity.jl replicating-mode envelopes; unchanged",
        "pool_absolute_tolerance_kgC_m3" => Dict(
            POOL_NAMES[index] => POOL_TOLERANCES[index] for
            index in eachindex(POOL_NAMES)
        ),
        "respiration_absolute_tolerance_kgC_m3_s" => RESPIRATION_TOLERANCE,
        "budget_residual_tolerance_kgC_m2_s" => BUDGET_TOLERANCE,
        "cumulative_soil_budget_tolerance_kgC_m2" => SOIL_BUDGET_TOLERANCE,
        "site" => site_reports,
    )
    if provenance_scope == "shared"
        report["casa_initial_checkpoint_sha256"] =
            first(casa_provenance)["initial_checkpoint"]["sha256"]
    end
    path = joinpath(output_directory, HYBRID_ANNUAL_REPORT_NAME)
    open(path, "w") do io
        TOML.print(io, report; sorted = true)
    end
    validate_annual_report(path)
    return path
end

end
