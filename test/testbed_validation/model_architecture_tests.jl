using Test
import ClimaComms
import ClimaLand
import StaticArrays
ClimaComms.@import_required_backends

const CLM5BGC = ClimaLand.Soil.Biogeochemistry.CLM5BGC

@testset "Driven-trajectory model seam" begin
    FT = Float64
    times = FT.((0, 1, 2, 3, 4))
    direct_carbon_input =
        (z, t) -> begin
            rate = t < FT(2) ? one(FT) : FT(3)
            return StaticArrays.SVector(rate, ntuple(_ -> zero(FT), 6)...)
        end
    model_drivers = CLM5BGC.PrescribedDrivers(;
        soil_temperature = (z, t) -> FT(273.15),
        soil_matric_potential = (z, t) -> FT(-15),
        direct_carbon_input,
    )
    domain = CLM5BGC.clm5bgc_column(FT; layer_thicknesses = fill(FT(0.1), 3))
    model = CLM5BGC.CLM5BGCSoilModel{FT}(;
        domain,
        drivers = model_drivers,
        temporal_mode = ClimaLand.LegacyDaily(),
    )

    variables = ClimaLand.prognostic_vars(model)
    initial_state = NamedTuple{variables}(map(_ -> zeros(FT, 3), variables))
    expected_metabolic = FT.((0, 1, 2, 5, 8.25))
    reference = NamedTuple{variables}(
        map(variables) do variable
            values =
                variable == :c_litter_metabolic ? expected_metabolic :
                zeros(FT, length(times))
            return map(value -> fill(value, 3), values)
        end,
    )
    tolerances = NamedTuple{variables}(
        map(variables) do variable
            return variable == :c_litter_metabolic ?
                   (atol = FT(0.3), rtol = zero(FT)) :
                   (atol = zero(FT), rtol = zero(FT))
        end,
    )
    trajectory_drivers = NamedTuple{(:times, :initial_state, :advance!)}((
        times,
        initial_state,
        CLM5BGC.make_legacy_step(model),
    ))
    exception_steps = (
        forcing_regime_change = (
            step = 4,
            variable = :c_litter_metabolic,
            minimum_increment_change = FT(1.5),
        ),
    )

    metrics = test_driven_trajectory(
        model,
        trajectory_drivers,
        reference,
        tolerances;
        exception_steps,
    )
    @test metrics.c_litter_metabolic.maximum_absolute_error ≈ FT(0.25)
    @test metrics.c_litter_metabolic.maximum_absolute_error_step == 5
    @test metrics.c_litter_metabolic.maximum_relative_error ≈ FT(0.25 / 8.25)
    @test metrics.c_litter_metabolic.compared_steps == 4
    @test all(
        variable == :c_litter_metabolic ||
        iszero(metrics[variable].maximum_absolute_error) for
        variable in variables
    )

    continuous_step = (
        step = 3,
        variable = :c_litter_metabolic,
        minimum_increment_change = FT(0.1),
    )
    @test_throws ArgumentError test_driven_trajectory(
        model,
        trajectory_drivers,
        reference,
        tolerances;
        exception_steps = (not_a_discontinuity = continuous_step,),
    )

    non_prognostic_step = (
        step = 4,
        variable = :diagnostic_flux,
        minimum_increment_change = FT(1.5),
    )
    reference_with_diagnostic = merge(
        reference,
        (diagnostic_flux = map(value -> fill(value, 3), expected_metabolic),),
    )
    @test_throws ArgumentError test_driven_trajectory(
        model,
        trajectory_drivers,
        reference_with_diagnostic,
        tolerances;
        exception_steps = (not_prognostic = non_prognostic_step,),
    )
end
