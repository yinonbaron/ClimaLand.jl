using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

@testset "CLASSIC Stage D1 plant transfers preserve source application inputs" begin
    @test isdefined(CLASSIC, :CLASSICStageD1PlantTransferForcing)

    if isdefined(CLASSIC, :CLASSICStageD1PlantTransferForcing)
        for FT in (Float32, Float64)
            transfers = ntuple(index -> fill(FT(index), 1, CLASSIC.N_PFTS), 14)
            forcing = CLASSIC.CLASSICStageD1PlantTransferForcing(transfers...)

            @test propertynames(forcing) == (
                :leaf_carbon_allocation,
                :stem_carbon_allocation,
                :root_carbon_allocation,
                :leaf_carbon_litterfall,
                :stem_carbon_litterfall,
                :root_carbon_litterfall,
                :stem_root_to_leaf_carbon_reallocation,
                :green_leaf_area_index,
                :leaf_status_threshold,
                :leaf_nonstructural_to_structural_carbon,
                :stem_nonstructural_to_structural_carbon,
                :root_nonstructural_to_structural_carbon,
                :grass_green_to_brown_leaf_carbon,
                :grass_brown_leaf_to_litter_carbon,
            )
            @test ntuple(
                index -> getproperty(forcing, propertynames(forcing)[index]),
                14,
            ) === transfers
        end
    end
end
