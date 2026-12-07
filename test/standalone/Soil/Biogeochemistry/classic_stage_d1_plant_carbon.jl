using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

@testset "CLASSIC Stage D1 plant carbon forcing is plant-owned" begin
    for FT in (Float32, Float64)
        pools = ntuple(index -> fill(FT(index), 1, CLASSIC.N_PFTS), 10)
        forcing = CLASSIC.CLASSICStageD1PlantCarbonForcing(pools...)
        @test propertynames(forcing) == (
            :green_leaf,
            :green_leaf_nonstructural,
            :green_leaf_structural,
            :brown_leaf,
            :stem,
            :stem_nonstructural,
            :stem_structural,
            :root,
            :root_nonstructural,
            :root_structural,
        )
        @test ntuple(
            index -> getproperty(forcing, propertynames(forcing)[index]),
            10,
        ) === pools
        @test !hasproperty(forcing, :soil_carbon)
    end
end
