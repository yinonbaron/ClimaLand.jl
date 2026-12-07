using Test
using ClimaLand.Soil.Biogeochemistry
import TOML

const CLASSIC = Biogeochemistry.CLASSIC
const RAW_SCHEMA = TOML.parsefile(
    joinpath(
        @__DIR__,
        "..",
        "..",
        "..",
        "testbed_validation",
        "classic_reference_workspace",
        "stage_d1_snapshots",
        "schema.toml",
    ),
)
const TRAJECTORY_SCHEMA = TOML.parsefile(
    joinpath(
        @__DIR__,
        "..",
        "..",
        "..",
        "testbed_validation",
        "classic_reference_workspace",
        "stage_d1_trajectory_bundle",
        "schema.toml",
    ),
)
const D1_RAW_FIELDS = RAW_SCHEMA["field"][102:end]

const STAGE_D1_EXPORTED_COMPOSITE_TYPES = (
    :CLASSICPlantNitrogenState,
    :CLASSICSoilNitrogenState,
    :CLASSICStageD1Audit,
    :CLASSICStageD1BudgetAudit,
    :CLASSICStageD1EnvironmentalCheckpoint,
    :CLASSICStageD1EnvironmentalForcing,
    :CLASSICStageD1Forcing,
    :CLASSICStageD1MossAudit,
    :CLASSICStageD1MossParameters,
    :CLASSICStageD1NitrogenInitializationCheckpoint,
    :CLASSICStageD1OrganicTransformationCheckpoint,
    :CLASSICStageD1PFTAndBareAudit,
    :CLASSICStageD1PFTClassification,
    :CLASSICStageD1PFTParameters,
    :CLASSICStageD1Parameters,
    :CLASSICStageD1Phases,
    :CLASSICStageD1PlantAudit,
    :CLASSICStageD1PlantCarbonForcing,
    :CLASSICStageD1PlantExchangeCheckpoint,
    :CLASSICStageD1PlantResult,
    :CLASSICStageD1PlantTransferForcing,
    :CLASSICStageD1ScalarParameters,
    :CLASSICStageD1State,
    :CLASSICStageD1Transition,
)

function stage_d1_public_docstring(name)
    binding = Docs.Binding(CLASSIC, name)
    metadata = Docs.meta(CLASSIC)
    haskey(metadata, binding) || return nothing
    documents = metadata[binding].docs
    isempty(documents) && return nothing
    return join(String.(only(values(documents)).text))
end

function field_bullet(documentation, field)
    marker = "- `$field`:"
    start = findfirst(marker, documentation)
    isnothing(start) && return nothing
    next_field = findnext("\n- `", documentation, last(start) + 1)
    examples = findnext("\n# Examples", documentation, last(start) + 1)
    stops = filter(!isnothing, (next_field, examples))
    stop = isempty(stops) ? lastindex(documentation) : first(minimum(stops)) - 1
    return documentation[first(start):stop]
end

forcing_record(field) = only(
    filter(record -> record["name"] == "forcing.$field", D1_RAW_FIELDS),
)

function expected_source_records(name, fields)
    parameters = filter(record -> record["role"] == "parameter", D1_RAW_FIELDS)
    audits = filter(record -> record["phase"] == "audit", D1_RAW_FIELDS)
    if name == :CLASSICSoilNitrogenState
        return filter(record -> startswith(record["name"], "pre."), D1_RAW_FIELDS)
    elseif name == :CLASSICPlantNitrogenState
        return filter(
            record ->
                startswith(record["name"], "forcing.plant_") &&
                    endswith(record["name"], "_nitrogen") ||
                record["name"] == "forcing.live_moss_nitrogen",
            D1_RAW_FIELDS,
        )
    elseif name in (
        :CLASSICStageD1EnvironmentalForcing,
        :CLASSICStageD1PlantTransferForcing,
    )
        return forcing_record.(fields)
    elseif name == :CLASSICStageD1PlantCarbonForcing
        return filter(
            record ->
                startswith(record["name"], "forcing.plant_") &&
                endswith(record["name"], "_carbon"),
            D1_RAW_FIELDS,
        )
    elseif name == :CLASSICStageD1ScalarParameters
        return filter(record -> isempty(record["dimensions"]), parameters)
    elseif name == :CLASSICStageD1PFTParameters
        return filter(
            record -> record["dimensions"] == ["parameter_class"],
            parameters,
        )
    elseif name == :CLASSICStageD1MossParameters
        return filter(
            record -> record["dimensions"] == ["moss_type"],
            parameters,
        )
    elseif name == :CLASSICStageD1PFTClassification
        return filter(
            record -> record["fortran_name"] in ("ctempfts", "reindexPFTs"),
            parameters,
        )
    elseif name == :CLASSICStageD1PFTAndBareAudit
        return audits[1:25]
    elseif name == :CLASSICStageD1PlantAudit
        return audits[26:55]
    elseif name == :CLASSICStageD1MossAudit
        return audits[56:64]
    elseif name == :CLASSICStageD1BudgetAudit
        budget_names = (
            "audit.ammonium_nitrogen_budget_residual",
            "audit.nitrate_nitrogen_budget_residual",
            "audit.plant_nitrogen_budget_residual",
            "audit.organic_nitrogen_budget_residual",
            "audit.coupled_nitrogen_budget_residual",
        )
        trajectory_fields = TRAJECTORY_SCHEMA["field"]
        return map(budget_names) do budget_name
            only(filter(record -> record["name"] == budget_name, trajectory_fields))
        end
    elseif name == :CLASSICStageD1EnvironmentalCheckpoint
        return filter(
            record -> startswith(
                record["name"],
                "intermediate.after_environmental_processes_",
            ),
            D1_RAW_FIELDS,
        )
    elseif name == :CLASSICStageD1PlantExchangeCheckpoint
        records = filter(
            record -> startswith(
                record["name"],
                "intermediate.after_plant_exchange_",
            ),
            D1_RAW_FIELDS,
        )
        return Any[nothing; records[12:15]]
    end
    return fill(nothing, length(fields))
end

@testset "Exported CLASSIC Stage D1 composites have source-bound documentation" begin
    exported_names = Set(names(CLASSIC))
    for name in STAGE_D1_EXPORTED_COMPOSITE_TYPES
        @testset "$name" begin
            @test name in exported_names
            @test isdefined(CLASSIC, name)
            documentation = stage_d1_public_docstring(name)
            @test !isnothing(documentation)
            if isdefined(CLASSIC, name) && !isnothing(documentation)
                type = Base.unwrap_unionall(getproperty(CLASSIC, name))
                fields = fieldnames(type)
                @test isstructtype(type)
                @test occursin(r"(?m)^# Fields$", documentation)
                @test occursin(r"(?m)^# Examples$", documentation)
                @test occursin("```julia", documentation)
                @test all(
                    length(line) <= 92 for line in split(documentation, '\n')
                )

                records = expected_source_records(name, fields)
                @test length(records) == length(fields)
                for (field, record) in zip(fields, records)
                    bullet = field_bullet(documentation, field)
                    @test !isnothing(bullet)
                    if !isnothing(record) && !isnothing(bullet)
                        normalized = replace(bullet, r"\s+" => " ")
                        dimensions = "[$(join(record["dimensions"], ','))]"
                        shape = "[$(join(record["shape"], ','))]"
                        @test occursin("Fortran `$(record["fortran_name"])`", normalized)
                        @test occursin("dimensions `$dimensions`", normalized)
                        @test occursin("shape `$shape`", normalized)
                        @test occursin("units `$(record["units"])`", normalized)
                    end
                end
            end
        end
    end
end
