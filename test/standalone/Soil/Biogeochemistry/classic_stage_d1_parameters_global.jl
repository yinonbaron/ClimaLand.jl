using Test
using ClimaLand.Soil.Biogeochemistry

const CLASSIC = Biogeochemistry.CLASSIC

@testset "CLASSIC Stage D1 parameters preserve global schema groups" begin
    required = (
        :CLASSICStageD1ScalarParameters,
        :CLASSICStageD1PFTParameters,
        :CLASSICStageD1MossParameters,
        :CLASSICStageD1PFTClassification,
        :CLASSICStageD1Parameters,
    )
    @test all(name -> isdefined(CLASSIC, name), required)

    if all(name -> isdefined(CLASSIC, name), required)
        for FT in (Float32, Float64)
            scalar = CLASSIC.CLASSICStageD1ScalarParameters(
                Int32(120),
                Int32(180),
                ntuple(index -> FT(index), 27)...,
            )
            @test length(propertynames(scalar)) == 29
            @test scalar.fertilizer_start_day isa Int32
            @test scalar.humus_carbon_to_nitrogen_ratio isa FT

            pft_values =
                ntuple(index -> fill(FT(index), CLASSIC.N_PARAMETER_PFTS), 20)
            pft = CLASSIC.CLASSICStageD1PFTParameters(pft_values...)
            @test propertynames(pft) == (
                :maximum_leaf_carbon_to_nitrogen_ratio,
                :maximum_stem_carbon_to_nitrogen_ratio,
                :maximum_root_carbon_to_nitrogen_ratio,
                :minimum_leaf_carbon_to_nitrogen_ratio,
                :minimum_stem_carbon_to_nitrogen_ratio,
                :minimum_root_carbon_to_nitrogen_ratio,
                :minimum_leaf_nonstructural_fraction,
                :minimum_stem_nonstructural_fraction,
                :minimum_root_nonstructural_fraction,
                :maximum_green_leaf_carbon,
                :maximum_stem_carbon,
                :maximum_root_carbon,
                :nitrogen_demand_coefficient,
                :nitrogen_resorption_coefficient,
                :maximum_leaf_nitrogen_fraction,
                :maximum_stem_nitrogen_fraction,
                :maximum_root_nitrogen_fraction,
                :symbiotic_bnf_rate,
                :maximum_bnf_fraction,
                :bnf_response_shape,
            )
            @test all(
                field ->
                    size(getproperty(pft, field)) ==
                    (CLASSIC.N_PARAMETER_PFTS,),
                propertynames(pft),
            )

            moss_values = ntuple(index -> fill(FT(index), 2), 3)
            moss = CLASSIC.CLASSICStageD1MossParameters(moss_values...)
            @test all(
                field -> size(getproperty(moss, field)) == (2,),
                propertynames(moss),
            )

            pft_kind_code = Int32.(1:(CLASSIC.N_PFTS))
            class_to_ctem_range = Int32[1 2; 3 5; 6 7; 8 10; 11 12]
            classification = CLASSIC.CLASSICStageD1PFTClassification(
                pft_kind_code,
                class_to_ctem_range,
            )
            @test classification.pft_kind_code === pft_kind_code
            @test classification.class_to_ctem_range === class_to_ctem_range

            @test_throws ArgumentError CLASSIC.CLASSICStageD1PFTParameters(
                zeros(FT, CLASSIC.N_PARAMETER_PFTS + 1),
                pft_values[2:end]...,
            )
            @test_throws ArgumentError CLASSIC.CLASSICStageD1PFTClassification(
                reverse(pft_kind_code),
                class_to_ctem_range,
            )
            @test_throws ArgumentError CLASSIC.CLASSICStageD1PFTClassification(
                pft_kind_code,
                reverse(class_to_ctem_range; dims = 1),
            )
        end
    end
end
