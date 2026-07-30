module CLM5BGC

import StaticArrays
import ClimaCore

import ..Biogeochemistry
import ....ClimaLand
import ....ClimaLand: AbstractTemporalMode, ContinuousRate, LegacyDaily

export CLM5BGCSoilModel,
    CLM5BGCSoilModelParameters,
    CascadeTransition,
    PrescribedDrivers,
    N_POOLS,
    N_TRANSITIONS,
    POOL_NAMES,
    TRANSITION_NAMES,
    anoxia_modifier,
    base_rate_constants,
    cascade_fluxes,
    century_temperature_response,
    clm5bgc_column,
    decomposition_cascade,
    depth_modifier,
    layer_interfaces,
    make_legacy_step,
    pathway_respiration,
    pool_tendencies,
    precision_control!,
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

const I_LITTER_METABOLIC = 1
const I_LITTER_CELLULOSE = 2
const I_LITTER_LIGNIN = 3
const I_CWD = 4
const I_SOIL_ACTIVE = 5
const I_SOIL_SLOW = 6
const I_SOIL_PASSIVE = 7

"""
Number of transitions in the reference cascade. Like the pool identities,
CLM builds these at initialization rather than as literals.
"""
const N_TRANSITIONS = 10

"""
Transition identities in CLM's own order, using CLM's `cascade_step_name`
labels. Indexes the per-pathway heterotrophic respiration diagnostic.
"""
const TRANSITION_NAMES =
    (:L1S1, :L2S1, :L3S2, :S1S2, :S1S3, :S2S1, :S2S3, :S3S1, :CWDL2, :CWDL3)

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
    "Seconds per day"
    seconds_per_day::FT = FT(86400)
    "Days per year of the reference calendar (`NO_LEAP`)"
    days_per_year::FT = FT(365)
    "Turnover time (yr) of the metabolic litter pool (`tau_l1`)"
    turnover_time_litter_metabolic::FT = FT(1) / FT(18.5)
    "Turnover time (yr) of the cellulose and lignin litter pools (`tau_l2_l3`)"
    turnover_time_litter_cellulose_lignin::FT = FT(1) / FT(4.9)
    "Fragmentation time (yr) of coarse woody debris (`tau_cwd`)"
    turnover_time_cwd::FT = FT(1) / FT(0.3)
    "Turnover time (yr) of the active soil pool (`tau_s1`)"
    turnover_time_soil_active::FT = FT(1) / FT(7.3)
    "Turnover time (yr) of the slow soil pool (`tau_s2`)"
    turnover_time_soil_slow::FT = FT(1) / FT(0.2)
    "Turnover time (yr) of the passive soil pool (`tau_s3`)"
    turnover_time_soil_passive::FT = FT(1) / FT(0.0045)
    "Respired fraction of the metabolic-litter to active-soil transition"
    respired_fraction_l1s1::FT = FT(0.55)
    "Respired fraction of the cellulose-litter to active-soil transition"
    respired_fraction_l2s1::FT = FT(0.5)
    "Respired fraction of the lignin-litter to slow-soil transition"
    respired_fraction_l3s2::FT = FT(0.5)
    "Respired fraction of the slow-soil to active-soil transition"
    respired_fraction_s2s1::FT = FT(0.55)
    "Respired fraction of the slow-soil to passive-soil transition"
    respired_fraction_s2s3::FT = FT(0.55)
    "Respired fraction of the passive-soil to active-soil transition"
    respired_fraction_s3s1::FT = FT(0.55)
    "Respired fraction of coarse-woody-debris fragmentation (zero: fragmentation, not decomposition)"
    respired_fraction_cwd::FT = FT(0)
    "Fraction of fragmenting coarse woody debris entering cellulose litter (`cwd_fcel`)"
    cwd_cellulose_fraction::FT = FT(0.76)
    "Fraction of fragmenting coarse woody debris entering lignin litter (`cwd_flig`)"
    cwd_lignin_fraction::FT = FT(0.24)
    "C:N ratio of the active soil pool (`cn_s1_bgc`)"
    carbon_nitrogen_soil_active::FT = FT(8)
    "C:N ratio of the slow soil pool (`cn_s2_bgc`)"
    carbon_nitrogen_soil_slow::FT = FT(11)
    "C:N ratio of the passive soil pool (`cn_s3_bgc`)"
    carbon_nitrogen_soil_passive::FT = FT(11)
    "C:N ratio assumed for the floating-ratio litter and CWD pools (`initial_cn_ratio`)"
    carbon_nitrogen_litter::FT = FT(90)
    "Pool value (kg C m⁻³) below which precision control truncates to zero (`ccrit`, 1e-8 gC/m³)"
    critical_carbon::FT = FT(1e-11)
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
- `sand_fraction` is CLM's `cellsand` (percent sand by layer). It sets the
  respired fraction and the path split out of the active soil pool, so a
  driven comparison must supply the reference's own texture rather than the
  placeholder default.
- `active_layer_thickness` and `previous_year_maximum_active_layer_thickness`
  (m, positive) select where cryoturbation applies.
"""
Base.@kwdef struct PrescribedDrivers{T, P, O, F, S, TC, DC, TN, DN, A, MA}
    soil_temperature::T
    soil_matric_potential::P
    anoxia::O = unity_anoxia
    immobilization_fraction::F = unity_immobilization
    sand_fraction::S = default_sand_fraction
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
    default_sand_fraction(z, t)

Placeholder soil texture, 50% sand. Only the transitions out of the active
soil pool depend on it; a driven comparison must supply the reference's own
`cellsand` instead.
"""
@inline default_sand_fraction(z, t) = oftype(z, 50)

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

"""
    prognostic_vars(::CLM5BGCSoilModel)

The seven carbon pools, plus `c_truncation`: the running total of carbon
removed by precision control, which CLM also carries on its restart file
(`ctrunc_vr_col`) so that mass can be closed.
"""
ClimaLand.prognostic_vars(::CLM5BGCSoilModel) =
    (map(pool -> Symbol(:c_, pool), POOL_NAMES)..., :c_truncation)
ClimaLand.prognostic_types(::CLM5BGCSoilModel{FT}) where {FT} =
    ntuple(_ -> FT, N_POOLS + 1)
ClimaLand.prognostic_domain_names(::CLM5BGCSoilModel) =
    ntuple(_ -> :subsurface, N_POOLS + 1)

ClimaLand.auxiliary_vars(::CLM5BGCSoilModel) = (
    :soil_temperature,
    :soil_matric_potential,
    :temperature_modifier,
    :water_modifier,
    :depth_modifier,
    :anoxia_modifier,
    :rate_modifier,
    :immobilization_fraction,
    :sand_fraction,
    :cascade_fluxes,
    :heterotrophic_respiration,
)
ClimaLand.auxiliary_types(::CLM5BGCSoilModel{FT}) where {FT} = (
    ntuple(_ -> FT, 9)...,
    StaticArrays.SVector{N_POOLS + N_TRANSITIONS, FT},
    FT,
)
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

"""
    CascadeTransition{FT}

One transition of the decomposition cascade: a donor pool, a receiver pool, a
respired fraction, and the fraction of the carbon leaving the donor that takes
this path.

`immobilizing` records whether the transition consumes mineral nitrogen. CLM
throttles only the immobilizing transitions by the fraction of potential
immobilization, so the flag is what makes FPI apply where the reference
applies it.
"""
struct CascadeTransition{FT <: AbstractFloat}
    donor::Int
    receiver::Int
    respired_fraction::FT
    path_fraction::FT
    immobilizing::Bool
end

Base.broadcastable(transition::CascadeTransition) = tuple(transition)

"""
    carbon_nitrogen_ratio(parameters, pool)

C:N ratio of a pool. The three soil organic matter pools have fixed ratios;
the litter and coarse woody debris pools have floating ratios in CLM, and in
this carbon-only configuration they take CLM's `initial_cn_ratio`.
"""
@inline function carbon_nitrogen_ratio(
    parameters::CLM5BGCSoilModelParameters,
    pool::Int,
)
    return pool == I_SOIL_ACTIVE ? parameters.carbon_nitrogen_soil_active :
           pool == I_SOIL_SLOW ? parameters.carbon_nitrogen_soil_slow :
           pool == I_SOIL_PASSIVE ? parameters.carbon_nitrogen_soil_passive :
           parameters.carbon_nitrogen_litter
end

"""
    has_fixed_carbon_nitrogen_ratio(pool)

Whether a pool's C:N ratio is fixed rather than floating. CLM sets the
potential mineral N flux of a transition to zero when the receiver's ratio
floats, which is why the two coarse-woody-debris transitions are never
throttled.
"""
@inline has_fixed_carbon_nitrogen_ratio(pool::Int) = pool >= I_SOIL_ACTIVE

"""
    is_immobilizing(parameters, donor, receiver, respired_fraction)

Whether a transition's potential mineral nitrogen flux is positive, i.e. it
consumes mineral N. CLM's expression is
`p_loss * (1 - rf - cn_receiver/cn_donor) / cn_receiver`, so only the sign of
`1 - rf - cn_receiver/cn_donor` matters.

With the reference C:N ratios this makes exactly the three litter-to-soil
transitions immobilizing; the soil-to-soil transitions mineralize, and the
coarse-woody-debris transitions have a floating-ratio receiver and so carry no
mineral N flux at all.
"""
@inline function is_immobilizing(
    parameters::CLM5BGCSoilModelParameters,
    donor::Int,
    receiver::Int,
    respired_fraction,
)
    has_fixed_carbon_nitrogen_ratio(receiver) || return false
    ratio =
        carbon_nitrogen_ratio(parameters, receiver) /
        carbon_nitrogen_ratio(parameters, donor)
    return one(respired_fraction) - respired_fraction - ratio > 0
end

"""
    base_rate_constants(parameters)

Unmodified decomposition rate constants (s⁻¹), one per pool, from the CENTURY
turnover times. The cellulose and lignin litter pools share one turnover time,
and coarse woody debris uses the fragmentation time.
"""
@inline function base_rate_constants(
    parameters::CLM5BGCSoilModelParameters{FT},
) where {FT}
    seconds_per_year = parameters.seconds_per_day * parameters.days_per_year
    rate(turnover_time) = one(FT) / (seconds_per_year * turnover_time)
    litter_cellulose_lignin =
        rate(parameters.turnover_time_litter_cellulose_lignin)
    return StaticArrays.SVector{N_POOLS, FT}(
        rate(parameters.turnover_time_litter_metabolic),
        litter_cellulose_lignin,
        litter_cellulose_lignin,
        rate(parameters.turnover_time_cwd),
        rate(parameters.turnover_time_soil_active),
        rate(parameters.turnover_time_soil_slow),
        rate(parameters.turnover_time_soil_passive),
    )
end

"""
    decomposition_cascade(parameters, sand_fraction)

Build the ten transitions of the reference CENTURY-style cascade. CLM
assembles these at initialization rather than carrying them as literals, so
they are assembled here from named quantities too.

Two transitions depend on soil texture: the respired fraction and the path
split out of the active soil pool both follow from `cellsand`, which is why
`sand_fraction` is an argument rather than a parameter.
"""
@inline function decomposition_cascade(
    parameters::CLM5BGCSoilModelParameters{FT},
    sand_fraction,
) where {FT}
    texture = FT(0.85) - FT(0.68) * FT(0.01) * (FT(100) - FT(1) * sand_fraction)
    active_to_passive_fraction = FT(0.004) / (one(texture) - texture)
    active_to_slow_fraction = one(texture) - active_to_passive_fraction
    # CENTURY's fixed splits out of the slow pool, in CLM's written form.
    slow_to_active_fraction = FT(0.42) / FT(0.45)
    slow_to_passive_fraction = FT(0.03) / FT(0.45)
    unity = one(texture)

    step(donor, receiver, respired_fraction, path_fraction) = CascadeTransition(
        donor,
        receiver,
        respired_fraction,
        path_fraction,
        is_immobilizing(parameters, donor, receiver, respired_fraction),
    )

    return (
        step(
            I_LITTER_METABOLIC,
            I_SOIL_ACTIVE,
            unity * parameters.respired_fraction_l1s1,
            unity,
        ),
        step(
            I_LITTER_CELLULOSE,
            I_SOIL_ACTIVE,
            unity * parameters.respired_fraction_l2s1,
            unity,
        ),
        step(
            I_LITTER_LIGNIN,
            I_SOIL_SLOW,
            unity * parameters.respired_fraction_l3s2,
            unity,
        ),
        step(I_SOIL_ACTIVE, I_SOIL_SLOW, texture, active_to_slow_fraction),
        step(
            I_SOIL_ACTIVE,
            I_SOIL_PASSIVE,
            texture,
            active_to_passive_fraction,
        ),
        step(
            I_SOIL_SLOW,
            I_SOIL_ACTIVE,
            unity * parameters.respired_fraction_s2s1,
            slow_to_active_fraction,
        ),
        step(
            I_SOIL_SLOW,
            I_SOIL_PASSIVE,
            unity * parameters.respired_fraction_s2s3,
            slow_to_passive_fraction,
        ),
        step(
            I_SOIL_PASSIVE,
            I_SOIL_ACTIVE,
            unity * parameters.respired_fraction_s3s1,
            unity,
        ),
        step(
            I_CWD,
            I_LITTER_CELLULOSE,
            unity * parameters.respired_fraction_cwd,
            unity * parameters.cwd_cellulose_fraction,
        ),
        step(
            I_CWD,
            I_LITTER_LIGNIN,
            unity * parameters.respired_fraction_cwd,
            unity * parameters.cwd_lignin_fraction,
        ),
    )
end

"""
    cascade_fluxes(parameters, sand_fraction, pools..., rate_modifier, immobilization_fraction)

Evaluate the cascade at one layer and return an `SVector{17}`: the seven pool
tendencies (kg C m⁻³ s⁻¹) followed by the ten per-pathway heterotrophic
respiration rates.

Each transition moves `C_donor * k_donor * pathfrac` out of its donor pool,
respires `rf` of it and transfers the rest to the receiver. Immobilizing
transitions are throttled by the prescribed fraction of potential
immobilization; mineralizing ones are not, exactly as the reference does.

Carbon is conserved by construction: the pool tendencies sum to minus the
total respiration.
"""
@inline function cascade_fluxes(
    parameters::CLM5BGCSoilModelParameters{FT},
    sand_fraction,
    c_litter_metabolic,
    c_litter_cellulose,
    c_litter_lignin,
    c_cwd,
    c_soil_active,
    c_soil_slow,
    c_soil_passive,
    rate_modifier,
    immobilization_fraction,
) where {FT}
    pools = StaticArrays.SVector(
        c_litter_metabolic,
        c_litter_cellulose,
        c_litter_lignin,
        c_cwd,
        c_soil_active,
        c_soil_slow,
        c_soil_passive,
    )
    zero_flux = zero(eltype(pools))
    cascade = decomposition_cascade(parameters, sand_fraction)
    decomp_k = base_rate_constants(parameters) .* rate_modifier

    losses = ntuple(Val(N_TRANSITIONS)) do index
        transition = cascade[index]
        donor_carbon = pools[transition.donor]
        donor_rate = decomp_k[transition.donor]
        potential =
            (donor_carbon > zero_flux && donor_rate > zero_flux) ?
            donor_carbon * donor_rate * transition.path_fraction : zero_flux
        transition.immobilizing ? potential * immobilization_fraction :
        potential
    end
    respiration = ntuple(Val(N_TRANSITIONS)) do index
        cascade[index].respired_fraction * losses[index]
    end

    tendencies = ntuple(Val(N_POOLS)) do pool
        sum(ntuple(Val(N_TRANSITIONS)) do index
            transition = cascade[index]
            contribution = zero_flux
            if transition.donor == pool
                contribution -= losses[index]
            end
            if transition.receiver == pool
                contribution += losses[index] - respiration[index]
            end
            contribution
        end)
    end

    return StaticArrays.SVector{N_POOLS + N_TRANSITIONS}(
        tendencies...,
        respiration...,
    )
end

"""
    pool_tendencies(fluxes)

The seven pool tendencies packed into `fluxes` by [`cascade_fluxes`](@ref).
"""
@inline pool_tendencies(fluxes) =
    StaticArrays.SVector{N_POOLS}(ntuple(index -> fluxes[index], Val(N_POOLS)))

"""
    pathway_respiration(fluxes)

The ten per-pathway heterotrophic respiration rates packed into `fluxes` by
[`cascade_fluxes`](@ref), ordered as [`TRANSITION_NAMES`](@ref).
"""
@inline pathway_respiration(fluxes) = StaticArrays.SVector{N_TRANSITIONS}(
    ntuple(index -> fluxes[index + N_POOLS], Val(N_TRANSITIONS)),
)

"""
    total_respiration(fluxes)

Total heterotrophic respiration (kg C m⁻³ s⁻¹) at one layer.
"""
@inline total_respiration(fluxes) = sum(pathway_respiration(fluxes))

function ClimaLand.make_update_aux(model::CLM5BGCSoilModel{FT}) where {FT}
    function update_aux!(p, Y, t)
        parameters = model.parameters
        drivers = model.drivers
        z = model.domain.fields.z
        cache = getproperty(p, ClimaLand.name(model))
        state = getproperty(Y, ClimaLand.name(model))

        @. cache.soil_temperature = drivers.soil_temperature(z, t)
        @. cache.soil_matric_potential = drivers.soil_matric_potential(z, t)
        @. cache.anoxia_modifier = anoxia_modifier(drivers.anoxia(z, t))
        @. cache.immobilization_fraction = drivers.immobilization_fraction(z, t)
        @. cache.sand_fraction = drivers.sand_fraction(z, t)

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

        @. cache.cascade_fluxes = cascade_fluxes(
            parameters,
            cache.sand_fraction,
            state.c_litter_metabolic,
            state.c_litter_cellulose,
            state.c_litter_lignin,
            state.c_cwd,
            state.c_soil_active,
            state.c_soil_slow,
            state.c_soil_passive,
            cache.rate_modifier,
            cache.immobilization_fraction,
        )
        @. cache.heterotrophic_respiration =
            total_respiration(cache.cascade_fluxes)
        return nothing
    end
    return update_aux!
end

"""
    make_compute_exp_tendency(model::CLM5BGCSoilModel)

The pool tendency from the decomposition cascade. Both temporal modes share
one tendency expression -- CLM computes every potential loss from the pool
values at the start of its step, so the replicating mode's ordered map and the
continuous mode's rate are the same function of state. The modes differ in how
that rate is integrated, and in that only the replicating mode applies
precision control.
"""
function ClimaLand.make_compute_exp_tendency(model::CLM5BGCSoilModel)
    name = ClimaLand.name(model)
    function compute_exp_tendency!(dY, Y, p, t)
        fluxes = getproperty(p, name).cascade_fluxes
        tendency = getproperty(dY, name)
        @. tendency.c_litter_metabolic = getindex(fluxes, I_LITTER_METABOLIC)
        @. tendency.c_litter_cellulose = getindex(fluxes, I_LITTER_CELLULOSE)
        @. tendency.c_litter_lignin = getindex(fluxes, I_LITTER_LIGNIN)
        @. tendency.c_cwd = getindex(fluxes, I_CWD)
        @. tendency.c_soil_active = getindex(fluxes, I_SOIL_ACTIVE)
        @. tendency.c_soil_slow = getindex(fluxes, I_SOIL_SLOW)
        @. tendency.c_soil_passive = getindex(fluxes, I_SOIL_PASSIVE)
        tendency.c_truncation .= zero(eltype(tendency.c_truncation))
        return nothing
    end
    return compute_exp_tendency!
end

"""
    precision_control!(Y, model)

Zero any pool value whose magnitude is below `critical_carbon` and accumulate
what was removed in `c_truncation`, matching CLM's
`SoilBiogeochemPrecisionControl`.

This is a state modification rather than a rate, so it belongs to the
replicating mode's discrete sequence and has no place in a continuous ODE.
Omitting it lets trajectories drift apart at the small end for reasons that
have nothing to do with the cascade, which is why the truncated carbon is
tracked rather than discarded.
"""
function precision_control!(Y, model::CLM5BGCSoilModel{FT}) where {FT}
    state = getproperty(Y, ClimaLand.name(model))
    critical = model.parameters.critical_carbon
    for pool in POOL_NAMES
        field = getproperty(state, Symbol(:c_, pool))
        @. state.c_truncation += ifelse(abs(field) < critical, field, zero(FT))
        @. field = ifelse(abs(field) < critical, zero(FT), field)
    end
    return nothing
end

"""
    make_legacy_step(model)

Return `step!(Y, p, t, dt)` performing CLM's discrete sequence for one
timestep: update the rate modifiers and the cascade from the pool values at
the start of the step, apply the cascade increment to pool state, then apply
precision control.

This is the replicating mode's operator ordering made explicit, and it is the
seam that vertical transport and the two external-input paths extend. The
continuous mode has no such sequence: it hands the same tendency to
ClimaLand's timestepper.
"""
function make_legacy_step(
    model::CLM5BGCSoilModel{FT, PS, D, DR, LegacyDaily},
) where {FT, PS, D, DR}
    update_aux! = ClimaLand.make_update_aux(model)
    name = ClimaLand.name(model)
    function legacy_step!(Y, p, t, dt)
        update_aux!(p, Y, t)
        cache = getproperty(p, name)
        state = getproperty(Y, name)
        # CLM assembles `decomp_cpools_sourcesink` from the cascade over the
        # timestep and adds it to pool state; only transport is implicit.
        for (index, pool) in enumerate(POOL_NAMES)
            field = getproperty(state, Symbol(:c_, pool))
            @. field += dt * getindex(cache.cascade_fluxes, index)
        end
        precision_control!(Y, model)
        return nothing
    end
    return legacy_step!
end

function make_legacy_step(model::CLM5BGCSoilModel)
    return error(
        "make_legacy_step is the replicating mode's operator sequence; ContinuousRate hands the tendency to the timestepper instead.",
    )
end

end
