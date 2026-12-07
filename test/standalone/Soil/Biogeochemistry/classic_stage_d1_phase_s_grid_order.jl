using Test

include("classic_stage_d1_phase_s_source_balance.jl")

function d1_phase_s_direct_source_check!(inputs)
    return CLASSIC._check_stage_d1_phase_s_source_balance!(
        inputs.grid_soil,
        inputs.grid_balance,
        inputs.uptake,
        inputs.post_allocation,
        inputs.fertilizer,
        inputs.phase_o,
        inputs.baseline,
        inputs.audit,
        inputs.forcing,
        inputs.parameters,
    )
end

@testset "CLASSIC Stage D1 Phase S grid ammonium expression order" begin
    inputs = d1_phase_s_source_inputs(Float64)
    parameters = d1_environmental_parameters(Float64; nitrogen_tolerance = 0.0)
    inputs = merge(inputs, (; parameters))
    b, f, v, n, no, n2o, uptake, min_litter, min_humus, immobilization = (
        -1.42660223735515e9,
        -4.01185766894685e9,
        8.876182652153379e-8,
        -3686.363332976172,
        -8.226434337104488e-7,
        1.7690498979700886e-9,
        1.1832069113393867e11,
        -1.921773156406401e7,
        -1.3346751392063947e-9,
        -1.719050708733527e10,
    )
    inputs.baseline.soil_nitrogen.ammonium[1, CLASSIC.N_CATEGORIES] = b
    inputs.phase_o.soil.ammonium[1, CLASSIC.N_CATEGORIES] = b
    inputs.fertilizer.applied_fertilizer_grid[1] = f
    inputs.grid_balance.volatilization[1] = v
    inputs.grid_balance.nitrification[1] = n
    inputs.grid_balance.nitrification_no[1] = no
    inputs.grid_balance.nitrification_n2o[1] = n2o
    inputs.grid_balance.ammonium_uptake[1] = uptake
    inputs.grid_balance.litter_mineralization[1] = min_litter
    inputs.grid_balance.humus_mineralization[1] = min_humus
    inputs.grid_balance.ammonium_immobilization[1] = immobilization
    source = b + f - v - n - no - n2o - uptake + min_litter + min_humus -
             immobilization
    old = b + f - v - n - no - n2o + min_litter + min_humus - immobilization -
          uptake
    @test reinterpret(UInt64, source) != reinterpret(UInt64, old)
    inputs.grid_soil.ammonium[1] = source
    inputs.grid_soil.nitrate[1] = n
    inputs.grid_soil.organic_litter[1] = -min_litter
    inputs.grid_soil.organic_soil[1] = -min_humus + immobilization
    @test d1_phase_s_direct_source_check!(inputs) === nothing
end

@testset "CLASSIC Stage D1 Phase S grid nitrate expression order" begin
    inputs = d1_phase_s_source_inputs(Float64)
    parameters = d1_environmental_parameters(Float64; nitrogen_tolerance = 0.0)
    inputs = merge(inputs, (; parameters))
    b, nitrification, denitrification, leaching, uptake, immobilization = (
        -54.32320966351316,
        1.1780876082176239e-7,
        -915.5628198880449,
        6.531421986605095e-9,
        -6.084772036225917e12,
        -2.368827372225272e6,
    )
    inputs.baseline.soil_nitrogen.nitrate[1, CLASSIC.N_CATEGORIES] = b
    inputs.phase_o.soil.nitrate[1, CLASSIC.N_CATEGORIES] = b
    inputs.grid_balance.nitrification[1] = nitrification
    inputs.grid_balance.denitrification[1] = denitrification
    inputs.grid_balance.leaching[1] = leaching
    inputs.grid_balance.nitrate_uptake[1] = uptake
    inputs.grid_balance.nitrate_immobilization[1] = immobilization
    source = b + nitrification - denitrification - leaching - uptake - immobilization
    old = b + nitrification - denitrification - leaching - immobilization - uptake
    @test reinterpret(UInt64, source) != reinterpret(UInt64, old)
    inputs.grid_soil.nitrate[1] = source
    inputs.grid_soil.ammonium[1] = -nitrification
    inputs.grid_soil.organic_soil[1] = immobilization
    @test d1_phase_s_direct_source_check!(inputs) === nothing
end
