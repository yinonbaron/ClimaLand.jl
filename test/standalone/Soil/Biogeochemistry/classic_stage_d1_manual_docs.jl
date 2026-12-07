using Test

const REPOSITORY_ROOT = normpath(joinpath(@__DIR__, "..", "..", "..", ".."))
const D1_TRAJECTORY_README = joinpath(
    REPOSITORY_ROOT,
    "test",
    "testbed_validation",
    "classic_reference_workspace",
    "stage_d1_trajectory_bundle",
    "README.md",
)
const SOIL_BIOGEOCHEMISTRY_API = joinpath(
    REPOSITORY_ROOT,
    "docs",
    "src",
    "APIs",
    "soil",
    "SoilBiogeochemistry.md",
)
const D1_MANUAL_API_TYPES = (
    "CLASSICPlantNitrogenState",
    "CLASSICSoilNitrogenState",
    "CLASSICStageD1Audit",
    "CLASSICStageD1BudgetAudit",
    "CLASSICStageD1EnvironmentalCheckpoint",
    "CLASSICStageD1EnvironmentalForcing",
    "CLASSICStageD1Forcing",
    "CLASSICStageD1MossAudit",
    "CLASSICStageD1MossParameters",
    "CLASSICStageD1NitrogenInitializationCheckpoint",
    "CLASSICStageD1OrganicTransformationCheckpoint",
    "CLASSICStageD1PFTAndBareAudit",
    "CLASSICStageD1PFTClassification",
    "CLASSICStageD1PFTParameters",
    "CLASSICStageD1Parameters",
    "CLASSICStageD1Phases",
    "CLASSICStageD1PlantAudit",
    "CLASSICStageD1PlantCarbonForcing",
    "CLASSICStageD1PlantExchangeCheckpoint",
    "CLASSICStageD1PlantResult",
    "CLASSICStageD1PlantTransferForcing",
    "CLASSICStageD1ScalarParameters",
    "CLASSICStageD1State",
    "CLASSICStageD1Transition",
)

@testset "CLASSIC Stage D1 manual documents accepted publication and API" begin
    readme = read(D1_TRAJECTORY_README, String)
    @test occursin("342-field", readme)
    @test occursin("intercall", lowercase(readme))
    @test occursin("generate_accepted.jl", readme)
    @test occursin("PUBLICATION_RECEIPT", readme)
    @test !occursin("341-field", readme)
    @test !occursin("generate_accepted_v1.jl", readme)

    api = read(SOIL_BIOGEOCHEMISTRY_API, String)
    prefix = "ClimaLand.Soil.Biogeochemistry.CLASSIC."
    for name in D1_MANUAL_API_TYPES
        @test count(prefix * name, api) == 1
    end
end
