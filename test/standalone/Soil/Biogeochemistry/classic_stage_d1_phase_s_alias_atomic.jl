using Test

include("classic_stage_d1_phase_s_source_balance.jl")

function d1_phase_s_replace_budgets(inputs, budgets)
    audit = CLASSIC.CLASSICStageD1Audit(
        inputs.audit.stage_c,
        inputs.audit.pft_and_bare,
        inputs.audit.plant,
        inputs.audit.moss,
        budgets,
    )
    return merge(inputs, (; audit))
end

function d1_phase_s_atomic_throw(inputs)
    fill!(inputs.audit.budgets.ammonium_nitrogen_residual, 71)
    fill!(inputs.audit.budgets.nitrate_nitrogen_residual, 73)
    fill!(inputs.audit.budgets.plant_nitrogen_residual, 79)
    fill!(inputs.audit.budgets.organic_nitrogen_residual, 83)
    fill!(inputs.audit.budgets.coupled_nitrogen_residual, 89)
    cache_bits = (
        map(bitstring, inputs.cache.ammonium_residual),
        map(bitstring, inputs.cache.nitrate_residual),
        map(bitstring, inputs.cache.plant_residual),
        map(bitstring, inputs.cache.organic_residual),
        map(bitstring, inputs.cache.coupled_residual),
    )
    budget_bits = (
        map(bitstring, inputs.audit.budgets.ammonium_nitrogen_residual),
        map(bitstring, inputs.audit.budgets.nitrate_nitrogen_residual),
        map(bitstring, inputs.audit.budgets.plant_nitrogen_residual),
        map(bitstring, inputs.audit.budgets.organic_nitrogen_residual),
        map(bitstring, inputs.audit.budgets.coupled_nitrogen_residual),
    )
    @test_throws Exception d1_phase_s_source_call!(inputs)
    @test !inputs.cache.balance_ready
    @test cache_bits == (
        map(bitstring, inputs.cache.ammonium_residual),
        map(bitstring, inputs.cache.nitrate_residual),
        map(bitstring, inputs.cache.plant_residual),
        map(bitstring, inputs.cache.organic_residual),
        map(bitstring, inputs.cache.coupled_residual),
    )
    @test budget_bits == (
        map(bitstring, inputs.audit.budgets.ammonium_nitrogen_residual),
        map(bitstring, inputs.audit.budgets.nitrate_nitrogen_residual),
        map(bitstring, inputs.audit.budgets.plant_nitrogen_residual),
        map(bitstring, inputs.audit.budgets.organic_nitrogen_residual),
        map(bitstring, inputs.audit.budgets.coupled_nitrogen_residual),
    )
end

@testset "CLASSIC Stage D1 Phase S rejects output and destination aliases" begin
    builders = (
        inputs -> begin
            inputs.cache.nitrate_residual = inputs.cache.ammonium_residual
            inputs
        end,
        inputs -> begin
            inputs.cache.ammonium_residual = inputs.phase_o.soil.ammonium
            inputs
        end,
        inputs -> begin
            inputs.cache.ammonium_residual = inputs.audit.pft_and_bare.total_bnf
            inputs
        end,
        inputs -> begin
            inputs.cache.plant_residual = inputs.audit.plant.natural_bnf
            inputs
        end,
        inputs -> begin
            inputs.cache.coupled_residual =
                inputs.forcing.environment.deposition_nitrogen
            inputs
        end,
        inputs -> begin
            old = inputs.audit.budgets
            budgets = CLASSIC.CLASSICStageD1BudgetAudit(
                old.ammonium_nitrogen_residual,
                old.ammonium_nitrogen_residual,
                old.plant_nitrogen_residual,
                old.organic_nitrogen_residual,
                old.coupled_nitrogen_residual,
            )
            d1_phase_s_replace_budgets(inputs, budgets)
        end,
        inputs -> begin
            old = inputs.audit.budgets
            budgets = CLASSIC.CLASSICStageD1BudgetAudit(
                inputs.phase_o.soil.ammonium,
                old.nitrate_nitrogen_residual,
                old.plant_nitrogen_residual,
                old.organic_nitrogen_residual,
                old.coupled_nitrogen_residual,
            )
            d1_phase_s_replace_budgets(inputs, budgets)
        end,
        inputs -> begin
            old = inputs.audit.budgets
            budgets = CLASSIC.CLASSICStageD1BudgetAudit(
                inputs.audit.pft_and_bare.total_bnf,
                old.nitrate_nitrogen_residual,
                old.plant_nitrogen_residual,
                old.organic_nitrogen_residual,
                old.coupled_nitrogen_residual,
            )
            d1_phase_s_replace_budgets(inputs, budgets)
        end,
    )
    for build in builders
        d1_phase_s_atomic_throw(build(d1_phase_s_source_inputs(Float64)))
    end
end

@testset "CLASSIC Stage D1 Phase S rejects nonfinite inputs atomically" begin
    inputs = d1_phase_s_source_inputs(Float64)
    inputs.phase_o.soil.ammonium[1, 1] = NaN
    d1_phase_s_atomic_throw(inputs)

    inputs = d1_phase_s_source_inputs(Float64)
    inputs.grid_balance.nitrification[1] = NaN
    d1_phase_s_atomic_throw(inputs)

    inputs = d1_phase_s_source_inputs(Float64)
    inputs.baseline.soil_nitrogen.ammonium[1, 1] = floatmax(Float64)
    inputs.audit.pft_and_bare.applied_fertilizer[1, 1] = floatmax(Float64)
    d1_phase_s_atomic_throw(inputs)
end

@testset "CLASSIC Stage D1 Phase S composite is allocation free" begin
    for FT in (Float32, Float64)
        inputs = d1_phase_s_source_inputs(FT)
        d1_phase_s_source_call!(inputs)
        @test @allocated(d1_phase_s_source_call!(inputs)) == 0
    end
end
