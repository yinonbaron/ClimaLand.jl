using Test

include("classic_stage_d1_environmental_test_helpers.jl")

_d1_phase_p_bits(value::AbstractArray{<:AbstractFloat}) = map(bitstring, value)
_d1_phase_p_bits(value::AbstractArray) = copy(value)
_d1_phase_p_bits(value::Number) = value
_d1_phase_p_bits(value) =
    map(field -> _d1_phase_p_bits(getproperty(value, field)), propertynames(value))

function _d1_phase_p_owned_snapshot(audit)
    return (
        _d1_phase_p_bits(audit.pft_and_bare.total_no),
        _d1_phase_p_bits(audit.pft_and_bare.total_n2o),
        _d1_phase_p_bits(audit.pft_and_bare.net_mineralization),
        _d1_phase_p_bits(audit.plant.total_nitrogen_uptake),
        _d1_phase_p_bits(audit.plant.total_nitrogen_litterfall),
    )
end

function _d1_phase_p_nonowned_snapshot(audit)
    pft_fields = filter(
        field -> field ∉ (:total_no, :total_n2o, :net_mineralization),
        propertynames(audit.pft_and_bare),
    )
    plant_fields = filter(
        field -> field ∉ (:total_nitrogen_uptake, :total_nitrogen_litterfall),
        propertynames(audit.plant),
    )
    return (
        stage_c = _d1_phase_p_bits(audit.stage_c),
        pft_and_bare = map(
            field -> _d1_phase_p_bits(getproperty(audit.pft_and_bare, field)),
            pft_fields,
        ),
        plant = map(
            field -> _d1_phase_p_bits(getproperty(audit.plant, field)),
            plant_fields,
        ),
        moss = _d1_phase_p_bits(audit.moss),
        budgets = _d1_phase_p_bits(audit.budgets),
    )
end

function _d1_phase_p_hot_path!(cache, audit)
    CLASSIC._derive_stage_d1_phase_p_diagnostics!(cache, audit)
    return nothing
end

@testset "CLASSIC Stage D1 Phase P derives five source diagnostics" begin
    FT = Float64
    @test isdefined(CLASSIC, :CLASSICStageD1PhasePCache)
    @test isdefined(CLASSIC, :_stage_d1_phase_p_cache)
    @test isdefined(CLASSIC, :_derive_stage_d1_phase_p_diagnostics!)
    isdefined(CLASSIC, :CLASSICStageD1PhasePCache) || return
    isdefined(CLASSIC, :_stage_d1_phase_p_cache) || return
    isdefined(CLASSIC, :_derive_stage_d1_phase_p_diagnostics!) || return

    audit = d1_environmental_audit(FT, FT(97))
    for category in 1:CLASSIC.N_CATEGORIES
        audit.pft_and_bare.nitrification_no[1, category] = FT(category)
        audit.pft_and_bare.denitrification_no[1, category] = FT(20 + category)
        audit.pft_and_bare.nitrification_n2o[1, category] = FT(40 + category)
        audit.pft_and_bare.denitrification_n2o[1, category] = FT(60 + category)
        audit.pft_and_bare.litter_mineralization[1, category] = FT(80 + category)
        audit.pft_and_bare.humus_mineralization[1, category] = FT(100 + category)
        audit.pft_and_bare.ammonium_immobilization[1, category] = FT(10 + category)
        audit.pft_and_bare.nitrate_immobilization[1, category] = FT(5 + category)
    end
    for pft in 1:CLASSIC.N_PFTS
        audit.plant.potential_ammonium_uptake[1, pft] = FT(pft)
        audit.plant.potential_nitrate_uptake[1, pft] = FT(2pft)
        audit.plant.actual_ammonium_uptake[1, pft] = FT(3pft)
        audit.plant.actual_nitrate_uptake[1, pft] = FT(4pft)
        audit.plant.leaf_nitrogen_litterfall[1, pft] = FT(5pft)
        audit.plant.stem_nitrogen_litterfall[1, pft] = FT(6pft)
        audit.plant.root_nitrogen_litterfall[1, pft] = FT(7pft)
    end
    nonowned_before = _d1_phase_p_nonowned_snapshot(audit)

    cache = CLASSIC._stage_d1_phase_p_cache(FT)
    result = @inferred CLASSIC._derive_stage_d1_phase_p_diagnostics!(cache, audit)
    @test result === nothing
    for category in 1:CLASSIC.N_CATEGORIES
        @test audit.pft_and_bare.total_no[1, category] ===
              FT(category) + FT(20 + category)
        @test audit.pft_and_bare.total_n2o[1, category] ===
              FT(40 + category) + FT(60 + category)
        @test audit.pft_and_bare.net_mineralization[1, category] ===
              FT(80 + category) + FT(100 + category) - FT(10 + category) -
              FT(5 + category)
    end
    for pft in 1:CLASSIC.N_PFTS
        @test audit.plant.total_nitrogen_uptake[1, pft] ===
              FT(pft) + FT(2pft) + FT(3pft) + FT(4pft)
        @test audit.plant.total_nitrogen_litterfall[1, pft] ===
              FT(5pft) + FT(6pft) + FT(7pft)
    end
    @test _d1_phase_p_nonowned_snapshot(audit) == nonowned_before
end

@testset "CLASSIC Stage D1 Phase P is atomic and allocation-free" begin
    for FT in (Float32, Float64)
        audit = d1_environmental_audit(FT, FT(31))
        fill!(audit.pft_and_bare.nitrification_no, FT(2))
        fill!(audit.pft_and_bare.denitrification_no, FT(-3))
        fill!(audit.pft_and_bare.nitrification_n2o, FT(5))
        fill!(audit.pft_and_bare.denitrification_n2o, FT(7))
        fill!(audit.pft_and_bare.litter_mineralization, FT(11))
        fill!(audit.pft_and_bare.humus_mineralization, FT(13))
        fill!(audit.pft_and_bare.ammonium_immobilization, FT(17))
        fill!(audit.pft_and_bare.nitrate_immobilization, FT(19))
        fill!(audit.plant.potential_ammonium_uptake, FT(23))
        fill!(audit.plant.potential_nitrate_uptake, FT(29))
        fill!(audit.plant.actual_ammonium_uptake, FT(31))
        fill!(audit.plant.actual_nitrate_uptake, FT(37))
        fill!(audit.plant.leaf_nitrogen_litterfall, FT(41))
        fill!(audit.plant.stem_nitrogen_litterfall, FT(43))
        fill!(audit.plant.root_nitrogen_litterfall, FT(47))
        cache = CLASSIC._stage_d1_phase_p_cache(FT)
        @test @inferred(CLASSIC._derive_stage_d1_phase_p_diagnostics!(cache, audit)) ===
              nothing
        @test all(==(-one(FT)), audit.pft_and_bare.total_no)
        @test all(==(FT(12)), audit.pft_and_bare.total_n2o)
        @test all(==(FT(-12)), audit.pft_and_bare.net_mineralization)
        @test all(==(FT(120)), audit.plant.total_nitrogen_uptake)
        @test all(==(FT(131)), audit.plant.total_nitrogen_litterfall)
        _d1_phase_p_hot_path!(cache, audit)
        @test @allocated(_d1_phase_p_hot_path!(cache, audit)) == 0
    end

    for invalid_field in (
        :nitrification_no,
        :denitrification_no,
        :nitrification_n2o,
        :denitrification_n2o,
        :litter_mineralization,
        :humus_mineralization,
        :ammonium_immobilization,
        :nitrate_immobilization,
    )
        audit = d1_environmental_audit(Float64, 17.0)
        getproperty(audit.pft_and_bare, invalid_field)[1, 4] = NaN
        owned_before = _d1_phase_p_owned_snapshot(audit)
        nonowned_before = _d1_phase_p_nonowned_snapshot(audit)
        @test_throws ArgumentError CLASSIC._derive_stage_d1_phase_p_diagnostics!(
            CLASSIC._stage_d1_phase_p_cache(Float64),
            audit,
        )
        @test _d1_phase_p_owned_snapshot(audit) == owned_before
        @test _d1_phase_p_nonowned_snapshot(audit) == nonowned_before
    end

    audit = d1_environmental_audit(Float64, 19.0)
    fill!(audit.pft_and_bare.nitrification_no, floatmax(Float64))
    fill!(audit.pft_and_bare.denitrification_no, floatmax(Float64))
    owned_before = _d1_phase_p_owned_snapshot(audit)
    nonowned_before = _d1_phase_p_nonowned_snapshot(audit)
    @test_throws ArgumentError CLASSIC._derive_stage_d1_phase_p_diagnostics!(
        CLASSIC._stage_d1_phase_p_cache(Float64),
        audit,
    )
    @test _d1_phase_p_owned_snapshot(audit) == owned_before
    @test _d1_phase_p_nonowned_snapshot(audit) == nonowned_before
end
