export volumetric_internal_energy,
    temperature_from_ρe_int,
    volumetric_internal_energy_liq,
    volumetric_heat_capacity,
    κ_solid,
    κ_sat_unfrozen,
    κ_sat_frozen,
    thermal_conductivity,
    relative_saturation,
    κ_sat,
    kersten_number,
    κ_dry,
    thermal_time,
    phase_change_source,
    LocalPhaseChangeParameters,
    local_phase_change_update

"""
    soil_Tf_depressed(
        θ_l::FT,
        θ_i::FT,
        ν::FT,
        θ_r::FT,
        hydrology_cm,
        _ρ_ice::FT,
        _ρ_liq::FT,
        _T_freeze::FT,
        _grav::FT,
        _LH_f0::FT,
    ) where {FT}

Computes the depressed freezing temperature for liquid water in soil,
as a function of the volumetric fractions of water and ice (θ_l, θ_i),
the porosity ν, the residual water fraction θ_r, the hydrology closure
model (`hydrology_cm`), and various physical constants.
"""
function soil_Tf_depressed(
    θ_l::FT,
    θ_i::FT,
    ν::FT,
    θ_r::FT,
    hydrology_cm,
    _ρ_ice::FT,
    _ρ_liq::FT,
    _T_freeze::FT,
    _grav::FT,
    _LH_f0::FT,
) where {FT}
    θtot = min(_ρ_ice / _ρ_liq * θ_i + θ_l, ν)
    # This is consistent with Equation (22) of Dall'Amico
    ψw0 = matric_potential(hydrology_cm, effective_saturation(ν, θtot, θ_r))
    Tf_depressed = max(_T_freeze * exp(_grav * ψw0 / _LH_f0), FT(1)) # if Tf_depressed is zero, we divide by it later and get NaNs.
    return Tf_depressed
end

"""
    thermal_time(ρc::FT, Δz::FT, κ::FT) where {FT}

Returns the thermal timescale for temperature differences across
a typical thickness Δz to equilibrate.
"""
function thermal_time(ρc::FT, Δz::FT, κ::FT) where {FT}
    return 3 * ρc * Δz^2 / κ
end

"""
    phase_change_source(
        θ_l::FT,
        θ_i::FT,
        T::FT,
        τ::FT,
        ν::FT,
        θ_r::FT,
        hydrology_cm::CM,
        _ρ_i::FT,
        _ρ_l::FT,
        _LH_f0::FT,
        _T_freeze::FT,
        _grav::FT
        ) where {FT, CM}

Returns the source term (1/s) used for converting liquid water
and ice into each other during phase changes. Note that
there are unitless prefactors multiplying this term in the
equations.

Note that these equations match what is in Dall'Amico (for θstar,
ψ(T), ψw0). We should double check them in the case where we have
ϑ_l > θ_l, but they should be very close to the form we want regardless.
"""
function phase_change_source(
    θ_l::FT,
    θ_i::FT,
    T::FT,
    τ::FT,
    ν::FT,
    θ_r::FT,
    hydrology_cm::CM,
    _ρ_i::FT,
    _ρ_l::FT,
    _LH_f0::FT,
    _T_freeze::FT,
    _grav::FT,
) where {FT, CM}
    Tf_depressed = soil_Tf_depressed(
        θ_l,
        θ_i,
        ν,
        θ_r,
        hydrology_cm,
        _ρ_i,
        _ρ_l,
        _T_freeze,
        _grav,
        _LH_f0,
    )
    ψT = _LH_f0 / _grav * log(T / Tf_depressed) * heaviside(Tf_depressed - T)
    θtot = min(_ρ_i / _ρ_l * θ_i + θ_l, ν)
    # This is consistent with Equation (22) of Dall'Amico
    ψw0 = matric_potential(hydrology_cm, effective_saturation(ν, θtot, θ_r))
    # Equation (23) of Dall'Amico
    θstar = inverse_matric_potential(hydrology_cm, ψw0 + ψT) * (ν - θ_r) + θ_r
    return (θ_l - θstar) / τ
end

"""
    LocalPhaseChangeParameters

Scalar parameters used by [`local_phase_change_update`](@ref). This parameter
set is intended for pointwise CPU solves after field-valued model parameters
have been scalarized.
"""
struct LocalPhaseChangeParameters{FT <: AbstractFloat, CM}
    ν::FT
    θ_r::FT
    ρc_ds::FT
    κ_dry::FT
    κ_sat_unfrozen::FT
    κ_sat_frozen::FT
    α::FT
    β::FT
    ν_ss_om::FT
    ν_ss_quartz::FT
    ν_ss_gravel::FT
    hydrology_cm::CM
    ρ_i::FT
    ρ_l::FT
    cp_i::FT
    cp_l::FT
    T_0::FT
    LH_f0::FT
    T_freeze::FT
    grav::FT
end

function LocalPhaseChangeParameters(;
    ν::FT,
    θ_r::FT,
    ρc_ds::FT,
    κ_dry::FT,
    κ_sat_unfrozen::FT,
    κ_sat_frozen::FT,
    α::FT,
    β::FT,
    ν_ss_om::FT,
    ν_ss_quartz::FT,
    ν_ss_gravel::FT,
    hydrology_cm::CM,
    ρ_i::FT,
    ρ_l::FT,
    cp_i::FT,
    cp_l::FT,
    T_0::FT,
    LH_f0::FT,
    T_freeze::FT,
    grav::FT,
) where {FT <: AbstractFloat, CM}
    return LocalPhaseChangeParameters{FT, CM}(
        ν,
        θ_r,
        ρc_ds,
        κ_dry,
        κ_sat_unfrozen,
        κ_sat_frozen,
        α,
        β,
        ν_ss_om,
        ν_ss_quartz,
        ν_ss_gravel,
        hydrology_cm,
        ρ_i,
        ρ_l,
        cp_i,
        cp_l,
        T_0,
        LH_f0,
        T_freeze,
        grav,
    )
end

@inline _local_phase_tolerance(::Type{FT}, values...) where {FT} =
    FT(16) * eps(FT) * max(one(FT), mapreduce(abs, max, values))

function _solve_bracketed_phase_transfer(
    residual,
    initial_lower::FT,
    initial_upper::FT,
    residual_tolerance::FT,
    transfer_tolerance::FT,
    iteration_limit::Int,
) where {FT <: AbstractFloat}
    all(
        isfinite,
        (initial_lower, initial_upper, residual_tolerance, transfer_tolerance),
    ) || throw(DomainError("phase-change bracket inputs must be finite"))
    initial_lower <= initial_upper || throw(
        DomainError(
            (initial_lower, initial_upper),
            "phase-change bracket is reversed",
        ),
    )
    residual_tolerance > zero(FT) || throw(
        DomainError(residual_tolerance, "residual tolerance must be positive"),
    )
    transfer_tolerance > zero(FT) || throw(
        DomainError(transfer_tolerance, "transfer tolerance must be positive"),
    )
    iteration_limit > 0 ||
        throw(DomainError(iteration_limit, "iteration limit must be positive"))

    lower = initial_lower
    upper = initial_upper
    lower_residual = residual(lower)
    upper_residual = residual(upper)
    all(isfinite, (lower_residual, upper_residual)) ||
        throw(DomainError("phase-change bracket residuals must be finite"))
    if abs(lower_residual) <= residual_tolerance
        return (;
            transfer = lower,
            residual = lower_residual,
            final_lower = lower,
            final_upper = lower,
            final_lower_residual = lower_residual,
            final_upper_residual = lower_residual,
            iterations = 0,
            convergence_reason = :bracket_endpoint,
            representability_bracket_adjacent = false,
            selected_bracket_endpoint = :lower,
        )
    elseif abs(upper_residual) <= residual_tolerance
        return (;
            transfer = upper,
            residual = upper_residual,
            final_lower = upper,
            final_upper = upper,
            final_lower_residual = upper_residual,
            final_upper_residual = upper_residual,
            iterations = 0,
            convergence_reason = :bracket_endpoint,
            representability_bracket_adjacent = false,
            selected_bracket_endpoint = :upper,
        )
    elseif signbit(lower_residual) == signbit(upper_residual)
        throw(
            DomainError(
                (lower_residual, upper_residual),
                "phase-change residual does not change sign across its physical bracket",
            ),
        )
    end

    for iteration in 1:iteration_limit
        midpoint = lower + (upper - lower) / FT(2)
        if midpoint == lower || midpoint == upper
            adjacent = nextfloat(lower) == upper
            opposite_signs =
                !iszero(lower_residual) &&
                !iszero(upper_residual) &&
                signbit(lower_residual) != signbit(upper_residual)
            adjacent && opposite_signs || throw(
                ErrorException(
                    "local phase-change bracket stagnated without an adjacent sign-change certificate",
                ),
            )
            select_lower = abs(lower_residual) <= abs(upper_residual)
            return (;
                transfer = select_lower ? lower : upper,
                residual = select_lower ? lower_residual : upper_residual,
                final_lower = lower,
                final_upper = upper,
                final_lower_residual = lower_residual,
                final_upper_residual = upper_residual,
                iterations = iteration - 1,
                convergence_reason = :representability_limited,
                representability_bracket_adjacent = true,
                selected_bracket_endpoint = select_lower ? :lower : :upper,
            )
        end
        midpoint_residual = residual(midpoint)
        isfinite(midpoint_residual) || throw(
            DomainError(
                midpoint_residual,
                "phase-change residual must be finite",
            ),
        )
        if iszero(midpoint_residual)
            return (;
                transfer = midpoint,
                residual = midpoint_residual,
                final_lower = midpoint,
                final_upper = midpoint,
                final_lower_residual = midpoint_residual,
                final_upper_residual = midpoint_residual,
                iterations = iteration,
                convergence_reason = :exact_root,
                representability_bracket_adjacent = false,
                selected_bracket_endpoint = :interior,
            )
        elseif signbit(midpoint_residual) == signbit(lower_residual)
            lower = midpoint
            lower_residual = midpoint_residual
        else
            upper = midpoint
            upper_residual = midpoint_residual
        end

        candidate = lower + (upper - lower) / FT(2)
        candidate_residual = residual(candidate)
        isfinite(candidate_residual) || throw(
            DomainError(
                candidate_residual,
                "phase-change residual must be finite",
            ),
        )
        if upper - lower <= transfer_tolerance &&
           abs(candidate_residual) <= residual_tolerance
            return (;
                transfer = candidate,
                residual = candidate_residual,
                final_lower = lower,
                final_upper = upper,
                final_lower_residual = lower_residual,
                final_upper_residual = upper_residual,
                iterations = iteration,
                convergence_reason = :residual_and_bracket,
                representability_bracket_adjacent = false,
                selected_bracket_endpoint = :interior,
            )
        end
    end
    throw(
        ErrorException("local phase-change solve exceeded its iteration limit"),
    )
end

function _solve_bound_constrained_phase_transfer(
    residual,
    initial_lower::FT,
    initial_upper::FT,
    residual_tolerance::FT,
    transfer_tolerance::FT,
    iteration_limit::Int,
) where {FT <: AbstractFloat}
    all(
        isfinite,
        (initial_lower, initial_upper, residual_tolerance, transfer_tolerance),
    ) || throw(DomainError("phase-change bracket inputs must be finite"))
    initial_lower <= initial_upper || throw(
        DomainError(
            (initial_lower, initial_upper),
            "phase-change bracket is reversed",
        ),
    )
    residual_tolerance > zero(FT) || throw(
        DomainError(residual_tolerance, "residual tolerance must be positive"),
    )
    transfer_tolerance > zero(FT) || throw(
        DomainError(transfer_tolerance, "transfer tolerance must be positive"),
    )
    iteration_limit > 0 ||
        throw(DomainError(iteration_limit, "iteration limit must be positive"))

    lower_residual = residual(initial_lower)
    upper_residual = residual(initial_upper)
    all(isfinite, (lower_residual, upper_residual)) ||
        throw(DomainError("phase-change bracket residuals must be finite"))

    if initial_lower <= zero(FT) <= initial_upper
        zero_residual = residual(zero(FT))
        isfinite(zero_residual) || throw(
            DomainError(zero_residual, "phase-change residual must be finite"),
        )
        if iszero(zero_residual)
            return (;
                transfer = zero(FT),
                residual = zero_residual,
                initial_lower_residual = lower_residual,
                initial_upper_residual = upper_residual,
                final_lower = zero(FT),
                final_upper = zero(FT),
                final_lower_residual = zero_residual,
                final_upper_residual = zero_residual,
                iterations = 0,
                convergence_reason = :no_op,
                representability_bracket_adjacent = false,
                selected_bracket_endpoint = :none,
                variational_inequality_bound = :none,
            )
        end
    end

    if abs(lower_residual) <= residual_tolerance ||
       abs(upper_residual) <= residual_tolerance ||
       signbit(lower_residual) != signbit(upper_residual)
        solution = _solve_bracketed_phase_transfer(
            residual,
            initial_lower,
            initial_upper,
            residual_tolerance,
            transfer_tolerance,
            iteration_limit,
        )
        return merge(
            solution,
            (;
                initial_lower_residual = lower_residual,
                initial_upper_residual = upper_residual,
                variational_inequality_bound = :none,
            ),
        )
    elseif upper_residual <= zero(FT)
        return (;
            transfer = initial_upper,
            residual = upper_residual,
            initial_lower_residual = lower_residual,
            initial_upper_residual = upper_residual,
            final_lower = initial_upper,
            final_upper = initial_upper,
            final_lower_residual = upper_residual,
            final_upper_residual = upper_residual,
            iterations = 0,
            convergence_reason = :upper_bound_variational_inequality,
            representability_bracket_adjacent = false,
            selected_bracket_endpoint = :upper,
            variational_inequality_bound = :upper,
        )
    elseif lower_residual >= zero(FT)
        return (;
            transfer = initial_lower,
            residual = lower_residual,
            initial_lower_residual = lower_residual,
            initial_upper_residual = upper_residual,
            final_lower = initial_lower,
            final_upper = initial_lower,
            final_lower_residual = lower_residual,
            final_upper_residual = lower_residual,
            iterations = 0,
            convergence_reason = :lower_bound_variational_inequality,
            representability_bracket_adjacent = false,
            selected_bracket_endpoint = :lower,
            variational_inequality_bound = :lower,
        )
    end
    throw(
        DomainError(
            (lower_residual, upper_residual),
            "phase-change residual has no admissible root or oriented active bound",
        ),
    )
end

@inline function _local_phase_state(
    transfer::FT,
    initial_liquid::FT,
    water_equivalent::FT,
    lower::FT,
    upper::FT,
    density_ratio::FT,
    residual_liquid::FT,
) where {FT <: AbstractFloat}
    if transfer == lower
        return (;
            augmented_liquid_fraction = water_equivalent,
            ice_fraction = zero(FT),
        )
    elseif transfer == upper
        return (;
            augmented_liquid_fraction = residual_liquid,
            ice_fraction = (water_equivalent - residual_liquid) / density_ratio,
        )
    end
    liquid = initial_liquid - transfer
    return (;
        augmented_liquid_fraction = liquid,
        ice_fraction = (water_equivalent - liquid) / density_ratio,
    )
end

function _local_phase_source(state, layer_thickness, parameters)
    (; augmented_liquid_fraction, ice_fraction, internal_energy) = state
    (; ν, θ_r, ρc_ds, ρ_i, ρ_l, cp_i, cp_l) = parameters
    physical_liquid = volumetric_liquid_fraction(
        augmented_liquid_fraction,
        ν - ice_fraction,
        θ_r,
    )
    heat_capacity =
        ρc_ds + physical_liquid * ρ_l * cp_l + ice_fraction * ρ_i * cp_i
    temperature =
        parameters.T_0 +
        (internal_energy + ice_fraction * ρ_i * parameters.LH_f0) /
        heat_capacity
    conductivity = thermal_conductivity(
        parameters.κ_dry,
        kersten_number(
            ice_fraction,
            relative_saturation(physical_liquid, ice_fraction, ν),
            parameters.α,
            parameters.β,
            parameters.ν_ss_om,
            parameters.ν_ss_quartz,
            parameters.ν_ss_gravel,
        ),
        κ_sat(
            physical_liquid,
            ice_fraction,
            parameters.κ_sat_unfrozen,
            parameters.κ_sat_frozen,
        ),
    )
    source = phase_change_source(
        physical_liquid,
        ice_fraction,
        temperature,
        thermal_time(heat_capacity, layer_thickness, conductivity),
        ν,
        θ_r,
        parameters.hydrology_cm,
        ρ_i,
        ρ_l,
        parameters.LH_f0,
        parameters.T_freeze,
        parameters.grav,
    )
    all(
        isfinite,
        (physical_liquid, heat_capacity, temperature, conductivity, source),
    ) || throw(
        DomainError("local phase-change state reconstruction must be finite"),
    )
    return source
end

function _local_phase_result(
    initial_liquid::FT,
    initial_ice::FT,
    internal_energy::FT,
    transfer::FT,
    residual::FT,
    final_lower_residual::FT,
    final_upper_residual::FT,
    initial_lower::FT,
    initial_upper::FT,
    final_lower::FT,
    final_upper::FT,
    transfer_tolerance::FT,
    residual_tolerance::FT,
    iterations::Int,
    iteration_limit::Int,
    density_ratio::FT,
    residual_liquid::FT,
    solver::Symbol,
    convergence_reason::Symbol,
    representability_bracket_adjacent::Bool,
    selected_bracket_endpoint::Symbol,
    ;
    initial_lower_residual::FT = final_lower_residual,
    initial_upper_residual::FT = final_upper_residual,
    variational_inequality_bound::Symbol = :none,
) where {FT <: AbstractFloat}
    if solver == :none
        final_state = (;
            augmented_liquid_fraction = initial_liquid,
            ice_fraction = initial_ice,
        )
    else
        water_equivalent = initial_liquid + density_ratio * initial_ice
        final_state = _local_phase_state(
            transfer,
            initial_liquid,
            water_equivalent,
            initial_lower,
            initial_upper,
            density_ratio,
            residual_liquid,
        )
    end
    variational_inequality_limited = variational_inequality_bound != :none
    signed_complementarity_reaction =
        variational_inequality_limited ? residual : zero(FT)
    complementarity_multiplier = if variational_inequality_bound == :upper
        -signed_complementarity_reaction
    elseif variational_inequality_bound == :lower
        signed_complementarity_reaction
    else
        zero(FT)
    end
    complementarity_slack = if variational_inequality_bound == :upper
        initial_upper - transfer
    elseif variational_inequality_bound == :lower
        transfer - initial_lower
    else
        zero(FT)
    end
    variational_inequality_satisfied =
        !variational_inequality_limited || (
            complementarity_multiplier >= zero(FT) &&
            iszero(complementarity_slack)
        )
    return (;
        augmented_liquid_fraction = final_state.augmented_liquid_fraction,
        ice_fraction = final_state.ice_fraction,
        internal_energy,
        phase_transfer_liquid_fraction = transfer,
        initial_bracket_lower = initial_lower,
        initial_bracket_upper = initial_upper,
        initial_bracket_width = initial_upper - initial_lower,
        final_bracket_lower = final_lower,
        final_bracket_upper = final_upper,
        final_bracket_width = final_upper - final_lower,
        iterations,
        iteration_limit,
        residual,
        initial_lower_residual,
        initial_upper_residual,
        final_lower_residual,
        final_upper_residual,
        transfer_tolerance,
        residual_tolerance,
        phase_active = !iszero(transfer),
        bound_active = variational_inequality_limited || (
            !iszero(transfer) &&
            (transfer == initial_lower || transfer == initial_upper)
        ),
        converged = true,
        convergence_reason,
        representability_limited = convergence_reason ==
                                   :representability_limited,
        representability_bracket_adjacent,
        zero_transfer_in_physical_bracket = initial_lower <=
                                            zero(FT) <=
                                            initial_upper,
        selected_bracket_endpoint,
        variational_inequality_limited,
        variational_inequality_bound,
        variational_inequality_satisfied,
        absolute_bound_active_phase_transfer_liquid_fraction = variational_inequality_limited ?
                                                               abs(transfer) :
                                                               zero(FT),
        signed_complementarity_reaction,
        absolute_complementarity_reaction = abs(
            signed_complementarity_reaction,
        ),
        complementarity_multiplier,
        complementarity_slack,
        complementarity_violation = max(
            zero(FT),
            -complementarity_multiplier,
            abs(complementarity_slack),
        ),
        complementarity_product = complementarity_multiplier *
                                  complementarity_slack,
        solver,
    )
end

"""
    local_phase_change_update(ϑ_l, θ_i, ρe_int, Δt, Δz, parameters)

Advance phase change at one soil point with a conservative backward-Euler
solve. The scalar transfer preserves `ϑ_l + (ρ_i / ρ_l) * θ_i` and
internal energy while enforcing the residual-liquid and nonnegative-ice bounds.
If the sign-changing bracket contracts to adjacent floating-point values, the
endpoint with the smaller residual is returned with a representability-limited
certificate. If no root exists, a finite, correctly oriented active-bound
certificate may select a physical bracket endpoint. Neither path changes the
residual tolerance.
"""
function local_phase_change_update(
    initial_liquid::FT,
    initial_ice::FT,
    internal_energy::FT,
    timestep,
    layer_thickness,
    parameters::LocalPhaseChangeParameters{FT},
) where {FT <: AbstractFloat}
    Δt = FT(timestep)
    Δz = FT(layer_thickness)
    scalar_parameters = (
        parameters.ν,
        parameters.θ_r,
        parameters.ρc_ds,
        parameters.κ_dry,
        parameters.κ_sat_unfrozen,
        parameters.κ_sat_frozen,
        parameters.α,
        parameters.β,
        parameters.ν_ss_om,
        parameters.ν_ss_quartz,
        parameters.ν_ss_gravel,
        parameters.ρ_i,
        parameters.ρ_l,
        parameters.cp_i,
        parameters.cp_l,
        parameters.T_0,
        parameters.LH_f0,
        parameters.T_freeze,
        parameters.grav,
    )
    all(isfinite, (initial_liquid, initial_ice, internal_energy, Δt, Δz)) ||
        throw(DomainError("local phase-change inputs must be finite"))
    all(isfinite, scalar_parameters) ||
        throw(DomainError("local phase-change parameters must be finite"))
    Δt >= zero(FT) || throw(DomainError(Δt, "timestep must be nonnegative"))
    Δz > zero(FT) || throw(DomainError(Δz, "layer thickness must be positive"))
    initial_ice >= zero(FT) || throw(
        DomainError(initial_ice, "initial ice fraction must be nonnegative"),
    )
    parameters.ρ_i > zero(FT) && parameters.ρ_l > zero(FT) || throw(
        DomainError(
            (parameters.ρ_i, parameters.ρ_l),
            "water densities must be positive",
        ),
    )
    density_ratio = parameters.ρ_i / parameters.ρ_l
    water_equivalent = initial_liquid + density_ratio * initial_ice
    water_equivalent >= parameters.θ_r || throw(
        DomainError(water_equivalent, "water-equivalent storage is infeasible"),
    )
    lower = -density_ratio * initial_ice
    upper = initial_liquid - parameters.θ_r
    transfer_tolerance = _local_phase_tolerance(FT, lower, upper)
    minimum_residual_tolerance = _local_phase_tolerance(FT, zero(FT), zero(FT))
    iteration_limit = 2 * precision(FT)

    if iszero(Δt)
        lower <= zero(FT) <= upper || throw(
            DomainError(
                (lower, upper),
                "zero-timestep state is outside the physical phase bracket",
            ),
        )
        return _local_phase_result(
            initial_liquid,
            initial_ice,
            internal_energy,
            zero(FT),
            zero(FT),
            zero(FT),
            zero(FT),
            lower,
            upper,
            zero(FT),
            zero(FT),
            transfer_tolerance,
            minimum_residual_tolerance,
            0,
            iteration_limit,
            density_ratio,
            parameters.θ_r,
            :none,
            :no_op,
            false,
            :none,
            ;
            initial_lower_residual = zero(FT),
            initial_upper_residual = zero(FT),
        )
    end

    function residual(transfer)
        phase = _local_phase_state(
            transfer,
            initial_liquid,
            water_equivalent,
            lower,
            upper,
            density_ratio,
            parameters.θ_r,
        )
        source = _local_phase_source(
            (;
                augmented_liquid_fraction = phase.augmented_liquid_fraction,
                ice_fraction = phase.ice_fraction,
                internal_energy,
            ),
            Δz,
            parameters,
        )
        return transfer - Δt * source
    end

    solution = _solve_bound_constrained_phase_transfer(
        residual,
        lower,
        upper,
        minimum_residual_tolerance,
        transfer_tolerance,
        iteration_limit,
    )
    final_residual_tolerance = _local_phase_tolerance(
        FT,
        solution.transfer,
        solution.transfer - solution.residual,
    )
    ordinary_convergence = abs(solution.residual) <= final_residual_tolerance
    representability_certificate =
        solution.convergence_reason == :representability_limited &&
        solution.representability_bracket_adjacent &&
        nextfloat(solution.final_lower) == solution.final_upper &&
        isfinite(solution.final_lower_residual) &&
        isfinite(solution.final_upper_residual) &&
        !iszero(solution.final_lower_residual) &&
        !iszero(solution.final_upper_residual) &&
        signbit(solution.final_lower_residual) !=
        signbit(solution.final_upper_residual) &&
        solution.transfer == (
            abs(solution.final_lower_residual) <=
            abs(solution.final_upper_residual) ? solution.final_lower :
            solution.final_upper
        )
    variational_inequality_certificate =
        solution.variational_inequality_bound == :upper ?
        (
            solution.transfer === upper &&
            solution.residual === solution.initial_upper_residual &&
            isfinite(solution.residual) &&
            solution.residual <= zero(FT)
        ) :
        solution.variational_inequality_bound == :lower ?
        (
            solution.transfer === lower &&
            solution.residual === solution.initial_lower_residual &&
            isfinite(solution.residual) &&
            solution.residual >= zero(FT)
        ) : false
    ordinary_convergence ||
        representability_certificate ||
        variational_inequality_certificate ||
        error("local phase-change residual exceeds its reported tolerance")
    return _local_phase_result(
        initial_liquid,
        initial_ice,
        internal_energy,
        solution.transfer,
        solution.residual,
        solution.final_lower_residual,
        solution.final_upper_residual,
        lower,
        upper,
        solution.final_lower,
        solution.final_upper,
        transfer_tolerance,
        final_residual_tolerance,
        solution.iterations,
        iteration_limit,
        density_ratio,
        parameters.θ_r,
        :bound_constrained_backward_euler,
        solution.convergence_reason,
        solution.representability_bracket_adjacent,
        solution.selected_bracket_endpoint,
        ;
        initial_lower_residual = solution.initial_lower_residual,
        initial_upper_residual = solution.initial_upper_residual,
        variational_inequality_bound = solution.variational_inequality_bound,
    )
end

"""
    struct HydrologyEarthParameters{
        HCM <: AbstractSoilHydrologyClosure,
        EP <: ClimaLand.Parameters.AbstractLandParameters,
    }

A wrapper type around the hydrology closure model and land parameter
structs. This is needed because of a type inference failure coming from
ClimaCore when multiple structs and fields are broadcasted over.
This struct circumvents that issue by wrapping the structs in a single
type, that can be unpacked within the broadcasted function.

See github.com/CliMA/ClimaCore.jl/issues/2065 for more information
"""
struct HydrologyEarthParameters{
    HCM <: AbstractSoilHydrologyClosure,
    EP <: ClimaLand.Parameters.AbstractLandParameters,
}
    hydrology_cm::HCM
    earth_param_set::EP
end
Base.broadcastable(x::HydrologyEarthParameters) = tuple(x)

"""
    volumetric_heat_capacity(
        θ_l::FT,
        θ_i::FT,
        ρc_ds::FT,
        earth_param_set::EP,
    ) where {FT,EP}

Compute the expression for volumetric heat capacity.
"""
function volumetric_heat_capacity(
    θ_l::FT,
    θ_i::FT,
    ρc_ds::FT,
    earth_param_set::EP,
) where {FT, EP}
    _ρ_i = LP.ρ_cloud_ice(earth_param_set)
    ρcp_i = LP.cp_i(earth_param_set) * _ρ_i

    _ρ_l = LP.ρ_cloud_liq(earth_param_set)
    ρcp_l = LP.cp_l(earth_param_set) * _ρ_l

    ρc_s = ρc_ds + θ_l * ρcp_l + θ_i * ρcp_i
    return ρc_s
end
"""
    temperature_from_ρe_int(ρe_int::FT, θ_i::FT, ρc_s::FT
                            earth_param_set::EP) where {FT, EP}

A pointwise function for computing the temperature from the volumetric
internal energy, volumetric ice content, and volumetric heat capacity of
the soil.
"""
function temperature_from_ρe_int(
    ρe_int::FT,
    θ_i::FT,
    ρc_s::FT,
    earth_param_set::EP,
) where {FT, EP}

    _ρ_i = FT(LP.ρ_cloud_ice(earth_param_set))
    _T_ref = FT(LP.T_0(earth_param_set))
    _LH_f0 = FT(LP.LH_f0(earth_param_set))
    T = _T_ref + (ρe_int + θ_i * _ρ_i * _LH_f0) / ρc_s
    return T
end

"""
    volumetric_internal_energy(θ_i::FT, ρc_s::FT, T::FT,
                                 earth_param_set::EP) where {FT, EP}

A pointwise function for computing the volumetric internal energy of the soil,
given the volumetric ice content, volumetric heat capacity, and temperature.
"""
function volumetric_internal_energy(
    θ_i::FT,
    ρc_s::FT,
    T::FT,
    earth_param_set::EP,
) where {FT, EP}
    _ρ_i = FT(LP.ρ_cloud_ice(earth_param_set))
    _LH_f0 = FT(LP.LH_f0(earth_param_set))
    _T_ref = FT(LP.T_0(earth_param_set))
    ρe_int = ρc_s * (T - _T_ref) - θ_i * _ρ_i * _LH_f0
    return ρe_int
end

"""
    volumetric_internal_energy_liq(T::FT, earth_param_set::EP) where {FT, EP}


A pointwise function for computing the volumetric internal energy
of the liquid water in the soil, given the temperature T.
"""
function volumetric_internal_energy_liq(
    T::FT,
    earth_param_set::EP,
) where {FT, EP}

    _T_ref = FT(LP.T_0(earth_param_set))
    _ρ_l = FT(LP.ρ_cloud_liq(earth_param_set))
    ρcp_l = FT(LP.cp_l(earth_param_set) * _ρ_l)
    ρe_int_l = ρcp_l * (T - _T_ref)
    return ρe_int_l
end

"""
    κ_sat(
        θ_l::FT,
        θ_i::FT,
        κ_sat_unfrozen::FT,
        κ_sat_frozen::FT
    ) where {FT}

Compute the expression for saturated thermal conductivity of soil matrix.
"""
function κ_sat(
    θ_l::FT,
    θ_i::FT,
    κ_sat_unfrozen::FT,
    κ_sat_frozen::FT,
) where {FT}
    θ_w = θ_l + θ_i
    if θ_w < eps(FT)
        return (κ_sat_unfrozen + κ_sat_frozen) / FT(2)
    else
        return FT(κ_sat_unfrozen^(θ_l / θ_w) * κ_sat_frozen^(θ_i / θ_w))
    end

end

"""
    thermal_conductivity(
        κ_dry::FT,
        K_e::FT,
        κ_sat::FT
    ) where {FT}

Compute the expression for thermal conductivity of soil matrix.
"""
function thermal_conductivity(κ_dry::FT, K_e::FT, κ_sat::FT) where {FT}
    κ = K_e * κ_sat + (FT(1) - K_e) * κ_dry
    return κ
end


"""
    relative_saturation(
            θ_l::FT,
            θ_i::FT,
            ν::FT
    ) where {FT}

Compute the expression for relative saturation.
This is referred to as θ_sat in Balland and Arp's paper.
"""
function relative_saturation(θ_l::FT, θ_i::FT, ν::FT) where {FT}
    return (θ_l + θ_i) / ν
end

"""
    kersten_number(
        θ_i::FT,
        S_r::FT,
        α::FT,
        β::FT,
        ν_ss_om::FT,
        ν_ss_quartz::FT,
        ν_ss_gravel::FT,
        ) where {FT}

Compute the expression for the Kersten number, using the Balland
and Arp model.
"""
function kersten_number(
    θ_i::FT,
    S_r::FT,
    α::FT,
    β::FT,
    ν_ss_om::FT,
    ν_ss_quartz::FT,
    ν_ss_gravel::FT,
) where {FT}
    if θ_i < eps(FT)
        K_e =
            S_r^((FT(1) + ν_ss_om - α * ν_ss_quartz - ν_ss_gravel) / FT(2)) *
            (
                (FT(1) + exp(-β * S_r))^(-FT(3)) -
                ((FT(1) - S_r) / FT(2))^FT(3)
            )^(FT(1) - ν_ss_om)
    else
        K_e = S_r^(FT(1) + ν_ss_om)
    end
    return K_e
end



### Functions to be computed ahead of time, and values stored in
### EnergyHydrologyParameters
"""
    κ_solid(ν_ss_om::FT,
            ν_ss_quartz::FT,
            κ_om::FT,
            κ_quartz::FT,
            κ_minerals::FT) where {FT}

Computes the thermal conductivity of the solid material in soil.
The `_ss_` subscript denotes that the volumetric fractions of the soil
components are referred to the soil solid components, not including the pore
space.
"""
function κ_solid(
    ν_ss_om::FT,
    ν_ss_quartz::FT,
    κ_om::FT,
    κ_quartz::FT,
    κ_minerals::FT,
) where {FT}
    return κ_om^ν_ss_om *
           κ_quartz^ν_ss_quartz *
           κ_minerals^(FT(1) - ν_ss_om - ν_ss_quartz)
end


"""
    function κ_sat_frozen(
        κ_solid::FT,
        ν::FT,
        κ_ice::FT
    ) where {FT}
Computes the thermal conductivity for saturated frozen soil.
"""
function κ_sat_frozen(κ_solid::FT, ν::FT, κ_ice::FT) where {FT}
    return κ_solid^(FT(1.0) - ν) * κ_ice^(ν)
end

"""
    function κ_sat_unfrozen(
        κ_solid::FT,
        ν::FT,
        κ_l::FT
    ) where {FT}
Computes the thermal conductivity for saturated unfrozen soil.
"""
function κ_sat_unfrozen(κ_solid::FT, ν::FT, κ_l::FT) where {FT}
    return κ_solid^(FT(1.0) - ν) * κ_l^ν
end


"""
    function κ_dry(ρp::FT,
                   ν::FT,
                   κ_solid::FT,
                   κ_air::FT;
                   a = FT(0.053)) where {FT}

Computes the thermal conductivity of dry soil according
to the model of Balland and Arp.
"""
function κ_dry(ρp::FT, ν::FT, κ_solid::FT, κ_air::FT; a = FT(0.053)) where {FT}
    # compute the dry soil bulk density from particle density
    ρb_dry = (FT(1.0) - ν) * ρp
    numerator = (a * κ_solid - κ_air) * ρb_dry + κ_air * ρp
    denom = ρp - (FT(1.0) - a) * ρb_dry
    return numerator / denom
end
