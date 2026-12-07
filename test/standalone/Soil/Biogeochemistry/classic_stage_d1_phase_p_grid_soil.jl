using Test

include("classic_stage_d1_environmental_test_helpers.jl")

_d1_phase_p_grid_bits(value::AbstractArray{<:AbstractFloat}) = map(bitstring, value)
_d1_phase_p_grid_bits(value::AbstractArray) = copy(value)
_d1_phase_p_grid_bits(value::Number) = value
_d1_phase_p_grid_bits(value) = map(
    field -> _d1_phase_p_grid_bits(getproperty(value, field)),
    propertynames(value),
)

function _d1_phase_p_grid_hot_path!(cache, state, forcing, parameters)
    CLASSIC._aggregate_stage_d1_phase_p_grid_soil!(cache, state, forcing, parameters)
    return nothing
end

@testset "CLASSIC Stage D1 Phase P2a grid soil aggregation" begin
    FT = Float64
    @test isdefined(CLASSIC, :CLASSICStageD1PhasePGridSoilCache)
    @test isdefined(CLASSIC, :_stage_d1_phase_p_grid_soil_cache)
    @test isdefined(CLASSIC, :_aggregate_stage_d1_phase_p_grid_soil!)
    isdefined(CLASSIC, :CLASSICStageD1PhasePGridSoilCache) || return
    isdefined(CLASSIC, :_stage_d1_phase_p_grid_soil_cache) || return
    isdefined(CLASSIC, :_aggregate_stage_d1_phase_p_grid_soil!) || return

    cover = zeros(FT, 1, CLASSIC.N_PFTS)
    cover[1, 1] = FT(0.2)
    cover[1, 2] = FT(0.3)
    forcing = d1_environmental_forcing(FT; canopy_fraction = cover)
    parameters = d1_environmental_parameters(FT)
    state = d1_environmental_state(FT)
    for category in 1:CLASSIC.N_CATEGORIES
        state.soil_nitrogen.ammonium[1, category] = FT(category)
        state.soil_nitrogen.nitrate[1, category] = FT(20 + category)
        state.soil_nitrogen.organic_litter[1, category] = FT(40 + category)
        state.soil_nitrogen.organic_soil[1, category] = FT(60 + category)
    end
    state_before = _d1_phase_p_grid_bits(state)
    forcing_before = _d1_phase_p_grid_bits(forcing)

    cache = CLASSIC._stage_d1_phase_p_grid_soil_cache(FT)
    result = @inferred CLASSIC._aggregate_stage_d1_phase_p_grid_soil!(
        cache,
        state,
        forcing,
        parameters,
    )
    @test result === cache
    @test cache.grid_soil_ready
    @test cache.bare_fraction[1] === FT(1) - FT(0.2) - FT(0.3)
    expected_ammonium =
        FT(1) * FT(0.2) + FT(2) * FT(0.3) + FT(13) * cache.bare_fraction[1]
    expected_nitrate =
        FT(21) * FT(0.2) + FT(22) * FT(0.3) + FT(33) * cache.bare_fraction[1]
    expected_litter =
        FT(41) * FT(0.2) + FT(42) * FT(0.3) + FT(53) * cache.bare_fraction[1]
    expected_soil =
        FT(61) * FT(0.2) + FT(62) * FT(0.3) + FT(73) * cache.bare_fraction[1]
    @test cache.ammonium[1] === expected_ammonium
    @test cache.nitrate[1] === expected_nitrate
    @test cache.organic_litter[1] === expected_litter
    @test cache.organic_soil[1] === expected_soil
    @test _d1_phase_p_grid_bits(state) == state_before
    @test _d1_phase_p_grid_bits(forcing) == forcing_before
end

@testset "CLASSIC Stage D1 Phase P2a boundaries and atomic guards" begin
    for FT in (Float32, Float64)
        parameters = d1_environmental_parameters(FT)
        state = d1_environmental_state(FT)
        pure_bare_forcing = d1_environmental_forcing(FT)
        cache = CLASSIC._stage_d1_phase_p_grid_soil_cache(FT)
        @test @inferred(CLASSIC._aggregate_stage_d1_phase_p_grid_soil!(
            cache,
            state,
            pure_bare_forcing,
            parameters,
        )) === cache
        @test cache.bare_fraction[1] === one(FT)
        @test cache.ammonium[1] === state.soil_nitrogen.ammonium[1, 13]
        @test cache.nitrate[1] === state.soil_nitrogen.nitrate[1, 13]
        @test cache.organic_litter[1] === state.soil_nitrogen.organic_litter[1, 13]
        @test cache.organic_soil[1] === state.soil_nitrogen.organic_soil[1, 13]

        cover = zeros(FT, 1, CLASSIC.N_PFTS)
        cover[1, 4] = one(FT)
        pure_pft_forcing = d1_environmental_forcing(FT; canopy_fraction = cover)
        CLASSIC._aggregate_stage_d1_phase_p_grid_soil!(
            cache,
            state,
            pure_pft_forcing,
            parameters,
        )
        @test cache.bare_fraction[1] === zero(FT)
        @test cache.ammonium[1] === state.soil_nitrogen.ammonium[1, 4]
        @test cache.nitrate[1] === state.soil_nitrogen.nitrate[1, 4]
        @test cache.organic_litter[1] === state.soil_nitrogen.organic_litter[1, 4]
        @test cache.organic_soil[1] === state.soil_nitrogen.organic_soil[1, 4]
        _d1_phase_p_grid_hot_path!(cache, state, pure_pft_forcing, parameters)
        @test @allocated(
            _d1_phase_p_grid_hot_path!(cache, state, pure_pft_forcing, parameters),
        ) == 0
    end

    FT = Float64
    parameters = d1_environmental_parameters(FT)
    signed_state = d1_environmental_state(FT)
    signed_state.soil_nitrogen.ammonium[1, 1] = FT(-3)
    signed_state.soil_nitrogen.ammonium[1, 13] = FT(7)
    negative_cover = [FT(-0.1) zeros(FT, 1, CLASSIC.N_PFTS - 1)]
    signed_cache = CLASSIC._stage_d1_phase_p_grid_soil_cache(FT)
    CLASSIC._aggregate_stage_d1_phase_p_grid_soil!(
        signed_cache,
        signed_state,
        d1_environmental_forcing(FT; canopy_fraction = negative_cover),
        parameters,
    )
    @test signed_cache.bare_fraction[1] === one(FT) - FT(-0.1)
    @test signed_cache.ammonium[1] ===
          FT(-3) * FT(-0.1) + FT(7) * signed_cache.bare_fraction[1]

    over_cover = fill(FT(0.1), 1, CLASSIC.N_PFTS)
    over_cache = CLASSIC._stage_d1_phase_p_grid_soil_cache(FT)
    CLASSIC._aggregate_stage_d1_phase_p_grid_soil!(
        over_cache,
        d1_environmental_state(FT),
        d1_environmental_forcing(FT; canopy_fraction = over_cover),
        parameters,
    )
    expected_bare = one(FT)
    for pft in 1:CLASSIC.N_PFTS
        expected_bare = expected_bare - over_cover[1, pft]
    end
    @test over_cache.bare_fraction[1] === expected_bare
    @test expected_bare < zero(FT)

    state = d1_environmental_state(FT)
    forcing = d1_environmental_forcing(
        FT;
        canopy_fraction = [FT(NaN) zeros(FT, 1, CLASSIC.N_PFTS - 1)],
    )
    cache = CLASSIC._stage_d1_phase_p_grid_soil_cache(FT)
    fill!(cache.bare_fraction, FT(7))
    fill!(cache.ammonium, FT(11))
    fill!(cache.nitrate, FT(13))
    fill!(cache.organic_litter, FT(17))
    fill!(cache.organic_soil, FT(19))
    cache_before = _d1_phase_p_grid_bits(cache)
    state_before = _d1_phase_p_grid_bits(state)
    forcing_before = _d1_phase_p_grid_bits(forcing)
    @test_throws ArgumentError CLASSIC._aggregate_stage_d1_phase_p_grid_soil!(
        cache,
        state,
        forcing,
        parameters,
    )
    @test _d1_phase_p_grid_bits(cache) == cache_before
    @test _d1_phase_p_grid_bits(state) == state_before
    @test _d1_phase_p_grid_bits(forcing) == forcing_before

end

@testset "CLASSIC Stage D1 Phase P2a rejects moss" begin
    FT = Float64
    parameters = d1_environmental_parameters(FT)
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
    moss_parameters = CLASSIC.CLASSICStageD1Parameters(
        moss_stage_c,
        parameters.scalar,
        parameters.pft,
        parameters.moss,
        parameters.classification,
    )
    cache = CLASSIC._stage_d1_phase_p_grid_soil_cache(FT)
    cache_before = _d1_phase_p_grid_bits(cache)
    @test_throws ArgumentError CLASSIC._aggregate_stage_d1_phase_p_grid_soil!(
        cache,
        d1_environmental_state(FT),
        d1_environmental_forcing(FT),
        moss_parameters,
    )
    @test _d1_phase_p_grid_bits(cache) == cache_before
end
