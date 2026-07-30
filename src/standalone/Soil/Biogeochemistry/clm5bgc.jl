module CLM5BGC

import StaticArrays
import ClimaCore

import ..Biogeochemistry
import ....ClimaLand
import ....ClimaLand: AbstractTemporalMode, ContinuousRate, LegacyDaily

export CLM5BGCSoilModel,
    CLM5BGCSoilModelParameters,
    PrescribedDrivers,
    N_POOLS,
    POOL_NAMES,
    anoxia_modifier,
    century_temperature_response,
    clm5bgc_column,
    depth_modifier,
    layer_interfaces,
    rate_modifier,
    temperature_modifier,
    temperature_normalization_factor,
    water_modifier

"""
Number of decomposing pools in the reference CENTURY-style cascade: three
litter pools, coarse woody debris, and three soil organic matter pools.
"""
const N_POOLS = 7

"""
Pool identities in CLM's own order (`i_litr1`, `i_litr2`, `i_litr3`, `i_cwd`,
`i_soil1`, `i_soil2`, `i_soil3`). CLM builds these at initialization rather
than as literals; the order is fixed here because the cascade's transitions
index into it.
"""
const POOL_NAMES = (
    :litter_metabolic,
    :litter_cellulose,
    :litter_lignin,
    :cwd,
    :soil_active,
    :soil_slow,
    :soil_passive,
)

"""
    CLM5BGCSoilModelParameters{FT}

Parameters of the CLM5BGC decomposition rate modifiers. Defaults are the
reference configuration's values: `q10_mr`, `froz_q10`, `minpsi_hr` and
`maxpsi_hr` from CLM5's parameter file, and `decomp_depth_efolding` from the
`clm5_0` namelist defaults.

The temperature modifier uses the Q10 form (`use_century_tfunc = .false.`)
rescaled by a constant so that it matches the original CENTURY hyperbolic
response at `normalization_reference_temperature`
(`normalize_q10_to_century_tfunc = .true.`). Dropping that constant would
offset every decomposition rate by about 18%.

Matric potentials are in MPa and refer to *soilpsi* -- liquid water only,
clamped to [-15, 0] -- not to the history field `SMP`, which is a different
variable in millimeters.
"""
Base.@kwdef struct CLM5BGCSoilModelParameters{FT <: AbstractFloat}
    "Q10 of the above-freezing temperature response (`q10_mr`)"
    q10::FT = FT(1.5)
    "Q10 of the below-freezing temperature response (`froz_q10`)"
    frozen_q10::FT = FT(1.5)
    "Freezing point of water (K)"
    freezing_temperature::FT = FT(273.15)
    "Temperature (°C) at which the Q10 form is matched to CENTURY's"
    normalization_reference_temperature::FT = FT(15)
    "e-folding depth (m) of the decomposition reduction with depth"
    decomp_depth_efolding::FT = FT(10)
    "Matric potential (MPa) below which decomposition stops (`minpsi_hr`)"
    minimum_matric_potential::FT = FT(-2)
    "Matric potential (MPa) above which the water modifier saturates (`maxpsi_hr`)"
    maximum_matric_potential::FT = FT(-0.002)
end

Base.broadcastable(parameters::CLM5BGCSoilModelParameters) = tuple(parameters)

"""
    PrescribedDrivers

Prescribed boundary conditions for a standalone CLM5BGC run. The set of
prescribed drivers is where the translation's boundary sits, so each entry is
a deliberate choice rather than a convenience.

Per-layer drivers take `(z, t)` with `z` the layer centre depth in meters
(negative downward); column drivers take `t` alone.

- `soil_temperature` (K) drives the temperature modifier.
- `soil_matric_potential` is *soilpsi*: MPa, computed from liquid water only,
  clamped to [-15, 0]. It is **not** the history field `SMP`, which is in
  millimeters and counts frozen water. Passing `SMP` here is the single most
  likely error in a driven run.
- `anoxia` is CLM's `o_scalar`. It depends on an oxygen-stress quantity
  internal to CLM's methane module that is never a history field, so it is
  prescribed rather than translated. The default is unity, which is not an
  invented degradation: it is exactly what CLM does when `use_lch4 = .false.`.
- `immobilization_fraction` is FPI, prescribed here so that a carbon-only
  comparison isolates the cascade from the nitrogen solve.
- The carbon and nitrogen inputs are carried on **two** paths, never summed.
  A transported input enters the right-hand side of the implicit vertical
  transport solve and is redistributed within the same timestep; a direct
  input is applied to pool state after the solve and is not transported until
  the following one. Each returns an `SVector{N_POOLS}` in kg m⁻³ s⁻¹.
- `active_layer_thickness` and `previous_year_maximum_active_layer_thickness`
  (m, positive) select where cryoturbation applies.
"""
Base.@kwdef struct PrescribedDrivers{T, P, O, F, TC, DC, TN, DN, A, MA}
    soil_temperature::T
    soil_matric_potential::P
    anoxia::O = unity_anoxia
    immobilization_fraction::F = unity_immobilization
    transported_carbon_input::TC = no_pool_input
    direct_carbon_input::DC = no_pool_input
    transported_nitrogen_input::TN = no_pool_input
    direct_nitrogen_input::DN = no_pool_input
    active_layer_thickness::A = no_active_layer
    previous_year_maximum_active_layer_thickness::MA = no_active_layer
end

"""
    unity_anoxia(z, t)

Documented coupled-run fallback for the anoxia modifier. CLM sets `o_scalar`
to unity identically when its methane module is disabled, so a run using this
fallback remains a faithful CLM configuration rather than a degraded one.
"""
@inline unity_anoxia(z, t) = one(z)

"""
    unity_immobilization(z, t)

Unlimited mineral nitrogen: FPI = 1, the carbon-only default.
"""
@inline unity_immobilization(z, t) = one(z)

"""
    no_pool_input(z, t)

Zero external input to every pool, for undriven runs.
"""
@inline no_pool_input(z, t) =
    StaticArrays.SVector{N_POOLS}(ntuple(_ -> zero(z), Val(N_POOLS)))

"""
    no_active_layer(t)

No thawed layer, so cryoturbation is inactive.
"""
@inline no_active_layer(t) = 0.0

"""
    layer_interfaces(layer_thicknesses)

Return the layer interfaces (m, increasing, ending at the surface) implied by
`layer_thicknesses` ordered from the surface downward, as CLM's `DZSOI` is.

CLM forms its own interfaces the same way (`zisoi(j) = sum(dzsoi(1:j))`), so
the thicknesses the reference supplies are used as data rather than
regenerated from the piecewise-linear formula that produced them.
"""
function layer_interfaces(layer_thicknesses::AbstractVector{FT}) where {FT}
    all(layer_thicknesses .> 0) ||
        error("layer_thicknesses must all be positive.")
    depths = cumsum(layer_thicknesses)
    return vcat(reverse(-depths), zero(FT))
end

"""
    clm5bgc_column(FT; layer_thicknesses, kwargs...)

Build the `ClimaLand.Domains.Column` on CLM's own layer geometry from the
layer thicknesses the reference supplies. Layer centres then coincide with
CLM's `ZSOI`, which is the midpoint of each layer's interfaces.

Remaining keyword arguments are forwarded to `Column`, so `longlat` and
`device` work as usual.
"""
function clm5bgc_column(
    ::Type{FT};
    layer_thicknesses::AbstractVector,
    kwargs...,
) where {FT}
    interfaces = layer_interfaces(FT.(collect(layer_thicknesses)))
    return ClimaLand.Domains.Column(;
        zlim = (interfaces[1], interfaces[end]),
        nelements = length(layer_thicknesses),
        z_interfaces = interfaces,
        kwargs...,
    )
end

"""
    CLM5BGCSoilModel{FT}(; parameters, drivers, domain, temporal_mode)

CLM5's vertically resolved, CENTURY-style soil biogeochemistry. Unlike the
bulk `CASASoilModel`, `MIMICSSoilModel` and `CORPSESoilModel`, its pools are
subsurface variables on CLM's own layer geometry, which makes it structurally
a sibling of `SoilCO2Model`.

`temporal_mode = LegacyDaily()` replicates CLM's discrete sequence at its own
step size and operator order; `ContinuousRate()` hands the same
discretization to ClimaLand's timestepper.
"""
struct CLM5BGCSoilModel{FT, PS, D, DR, TM} <:
       Biogeochemistry.AbstractSoilBiogeochemistryModel{FT}
    "Rate-modifier and cascade parameters"
    parameters::PS
    "The soil domain, on CLM's layer geometry"
    domain::D
    "Prescribed drivers"
    drivers::DR
    "Temporal mode"
    temporal_mode::TM
end

function CLM5BGCSoilModel{FT}(;
    parameters::CLM5BGCSoilModelParameters{FT} = CLM5BGCSoilModelParameters{
        FT,
    }(),
    drivers::PrescribedDrivers,
    domain::ClimaLand.Domains.AbstractDomain{FT},
    temporal_mode::AbstractTemporalMode = LegacyDaily(),
) where {FT}
    haskey(domain.space, :subsurface) || error(
        "CLM5BGC pools are subsurface variables; the domain must have a subsurface space.",
    )
    args = (parameters, domain, drivers, temporal_mode)
    return CLM5BGCSoilModel{FT, typeof.(args)...}(args...)
end

ClimaLand.name(::CLM5BGCSoilModel) = :clm5bgc_soil

ClimaLand.prognostic_vars(::CLM5BGCSoilModel) =
    map(pool -> Symbol(:c_, pool), POOL_NAMES)
ClimaLand.prognostic_types(::CLM5BGCSoilModel{FT}) where {FT} =
    ntuple(_ -> FT, N_POOLS)
ClimaLand.prognostic_domain_names(::CLM5BGCSoilModel) =
    ntuple(_ -> :subsurface, N_POOLS)

ClimaLand.auxiliary_vars(::CLM5BGCSoilModel) = (
    :soil_temperature,
    :soil_matric_potential,
    :temperature_modifier,
    :water_modifier,
    :depth_modifier,
    :anoxia_modifier,
    :rate_modifier,
    :immobilization_fraction,
)
ClimaLand.auxiliary_types(::CLM5BGCSoilModel{FT}) where {FT} =
    ntuple(_ -> FT, 8)
ClimaLand.auxiliary_domain_names(model::CLM5BGCSoilModel) =
    ntuple(_ -> :subsurface, length(ClimaLand.auxiliary_vars(model)))

"""
    century_temperature_response(t_celsius)

CENTURY's hyperbolic temperature response, in CLM's `catanf` form. Used only
to fix the constant that rescales the Q10 form.
"""
@inline function century_temperature_response(t_celsius::FT) where {FT}
    return FT(11.75) +
           (FT(29.7) / FT(pi)) *
           atan(FT(pi) * FT(0.031) * (t_celsius - FT(15.4)))
end

"""
    temperature_normalization_factor(parameters)

The constant by which the Q10 temperature modifier is rescaled so that it
agrees with CENTURY's hyperbolic response at the reference temperature. For
the reference configuration this is about 0.82; omitting it would offset every
decomposition rate.
"""
@inline function temperature_normalization_factor(
    parameters::CLM5BGCSoilModelParameters{FT},
) where {FT}
    tref = parameters.normalization_reference_temperature
    return (
        century_temperature_response(tref) /
        century_temperature_response(FT(30))
    ) / parameters.q10^((tref - FT(25)) / FT(10))
end

"""
    temperature_modifier(parameters, soil_temperature)

Dimensionless multiplier on the base decomposition rate from soil temperature
(K). Above freezing this is `Q10^((T - (Tfrz + 25))/10)`; below freezing the
above-freezing part is evaluated at 0 °C and continued with `froz_q10`. The
result carries the constant CENTURY normalization.
"""
@inline function temperature_modifier(
    parameters::CLM5BGCSoilModelParameters{FT},
    soil_temperature,
) where {FT}
    freezing = parameters.freezing_temperature
    response = if soil_temperature >= freezing
        parameters.q10^((soil_temperature - (freezing + FT(25))) / FT(10))
    else
        parameters.q10^(FT(-25) / FT(10)) *
        parameters.frozen_q10^((soil_temperature - freezing) / FT(10))
    end
    return response * temperature_normalization_factor(parameters)
end

"""
    water_modifier(parameters, soil_matric_potential)

Dimensionless multiplier on the base decomposition rate from *soilpsi* (MPa,
liquid water only, clamped to [-15, 0]). Log-linear in matric potential
between `minpsi_hr` and `maxpsi_hr`, and zero at or below `minpsi_hr`.

The driving quantity is `soilpsi`, not the history field `SMP`: they differ in
variable, in units, and in whether frozen water counts.
"""
@inline function water_modifier(
    parameters::CLM5BGCSoilModelParameters{FT},
    soil_matric_potential,
) where {FT}
    minpsi = parameters.minimum_matric_potential
    maxpsi = parameters.maximum_matric_potential
    psi = min(soil_matric_potential, maxpsi)
    return psi > minpsi ? log(minpsi / psi) / log(minpsi / maxpsi) : zero(psi)
end

"""
    depth_modifier(parameters, z)

Dimensionless multiplier on the base decomposition rate from depth: pure
geometry, `exp(-depth / decomp_depth_efolding)`. `z` is the ClimaLand vertical
coordinate, negative downward, so this is `exp(z / efolding)`.
"""
@inline depth_modifier(parameters::CLM5BGCSoilModelParameters, z) =
    exp(z / parameters.decomp_depth_efolding)

"""
    anoxia_modifier(prescribed)

The oxygen rate modifier, read from drivers. Materially large rather than a
correction -- it reaches fourfold suppression in wet soils -- so it is passed
through unchanged, with unity as the documented coupled-run fallback.
"""
@inline anoxia_modifier(prescribed) = prescribed

"""
    rate_modifier(parameters, soil_temperature, soil_matric_potential, z, anoxia)

The product of the four rate modifiers, as CLM applies them to every base rate
constant in the cascade.
"""
@inline function rate_modifier(
    parameters::CLM5BGCSoilModelParameters,
    soil_temperature,
    soil_matric_potential,
    z,
    anoxia,
)
    return temperature_modifier(parameters, soil_temperature) *
           water_modifier(parameters, soil_matric_potential) *
           depth_modifier(parameters, z) *
           anoxia_modifier(anoxia)
end

function ClimaLand.make_update_aux(model::CLM5BGCSoilModel{FT}) where {FT}
    function update_aux!(p, Y, t)
        parameters = model.parameters
        drivers = model.drivers
        z = model.domain.fields.z
        cache = getproperty(p, ClimaLand.name(model))

        @. cache.soil_temperature = drivers.soil_temperature(z, t)
        @. cache.soil_matric_potential = drivers.soil_matric_potential(z, t)
        @. cache.anoxia_modifier = anoxia_modifier(drivers.anoxia(z, t))
        @. cache.immobilization_fraction = drivers.immobilization_fraction(z, t)

        @. cache.temperature_modifier =
            temperature_modifier(parameters, cache.soil_temperature)
        @. cache.water_modifier =
            water_modifier(parameters, cache.soil_matric_potential)
        @. cache.depth_modifier = depth_modifier(parameters, z)
        @. cache.rate_modifier =
            cache.temperature_modifier *
            cache.water_modifier *
            cache.depth_modifier *
            cache.anoxia_modifier
        return nothing
    end
    return update_aux!
end

"""
    make_compute_exp_tendency(model::CLM5BGCSoilModel)

The pool tendency. Both temporal modes dispatch here; until the cascade lands
the pools hold still, so every tendency is zero.
"""
function ClimaLand.make_compute_exp_tendency(
    model::CLM5BGCSoilModel{FT, PS, D, DR, LegacyDaily},
) where {FT, PS, D, DR}
    return pool_tendency_function(model)
end

function ClimaLand.make_compute_exp_tendency(
    model::CLM5BGCSoilModel{FT, PS, D, DR, ContinuousRate},
) where {FT, PS, D, DR}
    return pool_tendency_function(model)
end

function pool_tendency_function(model::CLM5BGCSoilModel{FT}) where {FT}
    name = ClimaLand.name(model)
    variables = ClimaLand.prognostic_vars(model)
    function compute_exp_tendency!(dY, Y, p, t)
        tendency = getproperty(dY, name)
        for variable in variables
            getproperty(tendency, variable) .= zero(FT)
        end
        return nothing
    end
    return compute_exp_tendency!
end

end
