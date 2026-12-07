using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

function stage_d1_stage_c_state(::Type{FT}) where {FT}
    shared = CLASSIC.CLASSICState(
        zeros(FT, 1, CLASSIC.N_CATEGORIES, CLASSIC.N_SOIL_LAYERS),
        zeros(FT, 1, CLASSIC.N_CATEGORIES, CLASSIC.N_SOIL_LAYERS),
    )
    peat_moss = CLASSIC.CLASSICPeatMossCarbonState(
        zeros(FT, 1),
        zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
        zeros(FT, 1),
        zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
    )
    geometry = CLASSIC.CLASSICPeatGeometryState(
        zeros(FT, 1),
        zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
        zeros(FT, 1),
    )
    return CLASSIC.CLASSICStageCState(shared, peat_moss, geometry)
end

@testset "CLASSIC Stage D1 keeps plant nitrogen outside soil prognostics" begin
    for FT in (Float32, Float64)
        stage_c = stage_d1_stage_c_state(FT)
        organic_litter = zeros(FT, 1, CLASSIC.N_CATEGORIES)
        organic_soil = zeros(FT, 1, CLASSIC.N_CATEGORIES)
        ammonium = zeros(FT, 1, CLASSIC.N_CATEGORIES)
        nitrate = zeros(FT, 1, CLASSIC.N_CATEGORIES)
        moss_litter = zeros(FT, 1)
        upland_moss_soil = zeros(FT, 1)
        soil_nitrogen = CLASSIC.CLASSICSoilNitrogenState(
            organic_litter,
            organic_soil,
            ammonium,
            nitrate,
            moss_litter,
            upland_moss_soil,
        )
        state = CLASSIC.CLASSICStageD1State(stage_c, soil_nitrogen)

        pft_shape = (1, CLASSIC.N_PFTS)
        plant_pools = ntuple(_ -> zeros(FT, pft_shape), 10)
        moss = zeros(FT, 1)
        plant_nitrogen = CLASSIC.CLASSICPlantNitrogenState(plant_pools..., moss)

        @test propertynames(state) == (:stage_c, :soil_nitrogen)
        @test state.stage_c === stage_c
        @test state.soil_nitrogen === soil_nitrogen
        @test !hasproperty(state, :plant_nitrogen)
        @test propertynames(soil_nitrogen) == (
            :organic_litter,
            :organic_soil,
            :ammonium,
            :nitrate,
            :moss_litter,
            :upland_moss_soil,
        )
        @test soil_nitrogen.organic_litter === organic_litter
        @test soil_nitrogen.organic_soil === organic_soil
        @test soil_nitrogen.ammonium === ammonium
        @test soil_nitrogen.nitrate === nitrate
        @test soil_nitrogen.moss_litter === moss_litter
        @test soil_nitrogen.upland_moss_soil === upland_moss_soil
        @test propertynames(plant_nitrogen) == (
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
            :moss_biomass,
        )
        @test plant_nitrogen.moss_biomass === moss
        @test all(
            field -> size(getproperty(plant_nitrogen, field)) == pft_shape,
            propertynames(plant_nitrogen)[1:10],
        )
    end
end
