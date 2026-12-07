using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

@testset "CLASSIC Stage D1 results retain owned state and boundary evidence" begin
    required = (
        :CLASSICStageD1PlantResult,
        :CLASSICStageD1Audit,
        :CLASSICStageD1Phases,
        :CLASSICStageD1Transition,
    )
    @test all(name -> isdefined(CLASSIC, name), required)

    if all(name -> isdefined(CLASSIC, name), required)
        @test fieldnames(CLASSIC.CLASSICStageD1PlantResult) == (:nitrogen,)
        @test fieldnames(CLASSIC.CLASSICStageD1Audit) ==
              (:stage_c, :pft_and_bare, :plant, :moss, :budgets)
        @test fieldnames(CLASSIC.CLASSICStageD1Phases) == (
            :stage_c,
            :after_nitrogen_initialization,
            :after_environmental_processes,
            :after_plant_exchange,
            :after_organic_transformations,
        )
        @test fieldnames(CLASSIC.CLASSICStageD1Transition) ==
              (:state, :plant_result, :audit, :phases)
        for name in required
            type = Base.unwrap_unionall(getproperty(CLASSIC, name))
            @test all(
                field_type -> !(field_type <: NamedTuple),
                fieldtypes(type),
            )
        end
    end
end
