using Test

include("classic_stage_d1_phase_s_source_balance.jl")

function d1_phase_s_error(inputs)
    return try
        d1_phase_s_source_call!(inputs)
        nothing
    catch exception
        exception
    end
end

@testset "CLASSIC Stage D1 Phase S source failure families" begin
    cases = (
        (-1, 3, inputs -> (inputs.phase_o.soil.ammonium[1, 3] = 1.0)),
        (-2, 4, inputs -> (inputs.phase_o.soil.nitrate[1, 4] = 1.0)),
        (-5, 5, inputs -> (inputs.phase_o.plant.green_leaf[1, 5] = 1.0)),
        (-6, 8, inputs -> (inputs.phase_o.plant.brown_leaf[1, 8] = 1.0)),
        (-9, 6, inputs -> (inputs.phase_o.plant.stem[1, 6] = 1.0)),
        (-12, 7, inputs -> (inputs.phase_o.plant.root[1, 7] = 1.0)),
        (-13, 9, inputs -> (inputs.phase_o.soil.organic_litter[1, 9] = 1.0)),
        (-14, 10, inputs -> (inputs.phase_o.soil.organic_soil[1, 10] = 1.0)),
        (-15, 1, inputs -> (inputs.grid_soil.ammonium[1] = 1.0)),
        (-16, 1, inputs -> (inputs.grid_soil.nitrate[1] = 1.0)),
        (-17, 1, inputs -> (inputs.grid_balance.green_leaf[1] = 1.0)),
        (-18, 1, inputs -> (inputs.grid_balance.stem[1] = 1.0)),
        (-19, 1, inputs -> (inputs.grid_balance.root[1] = 1.0)),
        (-20, 1, inputs -> (inputs.grid_soil.organic_litter[1] = 1.0)),
        (-21, 1, inputs -> (inputs.grid_soil.organic_soil[1] = 1.0)),
    )
    for (code, index, mutate!) in cases
        inputs = d1_phase_s_source_inputs(Float64)
        mutate!(inputs)
        error = d1_phase_s_error(inputs)
        @test error isa CLASSIC.CLASSICStageD1BalanceError
        if error isa CLASSIC.CLASSICStageD1BalanceError
            @test error.code == Int32(code)
            @test error.index == Int32(index)
        end
        @test !inputs.cache.balance_ready
    end
end

@testset "CLASSIC Stage D1 Phase S strict tolerance and signed checks" begin
    tolerance = 1.0
    inputs = d1_phase_s_source_inputs(Float64)
    inputs = merge(
        inputs,
        (parameters = d1_environmental_parameters(
            Float64;
            nitrogen_tolerance = tolerance,
        ),),
    )
    inputs.phase_o.soil.ammonium[1, 1] = tolerance
    @test d1_phase_s_source_call!(inputs) === inputs.cache

    inputs = d1_phase_s_source_inputs(Float64)
    inputs = merge(
        inputs,
        (parameters = d1_environmental_parameters(
            Float64;
            nitrogen_tolerance = tolerance,
        ),),
    )
    inputs.phase_o.soil.ammonium[1, 1] = nextfloat(tolerance)
    @test d1_phase_s_error(inputs).code == Int32(-1)

    for field in (:stem, :root)
        inputs = d1_phase_s_source_inputs(Float64)
        getproperty(inputs.phase_o.plant, field)[1, 1] = -100.0
        @test d1_phase_s_source_call!(inputs) === inputs.cache
        inputs = d1_phase_s_source_inputs(Float64)
        getproperty(inputs.phase_o.plant, field)[1, 1] = 100.0
        code = field === :stem ? Int32(-9) : Int32(-12)
        @test d1_phase_s_error(inputs).code == code
    end
end

@testset "CLASSIC Stage D1 Phase S branch and precedence semantics" begin
    inputs = d1_phase_s_source_inputs(Float64)
    inputs.phase_o.plant.brown_leaf[1, 1] = 100.0
    @test d1_phase_s_source_call!(inputs) === inputs.cache
    @test inputs.cache.plant_residual[1, 1] === 100.0

    inputs = d1_phase_s_source_inputs(Float64)
    inputs.phase_o.soil.nitrate[1, 1] = 1.0
    inputs.phase_o.soil.ammonium[1, 4] = 1.0
    error = d1_phase_s_error(inputs)
    @test error.code == Int32(-1)
    @test error.index == Int32(4)

    inputs = d1_phase_s_source_inputs(Float64)
    inputs.phase_o.soil.ammonium[1, 7] = 1.0
    inputs.phase_o.soil.ammonium[1, 2] = 1.0
    error = d1_phase_s_error(inputs)
    @test error.code == Int32(-1)
    @test error.index == Int32(2)
end
