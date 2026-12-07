using Test

include("classic_stage_d1_phase_s_alias_atomic.jl")

@testset "CLASSIC Stage D1 Phase S rejects malformed output shapes atomically" begin
    builders = (
        inputs -> (inputs.cache.ammonium_residual = zeros(Float64, 0, 13)),
        inputs -> (inputs.cache.nitrate_residual = zeros(Float64, 1, 12)),
        inputs -> (inputs.cache.plant_residual = zeros(Float64, 1, 13)),
        inputs -> (inputs.cache.organic_residual = zeros(Float64, 13, 1)),
        inputs -> (inputs.cache.coupled_residual = Float64[]),
    )
    for build! in builders
        inputs = d1_phase_s_source_inputs(Float64)
        build!(inputs)
        d1_phase_s_atomic_throw(inputs)
    end
end

@testset "CLASSIC Stage D1 Phase S protects every immutable argument class" begin
    builders = (
        inputs -> begin
            inputs.cache.plant_residual = inputs.forcing.plant_carbon.green_leaf
            inputs
        end,
        inputs -> begin
            inputs.cache.plant_residual =
                inputs.phase_o.plant.green_leaf_nonstructural
            inputs
        end,
        inputs -> begin
            inputs.cache.plant_residual =
                inputs.baseline.plant_nitrogen.root_structural
            inputs
        end,
        inputs -> begin
            inputs.cache.coupled_residual =
                inputs.parameters.pft.maximum_leaf_carbon_to_nitrogen_ratio
            inputs
        end,
        inputs -> begin
            old = inputs.audit.budgets
            budgets = CLASSIC.CLASSICStageD1BudgetAudit(
                old.ammonium_nitrogen_residual,
                old.nitrate_nitrogen_residual,
                inputs.forcing.plant_carbon.green_leaf,
                old.organic_nitrogen_residual,
                old.coupled_nitrogen_residual,
            )
            d1_phase_s_replace_budgets(inputs, budgets)
        end,
        inputs -> begin
            old = inputs.audit.budgets
            budgets = CLASSIC.CLASSICStageD1BudgetAudit(
                old.ammonium_nitrogen_residual,
                old.nitrate_nitrogen_residual,
                inputs.baseline.plant_nitrogen.stem_nonstructural,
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

@testset "CLASSIC Stage D1 Phase S rejects nonfinite grass transfer" begin
    inputs = d1_phase_s_source_inputs(Float64)
    inputs.audit.plant.grass_green_to_brown_leaf_nitrogen[1, 8] = NaN
    d1_phase_s_atomic_throw(inputs)
end
