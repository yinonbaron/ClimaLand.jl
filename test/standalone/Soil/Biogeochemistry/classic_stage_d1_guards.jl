using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

@testset "CLASSIC Stage D1 ownership containers enforce source shapes" begin
    FT = Float64
    soil_pool = zeros(FT, 1, CLASSIC.N_CATEGORIES)
    moss_pool = zeros(FT, 1)
    @test_throws ArgumentError CLASSIC.CLASSICSoilNitrogenState(
        zeros(FT, 1, CLASSIC.N_CATEGORIES + 1),
        soil_pool,
        soil_pool,
        soil_pool,
        moss_pool,
        moss_pool,
    )
    @test_throws ArgumentError CLASSIC.CLASSICSoilNitrogenState(
        soil_pool,
        soil_pool,
        soil_pool,
        soil_pool,
        zeros(FT, 2),
        moss_pool,
    )

    plant_pool = zeros(FT, 1, CLASSIC.N_PFTS)
    @test_throws ArgumentError CLASSIC.CLASSICPlantNitrogenState(
        zeros(FT, 1, CLASSIC.N_PFTS + 1),
        ntuple(_ -> plant_pool, 9)...,
        moss_pool,
    )
    @test_throws ArgumentError CLASSIC.CLASSICPlantNitrogenState(
        ntuple(_ -> plant_pool, 10)...,
        zeros(FT, 2),
    )
    @test_throws MethodError CLASSIC.CLASSICSoilNitrogenState(
        zeros(Float32, 1, CLASSIC.N_CATEGORIES),
        soil_pool,
        soil_pool,
        soil_pool,
        moss_pool,
        moss_pool,
    )
end
