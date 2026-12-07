using Test

include("classic_stage_d1_environmental_test_helpers.jl")

_d1_phase_o_snapshot(value::AbstractArray{<:AbstractFloat}) =
    map(bitstring, value)
_d1_phase_o_snapshot(value::AbstractArray) = copy(value)
_d1_phase_o_snapshot(value::Number) = value
_d1_phase_o_snapshot(value) =
    map(field -> _d1_phase_o_snapshot(getproperty(value, field)), propertynames(value))

function _d1_phase_o_nonowned_audit_snapshot(audit)
    pft_fields = filter(
        field -> field ∉ (:total_bnf, :land_nitrogen_limitation_factor),
        propertynames(audit.pft_and_bare),
    )
    plant_fields = filter(
        field -> field != :vegetation_nitrogen_biomass,
        propertynames(audit.plant),
    )
    return (
        stage_c = _d1_phase_o_snapshot(audit.stage_c),
        pft_and_bare = map(
            field -> _d1_phase_o_snapshot(getproperty(audit.pft_and_bare, field)),
            pft_fields,
        ),
        plant = map(
            field -> _d1_phase_o_snapshot(getproperty(audit.plant, field)),
            plant_fields,
        ),
        moss = _d1_phase_o_snapshot(audit.moss),
        budgets = _d1_phase_o_snapshot(audit.budgets),
    )
end

function _d1_phase_o_moss_parameters(parameters)
    stage_c = parameters.stage_c
    moss_stage_c = CLASSIC.CLASSICStageCParameters(
        stage_c.stage_b,
        stage_c.peat_base_soil_rate,
        stage_c.moss_litter_rate,
        stage_c.moss_soil_rate,
        stage_c.moss_humification,
        stage_c.moss_mortality,
        stage_c.minimum_decomposition_temperature,
        stage_c.static_peat_depth,
        Int32[1],
        Int32[1],
    )
    return CLASSIC.CLASSICStageD1Parameters(
        moss_stage_c,
        parameters.scalar,
        parameters.pft,
        parameters.moss,
        parameters.classification,
    )
end

@testset "CLASSIC Stage D1 Phase O exact ownership contract" begin
    FT = Float64
    parameters = d1_environmental_parameters(FT)
    threshold = parameters.stage_c.stage_b.zero
    tiny = threshold / FT(2)
    untouched_pattern = reshape(
        FT[
            tiny,
            -tiny,
            0.0,
            -0.0,
            tiny,
            -tiny,
            -0.0,
            0.0,
            tiny,
            -tiny,
            0.0,
            -0.0,
        ],
        1,
        CLASSIC.N_PFTS,
    )
    plant = CLASSIC.CLASSICPlantNitrogenState(
        zeros(FT, 1, CLASSIC.N_PFTS),
        copy(untouched_pattern),
        copy(untouched_pattern),
        copy(untouched_pattern),
        zeros(FT, 1, CLASSIC.N_PFTS),
        copy(untouched_pattern),
        copy(untouched_pattern),
        zeros(FT, 1, CLASSIC.N_PFTS),
        copy(untouched_pattern),
        copy(untouched_pattern),
        FT[-tiny],
    )
    plant.brown_leaf[1, 1] = 0.0
    plant.green_leaf[1, 1] = tiny
    plant_before = _d1_phase_o_snapshot(plant)
    state = d1_environmental_state(FT)
    audit = d1_environmental_audit(FT, FT(29))
    nonowned_audit_before = _d1_phase_o_nonowned_audit_snapshot(audit)
    after_n_soil = CLASSIC.CLASSICSoilNitrogenState(
        map(field -> copy(getproperty(state.soil_nitrogen, field)), propertynames(state.soil_nitrogen))...,
    )
    after_n = CLASSIC.CLASSICStageD1OrganicTransformationCheckpoint(after_n_soil)
    after_n_before = _d1_phase_o_snapshot(after_n)

    result = CLASSIC._finalize_stage_d1_phase_o!(
        CLASSIC._stage_d1_phase_o_cache(FT),
        state,
        audit,
        plant,
        parameters,
    )

    @test bitstring(audit.plant.vegetation_nitrogen_biomass[1, 1]) ==
          bitstring(tiny)
    @test result.green_leaf[1, 1] === 0.0
    @test !signbit(result.green_leaf[1, 1])
    untouched_fields = (
        :green_leaf_nonstructural,
        :green_leaf_structural,
        :brown_leaf,
        :stem_nonstructural,
        :stem_structural,
        :root_nonstructural,
        :root_structural,
    )
    for field in untouched_fields
        @test _d1_phase_o_snapshot(getproperty(result, field)) ==
              _d1_phase_o_snapshot(getproperty(plant, field))
    end
    @test _d1_phase_o_snapshot(plant) == plant_before
    @test _d1_phase_o_nonowned_audit_snapshot(audit) == nonowned_audit_before
    @test _d1_phase_o_snapshot(after_n) == after_n_before
end

@testset "CLASSIC Stage D1 Phase O nontrivial Float32 behavior" begin
    FT = Float32
    parameters = d1_environmental_parameters(FT)
    threshold = parameters.stage_c.stage_b.zero
    tiny = threshold / FT(2)
    state = d1_environmental_state(FT)
    state.soil_nitrogen.ammonium[1, 1] = -tiny
    plant = CLASSIC.CLASSICPlantNitrogenState(
        zeros(FT, 1, CLASSIC.N_PFTS),
        zeros(FT, 1, CLASSIC.N_PFTS),
        zeros(FT, 1, CLASSIC.N_PFTS),
        zeros(FT, 1, CLASSIC.N_PFTS),
        zeros(FT, 1, CLASSIC.N_PFTS),
        zeros(FT, 1, CLASSIC.N_PFTS),
        zeros(FT, 1, CLASSIC.N_PFTS),
        zeros(FT, 1, CLASSIC.N_PFTS),
        zeros(FT, 1, CLASSIC.N_PFTS),
        zeros(FT, 1, CLASSIC.N_PFTS),
        FT[tiny],
    )
    plant.green_leaf[1, 2] = FT(2)
    plant.brown_leaf[1, 2] = FT(3)
    plant.stem[1, 2] = FT(5)
    plant.root[1, 2] = FT(7)
    audit = d1_environmental_audit(FT, zero(FT))
    audit.pft_and_bare.free_living_bnf[1, 2] = FT(11)
    audit.plant.natural_bnf[1, 2] = FT(13)
    audit.plant.anthropogenic_bnf[1, 2] = FT(17)
    audit.pft_and_bare.applied_fertilizer[1, 2] = FT(19)
    audit.pft_and_bare.ammonium_deposition[1, 2] = FT(23)
    audit.pft_and_bare.nitrate_deposition[1, 2] = FT(29)
    audit.pft_and_bare.volatilization[1, 2] = FT(31)
    audit.pft_and_bare.leaching[1, 2] = FT(37)
    audit.pft_and_bare.nitrification_no[1, 2] = FT(41)
    audit.pft_and_bare.nitrification_n2o[1, 2] = FT(43)
    audit.pft_and_bare.denitrification_no[1, 2] = FT(47)
    audit.pft_and_bare.denitrification_n2o[1, 2] = FT(53)
    audit.pft_and_bare.denitrification_n2[1, 2] = FT(59)

    result = @inferred CLASSIC._finalize_stage_d1_phase_o!(
        CLASSIC._stage_d1_phase_o_cache(FT),
        state,
        audit,
        plant,
        parameters,
    )
    expected_bnf = FT(11) + FT(13) + FT(17)
    expected_net =
        expected_bnf + FT(19) + FT(23) + FT(29) - FT(31) - FT(37) -
        FT(41) - FT(43) - FT(47) - FT(53) - FT(59)
    @test audit.plant.vegetation_nitrogen_biomass[1, 2] ===
          FT(2) + FT(3) + FT(5) + FT(7)
    @test audit.pft_and_bare.total_bnf[1, 2] === expected_bnf
    @test audit.pft_and_bare.land_nitrogen_limitation_factor[1, 2] ===
          expected_net
    @test state.soil_nitrogen.ammonium[1, 1] === 0.0f0
    @test !signbit(state.soil_nitrogen.ammonium[1, 1])
    @test result.moss_biomass[1] === 0.0f0
    @test !signbit(result.moss_biomass[1])
end

@testset "CLASSIC Stage D1 Phase O rejects moss atomically" begin
    FT = Float64
    state = d1_environmental_state(FT)
    audit = d1_environmental_audit(FT, FT(43))
    plant = CLASSIC.CLASSICPlantNitrogenState(
        ntuple(_ -> ones(FT, 1, CLASSIC.N_PFTS), 10)...,
        ones(FT, 1),
    )
    state_before = _d1_phase_o_snapshot(state)
    audit_before = _d1_phase_o_snapshot(audit)
    plant_before = _d1_phase_o_snapshot(plant)
    moss_parameters =
        _d1_phase_o_moss_parameters(d1_environmental_parameters(FT))

    @test_throws ArgumentError CLASSIC._finalize_stage_d1_phase_o!(
        CLASSIC._stage_d1_phase_o_cache(FT),
        state,
        audit,
        plant,
        moss_parameters,
    )
    @test _d1_phase_o_snapshot(state) == state_before
    @test _d1_phase_o_snapshot(audit) == audit_before
    @test _d1_phase_o_snapshot(plant) == plant_before
end
