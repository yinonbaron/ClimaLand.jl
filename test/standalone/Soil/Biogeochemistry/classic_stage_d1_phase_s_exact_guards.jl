using Test

include("classic_stage_d1_phase_s_failure_order.jl")

function d1_phase_s_frozen_weighted13(values, coverage)
    bare = one(eltype(values)) - sum(coverage)
    return sum(values[:, 1:12] .* coverage) + values[1, 13] * bare
end

@testset "CLASSIC Stage D1 Phase S coupled residual matches frozen reduction bits" begin
    values64 = [
        -71914.72230815185,
        8.384981330126792e7,
        5182.57205841405,
        4.7821681105205385e-6,
        -2.3040847167150434e13,
        3.0654525682479195,
        4.905641920983952e-14,
        -4.474404927998153e-13,
        0.06393721277823462,
        1.7502664870407532e-5,
        -0.00955229011673072,
        -2.7626938093916883e-12,
        -6.123870457931259e8,
    ]
    cover64 = [
        -1.48613429031503e-13,
        0.005253095839539078,
        -7.815500535613703e-14,
        -3.5105863208275753e-11,
        -3.515590762979177e-14,
        -0.07363443566573713,
        1.5996469692731534e-15,
        -1.573144763086231e-7,
        5.945151070273149e-6,
        -2.062703181282486e-9,
        -1.239348467884321e-9,
        -1.9196027876486493e-5,
    ]
    for FT in (Float32, Float64)
        inputs = d1_phase_s_source_inputs(FT; spinfast = Int32(2))
        values = reshape(FT.(values64), 1, CLASSIC.N_CATEGORIES)
        coverage = reshape(FT.(cover64), 1, CLASSIC.N_PFTS)
        copyto!(inputs.phase_o.soil.ammonium, values)
        copyto!(inputs.forcing.stage_c.stage_b.fcancmx, coverage)
        expected = abs(d1_phase_s_frozen_weighted13(values, coverage))
        d1_phase_s_source_call!(inputs)
        uint_type = FT === Float32 ? UInt32 : UInt64
        @test reinterpret(uint_type, inputs.cache.coupled_residual[1]) ==
              reinterpret(uint_type, expected)
    end
end

@testset "CLASSIC Stage D1 Phase S tolerance belongs only to normal spin" begin
    for tolerance in (NaN, -1.0)
        inputs = d1_phase_s_source_inputs(Float64; spinfast = Int32(2))
        parameters = d1_environmental_parameters(
            Float64;
            spinfast = Int32(2),
            nitrogen_tolerance = tolerance,
        )
        inputs = merge(inputs, (; parameters))
        @test d1_phase_s_source_call!(inputs) === inputs.cache
        @test inputs.cache.balance_ready

        inputs = d1_phase_s_source_inputs(Float64)
        parameters = d1_environmental_parameters(
            Float64;
            nitrogen_tolerance = tolerance,
        )
        inputs = merge(inputs, (; parameters))
        fill!(inputs.audit.budgets.ammonium_nitrogen_residual, 17.0)
        @test_throws ArgumentError d1_phase_s_source_call!(inputs)
        @test !inputs.cache.balance_ready
        @test all(==(17.0), inputs.audit.budgets.ammonium_nitrogen_residual)
    end
end

@testset "CLASSIC Stage D1 Phase S binds balance caches to current forcing" begin
    inputs = d1_phase_s_source_inputs(Float64)
    inputs.forcing.stage_c.stage_b.fcancmx[1, 1] = 0.25
    @test_throws ArgumentError d1_phase_s_source_call!(inputs)
    @test !inputs.cache.balance_ready

    inputs = d1_phase_s_source_inputs(Float64)
    inputs.fertilizer.applied_fertilizer_grid[1] = 1.0
    @test_throws ArgumentError d1_phase_s_source_call!(inputs)
    @test !inputs.cache.balance_ready

    inputs = d1_phase_s_source_inputs(Float64; spinfast = Int32(2))
    inputs.grid_soil.grid_soil_ready = false
    inputs.grid_balance.balance_ready = false
    inputs.uptake.uptake_ready = false
    inputs.post_allocation.allocation_applied_ready = false
    inputs.fertilizer.fertilizer_grid_ready = false
    @test d1_phase_s_source_call!(inputs) === inputs.cache
    @test inputs.cache.balance_ready
end
