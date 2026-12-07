using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

function stage_d1_stage_b_forcing(::Type{FT}) where {FT}
    pool_shape = (1, CLASSIC.N_CATEGORIES, CLASSIC.N_SOIL_LAYERS)
    transfer =
        CLASSIC.StageBTransfer(zeros(FT, pool_shape), zeros(FT, pool_shape))
    return CLASSIC.CLASSICForcing(;
        tbar = fill(FT(280), 1, CLASSIC.N_SOIL_LAYERS),
        thliq = fill(FT(0.3), 1, CLASSIC.N_SOIL_LAYERS),
        thice = zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
        fcancmx = zeros(FT, 1, CLASSIC.N_PFTS),
        fg = ones(FT, 1),
        rmrveg = zeros(FT, 1, CLASSIC.N_PFTS),
        rmr = zeros(FT, 1),
        max_annual_active_layer = ones(FT, 1),
        competition = transfer,
        land_use = transfer,
        harvest = transfer,
        turnover = transfer,
        mortality = transfer,
        disturbance = transfer,
    )
end

function stage_d1_forcing_parts(::Type{FT}, day_of_year, leap_year) where {FT}
    stage_c = CLASSIC.CLASSICStageCForcing(
        stage_d1_stage_b_forcing(FT),
        zeros(FT, 1),
        zeros(FT, 1),
        ones(FT, 1, CLASSIC.N_SOIL_LAYERS),
        leap_year,
    )
    environment = CLASSIC.CLASSICStageD1EnvironmentalForcing(
        day_of_year,
        zeros(FT, 1),
        zeros(Int32, 1, CLASSIC.N_PFTS),
        ones(FT, 1, CLASSIC.N_SOIL_LAYERS),
        zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
        zeros(FT, 1),
        zeros(FT, 1),
        zeros(FT, 1),
        zeros(FT, 1, CLASSIC.N_SOIL_LAYERS),
        ones(FT, 1, CLASSIC.N_PFTS),
        fill(FT(6), 1),
        zeros(FT, 1),
        zeros(FT, 1),
        fill(FT(400), 1),
    )
    pft_pools = ntuple(_ -> zeros(FT, 1, CLASSIC.N_PFTS), 10)
    plant_carbon = CLASSIC.CLASSICStageD1PlantCarbonForcing(pft_pools...)
    plant_nitrogen =
        CLASSIC.CLASSICPlantNitrogenState(pft_pools..., zeros(FT, 1))
    transfers = ntuple(_ -> zeros(FT, 1, CLASSIC.N_PFTS), 14)
    plant_transfer = CLASSIC.CLASSICStageD1PlantTransferForcing(transfers...)
    return (;
        stage_c,
        environment,
        plant_carbon,
        plant_nitrogen,
        plant_transfer,
    )
end

@testset "CLASSIC Stage D1 forcing composes C scope and plant interaction" begin
    @test isdefined(CLASSIC, :CLASSICStageD1Forcing)

    if isdefined(CLASSIC, :CLASSICStageD1Forcing)
        for FT in (Float32, Float64)
            parts = stage_d1_forcing_parts(FT, Int32(366), Int32(1))
            forcing = CLASSIC.CLASSICStageD1Forcing(
                parts.stage_c,
                parts.environment,
                parts.plant_carbon,
                parts.plant_nitrogen,
                parts.plant_transfer,
            )
            @test propertynames(forcing) == (
                :stage_c,
                :environment,
                :plant_carbon,
                :plant_nitrogen,
                :plant_transfer,
            )
            @test forcing.stage_c === parts.stage_c
            @test forcing.environment === parts.environment
            @test forcing.plant_carbon === parts.plant_carbon
            @test forcing.plant_nitrogen === parts.plant_nitrogen
            @test forcing.plant_transfer === parts.plant_transfer
            @test forcing isa CLASSIC.CLASSICStageD1Forcing{FT}

            common_year = stage_d1_forcing_parts(FT, Int32(366), Int32(0))
            @test_throws ArgumentError CLASSIC.CLASSICStageD1Forcing(
                common_year.stage_c,
                common_year.environment,
                common_year.plant_carbon,
                common_year.plant_nitrogen,
                common_year.plant_transfer,
            )
            ordinary_day = stage_d1_forcing_parts(FT, Int32(365), Int32(0))
            @test CLASSIC.CLASSICStageD1Forcing(
                ordinary_day.stage_c,
                ordinary_day.environment,
                ordinary_day.plant_carbon,
                ordinary_day.plant_nitrogen,
                ordinary_day.plant_transfer,
            ) isa CLASSIC.CLASSICStageD1Forcing{FT}
        end
    end
end
