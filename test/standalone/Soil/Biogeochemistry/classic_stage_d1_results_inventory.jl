using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

function d1_result_stage_c_state(::Type{FT}) where {FT}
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

function d1_result_stage_c_audit(::Type{FT}) where {FT}
    pool = zeros(FT, 1, CLASSIC.N_CATEGORIES, CLASSIC.N_SOIL_LAYERS)
    category = zeros(FT, 1, CLASSIC.N_CATEGORIES)
    tile = zeros(FT, 1)
    layer = zeros(FT, 1, CLASSIC.N_SOIL_LAYERS)
    shared = CLASSIC.CLASSICAudit(
        pool,
        pool,
        category,
        tile,
        tile,
        tile,
        tile,
        pool,
        tile,
        pool,
        pool,
        pool,
        pool,
    )
    return CLASSIC.CLASSICStageCAudit(
        shared,
        layer,
        tile,
        layer,
        tile,
        tile,
        tile,
        layer,
        layer,
        tile,
    )
end

function d1_result_stage_c_phases(stage_c_state, ::Type{FT}) where {FT}
    shared = CLASSIC.CLASSICPhases(
        stage_c_state.shared_pools,
        stage_c_state.shared_pools,
        stage_c_state.shared_pools,
    )
    return CLASSIC.CLASSICStageCPhases(
        shared,
        stage_c_state.peat_moss,
        zeros(FT, 1),
        stage_c_state.geometry,
        zeros(FT, 1),
    )
end

@testset "CLASSIC Stage D1 result inventory is explicit and source ordered" begin
    required = (
        :CLASSICStageD1PFTAndBareAudit,
        :CLASSICStageD1PlantAudit,
        :CLASSICStageD1MossAudit,
        :CLASSICStageD1BudgetAudit,
        :CLASSICStageD1PlantResult,
        :CLASSICStageD1NitrogenInitializationCheckpoint,
        :CLASSICStageD1EnvironmentalCheckpoint,
        :CLASSICStageD1PlantExchangeCheckpoint,
        :CLASSICStageD1OrganicTransformationCheckpoint,
        :CLASSICStageD1Audit,
        :CLASSICStageD1Phases,
        :CLASSICStageD1Transition,
    )
    @test all(name -> isdefined(CLASSIC, name), required)

    if all(name -> isdefined(CLASSIC, name), required)
        @test length(fieldnames(CLASSIC.CLASSICStageD1PFTAndBareAudit)) == 25
        @test length(fieldnames(CLASSIC.CLASSICStageD1PlantAudit)) == 30
        @test length(fieldnames(CLASSIC.CLASSICStageD1MossAudit)) == 9
        @test length(fieldnames(CLASSIC.CLASSICStageD1BudgetAudit)) == 5
        for name in required
            type = Base.unwrap_unionall(getproperty(CLASSIC, name))
            @test all(
                field_type -> !(field_type <: NamedTuple),
                fieldtypes(type),
            )
        end

        for FT in (Float32, Float64)
            pft_and_bare_arrays =
                ntuple(_ -> zeros(FT, 1, CLASSIC.N_CATEGORIES), 25)
            plant_arrays = ntuple(_ -> zeros(FT, 1, CLASSIC.N_PFTS), 30)
            moss_arrays = ntuple(_ -> zeros(FT, 1), 9)
            pft_and_bare =
                CLASSIC.CLASSICStageD1PFTAndBareAudit(pft_and_bare_arrays...)
            plant = CLASSIC.CLASSICStageD1PlantAudit(plant_arrays...)
            moss = CLASSIC.CLASSICStageD1MossAudit(moss_arrays...)
            budgets = CLASSIC.CLASSICStageD1BudgetAudit(
                zeros(FT, 1, CLASSIC.N_CATEGORIES),
                zeros(FT, 1, CLASSIC.N_CATEGORIES),
                zeros(FT, 1, CLASSIC.N_PFTS),
                zeros(FT, 1, CLASSIC.N_CATEGORIES),
                zeros(FT, 1),
            )
            @test getfield(pft_and_bare, 1) === pft_and_bare_arrays[1]
            @test getfield(plant, 30) === plant_arrays[30]
            @test getfield(moss, 9) === moss_arrays[9]

            soil_pool = zeros(FT, 1, CLASSIC.N_CATEGORIES)
            moss_pool = zeros(FT, 1)
            soil_nitrogen = CLASSIC.CLASSICSoilNitrogenState(
                soil_pool,
                soil_pool,
                soil_pool,
                soil_pool,
                moss_pool,
                moss_pool,
            )
            plant_pool = zeros(FT, 1, CLASSIC.N_PFTS)
            plant_nitrogen = CLASSIC.CLASSICPlantNitrogenState(
                ntuple(_ -> plant_pool, 10)...,
                moss_pool,
            )
            plant_result = CLASSIC.CLASSICStageD1PlantResult(plant_nitrogen)
            initialization =
                CLASSIC.CLASSICStageD1NitrogenInitializationCheckpoint(
                    soil_nitrogen,
                    plant_nitrogen,
                )
            environmental = CLASSIC.CLASSICStageD1EnvironmentalCheckpoint(
                soil_pool,
                soil_pool,
                soil_pool,
            )
            plant_exchange = CLASSIC.CLASSICStageD1PlantExchangeCheckpoint(
                plant_nitrogen,
                soil_pool,
                soil_pool,
                soil_pool,
                moss_pool,
            )
            organic = CLASSIC.CLASSICStageD1OrganicTransformationCheckpoint(
                soil_nitrogen,
            )

            stage_c_state = d1_result_stage_c_state(FT)
            state = CLASSIC.CLASSICStageD1State(stage_c_state, soil_nitrogen)
            stage_c_audit = d1_result_stage_c_audit(FT)
            audit = CLASSIC.CLASSICStageD1Audit(
                stage_c_audit,
                pft_and_bare,
                plant,
                moss,
                budgets,
            )
            stage_c_phases = d1_result_stage_c_phases(stage_c_state, FT)
            phases = CLASSIC.CLASSICStageD1Phases(
                stage_c_phases,
                initialization,
                environmental,
                plant_exchange,
                organic,
            )
            transition = CLASSIC.CLASSICStageD1Transition(
                state,
                plant_result,
                audit,
                phases,
            )

            @test plant_result.nitrogen === plant_nitrogen
            @test audit.stage_c === stage_c_audit
            @test phases.stage_c === stage_c_phases
            @test phases.after_nitrogen_initialization === initialization
            @test phases.after_environmental_processes === environmental
            @test phases.after_plant_exchange === plant_exchange
            @test phases.after_organic_transformations === organic
            @test transition.state === state
            @test transition.plant_result === plant_result
            @test transition.audit === audit
            @test transition.phases === phases

            @test_throws ArgumentError CLASSIC.CLASSICStageD1PFTAndBareAudit(
                zeros(FT, 1, CLASSIC.N_CATEGORIES + 1),
                pft_and_bare_arrays[2:end]...,
            )
            @test_throws ArgumentError CLASSIC.CLASSICStageD1PlantAudit(
                zeros(FT, 1, CLASSIC.N_PFTS + 1),
                plant_arrays[2:end]...,
            )
            @test_throws ArgumentError CLASSIC.CLASSICStageD1MossAudit(
                zeros(FT, 2),
                moss_arrays[2:end]...,
            )
            @test_throws ArgumentError CLASSIC.CLASSICStageD1BudgetAudit(
                zeros(FT, 1, CLASSIC.N_CATEGORIES + 1),
                zeros(FT, 1, CLASSIC.N_CATEGORIES),
                zeros(FT, 1, CLASSIC.N_PFTS),
                zeros(FT, 1, CLASSIC.N_CATEGORIES),
                zeros(FT, 1),
            )
        end
    end
end
