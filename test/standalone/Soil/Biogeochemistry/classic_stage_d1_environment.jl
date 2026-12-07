using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

@testset "CLASSIC Stage D1 environmental forcing preserves source inputs" begin
    for FT in (Float32, Float64)
        latitude_radians = zeros(FT, 1)
        leaf_status = fill(Int32(2), 1, CLASSIC.N_PFTS)
        field_capacity = fill(FT(0.4), 1, CLASSIC.N_SOIL_LAYERS)
        wilting_point = fill(FT(0.1), 1, CLASSIC.N_SOIL_LAYERS)
        baseflow = zeros(FT, 1)
        aerodynamic_conductance = fill(FT(0.02), 1)
        friction_velocity = fill(FT(0.3), 1)
        transpiration_water_flux = zeros(FT, 1, CLASSIC.N_SOIL_LAYERS)
        root_depth = fill(FT(0.5), 1, CLASSIC.N_PFTS)
        soil_ph = fill(FT(6), 1)
        fertilizer_nitrogen = zeros(FT, 1)
        deposition_nitrogen = zeros(FT, 1)
        atmospheric_co2 = fill(FT(400), 1)
        forcing = CLASSIC.CLASSICStageD1EnvironmentalForcing(
            Int32(1),
            latitude_radians,
            leaf_status,
            field_capacity,
            wilting_point,
            baseflow,
            aerodynamic_conductance,
            friction_velocity,
            transpiration_water_flux,
            root_depth,
            soil_ph,
            fertilizer_nitrogen,
            deposition_nitrogen,
            atmospheric_co2,
        )

        @test propertynames(forcing) == (
            :day_of_year,
            :latitude_radians,
            :leaf_status,
            :field_capacity,
            :wilting_point,
            :baseflow,
            :aerodynamic_conductance,
            :friction_velocity,
            :transpiration_water_flux,
            :root_depth,
            :soil_ph,
            :fertilizer_nitrogen,
            :deposition_nitrogen,
            :atmospheric_co2,
        )
        @test forcing.day_of_year == Int32(1)
        @test forcing.leaf_status === leaf_status
        @test forcing.soil_ph === soil_ph
        @test eltype(forcing.atmospheric_co2) == FT
    end
end
