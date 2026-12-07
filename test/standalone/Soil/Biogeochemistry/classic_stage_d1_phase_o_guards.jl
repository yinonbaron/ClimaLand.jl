using Test

include("classic_stage_d1_environmental_test_helpers.jl")

function d1_phase_o_guard_hot_path!(cache, state, audit, plant, parameters)
    CLASSIC._finalize_stage_d1_phase_o!(
        cache,
        state,
        audit,
        plant,
        parameters,
    )
    return nothing
end

@testset "CLASSIC Stage D1 Phase O ownership and cache guards" begin
    for FT in (Float32, Float64)
        state = d1_environmental_state(FT)
        plant = CLASSIC.CLASSICPlantNitrogenState(
            ntuple(_ -> zeros(FT, 1, CLASSIC.N_PFTS), 10)...,
            zeros(FT, 1),
        )
        audit = d1_environmental_audit(FT, FT(17))
        parameters = d1_environmental_parameters(FT)
        cache = CLASSIC._stage_d1_phase_o_cache(FT)
        net_before = copy(audit.pft_and_bare.net_mineralization)
        no_before = copy(audit.pft_and_bare.total_no)
        n2o_before = copy(audit.pft_and_bare.total_n2o)
        plant_before = map(field -> copy(getproperty(plant, field)), propertynames(plant))
        result = @inferred CLASSIC._finalize_stage_d1_phase_o!(
            cache,
            state,
            audit,
            plant,
            parameters,
        )
        @test map(field -> getproperty(plant, field), propertynames(plant)) == plant_before
        for field in propertynames(plant)
            @test getproperty(result, field) !== getproperty(plant, field)
        end
        @test audit.pft_and_bare.net_mineralization == net_before
        @test audit.pft_and_bare.total_no == no_before
        @test audit.pft_and_bare.total_n2o == n2o_before
        allocation_cache = CLASSIC._stage_d1_phase_o_cache(FT)
        d1_phase_o_guard_hot_path!(
            allocation_cache,
            state,
            audit,
            result,
            parameters,
        )
        @test @allocated(d1_phase_o_guard_hot_path!(allocation_cache, state, audit, result, parameters)) == 0
    end

    FT = Float64
    state = d1_environmental_state(FT)
    plant = CLASSIC.CLASSICPlantNitrogenState(
        ntuple(_ -> zeros(FT, 1, CLASSIC.N_PFTS), 10)...,
        zeros(FT, 1),
    )
    audit = d1_environmental_audit(FT, FT(9))
    fill!(audit.pft_and_bare.free_living_bnf, floatmax(FT))
    fill!(audit.plant.natural_bnf, floatmax(FT))
    state_before = map(
        field -> copy(getproperty(state.soil_nitrogen, field)),
        propertynames(state.soil_nitrogen),
    )
    owned_before = (
        copy(audit.plant.vegetation_nitrogen_biomass),
        copy(audit.pft_and_bare.total_bnf),
        copy(audit.pft_and_bare.land_nitrogen_limitation_factor),
    )
    @test_throws ArgumentError CLASSIC._finalize_stage_d1_phase_o!(
        CLASSIC._stage_d1_phase_o_cache(FT),
        state,
        audit,
        plant,
        d1_environmental_parameters(FT),
    )
    @test map(
        field -> getproperty(state.soil_nitrogen, field),
        propertynames(state.soil_nitrogen),
    ) == state_before
    @test (
        audit.plant.vegetation_nitrogen_biomass,
        audit.pft_and_bare.total_bnf,
        audit.pft_and_bare.land_nitrogen_limitation_factor,
    ) == owned_before
end
