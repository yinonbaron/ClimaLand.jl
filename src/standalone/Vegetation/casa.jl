module CASA

import StaticArrays
import ClimaCore
import ClimaUtilities.TimeManager: ITime

import ...ClimaLand
import ...Soil.Biogeochemistry: CarbonNitrogen, CarbonOnly

export CarbonNitrogen,
    CarbonOnly,
    AbstractTemporalMode,
    CASAPlantModel,
    CASAPlantNitrogenParameters,
    CASAPlantModelParameters,
    ContinuousRate,
    FixedInterval,
    LegacyDaily,
    NitrogenPrescribedDrivers,
    PrescribedDrivers,
    allocation_fractions,
    carbon_fluxes,
    leaf_area_index,
    mimics_litter_quality,
    mimics_plant_litter_fractions,
    nitrogen_fluxes,
    nitrogen_supply,
    nitrogen_uptake,
    plant_litter_fractions,
    respiration_fluxes,
    senescence_rates,
    temperature_response,
    transition_interval

"Compile-time temporal formulation for the CASA plant model."
abstract type AbstractTemporalMode end

"""
Exact ordered one-day map used by the reference Fortran testbed, including
its `1e-10` g N m⁻² day⁻¹ total plant-uptake floor.
"""
struct LegacyDaily <: AbstractTemporalMode end

"""
    FixedInterval(interval_seconds) <: AbstractTemporalMode

Apply one ordered CASA transition over the declared interval. Use one Forward
Euler step with `dt == interval_seconds` for each transition. Daily prescribed
drivers are sampled at the start of the current 86400-second model day.

`FixedInterval(86400)` is exactly equivalent to [`LegacyDaily`](@ref), while
`FixedInterval(1800)` advances the ordered calculation once per half hour.

# Fields
- `interval_seconds`: Positive, finite transition interval [s].

# Examples
```julia
mode = FixedInterval(1800.0)
```
"""
struct FixedInterval{T <: Real} <: AbstractTemporalMode
    interval_seconds::T
    function FixedInterval(interval_seconds::T) where {T <: Real}
        isfinite(interval_seconds) && interval_seconds > zero(T) ||
            throw(ArgumentError("interval_seconds must be positive and finite"))
        return new{T}(interval_seconds)
    end
end

"""
    transition_interval(mode)

Return the declared transition interval for a replicating CASA temporal mode
in seconds. [`ContinuousRate`](@ref) has no declared transition interval.
"""
transition_interval(::LegacyDaily) = 86400
transition_interval(mode::FixedInterval) = mode.interval_seconds

"Timestep-independent, simultaneous CASA plant ordinary differential equation."
struct ContinuousRate <: AbstractTemporalMode end

Base.broadcastable(mode::AbstractTemporalMode) = tuple(mode)

"""
    CASAPlantModelParameters{FT}

Carbon-only CASA plant point parameters. Rates use inverse seconds, carbon
stocks use kg C m⁻², and nitrogen stocks use kg N m⁻². The fixed plant
nitrogen stocks preserve the testbed's carbon-only respiration semantics. A
`CASAPlantModel` accepts either one parameter instance or a surface
`ClimaCore.Fields.Field` of instances.
"""
Base.@kwdef struct CASAPlantModelParameters{FT <: AbstractFloat}
    allocation::NTuple{3, FT}
    turnover_rates::NTuple{3, FT}
    maintenance_rates::NTuple{3, FT}
    plant_nitrogen::NTuple{3, FT}
    plant_nitrogen_ratio::NTuple{3, FT} = ntuple(_ -> zero(FT), 3)
    leaf_phosphorus_to_nitrogen::FT
    labile_loss_rate::FT
    specific_leaf_area::FT
    minimum_leaf_area_index::FT
    maximum_leaf_area_index::FT
    shedding_temperature::FT
    cold_turnover_maximum::FT
    cold_turnover_exponent::FT
    drought_turnover_maximum::FT
    drought_turnover_exponent::FT
    freezing_temperature::FT
    root_exudate_fraction::FT = zero(FT)
    nonwoody::Bool = false
end

@inline function carbon_only_plant_nitrogen(
    parameters,
    c_leaf,
    c_wood,
    c_fine_root,
)
    carbon = (c_leaf, c_wood, c_fine_root)
    return ntuple(Val(3)) do index
        ratio = parameters.plant_nitrogen_ratio[index]
        ifelse(
            iszero(ratio),
            parameters.plant_nitrogen[index],
            carbon[index] * ratio,
        )
    end
end

@inline function mimics_lignin_nitrogen_ratios(parameters, carbon, nitrogen)
    small = oftype(carbon[1], 1e-10)
    return ntuple(Val(3)) do index
        if index == 2
            parameters.wood_lignin_nitrogen_ratio
        else
            carbon_nitrogen = min(
                carbon[index] / max(small, nitrogen[index]),
                inv(parameters.nitrogen_ratio_minimum[index]),
            )
            carbon_nitrogen / parameters.nitrogen_fraction_to_litter[index] *
            parameters.lignin_fraction[index]
        end
    end
end


"""
    mimics_plant_litter_fractions(parameters, carbon, nitrogen)

Return the MIMICS-CN leaf and fine-root metabolic fractions. This variant
caps plant C:N at the configured maximum before calculating lignin:N, matching
`mimics_coeffplant`.
"""
@inline function mimics_plant_litter_fractions(parameters, carbon, nitrogen)
    lignin_to_nitrogen =
        mimics_lignin_nitrogen_ratios(parameters, carbon, nitrogen)
    metabolic(value) = max(
        oftype(value, 0.001),
        oftype(value, 0.75) *
        (oftype(value, 0.85) - oftype(value, 0.013) * value),
    )
    return (metabolic(lignin_to_nitrogen[1]), metabolic(lignin_to_nitrogen[3]))
end


"""
    mimics_litter_quality(
        parameters,
        carbon,
        nitrogen,
        leaf_turnover,
        root_turnover,
        cwd_to_structural,
    )

Return the input-weighted MIMICS metabolic-litter quality used by its kinetic
and microbial C:N modifiers.
"""
@inline function mimics_litter_quality(
    parameters,
    carbon,
    nitrogen,
    leaf_turnover,
    root_turnover,
    cwd_to_structural,
)
    ratios = mimics_lignin_nitrogen_ratios(parameters, carbon, nitrogen)
    total = leaf_turnover + root_turnover + cwd_to_structural
    average = min(
        oftype(total, 40),
        (
            ratios[1] * leaf_turnover +
            ratios[3] * root_turnover +
            ratios[2] * cwd_to_structural
        ) / max(oftype(total, 0.001 / 1000 / 86400), total),
    )
    return oftype(total, 0.75) *
           (oftype(total, 0.85) - oftype(total, 0.013) * average)
end

Base.broadcastable(parameters::CASAPlantModelParameters) = tuple(parameters)

"""
    CASAPlantNitrogenParameters{FT}

CASA plant nitrogen parameters. Ratios are N:C, mineral thresholds use
kg N m⁻², and `mineral_half_saturation` uses kg N m⁻².
`wood_lignin_nitrogen_ratio` preserves the fixed ratio initialized from the
plant C:N table by the legacy MIMICS-CN implementation; unlike leaf and
fine-root ratios, it is not recomputed from the minimum N:C limit. Set
`active = false` for ice, water, and other points skipped by the legacy CASA
calculation.
"""
Base.@kwdef struct CASAPlantNitrogenParameters{FT <: AbstractFloat}
    nitrogen_ratio_minimum::NTuple{3, FT}
    nitrogen_ratio_maximum::NTuple{3, FT}
    nitrogen_fraction_to_litter::NTuple{3, FT}
    lignin_fraction::NTuple{3, FT}
    wood_lignin_nitrogen_ratio::FT =
        inv(nitrogen_ratio_minimum[2]) * lignin_fraction[2]
    structural_litter_nitrogen_ratio::FT
    limitation_minimum::FT
    limitation_maximum::FT
    mineral_half_saturation::FT
    active::FT = one(FT)
end

Base.broadcastable(parameters::CASAPlantNitrogenParameters) = tuple(parameters)

@inline root_exudate_fraction(parameters) = parameters.root_exudate_fraction

"""
    PrescribedDrivers

Time-dependent carbon-only drivers. GPP uses kg C m⁻² s⁻¹,
temperatures use K, water stress lies in `[0, 1]`, and phenology phase follows
the testbed values 0--3. `npp_scalar` and `labile_fraction` are dimensionless.
"""
struct PrescribedDrivers{G, A, S, W, P, N, L}
    gross_primary_production::G
    air_temperature::A
    soil_temperature::S
    water_stress::W
    phenology_phase::P
    npp_scalar::N
    labile_fraction::L
end

"""
    NitrogenPrescribedDrivers

Time-dependent standalone nitrogen boundary values. Mineral N uses kg N m⁻²;
the demand fraction is the raw mineral-N ramp and the limitation is the
possibly litter-cap-overridden CASA multiplier.
"""
struct NitrogenPrescribedDrivers{M, D, L}
    mineral_nitrogen::M
    demand_fraction::D
    limitation::L
end

"""
    CASAPlantModel{FT}(; parameters, drivers, domain, temporal_mode)

Standalone CASA plant-carbon model with leaf, wood, fine-root, and labile
surface pools. `temporal_mode = LegacyDaily()` preserves the ordered reference
map; `FixedInterval(interval_seconds)` applies one ordered transition over a
declared interval; `ContinuousRate()` selects a simultaneous,
timestep-independent ODE.
"""
struct CASAPlantModel{FT, C, PS, NP, D, DR, NR, TM} <:
       ClimaLand.AbstractExpModel{FT}
    configuration::C
    parameters::PS
    nitrogen_parameters::NP
    domain::D
    drivers::DR
    nitrogen_drivers::NR
    temporal_mode::TM
end

function CASAPlantModel{FT}(;
    configuration = CarbonOnly(),
    parameters,
    nitrogen_parameters = nothing,
    drivers,
    nitrogen_drivers = nothing,
    domain::ClimaLand.Domains.AbstractDomain{FT} = ClimaLand.Domains.Point(;
        z_sfc = zero(FT),
    ),
    temporal_mode::AbstractTemporalMode = LegacyDaily(),
) where {FT}
    @assert parameters isa CASAPlantModelParameters{FT} || (
        parameters isa ClimaCore.Fields.Field &&
        eltype(parameters) <: CASAPlantModelParameters{FT}
    ) "parameters must be CASA plant point parameters or a Field of CASA plant point parameters"
    @assert !(parameters isa ClimaCore.Fields.Field) ||
            axes(parameters) == domain.space.surface "spatial CASA plant parameters must use the model surface space"
    if configuration isa CarbonNitrogen
        @assert nitrogen_parameters isa CASAPlantNitrogenParameters{FT} || (
            nitrogen_parameters isa ClimaCore.Fields.Field &&
            eltype(nitrogen_parameters) <: CASAPlantNitrogenParameters{FT}
        ) "nitrogen_parameters must be CASA plant nitrogen point parameters or a Field"
        @assert nitrogen_drivers isa NitrogenPrescribedDrivers
        @assert !(nitrogen_parameters isa ClimaCore.Fields.Field) ||
                axes(nitrogen_parameters) == domain.space.surface "spatial CASA plant nitrogen parameters must use the model surface space"
    else
        @assert configuration isa CarbonOnly
        @assert isnothing(nitrogen_parameters)
        @assert isnothing(nitrogen_drivers)
    end
    args = (
        configuration,
        parameters,
        nitrogen_parameters,
        domain,
        drivers,
        nitrogen_drivers,
        temporal_mode,
    )
    return CASAPlantModel{FT, typeof.(args)...}(args...)
end

@inline function legacy_bounded_tendency(state, tendency)
    return fixed_interval_bounded_tendency(
        state,
        tendency,
        oftype(state, 86400),
    )
end

@inline function fixed_interval_bounded_tendency(
    state,
    tendency,
    interval_seconds,
)
    interval = oftype(state, interval_seconds)
    grams_per_kilogram = oftype(state, 1000)
    state_grams = grams_per_kilogram * state
    tendency_grams = tendency * interval * grams_per_kilogram
    next_state =
        max(zero(state_grams), state_grams + tendency_grams) /
        grams_per_kilogram
    return (next_state - state) / interval
end

@inline function legacy_daily_tendency(state, tendency)
    return fixed_interval_tendency(state, tendency, oftype(state, 86400))
end

@inline function fixed_interval_tendency(state, tendency, interval_seconds)
    interval = oftype(state, interval_seconds)
    grams_per_kilogram = oftype(state, 1000)
    state_grams = grams_per_kilogram * state
    tendency_grams = tendency * interval * grams_per_kilogram
    next_state = (state_grams + tendency_grams) / grams_per_kilogram
    return (next_state - state) / interval
end

@inline prescribed_driver_time(::AbstractTemporalMode, t) = t
@inline prescribed_driver_time(::FixedInterval, t::Number) =
    t - mod(t, oftype(t, 86400))
@inline prescribed_driver_time(::FixedInterval, t::ITime) =
    t - mod(t, ITime(86400))

@inline legacy_flux_to_si(value, grams_per_kilogram, seconds_per_day) =
    value / grams_per_kilogram / seconds_per_day

"""
    legacy_single_precision(value)

Reproduce the legacy `real(4)` process-input handoff for ordinary floating-point
values. For number types that carry derivative information, quantize the primal
to the same 24-bit significand and return a zero derivative, matching the
piecewise-constant compatibility operation without importing an AD package.
"""
@inline legacy_single_precision(value::AbstractFloat) =
    oftype(value, Float32(value))
@inline function legacy_single_precision(value::Number)
    iszero(value) && return zero(value)
    isfinite(value) || return value
    quantum = ldexp(one(value), max(exponent(value) - 23, -149))
    quantized = round(value / quantum) * quantum
    return oftype(value, quantized)
end

ClimaLand.name(::CASAPlantModel) = :casa_plant

ClimaLand.prognostic_vars(::CASAPlantModel{FT, CarbonOnly}) where {FT} =
    (:c_leaf, :c_wood, :c_fine_root, :c_labile)
ClimaLand.prognostic_vars(::CASAPlantModel{FT, CarbonNitrogen}) where {FT} =
    (:c_leaf, :c_wood, :c_fine_root, :c_labile, :n_leaf, :n_wood, :n_fine_root)
ClimaLand.prognostic_types(::CASAPlantModel{FT, CarbonOnly}) where {FT} =
    (FT, FT, FT, FT)
ClimaLand.prognostic_types(::CASAPlantModel{FT, CarbonNitrogen}) where {FT} =
    ntuple(_ -> FT, 7)
ClimaLand.prognostic_domain_names(::CASAPlantModel{FT, CarbonOnly}) where {FT} =
    (:surface, :surface, :surface, :surface)
ClimaLand.prognostic_domain_names(
    ::CASAPlantModel{FT, CarbonNitrogen},
) where {FT} = ntuple(_ -> :surface, 7)

ClimaLand.auxiliary_vars(::CASAPlantModel{FT, CarbonOnly}) where {FT} = (
    :gross_primary_production,
    :air_temperature,
    :soil_temperature,
    :water_stress,
    :phenology_phase,
    :carbon_fluxes,
)
ClimaLand.auxiliary_vars(::CASAPlantModel{FT, CarbonNitrogen}) where {FT} = (
    :gross_primary_production,
    :air_temperature,
    :soil_temperature,
    :water_stress,
    :phenology_phase,
    :carbon_fluxes,
    :mineral_nitrogen,
    :nitrogen_demand_fraction,
    :nitrogen_limitation,
    :nitrogen_fluxes,
)
ClimaLand.auxiliary_types(::CASAPlantModel{FT, CarbonOnly}) where {FT} =
    (FT, FT, FT, FT, FT, StaticArrays.SVector{21, FT})
ClimaLand.auxiliary_types(::CASAPlantModel{FT, CarbonNitrogen}) where {FT} = (
    FT,
    FT,
    FT,
    FT,
    FT,
    StaticArrays.SVector{21, FT},
    FT,
    FT,
    FT,
    StaticArrays.SVector{12, FT},
)
ClimaLand.auxiliary_domain_names(::CASAPlantModel{FT, CarbonOnly}) where {FT} =
    (:surface, :surface, :surface, :surface, :surface, :surface)
ClimaLand.auxiliary_domain_names(
    ::CASAPlantModel{FT, CarbonNitrogen},
) where {FT} = ntuple(_ -> :surface, 10)

"""
    temperature_response(temperature, freezing_temperature)

Return the testbed's Arrhenius-like plant respiration multiplier.
"""
@inline function temperature_response(temperature, freezing_temperature)
    coefficient = oftype(temperature, 308.56)
    reference = oftype(temperature, 56.02)
    offset = oftype(temperature, 46.02)
    return exp(
        coefficient *
        (inv(reference) - inv(temperature + offset - freezing_temperature)),
    )
end

"""
    respiration_fluxes(parameters, gpp, air_temperature, soil_temperature,
                       c_wood, c_fine_root)

Compute CASA wood and fine-root maintenance respiration, growth respiration,
and NPP. Leaf maintenance respiration is zero in the pinned testbed routine.
"""
@inline function respiration_fluxes(
    parameters,
    gpp,
    air_temperature,
    soil_temperature,
    c_wood,
    c_fine_root,
    plant_nitrogen = parameters.plant_nitrogen,
)
    threshold_temperature = oftype(air_temperature, 250)
    pool_threshold = oftype(c_wood, 1e-9)
    air_factor =
        temperature_response(air_temperature, parameters.freezing_temperature)
    soil_factor =
        temperature_response(soil_temperature, parameters.freezing_temperature)
    wood = parameters.maintenance_rates[2] * plant_nitrogen[2] * air_factor
    root = parameters.maintenance_rates[3] * plant_nitrogen[3] * soil_factor
    wood = ifelse(
        air_temperature > threshold_temperature && c_wood > pool_threshold,
        wood,
        zero(wood),
    )
    root = ifelse(
        soil_temperature > threshold_temperature &&
        c_fine_root > pool_threshold,
        root,
        zero(root),
    )
    maintenance = wood + root
    p_to_n = parameters.leaf_phosphorus_to_nitrogen
    growth_efficiency =
        oftype(gpp, 0.65) +
        oftype(gpp, 0.2) * p_to_n / (p_to_n + inv(oftype(gpp, 15)))
    growth = (one(gpp) - growth_efficiency) * max(zero(gpp), gpp - maintenance)
    return (
        wood = wood,
        fine_root = root,
        maintenance = maintenance,
        growth = growth,
        npp = gpp - maintenance - growth,
    )
end

"""
    leaf_area_index(parameters, leaf_carbon)

Convert leaf carbon to the prognostic CASA LAI and apply the PFT bounds.
"""
@inline function leaf_area_index(parameters, leaf_carbon)
    return clamp(
        parameters.specific_leaf_area * leaf_carbon,
        parameters.minimum_leaf_area_index,
        parameters.maximum_leaf_area_index,
    )
end

"""
    legacy_leaf_area_index(parameters, leaf_carbon_grams)

Compute LAI from the units and multiplication order used by legacy CASA.
"""
@inline function legacy_leaf_area_index(parameters, leaf_carbon_grams)
    grams_per_kilogram = oftype(leaf_carbon_grams, 1000)
    return clamp(
        (parameters.specific_leaf_area / grams_per_kilogram) *
        leaf_carbon_grams,
        parameters.minimum_leaf_area_index,
        parameters.maximum_leaf_area_index,
    )
end

"""
    legacy_leaf_phosphorus_to_nitrogen(parameters, leaf_nitrogen_grams)

Reproduce the ordered `casa_pdummy`/`casa_rplant` leaf P:N calculation.
The legacy C-N model reconstructs leaf P as `N / (N:P)` and subsequently
divides it by `N + 1e-10 g`; preserving both operations prevents long-run
rounding drift at CASA's discontinuous LAI allocation gates.
"""
@inline function legacy_leaf_phosphorus_to_nitrogen(
    parameters,
    leaf_nitrogen_grams,
)
    leaf_nitrogen_to_phosphorus = inv(parameters.leaf_phosphorus_to_nitrogen)
    return (leaf_nitrogen_grams / leaf_nitrogen_to_phosphorus) /
           (leaf_nitrogen_grams + oftype(leaf_nitrogen_grams, 1e-10))
end

@inline function normalize_fractions(fractions)
    total = sum(fractions)
    if total > zero(total)
        return (
            fractions[1] / total,
            fractions[2] / total,
            fractions[3] / total,
        )
    else
        return (one(total), zero(total), zero(total))
    end
end

"""
    plant_litter_fractions(parameters, carbon, nitrogen)

Return metabolic litter fractions for leaf and fine-root turnover using the
legacy lignin-to-nitrogen relationship. Wood turnover is routed to CWD.
"""
@inline function plant_litter_fractions(parameters, carbon, nitrogen)
    floor = oftype(carbon[1], 1e-10)
    leaf_lignin_to_nitrogen =
        carbon[1] /
        (max(floor, nitrogen[1]) * parameters.nitrogen_fraction_to_litter[1]) *
        parameters.lignin_fraction[1]
    root_lignin_to_nitrogen =
        carbon[3] /
        (max(floor, nitrogen[3]) * parameters.nitrogen_fraction_to_litter[3]) *
        parameters.lignin_fraction[3]
    metabolic(lignin_to_nitrogen) = max(
        oftype(lignin_to_nitrogen, 0.001),
        oftype(lignin_to_nitrogen, 0.75) * (
            oftype(lignin_to_nitrogen, 0.85) -
            oftype(lignin_to_nitrogen, 0.013) * lignin_to_nitrogen
        ),
    )
    return (
        metabolic(leaf_lignin_to_nitrogen),
        metabolic(root_lignin_to_nitrogen),
    )
end

"""
    nitrogen_supply(
        temporal_mode,
        parameters,
        carbon,
        nitrogen,
        npp,
        allocation,
        turnover_rates,
        mineral_nitrogen,
        available_gpp,
    )

Return the legacy CASA mineral-N supply multiplier and labile-carbon fraction.

# Arguments

- `temporal_mode`: `LegacyDaily` or `FixedInterval` applies the ordered supply
  gate; `ContinuousRate` is neutral.
- `parameters`: plant nitrogen stoichiometry and retranslocation parameters.
- `carbon`, `nitrogen`: leaf, wood, and fine-root stocks [kg m⁻²].
- `npp`, `available_gpp`: carbon fluxes [kg C m⁻² s⁻¹]; the latter is
  gross production after root exudation.
- `allocation`: leaf, wood, and fine-root NPP fractions [-].
- `turnover_rates`: plant-pool turnover rates [s⁻¹].
- `mineral_nitrogen`: available mineral-N stock [kg N m⁻²].

# Returns

A named tuple `(npp_scalar, labile_fraction)` [-]. The scalar multiplies NPP
and the fraction diverts post-exudation GPP to labile carbon.

# Examples

```julia
supply_parameters = (
    nitrogen_ratio_minimum = (0.01, 0.01, 0.01),
    nitrogen_ratio_maximum = (0.02, 0.02, 0.02),
    nitrogen_fraction_to_litter = (1.0, 1.0, 1.0),
    mineral_half_saturation = 0.002,
)
supply = nitrogen_supply(
    LegacyDaily(), supply_parameters, (1.0, 1.0, 1.0), (0.0, 0.0, 0.0),
    1e-6, (0.4, 0.15, 0.45), (0.0, 0.0, 0.0), 0.000432, 2e-6,
)
limited_npp = supply.npp_scalar * 1e-6
```

See also [`nitrogen_uptake`](@ref) and [`carbon_fluxes`](@ref).
"""
@inline nitrogen_supply(::LegacyDaily, args...) =
    fixed_interval_nitrogen_supply(86400, args...)
@inline nitrogen_supply(mode::FixedInterval, args...) =
    fixed_interval_nitrogen_supply(mode.interval_seconds, args...)

@inline function fixed_interval_nitrogen_supply(
    interval_seconds,
    parameters,
    carbon,
    nitrogen,
    npp,
    allocation,
    turnover_rates,
    mineral_nitrogen,
    available_gpp,
)
    interval = oftype(mineral_nitrogen, interval_seconds)
    grams_per_kilogram = oftype(mineral_nitrogen, 1000)
    carbon_grams = ntuple(index -> grams_per_kilogram * carbon[index], Val(3))
    nitrogen_grams =
        ntuple(index -> grams_per_kilogram * nitrogen[index], Val(3))
    npp_interval = npp * interval * grams_per_kilogram
    turnover_daily =
        ntuple(index -> turnover_rates[index] * interval, Val(3))
    mineral_nitrogen_grams = grams_per_kilogram * mineral_nitrogen
    available_gpp_interval = available_gpp * interval * grams_per_kilogram
    zero_mineral = zero(mineral_nitrogen)
    minimum_demand =
        nitrogen_uptake(
            parameters,
            carbon_grams,
            nitrogen_grams,
            npp_interval,
            allocation,
            turnover_daily,
            zero_mineral,
            zero_mineral,
            zero_mineral,
            grams_per_kilogram * parameters.mineral_half_saturation,
            oftype(mineral_nitrogen, 1e-10),
        ).minimum_demand
    nitrogen_epsilon = oftype(mineral_nitrogen, 1e-10)
    available_fraction = clamp(
        mineral_nitrogen_grams / (sum(minimum_demand) + nitrogen_epsilon),
        zero_mineral,
        one(mineral_nitrogen),
    )
    limited =
        (npp_interval > zero(npp_interval)) &
        (available_fraction < one(available_fraction))
    gpp_epsilon = oftype(available_gpp_interval, 1e-10)
    labile_fraction = ifelse(
        limited,
        (one(available_fraction) - available_fraction) *
        max(zero(npp_interval), npp_interval) /
        (available_gpp_interval + gpp_epsilon),
        zero(available_gpp_interval),
    )
    safe_npp = ifelse(limited, npp_interval, one(npp_interval))
    npp_scalar = ifelse(
        limited,
        (npp_interval - labile_fraction * available_gpp_interval) / safe_npp,
        one(npp_interval),
    )
    return (; npp_scalar, labile_fraction)
end

@inline function nitrogen_supply(
    ::ContinuousRate,
    parameters,
    carbon,
    nitrogen,
    npp,
    allocation,
    turnover_rates,
    mineral_nitrogen,
    available_gpp,
)
    return (;
        npp_scalar = one(available_gpp),
        labile_fraction = zero(available_gpp),
    )
end

"""
    nitrogen_uptake(
        parameters,
        carbon,
        nitrogen,
        npp,
        allocation,
        turnover_rates,
        mineral_nitrogen,
        demand_fraction,
        limitation,
    )

Compute CASA mineral-N demand, uptake, and allocation among leaf, wood, and
fine-root pools in the order used by `casa_Nrequire` and `casa_nuptake`. The
legacy `1e-10` g C m⁻² denominator offset is converted to kg C m⁻² before the
maximum N:C-ratio comparison.
"""
@inline function nitrogen_uptake(
    parameters,
    carbon,
    nitrogen,
    npp,
    allocation,
    turnover_rates,
    mineral_nitrogen,
    demand_fraction,
    limitation,
    mineral_half_saturation = parameters.mineral_half_saturation,
    nitrogen_ratio_epsilon = oftype(carbon[1], 1e-10 / 1000),
)
    available_ratio = ntuple(Val(3)) do index
        parameters.nitrogen_ratio_minimum[index] +
        demand_fraction * (
            parameters.nitrogen_ratio_maximum[index] -
            parameters.nitrogen_ratio_minimum[index]
        )
    end
    retranslocation = ntuple(Val(3)) do index
        turnover_rates[index] *
        nitrogen[index] *
        (one(nitrogen[index]) - parameters.nitrogen_fraction_to_litter[index])
    end
    raw_minimum_demand = ntuple(Val(3)) do index
        max(
            zero(npp),
            max(zero(npp), npp) *
            allocation[index] *
            parameters.nitrogen_ratio_minimum[index] -
            retranslocation[index],
        )
    end
    raw_maximum_demand = ntuple(Val(3)) do index
        max(
            zero(npp),
            max(zero(npp), npp) * allocation[index] * available_ratio[index] - retranslocation[index],
        )
    end
    minimum_demand = ntuple(Val(3)) do index
        excessive =
            nitrogen[index] / (carbon[index] + nitrogen_ratio_epsilon) >
            parameters.nitrogen_ratio_maximum[index]
        ifelse(
            excessive,
            zero(raw_minimum_demand[index]),
            raw_minimum_demand[index],
        )
    end
    maximum_demand = ntuple(Val(3)) do index
        excessive =
            nitrogen[index] / (carbon[index] + nitrogen_ratio_epsilon) >
            parameters.nitrogen_ratio_maximum[index]
        ifelse(
            excessive,
            zero(raw_maximum_demand[index]),
            raw_maximum_demand[index],
        )
    end
    mineral_response =
        mineral_nitrogen / (mineral_nitrogen + mineral_half_saturation)
    by_pool = ntuple(Val(3)) do index
        minimum_demand[index] +
        limitation *
        (maximum_demand[index] - minimum_demand[index]) *
        mineral_response
    end
    total = sum(by_pool)
    fractions = if total > zero(total)
        ntuple(index -> by_pool[index] / total, Val(3))
    else
        (zero(total), zero(total), zero(total))
    end
    return (
        by_pool = by_pool,
        total = total,
        fractions = fractions,
        minimum_demand = minimum_demand,
        maximum_demand = maximum_demand,
        retranslocation = retranslocation,
    )
end

"""
    nitrogen_fluxes(
        parameters,
        carbon,
        nitrogen,
        npp,
        allocation,
        turnover_rates,
        mineral_nitrogen,
        demand_fraction,
        limitation,
    )

Compute plant-N tendencies, mineral uptake, and litter-N boundary fluxes for
one CASA point. A positive `uptake_floor` is included in the allocation
denominator and pool-uptake reconstruction to preserve legacy arithmetic.
"""
@inline function nitrogen_fluxes(
    parameters,
    carbon,
    nitrogen,
    npp,
    allocation,
    turnover_rates,
    mineral_nitrogen,
    demand_fraction,
    limitation,
    metabolic_fractions = plant_litter_fractions(parameters, carbon, nitrogen),
    uptake_floor = zero(npp),
    mineral_half_saturation = parameters.mineral_half_saturation,
    nitrogen_ratio_epsilon = oftype(carbon[1], 1e-10 / 1000),
)
    uptake = nitrogen_uptake(
        parameters,
        carbon,
        nitrogen,
        npp,
        allocation,
        turnover_rates,
        mineral_nitrogen,
        demand_fraction,
        limitation,
        mineral_half_saturation,
        nitrogen_ratio_epsilon,
    )
    total_uptake = uptake.total + uptake_floor
    uses_floor = uptake_floor > zero(uptake_floor)
    safe_total_uptake = ifelse(uses_floor, total_uptake, one(total_uptake))
    floor_allocation =
        ntuple(index -> uptake.by_pool[index] / safe_total_uptake, Val(3))
    uptake_allocation = ntuple(
        index -> ifelse(
            uses_floor,
            floor_allocation[index],
            uptake.fractions[index],
        ),
        Val(3),
    )
    allocated_uptake = ntuple(
        index -> ifelse(
            uses_floor,
            total_uptake * uptake_allocation[index],
            uptake.by_pool[index],
        ),
        Val(3),
    )
    fractions_to_litter = (
        ifelse(
            iszero(uptake_allocation[1]),
            one(nitrogen[1]),
            parameters.nitrogen_fraction_to_litter[1],
        ),
        parameters.nitrogen_fraction_to_litter[2],
        parameters.nitrogen_fraction_to_litter[3],
    )
    nitrogen_turnover = ntuple(
        index ->
            turnover_rates[index] *
            nitrogen[index] *
            fractions_to_litter[index],
        Val(3),
    )
    carbon_turnover =
        ntuple(index -> turnover_rates[index] * carbon[index], Val(3))
    structural =
        parameters.structural_litter_nitrogen_ratio * (
            (one(metabolic_fractions[1]) - metabolic_fractions[1]) *
            carbon_turnover[1] +
            (one(metabolic_fractions[2]) - metabolic_fractions[2]) *
            carbon_turnover[3]
        )
    metabolic = nitrogen_turnover[1] + nitrogen_turnover[3] - structural
    litter = (metabolic, structural, nitrogen_turnover[2])
    tendencies = ntuple(
        index -> allocated_uptake[index] - nitrogen_turnover[index],
        Val(3),
    )
    return (
        tendencies = tendencies,
        litter = litter,
        uptake = total_uptake,
        uptake_by_pool = uptake.by_pool,
        uptake_allocation,
        nitrogen_turnover = nitrogen_turnover,
        metabolic_fractions = metabolic_fractions,
    )
end

"""
    allocation_fractions(parameters, phase, lai, npp, maintenance)

Apply the fixed-allocation, phenology, LAI-bound, and negative-NPP rules in
the same order as `casa_allocation` in the pinned Fortran source.
"""
@inline function allocation_fractions(parameters, phase, lai, npp, maintenance)
    base = normalize_fractions(parameters.allocation)
    remaining = base[2] + base[3]
    dormant = (zero(base[1]), base[2] / remaining, base[3] / remaining)
    flushing = ifelse(
        parameters.nonwoody,
        (oftype(base[1], 0.8), zero(base[2]), oftype(base[3], 0.2)),
        (oftype(base[1], 0.8), oftype(base[2], 0.1), oftype(base[3], 0.1)),
    )
    senescing = (zero(base[1]), base[2], one(base[3]) - base[2])
    fractions = ifelse(
        phase == zero(phase),
        dormant,
        ifelse(
            phase == one(phase),
            flushing,
            ifelse(phase == oftype(phase, 3), senescing, base),
        ),
    )
    no_leaf = normalize_fractions((zero(base[1]), fractions[2], fractions[3]))
    fractions =
        ifelse(lai >= parameters.maximum_leaf_area_index, no_leaf, fractions)
    fractions =
        ifelse(lai < parameters.minimum_leaf_area_index, flushing, fractions)
    respiration_allocation = normalize_fractions(maintenance)
    fractions = ifelse(npp < zero(npp), respiration_allocation, fractions)
    return normalize_fractions(fractions)
end

"""
    senescence_rates(parameters, phase, lai, air_temperature, water_stress)

Return leaf, wood, and fine-root turnover rates in inverse seconds.
"""
@inline function senescence_rates(
    parameters,
    phase,
    lai,
    air_temperature,
    water_stress,
)
    five = oftype(air_temperature, 5)
    cold_state = clamp(
        (air_temperature - (parameters.shedding_temperature - five)) / five,
        zero(air_temperature),
        one(air_temperature),
    )
    cold =
        parameters.cold_turnover_maximum *
        (one(cold_state) - cold_state)^parameters.cold_turnover_exponent
    dry =
        parameters.drought_turnover_maximum *
        (
            one(water_stress) - water_stress
        )^(parameters.drought_turnover_exponent)
    leaf_switch = ifelse(phase == one(phase), zero(phase), one(phase))
    leaf = parameters.turnover_rates[1] * leaf_switch + cold + dry
    leaf = ifelse(lai <= parameters.minimum_leaf_area_index, zero(leaf), leaf)
    return (leaf, parameters.turnover_rates[2], parameters.turnover_rates[3])
end

"""
    carbon_fluxes(parameters, carbon, gpp, air_temperature,
                  soil_temperature, water_stress, phase,
                  npp_scalar, labile_fraction)

Return the carbon-only CASA plant fluxes for one surface point.
"""
@inline function carbon_fluxes(
    parameters,
    carbon,
    gpp,
    air_temperature,
    soil_temperature,
    water_stress,
    phase,
    npp_scalar,
    labile_fraction,
    plant_nitrogen = parameters.plant_nitrogen,
    lai = leaf_area_index(parameters, carbon[1]),
)
    respiration = respiration_fluxes(
        parameters,
        gpp,
        air_temperature,
        soil_temperature,
        carbon[2],
        carbon[3],
        plant_nitrogen,
    )
    npp = respiration.npp * npp_scalar
    allocation = allocation_fractions(
        parameters,
        phase,
        lai,
        npp,
        (zero(respiration.wood), respiration.wood, respiration.fine_root),
    )
    rates =
        senescence_rates(parameters, phase, lai, air_temperature, water_stress)
    turnover =
        (rates[1] * carbon[1], rates[2] * carbon[2], rates[3] * carbon[3])
    exudate = max(zero(gpp), parameters.root_exudate_fraction * gpp)
    labile_factor = ifelse(
        air_temperature > oftype(air_temperature, 250),
        temperature_response(air_temperature, parameters.freezing_temperature),
        zero(air_temperature),
    )
    labile_loss =
        parameters.labile_loss_rate *
        max(zero(carbon[4]), carbon[4]) *
        labile_factor
    tendencies = (
        npp * allocation[1] - turnover[1],
        npp * allocation[2] - turnover[2],
        npp * allocation[3] - turnover[3],
        (gpp - exudate) * labile_fraction - labile_loss,
    )
    return (
        tendencies = tendencies,
        allocation = allocation,
        turnover = turnover,
        rates = rates,
        gpp = gpp,
        npp = npp,
        autotrophic_respiration = respiration.maintenance + respiration.growth,
        maintenance_respiration = respiration.maintenance,
        growth_respiration = respiration.growth,
        leaf_area_index = lai,
        root_exudate = exudate,
        labile_loss = labile_loss,
    )
end

"""
    fixed_interval_carbon_fluxes(interval_seconds, parameters, carbon, gpp,
        air_temperature, soil_temperature, water_stress, phase, npp_scalar,
        labile_fraction, plant_nitrogen)

Evaluate the ordered CASA plant-carbon calculation in the legacy model's
native grams over one declared interval, then return SI tendencies and
diagnostics. An interval of 86400 seconds preserves the daily reference
arithmetic.
"""
@inline function fixed_interval_carbon_fluxes(
    interval_seconds,
    parameters,
    carbon,
    gpp,
    air_temperature,
    soil_temperature,
    water_stress,
    phase,
    npp_scalar,
    labile_fraction,
    plant_nitrogen,
)
    seconds_per_day = oftype(gpp, interval_seconds)
    grams_per_kilogram = oftype(gpp, 1000)
    carbon_grams = ntuple(index -> grams_per_kilogram * carbon[index], Val(4))
    nitrogen_grams =
        ntuple(index -> grams_per_kilogram * plant_nitrogen[index], Val(3))
    gpp_daily =
        legacy_single_precision(gpp * seconds_per_day * grams_per_kilogram)
    air_factor =
        temperature_response(air_temperature, parameters.freezing_temperature)
    soil_factor =
        temperature_response(soil_temperature, parameters.freezing_temperature)
    wood =
        parameters.maintenance_rates[2] *
        seconds_per_day *
        nitrogen_grams[2] *
        air_factor
    root =
        parameters.maintenance_rates[3] *
        seconds_per_day *
        nitrogen_grams[3] *
        soil_factor
    pool_threshold = oftype(carbon_grams[2], 1e-6)
    wood = ifelse(
        (air_temperature > oftype(air_temperature, 250)) &
        (carbon_grams[2] > pool_threshold),
        wood,
        zero(wood),
    )
    root = ifelse(
        (soil_temperature > oftype(soil_temperature, 250)) &
        (carbon_grams[3] > pool_threshold),
        root,
        zero(root),
    )
    maintenance = wood + root
    p_to_n = legacy_leaf_phosphorus_to_nitrogen(parameters, nitrogen_grams[1])
    growth_efficiency =
        oftype(gpp_daily, 0.65) +
        oftype(gpp_daily, 0.2) * p_to_n / (p_to_n + inv(oftype(gpp_daily, 15)))
    growth =
        (one(gpp_daily) - growth_efficiency) *
        max(zero(gpp_daily), gpp_daily - maintenance)
    npp = (gpp_daily - maintenance - growth) * npp_scalar
    lai = legacy_leaf_area_index(parameters, carbon_grams[1])
    allocation = allocation_fractions(
        parameters,
        phase,
        lai,
        npp,
        (zero(wood), wood, root),
    )
    five = oftype(air_temperature, 5)
    cold_state = clamp(
        (air_temperature - (parameters.shedding_temperature - five)) / five,
        zero(air_temperature),
        one(air_temperature),
    )
    cold =
        parameters.cold_turnover_maximum *
        seconds_per_day *
        (one(cold_state) - cold_state)^parameters.cold_turnover_exponent
    dry =
        parameters.drought_turnover_maximum *
        seconds_per_day *
        (one(water_stress) - water_stress)^parameters.drought_turnover_exponent
    leaf_switch = ifelse(phase == one(phase), zero(phase), one(phase))
    leaf_rate =
        parameters.turnover_rates[1] * seconds_per_day * leaf_switch +
        cold +
        dry
    leaf_rate = ifelse(
        lai <= parameters.minimum_leaf_area_index,
        zero(leaf_rate),
        leaf_rate,
    )
    rates = (
        leaf_rate,
        parameters.turnover_rates[2] * seconds_per_day,
        parameters.turnover_rates[3] * seconds_per_day,
    )
    turnover = ntuple(index -> rates[index] * carbon_grams[index], Val(3))
    exudate = max(zero(gpp_daily), parameters.root_exudate_fraction * gpp_daily)
    labile_factor = ifelse(
        air_temperature > oftype(air_temperature, 250),
        air_factor,
        zero(air_temperature),
    )
    labile_loss =
        parameters.labile_loss_rate *
        seconds_per_day *
        max(zero(carbon_grams[4]), carbon_grams[4]) *
        labile_factor
    tendencies = (
        npp * allocation[1] - turnover[1],
        npp * allocation[2] - turnover[2],
        npp * allocation[3] - turnover[3],
        (gpp_daily - exudate) * labile_fraction - labile_loss,
    )
    return (
        tendencies = ntuple(
            index -> legacy_flux_to_si(
                tendencies[index],
                grams_per_kilogram,
                seconds_per_day,
            ),
            Val(4),
        ),
        allocation = allocation,
        turnover = ntuple(
            index -> legacy_flux_to_si(
                turnover[index],
                grams_per_kilogram,
                seconds_per_day,
            ),
            Val(3),
        ),
        rates = ntuple(index -> rates[index] / seconds_per_day, Val(3)),
        gpp = legacy_flux_to_si(gpp_daily, grams_per_kilogram, seconds_per_day),
        npp = legacy_flux_to_si(npp, grams_per_kilogram, seconds_per_day),
        autotrophic_respiration = legacy_flux_to_si(
            maintenance + growth,
            grams_per_kilogram,
            seconds_per_day,
        ),
        maintenance_respiration = legacy_flux_to_si(
            maintenance,
            grams_per_kilogram,
            seconds_per_day,
        ),
        growth_respiration = legacy_flux_to_si(
            growth,
            grams_per_kilogram,
            seconds_per_day,
        ),
        leaf_area_index = lai,
        root_exudate = legacy_flux_to_si(
            exudate,
            grams_per_kilogram,
            seconds_per_day,
        ),
        labile_loss = legacy_flux_to_si(
            labile_loss,
            grams_per_kilogram,
            seconds_per_day,
        ),
    )
end

@inline legacy_carbon_fluxes(args...) = fixed_interval_carbon_fluxes(86400, args...)

@inline function pack_carbon_fluxes(fluxes)
    return StaticArrays.SVector{21}(
        fluxes.tendencies[1],
        fluxes.tendencies[2],
        fluxes.tendencies[3],
        fluxes.tendencies[4],
        fluxes.allocation[1],
        fluxes.allocation[2],
        fluxes.allocation[3],
        fluxes.turnover[1],
        fluxes.turnover[2],
        fluxes.turnover[3],
        fluxes.rates[1],
        fluxes.rates[2],
        fluxes.rates[3],
        fluxes.gpp,
        fluxes.npp,
        fluxes.autotrophic_respiration,
        fluxes.maintenance_respiration,
        fluxes.growth_respiration,
        fluxes.leaf_area_index,
        fluxes.root_exudate,
        fluxes.labile_loss,
    )
end

@inline function packed_carbon_fluxes(
    parameters,
    c_leaf,
    c_wood,
    c_fine_root,
    c_labile,
    gpp,
    air_temperature,
    soil_temperature,
    water_stress,
    phase,
    npp_scalar,
    labile_fraction,
    n_leaf = carbon_only_plant_nitrogen(
        parameters,
        c_leaf,
        c_wood,
        c_fine_root,
    )[1],
    n_wood = carbon_only_plant_nitrogen(
        parameters,
        c_leaf,
        c_wood,
        c_fine_root,
    )[2],
    n_fine_root = carbon_only_plant_nitrogen(
        parameters,
        c_leaf,
        c_wood,
        c_fine_root,
    )[3],
    lai = leaf_area_index(parameters, c_leaf),
)
    carbon = (c_leaf, c_wood, c_fine_root, c_labile)
    fluxes = carbon_fluxes(
        parameters,
        carbon,
        gpp,
        air_temperature,
        soil_temperature,
        water_stress,
        phase,
        npp_scalar,
        labile_fraction,
        (n_leaf, n_wood, n_fine_root),
        lai,
    )
    return pack_carbon_fluxes(fluxes)
end

"""
    packed_carbon_nitrogen_fluxes(temporal_mode, parameters,
        nitrogen_parameters, ...)

Compute the 21-entry packed plant-C flux vector, applying the legacy mineral-N
supply gate between the unrestricted and final carbon calculations. Called by
the standalone and coupled CN cache updates.
"""
@inline function packed_carbon_nitrogen_fluxes(
    temporal_mode,
    parameters,
    nitrogen_parameters,
    c_leaf,
    c_wood,
    c_fine_root,
    c_labile,
    n_leaf,
    n_wood,
    n_fine_root,
    mineral_nitrogen,
    gpp,
    air_temperature,
    soil_temperature,
    water_stress,
    phase,
    npp_scalar,
    labile_fraction,
)
    unrestricted = packed_carbon_fluxes(
        temporal_mode,
        parameters,
        c_leaf,
        c_wood,
        c_fine_root,
        c_labile,
        gpp,
        air_temperature,
        soil_temperature,
        water_stress,
        phase,
        npp_scalar,
        labile_fraction,
        n_leaf,
        n_wood,
        n_fine_root,
    )
    supply = nitrogen_supply(
        temporal_mode,
        nitrogen_parameters,
        (c_leaf, c_wood, c_fine_root),
        (n_leaf, n_wood, n_fine_root),
        unrestricted[15],
        (unrestricted[5], unrestricted[6], unrestricted[7]),
        (unrestricted[11], unrestricted[12], unrestricted[13]),
        mineral_nitrogen,
        unrestricted[14] - unrestricted[20],
    )
    return packed_carbon_fluxes(
        temporal_mode,
        parameters,
        c_leaf,
        c_wood,
        c_fine_root,
        c_labile,
        gpp,
        air_temperature,
        soil_temperature,
        water_stress,
        phase,
        npp_scalar * supply.npp_scalar,
        labile_fraction + supply.labile_fraction,
        n_leaf,
        n_wood,
        n_fine_root,
    )
end

@inline packed_carbon_fluxes(::ContinuousRate, args...) =
    packed_carbon_fluxes(args...)

@inline packed_carbon_fluxes(::LegacyDaily, args...) =
    packed_fixed_interval_carbon_fluxes(86400, args...)
@inline packed_carbon_fluxes(mode::FixedInterval, args...) =
    packed_fixed_interval_carbon_fluxes(mode.interval_seconds, args...)

@inline function packed_fixed_interval_carbon_fluxes(
    interval_seconds,
    parameters,
    c_leaf,
    c_wood,
    c_fine_root,
    c_labile,
    gpp,
    air_temperature,
    soil_temperature,
    water_stress,
    phase,
    npp_scalar,
    labile_fraction,
    n_leaf = carbon_only_plant_nitrogen(
        parameters,
        c_leaf,
        c_wood,
        c_fine_root,
    )[1],
    n_wood = carbon_only_plant_nitrogen(
        parameters,
        c_leaf,
        c_wood,
        c_fine_root,
    )[2],
    n_fine_root = carbon_only_plant_nitrogen(
        parameters,
        c_leaf,
        c_wood,
        c_fine_root,
    )[3],
)
    fluxes = fixed_interval_carbon_fluxes(
        interval_seconds,
        parameters,
        (c_leaf, c_wood, c_fine_root, c_labile),
        gpp,
        air_temperature,
        soil_temperature,
        water_stress,
        phase,
        npp_scalar,
        labile_fraction,
        (n_leaf, n_wood, n_fine_root),
    )
    fluxes = pack_carbon_fluxes(fluxes)
    fluxes = Base.setindex(
        fluxes,
        fixed_interval_bounded_tendency(c_leaf, fluxes[1], interval_seconds),
        1,
    )
    fluxes = Base.setindex(
        fluxes,
        fixed_interval_bounded_tendency(c_wood, fluxes[2], interval_seconds),
        2,
    )
    fluxes = Base.setindex(
        fluxes,
        fixed_interval_bounded_tendency(
            c_fine_root,
            fluxes[3],
            interval_seconds,
        ),
        3,
    )
    return Base.setindex(
        fluxes,
        fixed_interval_tendency(c_labile, fluxes[4], interval_seconds),
        4,
    )
end

@inline function packed_nitrogen_fluxes(
    parameters,
    c_leaf,
    c_wood,
    c_fine_root,
    n_leaf,
    n_wood,
    n_fine_root,
    mineral_nitrogen,
    demand_fraction,
    limitation,
    carbon_fluxes,
    metabolic_fractions = plant_litter_fractions(
        parameters,
        (c_leaf, c_wood, c_fine_root),
        (n_leaf, n_wood, n_fine_root),
    ),
    uptake_floor = zero(c_leaf),
)
    fluxes = nitrogen_fluxes(
        parameters,
        (c_leaf, c_wood, c_fine_root),
        (n_leaf, n_wood, n_fine_root),
        carbon_fluxes[15],
        (carbon_fluxes[5], carbon_fluxes[6], carbon_fluxes[7]),
        (carbon_fluxes[11], carbon_fluxes[12], carbon_fluxes[13]),
        mineral_nitrogen,
        demand_fraction,
        limitation,
        metabolic_fractions,
        uptake_floor,
    )
    return StaticArrays.SVector{12}(
        fluxes.tendencies...,
        fluxes.litter...,
        fluxes.uptake,
        fluxes.uptake_allocation...,
        fluxes.metabolic_fractions...,
    )
end

@inline packed_nitrogen_fluxes(::ContinuousRate, args...) =
    packed_nitrogen_fluxes(args...)

@inline packed_nitrogen_fluxes(::LegacyDaily, args...) =
    packed_fixed_interval_nitrogen_fluxes(86400, args...)
@inline packed_nitrogen_fluxes(mode::FixedInterval, args...) =
    packed_fixed_interval_nitrogen_fluxes(mode.interval_seconds, args...)

@inline function packed_fixed_interval_nitrogen_fluxes(
    interval_seconds,
    parameters,
    c_leaf,
    c_wood,
    c_fine_root,
    n_leaf,
    n_wood,
    n_fine_root,
    mineral_nitrogen,
    demand_fraction,
    limitation,
    carbon_fluxes,
    metabolic_fractions = plant_litter_fractions(
        parameters,
        (c_leaf, c_wood, c_fine_root),
        (n_leaf, n_wood, n_fine_root),
    ),
)
    seconds_per_day = oftype(c_leaf, interval_seconds)
    grams_per_kilogram = oftype(c_leaf, 1000)
    carbon_grams = ntuple(
        index -> grams_per_kilogram * (c_leaf, c_wood, c_fine_root)[index],
        Val(3),
    )
    nitrogen_grams = ntuple(
        index -> grams_per_kilogram * (n_leaf, n_wood, n_fine_root)[index],
        Val(3),
    )
    daily_mass_factor = seconds_per_day * grams_per_kilogram
    carbon_fluxes_daily = StaticArrays.SVector{21}(
        carbon_fluxes[1] * daily_mass_factor,
        carbon_fluxes[2] * daily_mass_factor,
        carbon_fluxes[3] * daily_mass_factor,
        carbon_fluxes[4] * daily_mass_factor,
        carbon_fluxes[5],
        carbon_fluxes[6],
        carbon_fluxes[7],
        carbon_fluxes[8] * daily_mass_factor,
        carbon_fluxes[9] * daily_mass_factor,
        carbon_fluxes[10] * daily_mass_factor,
        carbon_fluxes[11] * seconds_per_day,
        carbon_fluxes[12] * seconds_per_day,
        carbon_fluxes[13] * seconds_per_day,
        carbon_fluxes[14] * daily_mass_factor,
        carbon_fluxes[15] * daily_mass_factor,
        carbon_fluxes[16] * daily_mass_factor,
        carbon_fluxes[17] * daily_mass_factor,
        carbon_fluxes[18] * daily_mass_factor,
        carbon_fluxes[19],
        carbon_fluxes[20] * daily_mass_factor,
        carbon_fluxes[21] * daily_mass_factor,
    )
    interval_fraction = seconds_per_day / oftype(seconds_per_day, 86400)
    uptake_floor = ifelse(
        !iszero(parameters.active),
        oftype(c_leaf, 1e-10) * interval_fraction,
        zero(c_leaf),
    )
    fluxes = nitrogen_fluxes(
        parameters,
        carbon_grams,
        nitrogen_grams,
        carbon_fluxes_daily[15],
        (
            carbon_fluxes_daily[5],
            carbon_fluxes_daily[6],
            carbon_fluxes_daily[7],
        ),
        (
            carbon_fluxes_daily[11],
            carbon_fluxes_daily[12],
            carbon_fluxes_daily[13],
        ),
        grams_per_kilogram * mineral_nitrogen,
        demand_fraction,
        limitation,
        metabolic_fractions,
        uptake_floor,
        grams_per_kilogram * parameters.mineral_half_saturation,
        oftype(c_leaf, 1e-10),
    )
    si_fluxes = StaticArrays.SVector{12}(
        legacy_flux_to_si(
            fluxes.tendencies[1],
            grams_per_kilogram,
            seconds_per_day,
        ),
        legacy_flux_to_si(
            fluxes.tendencies[2],
            grams_per_kilogram,
            seconds_per_day,
        ),
        legacy_flux_to_si(
            fluxes.tendencies[3],
            grams_per_kilogram,
            seconds_per_day,
        ),
        legacy_flux_to_si(
            fluxes.litter[1],
            grams_per_kilogram,
            seconds_per_day,
        ),
        legacy_flux_to_si(
            fluxes.litter[2],
            grams_per_kilogram,
            seconds_per_day,
        ),
        legacy_flux_to_si(
            fluxes.litter[3],
            grams_per_kilogram,
            seconds_per_day,
        ),
        legacy_flux_to_si(fluxes.uptake, grams_per_kilogram, seconds_per_day),
        fluxes.uptake_allocation...,
        fluxes.metabolic_fractions...,
    )
    update_nitrogen = carbon_fluxes[1] > -c_leaf / seconds_per_day
    leaf_tendency = ifelse(update_nitrogen, si_fluxes[1], zero(si_fluxes[1]))
    wood_tendency = ifelse(update_nitrogen, si_fluxes[2], zero(si_fluxes[2]))
    root_tendency = ifelse(update_nitrogen, si_fluxes[3], zero(si_fluxes[3]))
    result = StaticArrays.SVector{12}(
        fixed_interval_bounded_tendency(
            n_leaf,
            leaf_tendency,
            interval_seconds,
        ),
        fixed_interval_bounded_tendency(
            n_wood,
            wood_tendency,
            interval_seconds,
        ),
        fixed_interval_bounded_tendency(
            n_fine_root,
            root_tendency,
            interval_seconds,
        ),
        si_fluxes[4],
        si_fluxes[5],
        si_fluxes[6],
        si_fluxes[7],
        si_fluxes[8],
        si_fluxes[9],
        si_fluxes[10],
        si_fluxes[11],
        si_fluxes[12],
    )
    return result::StaticArrays.SVector{12, typeof(c_leaf)}
end

@inline function packed_mimics_nitrogen_fluxes(
    temporal_mode,
    parameters,
    c_leaf,
    c_wood,
    c_fine_root,
    n_leaf,
    n_wood,
    n_fine_root,
    mineral_nitrogen,
    demand_fraction,
    limitation,
    carbon_fluxes,
)
    metabolic_fractions = mimics_plant_litter_fractions(
        parameters,
        (c_leaf, c_wood, c_fine_root),
        (n_leaf, n_wood, n_fine_root),
    )
    return packed_nitrogen_fluxes(
        temporal_mode,
        parameters,
        c_leaf,
        c_wood,
        c_fine_root,
        n_leaf,
        n_wood,
        n_fine_root,
        mineral_nitrogen,
        demand_fraction,
        limitation,
        carbon_fluxes,
        metabolic_fractions,
    )
end

function ClimaLand.make_update_aux(
    model::CASAPlantModel{FT, CarbonOnly},
) where {FT}
    function update_aux!(p, Y, t)
        driver_time = prescribed_driver_time(model.temporal_mode, t)
        gpp = model.drivers.gross_primary_production(driver_time)
        air_temperature = model.drivers.air_temperature(driver_time)
        soil_temperature = model.drivers.soil_temperature(driver_time)
        water_stress = model.drivers.water_stress(driver_time)
        phase = model.drivers.phenology_phase(driver_time)
        npp_scalar = model.drivers.npp_scalar(driver_time)
        labile_fraction = model.drivers.labile_fraction(driver_time)
        parameters = model.parameters
        temporal_mode = model.temporal_mode

        @. p.casa_plant.gross_primary_production = gpp
        @. p.casa_plant.air_temperature = air_temperature
        @. p.casa_plant.soil_temperature = soil_temperature
        @. p.casa_plant.water_stress = water_stress
        @. p.casa_plant.phenology_phase = phase
        @. p.casa_plant.carbon_fluxes = packed_carbon_fluxes(
            temporal_mode,
            parameters,
            Y.casa_plant.c_leaf,
            Y.casa_plant.c_wood,
            Y.casa_plant.c_fine_root,
            Y.casa_plant.c_labile,
            gpp,
            air_temperature,
            soil_temperature,
            water_stress,
            phase,
            npp_scalar,
            labile_fraction,
        )
    end
    return update_aux!
end


function ClimaLand.make_update_aux(
    model::CASAPlantModel{FT, CarbonNitrogen},
) where {FT}
    function update_aux!(p, Y, t)
        driver_time = prescribed_driver_time(model.temporal_mode, t)
        gpp = model.drivers.gross_primary_production(driver_time)
        air_temperature = model.drivers.air_temperature(driver_time)
        soil_temperature = model.drivers.soil_temperature(driver_time)
        water_stress = model.drivers.water_stress(driver_time)
        phase = model.drivers.phenology_phase(driver_time)
        mineral_nitrogen =
            model.nitrogen_drivers.mineral_nitrogen(driver_time)
        demand_fraction = model.nitrogen_drivers.demand_fraction(driver_time)
        limitation = model.nitrogen_drivers.limitation(driver_time)

        @. p.casa_plant.gross_primary_production = gpp
        @. p.casa_plant.air_temperature = air_temperature
        @. p.casa_plant.soil_temperature = soil_temperature
        @. p.casa_plant.water_stress = water_stress
        @. p.casa_plant.phenology_phase = phase
        update_nitrogen_limited_carbon_fluxes!(
            p,
            Y,
            model,
            driver_time,
            mineral_nitrogen,
        )
        update_nitrogen_fluxes!(
            p,
            Y,
            model.temporal_mode,
            model.nitrogen_parameters,
            mineral_nitrogen,
            demand_fraction,
            limitation,
        )
    end
    return update_aux!
end

"""
    update_nitrogen_limited_carbon_fluxes!(p, Y, model, t, mineral_nitrogen)

Recompute `p.casa_plant.carbon_fluxes` from cached environmental drivers and
the supplied mineral-N stock. Reads plant C/N state from `Y` and returns
`nothing`. Called by standalone and coupled CN updates.
"""
function update_nitrogen_limited_carbon_fluxes!(
    p,
    Y,
    model,
    t,
    mineral_nitrogen,
)
    npp_scalar = model.drivers.npp_scalar(t)
    labile_fraction = model.drivers.labile_fraction(t)
    parameters = model.parameters
    nitrogen_parameters = model.nitrogen_parameters
    temporal_mode = model.temporal_mode

    @. p.casa_plant.carbon_fluxes = packed_carbon_nitrogen_fluxes(
        temporal_mode,
        parameters,
        nitrogen_parameters,
        Y.casa_plant.c_leaf,
        Y.casa_plant.c_wood,
        Y.casa_plant.c_fine_root,
        Y.casa_plant.c_labile,
        Y.casa_plant.n_leaf,
        Y.casa_plant.n_wood,
        Y.casa_plant.n_fine_root,
        mineral_nitrogen,
        p.casa_plant.gross_primary_production,
        p.casa_plant.air_temperature,
        p.casa_plant.soil_temperature,
        p.casa_plant.water_stress,
        p.casa_plant.phenology_phase,
        npp_scalar,
        labile_fraction,
    )
    return nothing
end

function update_nitrogen_fluxes!(
    p,
    Y,
    temporal_mode,
    parameters,
    mineral_nitrogen,
    demand_fraction,
    limitation,
    metabolic_fractions = nothing,
)
    @. p.casa_plant.mineral_nitrogen = mineral_nitrogen
    @. p.casa_plant.nitrogen_demand_fraction = demand_fraction
    @. p.casa_plant.nitrogen_limitation = limitation
    if isnothing(metabolic_fractions)
        @. p.casa_plant.nitrogen_fluxes = packed_nitrogen_fluxes(
            temporal_mode,
            parameters,
            Y.casa_plant.c_leaf,
            Y.casa_plant.c_wood,
            Y.casa_plant.c_fine_root,
            Y.casa_plant.n_leaf,
            Y.casa_plant.n_wood,
            Y.casa_plant.n_fine_root,
            p.casa_plant.mineral_nitrogen,
            p.casa_plant.nitrogen_demand_fraction,
            p.casa_plant.nitrogen_limitation,
            p.casa_plant.carbon_fluxes,
        )
    else
        @. p.casa_plant.nitrogen_fluxes = packed_nitrogen_fluxes(
            temporal_mode,
            parameters,
            Y.casa_plant.c_leaf,
            Y.casa_plant.c_wood,
            Y.casa_plant.c_fine_root,
            Y.casa_plant.n_leaf,
            Y.casa_plant.n_wood,
            Y.casa_plant.n_fine_root,
            p.casa_plant.mineral_nitrogen,
            p.casa_plant.nitrogen_demand_fraction,
            p.casa_plant.nitrogen_limitation,
            p.casa_plant.carbon_fluxes,
            metabolic_fractions,
        )
    end
    return nothing
end


function update_mimics_nitrogen_fluxes!(
    p,
    Y,
    temporal_mode,
    parameters,
    mineral_nitrogen,
    demand_fraction,
    limitation,
)
    @. p.casa_plant.mineral_nitrogen = mineral_nitrogen
    @. p.casa_plant.nitrogen_demand_fraction = demand_fraction
    @. p.casa_plant.nitrogen_limitation = limitation
    @. p.casa_plant.nitrogen_fluxes = packed_mimics_nitrogen_fluxes(
        temporal_mode,
        parameters,
        Y.casa_plant.c_leaf,
        Y.casa_plant.c_wood,
        Y.casa_plant.c_fine_root,
        Y.casa_plant.n_leaf,
        Y.casa_plant.n_wood,
        Y.casa_plant.n_fine_root,
        p.casa_plant.mineral_nitrogen,
        p.casa_plant.nitrogen_demand_fraction,
        p.casa_plant.nitrogen_limitation,
        p.casa_plant.carbon_fluxes,
    )
    return nothing
end

function ClimaLand.make_compute_exp_tendency(
    ::CASAPlantModel{FT, CarbonOnly},
) where {FT}
    function compute_exp_tendency!(dY, Y, p, t)
        fluxes = p.casa_plant.carbon_fluxes
        @. dY.casa_plant.c_leaf = getindex(fluxes, 1)
        @. dY.casa_plant.c_wood = getindex(fluxes, 2)
        @. dY.casa_plant.c_fine_root = getindex(fluxes, 3)
        @. dY.casa_plant.c_labile = getindex(fluxes, 4)
    end
    return compute_exp_tendency!
end


function ClimaLand.make_compute_exp_tendency(
    ::CASAPlantModel{FT, CarbonNitrogen},
) where {FT}
    function compute_exp_tendency!(dY, Y, p, t)
        carbon = p.casa_plant.carbon_fluxes
        nitrogen = p.casa_plant.nitrogen_fluxes
        @. dY.casa_plant.c_leaf = getindex(carbon, 1)
        @. dY.casa_plant.c_wood = getindex(carbon, 2)
        @. dY.casa_plant.c_fine_root = getindex(carbon, 3)
        @. dY.casa_plant.c_labile = getindex(carbon, 4)
        @. dY.casa_plant.n_leaf = getindex(nitrogen, 1)
        @. dY.casa_plant.n_wood = getindex(nitrogen, 2)
        @. dY.casa_plant.n_fine_root = getindex(nitrogen, 3)
    end
    return compute_exp_tendency!
end

end
