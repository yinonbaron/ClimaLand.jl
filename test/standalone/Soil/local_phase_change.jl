using Test
import ClimaLand.Parameters as LP
import ClimaLand.Soil as Soil

function test_parameters(::Type{FT}) where {FT}
    toml_dict = LP.create_toml_dict(FT)
    model_parameters = Soil.EnergyHydrologyParameters(
        toml_dict;
        ν = FT(0.55),
        ν_ss_om = FT(0.1),
        ν_ss_quartz = FT(0.1),
        ν_ss_gravel = FT(0.1),
        hydrology_cm = Soil.vanGenuchten{FT}(; α = FT(2), n = FT(1.4)),
        K_sat = FT(1e-5),
        S_s = FT(1e-3),
        θ_r = FT(0.02),
    )
    earth = model_parameters.earth_param_set
    return @inferred Soil.LocalPhaseChangeParameters(;
        ν = model_parameters.ν,
        θ_r = model_parameters.θ_r,
        ρc_ds = model_parameters.ρc_ds,
        κ_dry = model_parameters.κ_dry,
        κ_sat_unfrozen = model_parameters.κ_sat_unfrozen,
        κ_sat_frozen = model_parameters.κ_sat_frozen,
        α = model_parameters.α,
        β = model_parameters.β,
        ν_ss_om = model_parameters.ν_ss_om,
        ν_ss_quartz = model_parameters.ν_ss_quartz,
        ν_ss_gravel = model_parameters.ν_ss_gravel,
        hydrology_cm = model_parameters.hydrology_cm,
        ρ_i = FT(LP.ρ_cloud_ice(earth)),
        ρ_l = FT(LP.ρ_cloud_liq(earth)),
        cp_i = FT(LP.cp_i(earth)),
        cp_l = FT(LP.cp_l(earth)),
        T_0 = FT(LP.T_0(earth)),
        LH_f0 = FT(LP.LH_f0(earth)),
        T_freeze = FT(LP.T_freeze(earth)),
        grav = FT(LP.grav(earth)),
    )
end

function representability_regression_parameters()
    FT = Float64
    return Soil.LocalPhaseChangeParameters(;
        ν = 0.399474561214447,
        θ_r = 0.07724496722221375,
        ρc_ds = 1.2332190682440428e6,
        κ_dry = 0.20859587282579414,
        κ_sat_unfrozen = 1.3934638904785375,
        κ_sat_frozen = 2.3943820961568494,
        α = 0.24,
        β = 18.3,
        ν_ss_om = 0.0871334820985794,
        ν_ss_quartz = 0.18120750784873962,
        ν_ss_gravel = 0.02459433116018772,
        hydrology_cm = Soil.vanGenuchten{FT}(;
            α = 0.9305630922317505,
            n = 1.4591776132583618,
        ),
        ρ_i = 916.7,
        ρ_l = 1000.0,
        cp_i = 2070.0,
        cp_l = 4181.0,
        T_0 = 273.16,
        LH_f0 = 333600.0,
        T_freeze = 273.15,
        grav = 9.81,
    )
end

function internal_energy_at_temperature(ϑ_l, θ_i, temperature, parameters)
    θ_l =
        Soil.volumetric_liquid_fraction(ϑ_l, parameters.ν - θ_i, parameters.θ_r)
    heat_capacity =
        parameters.ρc_ds +
        θ_l * parameters.ρ_l * parameters.cp_l +
        θ_i * parameters.ρ_i * parameters.cp_i
    return heat_capacity * (temperature - parameters.T_0) -
           θ_i * parameters.ρ_i * parameters.LH_f0
end

function phase_source_at(state, Δz, parameters)
    θ_l = Soil.volumetric_liquid_fraction(
        state.augmented_liquid_fraction,
        parameters.ν - state.ice_fraction,
        parameters.θ_r,
    )
    heat_capacity =
        parameters.ρc_ds +
        θ_l * parameters.ρ_l * parameters.cp_l +
        state.ice_fraction * parameters.ρ_i * parameters.cp_i
    temperature =
        parameters.T_0 +
        (
            state.internal_energy +
            state.ice_fraction * parameters.ρ_i * parameters.LH_f0
        ) / heat_capacity
    conductivity = Soil.thermal_conductivity(
        parameters.κ_dry,
        Soil.kersten_number(
            state.ice_fraction,
            Soil.relative_saturation(θ_l, state.ice_fraction, parameters.ν),
            parameters.α,
            parameters.β,
            parameters.ν_ss_om,
            parameters.ν_ss_quartz,
            parameters.ν_ss_gravel,
        ),
        Soil.κ_sat(
            θ_l,
            state.ice_fraction,
            parameters.κ_sat_unfrozen,
            parameters.κ_sat_frozen,
        ),
    )
    source = Soil.phase_change_source(
        θ_l,
        state.ice_fraction,
        temperature,
        Soil.thermal_time(heat_capacity, Δz, conductivity),
        parameters.ν,
        parameters.θ_r,
        parameters.hydrology_cm,
        parameters.ρ_i,
        parameters.ρ_l,
        parameters.LH_f0,
        parameters.T_freeze,
        parameters.grav,
    )
    return (; source, temperature, physical_liquid_fraction = θ_l)
end

phase_tolerance(::Type{FT}, values...) where {FT} =
    FT(16) * eps(FT) * max(one(FT), mapreduce(abs, max, values))

function assert_local_phase_contract(initial, result, Δt, Δz, parameters)
    FT = typeof(initial.augmented_liquid_fraction)
    density_ratio = parameters.ρ_i / parameters.ρ_l
    initial_water =
        initial.augmented_liquid_fraction + density_ratio * initial.ice_fraction
    final_water =
        result.augmented_liquid_fraction + density_ratio * result.ice_fraction
    lower = -density_ratio * initial.ice_fraction
    upper = initial.augmented_liquid_fraction - parameters.θ_r
    q = result.phase_transfer_liquid_fraction

    @test result.converged
    @test result.augmented_liquid_fraction >= parameters.θ_r - 8eps(FT)
    @test result.ice_fraction >= -8eps(FT)
    @test result.augmented_liquid_fraction ≈
          initial.augmented_liquid_fraction - q rtol = 8eps(FT) atol = 8eps(FT)
    @test result.ice_fraction ≈ initial.ice_fraction + q / density_ratio rtol =
        8eps(FT) atol = 8eps(FT)
    @test final_water ≈ initial_water rtol = 8eps(FT) atol = 8eps(FT)
    @test result.internal_energy === initial.internal_energy

    @test result.initial_bracket_lower === lower
    @test result.initial_bracket_upper === upper
    @test result.initial_bracket_width === upper - lower
    @test result.final_bracket_lower <= q <= result.final_bracket_upper
    @test lower <= result.final_bracket_lower
    @test result.final_bracket_upper <= upper
    @test result.final_bracket_width ===
          result.final_bracket_upper - result.final_bracket_lower
    @test 0 <= result.iterations <= result.iteration_limit
    @test result.iteration_limit == 2 * precision(FT)

    final_state = (
        augmented_liquid_fraction = result.augmented_liquid_fraction,
        ice_fraction = result.ice_fraction,
        internal_energy = result.internal_energy,
    )
    final_source = phase_source_at(final_state, Δz, parameters).source
    residual = q - Δt * final_source
    @test result.residual ≈ residual rtol = 8eps(FT) atol = 8eps(FT)
    @test result.transfer_tolerance === phase_tolerance(FT, lower, upper)
    @test result.residual_tolerance ===
          phase_tolerance(FT, q, Δt * final_source)
    if result.convergence_reason == :representability_limited
        @test result.representability_limited
        @test result.representability_bracket_adjacent
        @test nextfloat(result.final_bracket_lower) ===
              result.final_bracket_upper
        @test isfinite(result.final_lower_residual)
        @test isfinite(result.final_upper_residual)
        @test !iszero(result.final_lower_residual)
        @test !iszero(result.final_upper_residual)
        @test signbit(result.final_lower_residual) !=
              signbit(result.final_upper_residual)
        selected =
            abs(result.final_lower_residual) <=
            abs(result.final_upper_residual) ?
            (:lower, result.final_bracket_lower, result.final_lower_residual) :
            (:upper, result.final_bracket_upper, result.final_upper_residual)
        @test result.selected_bracket_endpoint == selected[1]
        @test q === selected[2]
        @test result.residual === selected[3]
    else
        @test result.convergence_reason in
              (:residual_and_bracket, :exact_root, :bracket_endpoint)
        @test !result.representability_limited
        @test !result.representability_bracket_adjacent
        @test result.selected_bracket_endpoint in
              (:none, :lower, :upper, :interior)
        @test abs(residual) <= result.residual_tolerance
    end
    @test result.final_bracket_width <= result.transfer_tolerance
    @test result.phase_active == !iszero(q)
    @test result.bound_active == (q == lower || q == upper)
    @test result.solver == :bound_constrained_backward_euler
end

function state_at_temperature(ϑ_l, θ_i, temperature, parameters)
    return (
        augmented_liquid_fraction = ϑ_l,
        ice_fraction = θ_i,
        internal_energy = internal_energy_at_temperature(
            ϑ_l,
            θ_i,
            temperature,
            parameters,
        ),
    )
end

function assert_noop_metadata(initial, result, parameters; solver = :none)
    FT = typeof(initial.augmented_liquid_fraction)
    density_ratio = parameters.ρ_i / parameters.ρ_l
    lower = -density_ratio * initial.ice_fraction
    upper = initial.augmented_liquid_fraction - parameters.θ_r
    @test result.initial_bracket_lower === lower
    @test result.initial_bracket_upper === upper
    @test result.initial_bracket_width === upper - lower
    @test result.final_bracket_lower === zero(FT)
    @test result.final_bracket_upper === zero(FT)
    @test result.final_bracket_width === zero(FT)
    @test result.transfer_tolerance === phase_tolerance(FT, lower, upper)
    @test result.residual_tolerance === phase_tolerance(FT, zero(FT), zero(FT))
    @test result.iterations == 0
    @test result.iteration_limit == 2 * precision(FT)
    @test !result.phase_active
    @test !result.bound_active
    @test result.converged
    @test result.convergence_reason == :no_op
    @test !result.representability_limited
    @test !result.representability_bracket_adjacent
    @test result.selected_bracket_endpoint == :none
    @test result.final_lower_residual === zero(FT)
    @test result.final_upper_residual === zero(FT)
    @test result.solver == solver
end

@testset "Local conservative soil phase change" begin
    for FT in (Float32, Float64)
        @testset "$FT" begin
            parameters = test_parameters(FT)
            Δz = FT(0.01751282)

            cold = state_at_temperature(FT(0.30), FT(0.05), FT(260), parameters)
            cold_source = phase_source_at(cold, Δz, parameters).source
            @test cold_source > 0
            frozen = @inferred Soil.local_phase_change_update(
                cold.augmented_liquid_fraction,
                cold.ice_fraction,
                cold.internal_energy,
                FT(225),
                Δz,
                parameters,
            )
            assert_local_phase_contract(cold, frozen, FT(225), Δz, parameters)
            @test signbit(frozen.phase_transfer_liquid_fraction) ==
                  signbit(cold_source)
            @test frozen.phase_transfer_liquid_fraction > 0

            warm = state_at_temperature(FT(0.11), FT(0.08), FT(280), parameters)
            warm_source = phase_source_at(warm, Δz, parameters).source
            @test warm_source < 0
            melted = @inferred Soil.local_phase_change_update(
                warm.augmented_liquid_fraction,
                warm.ice_fraction,
                warm.internal_energy,
                FT(225),
                Δz,
                parameters,
            )
            assert_local_phase_contract(warm, melted, FT(225), Δz, parameters)
            @test signbit(melted.phase_transfer_liquid_fraction) ==
                  signbit(warm_source)
            @test melted.phase_transfer_liquid_fraction < 0

            regression_regimes = (
                state_at_temperature(
                    FT(0.07140874004995058),
                    FT(0.33601867225742255),
                    FT(296.66707715000234),
                    parameters,
                ) => FT(900),
                state_at_temperature(
                    FT(0.1653514341478974),
                    FT(1.0299412894827934e-5),
                    FT(272.93457519429427),
                    parameters,
                ) => FT(112.5),
            )
            for (initial, Δt) in regression_regimes
                initial_source = phase_source_at(initial, Δz, parameters).source
                result = Soil.local_phase_change_update(
                    initial.augmented_liquid_fraction,
                    initial.ice_fraction,
                    initial.internal_energy,
                    Δt,
                    Δz,
                    parameters,
                )
                assert_local_phase_contract(initial, result, Δt, Δz, parameters)
                @test sign(result.phase_transfer_liquid_fraction) ==
                      sign(initial_source)
            end

            equilibrium = state_at_temperature(
                parameters.ν,
                zero(FT),
                FT(280),
                parameters,
            )
            @test iszero(phase_source_at(equilibrium, Δz, parameters).source)
            unchanged = Soil.local_phase_change_update(
                equilibrium.augmented_liquid_fraction,
                equilibrium.ice_fraction,
                equilibrium.internal_energy,
                FT(225),
                Δz,
                parameters,
            )
            @test unchanged.augmented_liquid_fraction ===
                  equilibrium.augmented_liquid_fraction
            @test unchanged.ice_fraction === equilibrium.ice_fraction
            @test unchanged.internal_energy === equilibrium.internal_energy
            @test unchanged.phase_transfer_liquid_fraction === zero(FT)
            @test unchanged.residual === zero(FT)
            @test unchanged.zero_transfer_in_physical_bracket
            assert_noop_metadata(
                equilibrium,
                unchanged,
                parameters;
                solver = :bound_constrained_backward_euler,
            )

            dry_equilibrium = state_at_temperature(
                parameters.θ_r,
                zero(FT),
                FT(280),
                parameters,
            )
            @test iszero(
                phase_source_at(dry_equilibrium, Δz, parameters).source,
            )
            dry_unchanged = Soil.local_phase_change_update(
                dry_equilibrium.augmented_liquid_fraction,
                dry_equilibrium.ice_fraction,
                dry_equilibrium.internal_energy,
                FT(225),
                Δz,
                parameters,
            )
            @test dry_unchanged.augmented_liquid_fraction ===
                  dry_equilibrium.augmented_liquid_fraction
            @test dry_unchanged.ice_fraction === dry_equilibrium.ice_fraction
            @test dry_unchanged.internal_energy ===
                  dry_equilibrium.internal_energy
            @test dry_unchanged.phase_transfer_liquid_fraction === zero(FT)
            @test dry_unchanged.residual === zero(FT)
            @test dry_unchanged.zero_transfer_in_physical_bracket
            assert_noop_metadata(
                dry_equilibrium,
                dry_unchanged,
                parameters;
                solver = :bound_constrained_backward_euler,
            )

            restarted = Soil.local_phase_change_update(
                cold.augmented_liquid_fraction,
                cold.ice_fraction,
                cold.internal_energy,
                zero(FT),
                Δz,
                parameters,
            )
            @test restarted.augmented_liquid_fraction ===
                  cold.augmented_liquid_fraction
            @test restarted.ice_fraction === cold.ice_fraction
            @test restarted.internal_energy === cold.internal_energy
            @test restarted.phase_transfer_liquid_fraction === zero(FT)
            @test restarted.residual === zero(FT)
            @test restarted.zero_transfer_in_physical_bracket
            assert_noop_metadata(cold, restarted, parameters)

            invalid_inputs = (
                (FT(NaN), cold.ice_fraction, cold.internal_energy, FT(225), Δz),
                (
                    cold.augmented_liquid_fraction,
                    FT(Inf),
                    cold.internal_energy,
                    FT(225),
                    Δz,
                ),
                (
                    cold.augmented_liquid_fraction,
                    cold.ice_fraction,
                    FT(NaN),
                    FT(225),
                    Δz,
                ),
                (
                    parameters.θ_r / 2,
                    zero(FT),
                    cold.internal_energy,
                    FT(225),
                    Δz,
                ),
                (
                    cold.augmented_liquid_fraction,
                    FT(-0.01),
                    cold.internal_energy,
                    FT(225),
                    Δz,
                ),
                (
                    cold.augmented_liquid_fraction,
                    cold.ice_fraction,
                    cold.internal_energy,
                    FT(-1),
                    Δz,
                ),
                (
                    cold.augmented_liquid_fraction,
                    cold.ice_fraction,
                    cold.internal_energy,
                    FT(NaN),
                    Δz,
                ),
                (
                    cold.augmented_liquid_fraction,
                    cold.ice_fraction,
                    cold.internal_energy,
                    FT(Inf),
                    Δz,
                ),
                (
                    cold.augmented_liquid_fraction,
                    cold.ice_fraction,
                    cold.internal_energy,
                    FT(225),
                    zero(FT),
                ),
                (
                    cold.augmented_liquid_fraction,
                    cold.ice_fraction,
                    cold.internal_energy,
                    FT(225),
                    FT(-1),
                ),
                (
                    cold.augmented_liquid_fraction,
                    cold.ice_fraction,
                    cold.internal_energy,
                    FT(225),
                    FT(NaN),
                ),
                (
                    cold.augmented_liquid_fraction,
                    cold.ice_fraction,
                    cold.internal_energy,
                    FT(225),
                    FT(Inf),
                ),
            )
            for (ϑ_l, θ_i, ρe_int, Δt, layer_thickness) in invalid_inputs
                @test_throws DomainError Soil.local_phase_change_update(
                    ϑ_l,
                    θ_i,
                    ρe_int,
                    Δt,
                    layer_thickness,
                    parameters,
                )
            end

            tolerance = phase_tolerance(FT, zero(FT), one(FT))
            @test_throws DomainError Soil._solve_bracketed_phase_transfer(
                q -> q + one(FT),
                zero(FT),
                one(FT),
                tolerance,
                tolerance,
                2 * precision(FT),
            )

            adjacent_lower = FT(0.125)
            adjacent_upper = nextfloat(adjacent_lower)
            exact_root =
                (BigFloat(adjacent_lower) + BigFloat(adjacent_upper)) /
                BigFloat(2)
            steep_residual(q) = FT(BigFloat(4096) * (BigFloat(q) - exact_root))
            adjacent_solution = Soil._solve_bracketed_phase_transfer(
                steep_residual,
                adjacent_lower,
                adjacent_upper,
                phase_tolerance(FT, zero(FT), zero(FT)),
                phase_tolerance(FT, adjacent_lower, adjacent_upper),
                2 * precision(FT),
            )
            @test adjacent_solution.convergence_reason ==
                  :representability_limited
            @test adjacent_solution.representability_bracket_adjacent
            @test adjacent_solution.final_lower === adjacent_lower
            @test adjacent_solution.final_upper === adjacent_upper
            @test adjacent_solution.final_lower_residual < zero(FT)
            @test adjacent_solution.final_upper_residual > zero(FT)
            @test adjacent_solution.selected_bracket_endpoint == :lower
            @test adjacent_solution.transfer === adjacent_lower
            @test adjacent_solution.residual ===
                  adjacent_solution.final_lower_residual

            total_time = FT(225)
            function advance_phase(initial, steps)
                state = initial
                timestep = total_time / FT(steps)
                for _ in 1:steps
                    result = Soil.local_phase_change_update(
                        state.augmented_liquid_fraction,
                        state.ice_fraction,
                        state.internal_energy,
                        timestep,
                        Δz,
                        parameters,
                    )
                    state = (
                        augmented_liquid_fraction = result.augmented_liquid_fraction,
                        ice_fraction = result.ice_fraction,
                        internal_energy = result.internal_energy,
                    )
                end
                return state
            end
            endpoints = map(steps -> advance_phase(cold, steps), (1, 2, 4, 8))
            differences = map(1:3) do index
                coarse = endpoints[index]
                fine = endpoints[index + 1]
                hypot(
                    coarse.augmented_liquid_fraction -
                    fine.augmented_liquid_fraction,
                    coarse.ice_fraction - fine.ice_fraction,
                )
            end
            @test differences[2] < differences[1]
            @test differences[3] < differences[2]
            @test differences[1] / differences[2] > FT(1.25)
            @test differences[2] / differences[3] > FT(1.25)
        end
    end
end


@testset "Representability-limited production phase state" begin
    parameters = representability_regression_parameters()
    initial = (;
        augmented_liquid_fraction = 0.21449685424645426,
        ice_fraction = 0.17906464756365997,
        internal_energy = -6.166451402293574e7,
    )
    result = @inferred Soil.local_phase_change_update(
        initial.augmented_liquid_fraction,
        initial.ice_fraction,
        initial.internal_energy,
        900.0,
        0.02,
        parameters,
    )
    assert_local_phase_contract(initial, result, 900.0, 0.02, parameters)
    @test result.convergence_reason == :representability_limited
    @test result.final_bracket_lower === 0.019434590358876052
    @test result.final_bracket_upper === 0.019434590358876055
    @test result.final_lower_residual === -3.899658373995862e-15
    @test result.final_upper_residual === 3.958638972179074e-15
    @test result.phase_transfer_liquid_fraction === result.final_bracket_lower
end

@testset "Bound-constrained local phase change" begin
    parameters = representability_regression_parameters()
    initial = (;
        augmented_liquid_fraction = 0.07704443782483218,
        ice_fraction = 0.0008163241124606116,
        internal_energy = 2107194.7126961597,
    )
    density_ratio = parameters.ρ_i / parameters.ρ_l
    initial_water =
        initial.augmented_liquid_fraction + density_ratio * initial.ice_fraction
    lower = -density_ratio * initial.ice_fraction
    upper = initial.augmented_liquid_fraction - parameters.θ_r

    constrained = @inferred Soil.local_phase_change_update(
        initial.augmented_liquid_fraction,
        initial.ice_fraction,
        initial.internal_energy,
        225.0,
        0.02,
        parameters,
    )
    @test constrained.convergence_reason == :upper_bound_variational_inequality
    @test constrained.solver == :bound_constrained_backward_euler
    @test constrained.variational_inequality_limited
    @test constrained.variational_inequality_bound == :upper
    @test constrained.variational_inequality_satisfied
    @test constrained.phase_transfer_liquid_fraction === upper
    @test constrained.augmented_liquid_fraction === parameters.θ_r
    @test constrained.ice_fraction ===
          (initial_water - parameters.θ_r) / density_ratio
    @test constrained.internal_energy === initial.internal_energy
    @test constrained.initial_lower_residual === -0.0007483243138926426
    @test constrained.initial_upper_residual === -0.0001735015064185531
    @test constrained.residual === constrained.initial_upper_residual
    @test constrained.residual < -constrained.residual_tolerance
    @test constrained.bound_active
    @test constrained.absolute_bound_active_phase_transfer_liquid_fraction ===
          abs(upper)
    @test constrained.signed_complementarity_reaction === constrained.residual
    @test constrained.complementarity_multiplier === -constrained.residual
    @test constrained.absolute_complementarity_reaction ===
          abs(constrained.residual)
    @test constrained.complementarity_slack === 0.0
    @test constrained.complementarity_violation === 0.0
    @test constrained.complementarity_product === 0.0
    @test constrained.augmented_liquid_fraction +
          density_ratio * constrained.ice_fraction === initial_water

    @test !(lower <= 0.0 <= upper)
    @test 0.0 - 0.0 * phase_source_at(initial, 0.02, parameters).source === 0.0
    @test_throws DomainError Soil.local_phase_change_update(
        initial.augmented_liquid_fraction,
        initial.ice_fraction,
        initial.internal_energy,
        0.0,
        0.02,
        parameters,
    )

    tolerance = phase_tolerance(Float64, 0.0, 1.0)
    upper_solution = Soil._solve_bound_constrained_phase_transfer(
        q -> q - 2.0,
        0.0,
        1.0,
        tolerance,
        tolerance,
        2 * precision(Float64),
    )
    @test upper_solution.convergence_reason ==
          :upper_bound_variational_inequality
    @test upper_solution.transfer === 1.0
    @test upper_solution.residual === -1.0
    @test upper_solution.initial_lower_residual === -2.0
    @test upper_solution.initial_upper_residual === -1.0
    @test upper_solution.variational_inequality_bound == :upper

    lower_solution = Soil._solve_bound_constrained_phase_transfer(
        q -> q + 2.0,
        0.0,
        1.0,
        tolerance,
        tolerance,
        2 * precision(Float64),
    )
    @test lower_solution.convergence_reason ==
          :lower_bound_variational_inequality
    @test lower_solution.transfer === 0.0
    @test lower_solution.residual === 2.0
    @test lower_solution.initial_lower_residual === 2.0
    @test lower_solution.initial_upper_residual === 3.0
    @test lower_solution.variational_inequality_bound == :lower

    zero_transfer_bound = Soil._local_phase_result(
        0.2,
        0.0,
        1.0,
        0.0,
        2.0,
        2.0,
        2.0,
        0.0,
        1.0,
        0.0,
        0.0,
        tolerance,
        tolerance,
        0,
        2 * precision(Float64),
        parameters.ρ_i / parameters.ρ_l,
        parameters.θ_r,
        :bound_constrained_backward_euler,
        :lower_bound_variational_inequality,
        false,
        :lower;
        initial_lower_residual = 2.0,
        initial_upper_residual = 3.0,
        variational_inequality_bound = :lower,
    )
    @test zero_transfer_bound.bound_active
    @test iszero(
        zero_transfer_bound.absolute_bound_active_phase_transfer_liquid_fraction,
    )
    @test zero_transfer_bound.variational_inequality_satisfied

    root_solution = Soil._solve_bound_constrained_phase_transfer(
        q -> q - 0.25,
        0.0,
        1.0,
        tolerance,
        tolerance,
        2 * precision(Float64),
    )
    @test root_solution.transfer === 0.25
    @test root_solution.residual === 0.0
    @test root_solution.convergence_reason == :exact_root
    @test root_solution.variational_inequality_bound == :none

    zero_outside_solution = Soil._solve_bound_constrained_phase_transfer(
        identity,
        -1.0,
        -0.5,
        tolerance,
        tolerance,
        2 * precision(Float64),
    )
    @test zero_outside_solution.convergence_reason ==
          :upper_bound_variational_inequality
    @test zero_outside_solution.transfer === -0.5
    @test zero_outside_solution.residual === -0.5

    @test_throws DomainError Soil._solve_bound_constrained_phase_transfer(
        _ -> NaN,
        0.0,
        1.0,
        tolerance,
        tolerance,
        2 * precision(Float64),
    )
    @test_throws DomainError Soil._solve_bound_constrained_phase_transfer(
        identity,
        1.0,
        0.0,
        tolerance,
        tolerance,
        2 * precision(Float64),
    )
    @test_throws DomainError Soil.local_phase_change_update(
        parameters.θ_r / 2,
        0.0,
        initial.internal_energy,
        225.0,
        0.02,
        parameters,
    )
end
