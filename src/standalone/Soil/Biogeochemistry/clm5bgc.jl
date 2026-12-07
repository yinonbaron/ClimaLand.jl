module CLM5BGC

import LinearAlgebra
import StaticArrays
import ClimaCore
import ClimaCore.MatrixFields
import ClimaCore.MatrixFields: ⋅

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
    interface_coefficients,
    interface_diffusivity,
    layer_diffusivity,
    layer_geometry,
    layer_interfaces,
    make_legacy_step,
    make_transport_step,
    pathway_respiration,
    pool_tendencies,
    precision_control!,
    remap_initial_below_bedrock!,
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
const CASCADE_DONOR_POOLS = (
    I_LITTER_METABOLIC,
    I_LITTER_CELLULOSE,
    I_LITTER_LIGNIN,
    I_SOIL_ACTIVE,
    I_SOIL_ACTIVE,
    I_SOIL_SLOW,
    I_SOIL_SLOW,
    I_SOIL_PASSIVE,
    I_CWD,
    I_CWD,
)
const CASCADE_RECEIVER_POOLS = (
    I_SOIL_ACTIVE,
    I_SOIL_ACTIVE,
    I_SOIL_SLOW,
    I_SOIL_SLOW,
    I_SOIL_PASSIVE,
    I_SOIL_ACTIVE,
    I_SOIL_PASSIVE,
    I_SOIL_ACTIVE,
    I_LITTER_CELLULOSE,
    I_LITTER_LIGNIN,
)

"""
    CLM5BGCSoilModelParameters{FT}

Parameters of the CLM5BGC decomposition rate modifiers. Defaults are the
reference configuration's values: `q10_mr`, `froz_q10`, `minpsi_hr` and
`maxpsi_hr` from CLM5's parameter file, and `decomp_depth_efolding` from the
`clm5_0` namelist defaults.

The turnover defaults preserve the values obtained when CLM5BGC evaluates its
default-real `1./rate` source expressions and promotes them to `r8`; its
parameter-file alternatives are inactive in the reference branch.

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
    turnover_time_litter_metabolic::FT = FT(0.0540540553629398)
    "Turnover time (yr) of the cellulose and lignin litter pools (`tau_l2_l3`)"
    turnover_time_litter_cellulose_lignin::FT = FT(0.204081624746323)
    "Fragmentation time (yr) of coarse woody debris (`tau_cwd`)"
    turnover_time_cwd::FT = FT(3.33333325386047)
    "Turnover time (yr) of the active soil pool (`tau_s1`)"
    turnover_time_soil_active::FT = FT(0.136986300349236)
    "Turnover time (yr) of the slow soil pool (`tau_s2`)"
    turnover_time_soil_slow::FT = FT(5.0)
    "Turnover time (yr) of the passive soil pool (`tau_s3`)"
    turnover_time_soil_passive::FT = FT(222.222229003906)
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
    "Bioturbation diffusivity (m² s⁻¹), 1 cm² yr⁻¹ (`som_diffus`)"
    bioturbation_diffusivity::FT = FT(1e-4) / (FT(86400) * FT(365))
    "Cryoturbation diffusivity (m² s⁻¹), 5 cm² yr⁻¹ (`cryoturb_diffusion_k`)"
    cryoturbation_diffusivity::FT = FT(5e-4) / (FT(86400) * FT(365))
    "Active layer thickness (m) above which cryoturbation is replaced by bioturbation (`max_altdepth_cryoturbation`)"
    maximum_cryoturbation_active_layer::FT = FT(2)
    "Depth (m) at which the cryoturbation profile reaches zero (`max_depth_cryoturb`)"
    maximum_cryoturbation_depth::FT = FT(3)
    "Advective flux (m s⁻¹). Zero in the reference configuration (`som_adv_flux`), so transport is pure diffusion"
    advective_flux::FT = FT(0)
    "Floor applied to diffusivity so the harmonic mean never divides by zero (CLM's `epsilon`)"
    diffusivity_floor::FT = FT(1e-30)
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
- `soil_organic_matter_diffusivity` optionally prescribes CLM's per-layer
  `SOM_DIFFUS_COEF` (m² s⁻¹). Reference tapes carry this derived coefficient but
  not the active-layer history needed to reconstruct it. When it is absent,
  diffusivity is derived from the two active-layer drivers below.
- `active_layer_thickness` and `previous_year_maximum_active_layer_thickness`
  (m, positive) select where cryoturbation applies.
"""
Base.@kwdef struct PrescribedDrivers{T, P, O, F, S, TC, DC, TN, DN, D, A, MA}
    soil_temperature::T
    soil_matric_potential::P
    anoxia::O = unity_anoxia
    immobilization_fraction::F = unity_immobilization
    sand_fraction::S = default_sand_fraction
    transported_carbon_input::TC = no_pool_input
    direct_carbon_input::DC = no_pool_input
    transported_nitrogen_input::TN = no_pool_input
    direct_nitrogen_input::DN = no_pool_input
    soil_organic_matter_diffusivity::D = nothing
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
    LayerGeometry{FT}

CLM's vertical geometry for the decomposition column, held in CLM's own
top-down order and CLM's own quantities: `dzsoi_decomp`, `zsoi`, `zisoi`, and
the node spacings `dz_node`. Depths are positive downward, unlike ClimaLand's
`z`.

`bedrock_layer` is CLM's `col%nbedrock`: transport is confined to layers at or
above it. It defaults to the whole column, i.e. no bedrock within the
decomposition axis.
"""
struct LayerGeometry{FT <: AbstractFloat}
    "Layer thicknesses (m), surface downward (`dzsoi_decomp`)"
    thickness::Vector{FT}
    "Node depths (m, positive down), with one ghost node below the column (`zsoi`)"
    node_depth::Vector{FT}
    "Interface depths (m, positive down) starting at the surface (`zisoi`, index 1 is `zisoi(0)`)"
    interface_depth::Vector{FT}
    "Distances between successive nodes (m), `dz_node(1) = zsoi(1)`"
    node_spacing::Vector{FT}
    "Deepest layer that transports (`col%nbedrock`)"
    bedrock_layer::Int
end

"""
    layer_geometry(thicknesses; bedrock_layer)

Build [`LayerGeometry`](@ref) from CLM's layer thicknesses, forming the
interfaces and nodes exactly as CLM does: `zisoi(j) = sum(dzsoi(1:j))` and
`zsoi(j) = (zisoi(j-1) + zisoi(j)) / 2`.

One ghost node and one ghost interface are appended below the column. They
enter only the coefficients of the bottom ghost row, which carries zero flux,
so their values do not affect the solution.
"""
function layer_geometry(
    thicknesses::AbstractVector{FT};
    bedrock_layer::Int = length(thicknesses),
) where {FT}
    n = length(thicknesses)
    1 <= bedrock_layer <= n ||
        error("bedrock_layer must lie between 1 and the number of layers.")
    interface_depth = Vector{FT}(undef, n + 2)
    interface_depth[1] = zero(FT)
    for j in 1:n
        interface_depth[j + 1] = interface_depth[j] + thicknesses[j]
    end
    interface_depth[n + 2] = interface_depth[n + 1] + thicknesses[n]
    node_depth = Vector{FT}(undef, n + 1)
    for j in 1:(n + 1)
        node_depth[j] = (interface_depth[j] + interface_depth[j + 1]) / 2
    end
    node_spacing = Vector{FT}(undef, n + 1)
    node_spacing[1] = node_depth[1]
    for j in 2:(n + 1)
        node_spacing[j] = node_depth[j] - node_depth[j - 1]
    end
    return LayerGeometry{FT}(
        collect(FT, thicknesses),
        node_depth,
        interface_depth,
        node_spacing,
        bedrock_layer,
    )
end

Base.length(geometry::LayerGeometry) = length(geometry.thickness)

"Interface depth `zisoi(j)`, `j` counted from 0 at the surface."
@inline zisoi(geometry::LayerGeometry, j::Int) = geometry.interface_depth[j + 1]

"""
    CLM5BGCSoilModel{FT}(; parameters, drivers, domain, temporal_mode, geometry)

CLM5's vertically resolved, CENTURY-style soil biogeochemistry. Unlike the
bulk `CASASoilModel`, `MIMICSSoilModel` and `CORPSESoilModel`, its pools are
subsurface variables on CLM's own layer geometry, which makes it structurally
a sibling of `SoilCO2Model`.

`temporal_mode = LegacyDaily()` replicates CLM's discrete sequence at its own
step size and operator order; `ContinuousRate()` hands the same
discretization to ClimaLand's timestepper.

Pass an explicit `geometry` when its layer thicknesses are authoritative input
data. The constructor requires its cumulative interfaces to match the domain
faces exactly and retains the supplied thickness representation.
"""
struct CLM5BGCSoilModel{FT, PS, D, DR, TM} <:
       Biogeochemistry.AbstractSoilBiogeochemistryModel{FT}
    "Rate-modifier and cascade parameters"
    parameters::PS
    "The soil domain, on CLM's layer geometry"
    domain::D
    "CLM's vertical geometry, in CLM's own top-down order"
    geometry::LayerGeometry{FT}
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
    geometry::Union{LayerGeometry{FT}, Nothing} = nothing,
    bedrock_layer::Union{Int, Nothing} = nothing,
) where {FT}
    haskey(domain.space, :subsurface) || error(
        "CLM5BGC pools are subsurface variables; the domain must have a subsurface space.",
    )
    thicknesses = domain_layer_thicknesses(domain)
    model_geometry = if isnothing(geometry)
        layer_geometry(
            thicknesses;
            bedrock_layer = isnothing(bedrock_layer) ? length(thicknesses) :
                            bedrock_layer,
        )
    else
        domain_layer_interfaces(domain) == layer_interfaces(geometry.thickness) || error(
            "geometry interfaces must match the domain faces exactly.",
        )
        if !isnothing(bedrock_layer) && bedrock_layer != geometry.bedrock_layer
            error("bedrock_layer must match the explicit geometry.")
        end
        geometry
    end
    args = (parameters, domain, model_geometry, drivers, temporal_mode)
    return CLM5BGCSoilModel{
        FT,
        typeof(parameters),
        typeof(domain),
        typeof(drivers),
        typeof(temporal_mode),
    }(
        args...,
    )
end

function domain_layer_interfaces(domain)
    face_z = Array(
        parent(
            ClimaCore.Fields.coordinate_field(domain.space.subsurface_face).z,
        ),
    )
    return vec(view(reshape(face_z, size(face_z, 1), :), :, 1))
end

"""
    domain_layer_thicknesses(domain)

Read the layer thicknesses back off a domain's face coordinates, in CLM's
surface-downward order. ClimaLand orders subsurface fields bottom-up.
"""
function domain_layer_thicknesses(domain)
    return reverse(diff(domain_layer_interfaces(domain)))
end

"""
    column_matrix(field)

View a subsurface or face `Field`'s data as a `(levels, columns)` matrix,
bottom-up in the level index. The hand-rolled transport solve works on this
view.
"""
@inline function column_matrix(field)
    data = parent(field)
    return reshape(data, size(data, 1), :)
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
    :transported_carbon_input,
    :direct_carbon_input,
    :legacy_transport_source,
    :transport_source,
    :face_diffusivity,
)
ClimaLand.auxiliary_types(::CLM5BGCSoilModel{FT}) where {FT} = (
    ntuple(_ -> FT, 9)...,
    StaticArrays.SVector{N_POOLS + 2 * N_TRANSITIONS, FT},
    FT,
    StaticArrays.SVector{N_POOLS, FT},
    StaticArrays.SVector{N_POOLS, FT},
    StaticArrays.SVector{N_POOLS, FT},
    FT,
    FT,
)
ClimaLand.auxiliary_domain_names(model::CLM5BGCSoilModel) =
    (ntuple(_ -> :subsurface, 15)..., :subsurface_face)

"""
    remap_initial_below_bedrock!(Y, model)

Conservatively move initial pool mass below `model.geometry.bedrock_layer`
into the deepest active layer and zero the excluded layers. This is an
initialization action: litter routing and transport prevent excluded layers
from being populated later, so it must not be repeated during cache updates.
"""
function remap_initial_below_bedrock!(Y, model::CLM5BGCSoilModel{FT}) where {FT}
    geometry = model.geometry
    bedrock = geometry.bedrock_layer
    n = length(geometry)
    bedrock == n && return nothing

    state = getproperty(Y, ClimaLand.name(model))
    for pool in POOL_NAMES
        data = column_matrix(getproperty(state, Symbol(:c_, pool)))
        for column in axes(data, 2)
            target = n + 1 - bedrock
            for layer in (bedrock + 1):n
                source = n + 1 - layer
                data[target, column] +=
                    data[source, column] * geometry.thickness[layer] /
                    geometry.thickness[bedrock]
                data[source, column] = zero(FT)
            end
        end
    end
    return nothing
end

function ClimaLand.make_set_initial_cache(model::CLM5BGCSoilModel)
    update_aux! = ClimaLand.make_update_aux(model)
    function set_initial_cache!(p, Y, t)
        remap_initial_below_bedrock!(Y, model)
        update_aux!(p, Y, t)
        return nothing
    end
    return set_initial_cache!
end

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
function decomposition_cascade(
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
@inline function cascade_flux_bundle(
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
    transfers = ntuple(Val(N_TRANSITIONS)) do index
        (one(FT) - cascade[index].respired_fraction) * losses[index]
    end

    tendencies = ntuple(Val(N_POOLS)) do pool
        sum(ntuple(Val(N_TRANSITIONS)) do index
            transition = cascade[index]
            contribution = zero_flux
            if transition.donor == pool
                contribution -= respiration[index] + transfers[index]
            end
            if transition.receiver == pool
                contribution += transfers[index]
            end
            contribution
        end)
    end

    return StaticArrays.SVector{N_POOLS + 2 * N_TRANSITIONS}(
        tendencies...,
        respiration...,
        transfers...,
    )
end

@inline function cascade_fluxes(args...)
    bundle = cascade_flux_bundle(args...)
    return StaticArrays.SVector{N_POOLS + N_TRANSITIONS}(
        ntuple(index -> bundle[index], Val(N_POOLS + N_TRANSITIONS)),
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

@inline pathway_transfers(fluxes) = StaticArrays.SVector{N_TRANSITIONS}(
    ntuple(
        index -> fluxes[index + N_POOLS + N_TRANSITIONS],
        Val(N_TRANSITIONS),
    ),
)

@inline function legacy_source_increment(transported, fluxes, dt)
    source = transported * dt
    respiration = pathway_respiration(fluxes)
    transfers = pathway_transfers(fluxes)
    for index in 1:N_TRANSITIONS
        donor = CASCADE_DONOR_POOLS[index]
        source = StaticArrays.setindex(
            source,
            source[donor] - (respiration[index] + transfers[index]) * dt,
            donor,
        )
    end
    for index in 1:N_TRANSITIONS
        receiver = CASCADE_RECEIVER_POOLS[index]
        source = StaticArrays.setindex(
            source,
            source[receiver] + transfers[index] * dt,
            receiver,
        )
    end
    return source
end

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

        @. cache.cascade_fluxes = cascade_flux_bundle(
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

        # The two input paths are read separately and never summed: which one
        # an input arrives on decides whether it is transported this timestep.
        @. cache.transported_carbon_input =
            drivers.transported_carbon_input(z, t)
        @. cache.direct_carbon_input = drivers.direct_carbon_input(z, t)

        update_interface_diffusivity!(p, model, t)
        return nothing
    end
    return update_aux!
end

"""
    make_compute_exp_tendency(model::CLM5BGCSoilModel)

The explicit pool tendency: the decomposition cascade plus the external
inputs.

Both temporal modes share one cascade expression -- CLM computes every
potential loss from the pool values at the start of its step, so the
replicating mode's ordered map and the continuous mode's rate are the same
function of state. The modes differ in how that rate is integrated, and in
that only the replicating mode applies precision control.

**The two input paths are treated differently by the two modes, deliberately.**
The replicating mode routes transported inputs into the right-hand side of the
transport solve and applies direct inputs to pool state afterwards, matching
the two points at which the reference applies them. The continuous mode has no
operator-split sequence to place them within, so both paths enter here as
source *rates* and are transported by whatever the timestepper does next. The
distinction is a property of the reference's discrete sequence rather than of
the physics, so it has no continuous analogue; collapsing it here is a choice
rather than an oversight, and it is why the replicating mode is the one that
carries parity claims.
"""
function ClimaLand.make_compute_exp_tendency(model::CLM5BGCSoilModel)
    name = ClimaLand.name(model)
    function compute_exp_tendency!(dY, Y, p, t)
        cache = getproperty(p, name)
        fluxes = cache.cascade_fluxes
        transported = cache.transported_carbon_input
        direct = cache.direct_carbon_input
        tendency = getproperty(dY, name)
        for (index, pool) in enumerate(POOL_NAMES)
            rate = getproperty(tendency, Symbol(:c_, pool))
            @. rate =
                getindex(fluxes, index) +
                getindex(transported, index) +
                getindex(direct, index)
        end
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
    layer_diffusivity(parameters, geometry, active_layer, previous_active_layer)

Per-layer diffusivity (m² s⁻¹) in CLM's top-down order, length `nlayers + 1`
because the coefficient assembly reaches one ghost layer below the column.

Three regimes, as in the reference:
- a thawing column whose active layer is shallower than
  `max_altdepth_cryoturbation` mixes by **cryoturbation**: constant through the
  active layer, then linearly to zero at `max_depth_cryoturb`;
- any other thawing column mixes by **bioturbation** at a constant rate;
- a column that never thaws does not mix at all.

The active layer used is the larger of this year's and the previous year's
maximum thaw depth, so a column that thawed deeply last year keeps mixing.
Layers below bedrock do not mix.

Every value is floored at `diffusivity_floor`, which is what keeps the
harmonic mean well defined everywhere rather than falling back to an
arithmetic mean.
"""
function layer_diffusivity(
    parameters::CLM5BGCSoilModelParameters{FT},
    geometry::LayerGeometry{FT},
    active_layer,
    previous_active_layer,
) where {FT}
    n = length(geometry)
    diffusivity = Vector{FT}(undef, n + 1)
    return layer_diffusivity!(
        diffusivity,
        parameters,
        geometry,
        active_layer,
        previous_active_layer,
    )
end

function layer_diffusivity!(
    diffusivity,
    parameters::CLM5BGCSoilModelParameters{FT},
    geometry::LayerGeometry{FT},
    active_layer,
    previous_active_layer,
) where {FT}
    n = length(geometry)
    length(diffusivity) == n + 1 ||
        error("layer diffusivity workspace has the wrong length.")
    bedrock = geometry.bedrock_layer
    thaw = max(FT(active_layer), FT(previous_active_layer))
    floor_value = parameters.diffusivity_floor
    cryoturbating =
        thaw > zero(FT) && thaw <= parameters.maximum_cryoturbation_active_layer
    zero_depth = min(
        parameters.maximum_cryoturbation_depth,
        zisoi(geometry, bedrock + 1),
    )
    for j in 1:(n + 1)
        value = if thaw <= zero(FT) || j > bedrock + 1
            zero(FT)
        elseif !cryoturbating
            parameters.bioturbation_diffusivity
        elseif zisoi(geometry, j) < thaw
            parameters.cryoturbation_diffusivity
        else
            max(
                parameters.cryoturbation_diffusivity * (
                    one(FT) - (zisoi(geometry, j) - thaw) / (zero_depth - thaw)
                ),
                zero(FT),
            )
        end
        diffusivity[j] = abs(value) < floor_value ? floor_value : value
    end
    return diffusivity
end

"""
    driven_layer_diffusivity(model, t)

Return the per-layer diffusivity used by both temporal modes. A prescribed
`SOM_DIFFUS_COEF` takes precedence over the active-layer parameterization and
is sampled at CLM's layer nodes, including its one ghost node.
"""
function driven_layer_diffusivity(model::CLM5BGCSoilModel{FT}, t) where {FT}
    parameters = model.parameters
    geometry = model.geometry
    prescribed = model.drivers.soil_organic_matter_diffusivity
    if isnothing(prescribed)
        return layer_diffusivity(
            parameters,
            geometry,
            model.drivers.active_layer_thickness(t),
            model.drivers.previous_year_maximum_active_layer_thickness(t),
        )
    end

    floor_value = parameters.diffusivity_floor
    return map(geometry.node_depth) do depth
        value = FT(prescribed(-depth, t))
        abs(value) < floor_value ? floor_value : value
    end
end

"""
    interface_coefficients(parameters, geometry, diffusivity)

Assemble the two interface coefficients of each row of CLM's tridiagonal
system: `d_m1_zm1` for the interface above a layer and `d_p1_zp1` for the one
below, both already divided by the node spacing they act across.

Interface diffusivity is a **distance-weighted harmonic mean**, not an
arithmetic one: the weight on each neighbour's reciprocal diffusivity is the
fraction of the internode distance lying inside that layer. An arithmetic mean
would let a highly diffusive layer dominate an interface it only touches.

The reference has a quirk at the bottom: from `nbedrock + 1` downward it sets
the coefficient below a layer equal to the one above it, rather than computing
it. That is an override of interior row coefficients rather than a boundary
condition, so it is reproduced here explicitly.
"""
function interface_coefficients(
    parameters::CLM5BGCSoilModelParameters{FT},
    geometry::LayerGeometry{FT},
    diffusivity::AbstractVector{FT},
) where {FT}
    n = length(geometry)
    spacing = geometry.node_spacing
    nodes = geometry.node_depth
    above = zeros(FT, n + 1)
    below = zeros(FT, n + 1)
    harmonic(weight, near, far) =
        (near > zero(FT) && far > zero(FT)) ?
        one(FT) / ((one(FT) - weight) / near + weight / far) : zero(FT)
    for j in 1:(n + 1)
        if j == 1
            above[j] = zero(FT)
            weight = (nodes[j + 1] - zisoi(geometry, j)) / spacing[j + 1]
            below[j] =
                harmonic(weight, diffusivity[j], diffusivity[j + 1]) /
                spacing[j + 1]
        elseif j >= geometry.bedrock_layer + 1
            weight = (zisoi(geometry, j - 1) - nodes[j - 1]) / spacing[j]
            above[j] =
                harmonic(weight, diffusivity[j], diffusivity[j - 1]) /
                spacing[j]
            below[j] = above[j]
        else
            weight_above = (zisoi(geometry, j - 1) - nodes[j - 1]) / spacing[j]
            above[j] =
                harmonic(weight_above, diffusivity[j], diffusivity[j - 1]) /
                spacing[j]
            weight_below = (nodes[j + 1] - zisoi(geometry, j)) / spacing[j + 1]
            below[j] =
                harmonic(weight_below, diffusivity[j], diffusivity[j + 1]) /
                spacing[j + 1]
        end
    end
    return above, below
end

"""
    interface_diffusivity(parameters, geometry, diffusivity)

The face-valued diffusivity (m² s⁻¹) of the shared discretization, in
ClimaLand's bottom-up face order. Index 1 is the bottom face and index
`nlayers + 1` the top; both are boundary faces and carry no flux, so they are
zero.

This is the same distance-weighted harmonic mean that
[`interface_coefficients`](@ref) uses, before division by the node spacing. It
is what the continuous mode's `DivergenceF2C(D ⋅ GradientC2F(C))` consumes, so
the two temporal modes transport on one discretization.
"""
function interface_diffusivity(
    parameters::CLM5BGCSoilModelParameters{FT},
    geometry::LayerGeometry{FT},
    diffusivity::AbstractVector{FT},
) where {FT}
    n = length(geometry)
    faces = zeros(FT, n + 1)
    return interface_diffusivity!(faces, parameters, geometry, diffusivity)
end

function interface_diffusivity!(
    faces,
    parameters::CLM5BGCSoilModelParameters{FT},
    geometry::LayerGeometry{FT},
    diffusivity::AbstractVector{FT},
) where {FT}
    n = length(geometry)
    length(faces) == n + 1 ||
        error("interface diffusivity workspace has the wrong length.")
    fill!(faces, zero(eltype(faces)))
    harmonic(weight, near, far) =
        (near > zero(FT) && far > zero(FT)) ?
        one(FT) / ((one(FT) - weight) / near + weight / far) : zero(FT)
    for j in 2:n
        weight =
            (zisoi(geometry, j - 1) - geometry.node_depth[j - 1]) /
            geometry.node_spacing[j]
        faces[n + 2 - j] = harmonic(weight, diffusivity[j], diffusivity[j - 1])
    end
    return faces
end

"""
    transport_solve!(concentration, source, parameters, geometry, above, below, dt)

Advance one column of a transported pool by backward Euler over `dt`, solving
CLM's tridiagonal system. `concentration` and `source` are in CLM's top-down
order; `source` is the increment over the step, not a rate.

The system spans `0:nlayers+1`: the two ghost rows impose zero concentration
gradient, hence zero flux, at both ends. Transport is pure diffusion because
the reference's advective flux parameter is zero, so the Peclet numbers vanish
and Patankar's `A` function is identically one.

Carbon that would leak below bedrock is returned to the deepest transporting
layer rather than lost, as the reference does. Although state and source fields
use kg C m^-3, the solve is evaluated in the reference's native g C m^-3
arithmetic domain and converted back after the bedrock redistribution.
"""
function transport_solve!(
    concentration::AbstractVector{FT},
    source::AbstractVector{FT},
    parameters::CLM5BGCSoilModelParameters{FT},
    geometry::LayerGeometry{FT},
    above::AbstractVector{FT},
    below::AbstractVector{FT},
    dt,
    workspace,
) where {FT}
    n = length(geometry)
    (a, b, c, r, solution, gamma) = workspace
    step = FT(dt)
    mass_scale = FT(1000)

    a[1] = zero(FT)
    b[1] = one(FT)
    c[1] = -one(FT)
    r[1] = zero(FT)
    for j in 1:n
        capacity = geometry.thickness[j] / step
        a[j + 1] = -above[j]
        c[j + 1] = -below[j]
        b[j + 1] = -a[j + 1] - c[j + 1] + capacity
        r[j + 1] =
            (source[j] * mass_scale * geometry.thickness[j]) / step +
            capacity * (concentration[j] * mass_scale)
    end
    a[n + 2] = -one(FT)
    b[n + 2] = one(FT)
    c[n + 2] = zero(FT)
    r[n + 2] = zero(FT)

    thomas!(solution, gamma, a, b, c, r, n + 2)
    for j in 1:n
        concentration[j] = solution[j + 1]
    end
    bedrock = geometry.bedrock_layer
    for j in (bedrock + 1):n
        concentration[bedrock] +=
            concentration[j] * geometry.thickness[j] /
            geometry.thickness[bedrock]
        concentration[j] = zero(FT)
    end
    concentration ./= mass_scale
    return nothing
end

"""
    thomas!(solution, gamma, a, b, c, r, m)

Solve the `m`-row tridiagonal system with sub-diagonal `a`, diagonal `b`,
super-diagonal `c` and right-hand side `r`, writing into `solution` and using
`gamma` as scratch.
"""
function thomas!(solution, gamma, a, b, c, r, m::Int)
    beta = b[1]
    solution[1] = r[1] / beta
    for j in 2:m
        gamma[j] = c[j - 1] / beta
        beta = b[j] - a[j] * gamma[j]
        solution[j] = (r[j] - a[j] * solution[j - 1]) / beta
    end
    for j in (m - 1):-1:1
        solution[j] -= gamma[j + 1] * solution[j + 1]
    end
    return solution
end

"""
    transport_workspace(FT, nlayers)

Preallocate the vectors of the tridiagonal solve so a stepping loop does not
allocate.
"""
transport_workspace(::Type{FT}, nlayers::Int) where {FT} =
    ntuple(_ -> Vector{FT}(undef, nlayers + 2), 6)

"""
    make_transport_step(model)

Return `transport!(Y, p, t, dt, source)` advancing every transported pool by
one backward-Euler step of the shared discretization, with `source` supplying
each pool's increment over the step.

Coarse woody debris is **not** transported: the reference adds its source term
and leaves it in place.

`source` is called as `source(pool_index)` and returns a subsurface `Field` of
that pool's increment over the step, or `nothing` for no source. Passing
`nothing` for `source` itself transports with no source at all.
"""
function make_transport_step(model::CLM5BGCSoilModel{FT}) where {FT}
    geometry = model.geometry
    parameters = model.parameters
    name = ClimaLand.name(model)
    n = length(geometry)
    workspace = transport_workspace(FT, n)
    concentration = Vector{FT}(undef, n)
    increment = Vector{FT}(undef, n)

    function transport!(Y, p, t, dt, source = nothing)
        state = getproperty(Y, name)
        diffusivity = driven_layer_diffusivity(model, t)
        above, below = interface_coefficients(parameters, geometry, diffusivity)
        for (index, pool) in enumerate(POOL_NAMES)
            data = column_matrix(getproperty(state, Symbol(:c_, pool)))
            source_field = isnothing(source) ? nothing : source(index)
            source_data =
                isnothing(source_field) ? nothing : column_matrix(source_field)
            transported = index != I_CWD
            for column in axes(data, 2)
                for j in 1:n
                    # ClimaLand orders levels bottom-up; CLM orders them
                    # top-down.
                    concentration[j] = data[n + 1 - j, column]
                    increment[j] =
                        isnothing(source_data) ? zero(FT) :
                        source_data[n + 1 - j, column]
                end
                if transported
                    transport_solve!(
                        concentration,
                        increment,
                        parameters,
                        geometry,
                        above,
                        below,
                        dt,
                        workspace,
                    )
                else
                    concentration .+= increment
                end
                for j in 1:n
                    data[n + 1 - j, column] = concentration[j]
                end
            end
        end
        return nothing
    end
    return transport!
end

"""
    update_interface_diffusivity!(p, model, t)

Write the shared discretization's face-valued diffusivity into the cache, in
ClimaLand's face ordering, so that the continuous mode's implicit tendency and
Jacobian use the same interface diffusivities the replicating mode's
tridiagonal is assembled from.
"""
function update_interface_diffusivity!(
    p,
    model::CLM5BGCSoilModel{FT},
    t,
) where {FT}
    cache = getproperty(p, ClimaLand.name(model))
    diffusivity = driven_layer_diffusivity(model, t)
    faces = interface_diffusivity(model.parameters, model.geometry, diffusivity)
    data = column_matrix(cache.face_diffusivity)
    for column in axes(data, 2)
        for face in eachindex(faces)
            data[face, column] = faces[face]
        end
    end
    return nothing
end

"""
    make_compute_imp_tendency(model::CLM5BGCSoilModel)

The vertical transport tendency, `∇ ⋅ (D ∇C)` with zero-flux boundaries,
expressed with ClimaCore operators on the shared face diffusivities. This is
the piece the continuous mode hands to ClimaLand's timestepper, so transport
is solved implicitly rather than carried as a stiff explicit term.

Coarse woody debris and the truncation accumulator have no transport.
"""
function ClimaLand.make_compute_imp_tendency(
    model::CLM5BGCSoilModel{FT},
) where {FT}
    name = ClimaLand.name(model)
    function compute_imp_tendency!(dY, Y, p, t)
        cache = getproperty(p, name)
        state = getproperty(Y, name)
        tendency = getproperty(dY, name)
        gradc2f = ClimaCore.Operators.GradientC2F()
        divf2c = ClimaCore.Operators.DivergenceF2C(
            top = ClimaCore.Operators.SetValue(
                ClimaCore.Geometry.WVector(zero(FT)),
            ),
            bottom = ClimaCore.Operators.SetValue(
                ClimaCore.Geometry.WVector(zero(FT)),
            ),
        )
        for (index, pool) in enumerate(POOL_NAMES)
            variable = Symbol(:c_, pool)
            rate = getproperty(tendency, variable)
            if index == I_CWD
                rate .= zero(FT)
            else
                pool_field = getproperty(state, variable)
                @. rate = -divf2c(-cache.face_diffusivity * gradc2f(pool_field))
            end
        end
        tendency.c_truncation .= zero(FT)
        return nothing
    end
    return compute_imp_tendency!
end

function ClimaLand.make_update_implicit_aux(model::CLM5BGCSoilModel)
    update_implicit_aux!(p, Y, t) = nothing
    return update_implicit_aux!
end

"""
    make_compute_jacobian(model::CLM5BGCSoilModel)

The tridiagonal Jacobian of the transport tendency, from the same face
diffusivities the tendency uses, so ClimaLand's timestepper solves the
continuous mode's transport implicitly.
"""
function ClimaLand.make_compute_jacobian(model::CLM5BGCSoilModel{FT}) where {FT}
    name = ClimaLand.name(model)
    function compute_jacobian!(jacobian, Y, p, dtγ, t)
        (; matrix) = jacobian
        cache = getproperty(p, name)
        divf2c_matrix = ClimaCore.MatrixFields.operator_matrix(
            ClimaCore.Operators.DivergenceF2C(),
        )
        gradc2f_matrix = ClimaCore.MatrixFields.operator_matrix(
            ClimaCore.Operators.GradientC2F(
                top = ClimaCore.Operators.SetGradient(
                    ClimaCore.Geometry.WVector(zero(FT)),
                ),
                bottom = ClimaCore.Operators.SetGradient(
                    ClimaCore.Geometry.WVector(zero(FT)),
                ),
            ),
        )
        for (index, pool) in enumerate(POOL_NAMES)
            index == I_CWD && continue
            variable = MatrixFields.FieldName(name, Symbol(:c_, pool))
            block = matrix[variable, variable]
            @. block =
                float(dtγ) * (
                    divf2c_matrix() ⋅ (
                        MatrixFields.DiagonalMatrixRow(cache.face_diffusivity) ⋅
                        gradc2f_matrix()
                    )
                ) - (LinearAlgebra.I,)
        end
        return nothing
    end
    return compute_jacobian!
end

"""
    make_legacy_step(model)

Return `step!(Y, p, t, dt)` performing CLM's discrete sequence for one
timestep:

1. update the rate modifiers and the cascade from the pool values at the start
   of the step;
2. assemble `decomp_cpools_sourcesink` -- the cascade increment over the step
   plus the **transported** external inputs;
3. solve the implicit vertical transport with that source on the right-hand
   side, so both the cascade and the transported inputs are redistributed
   within the step;
4. apply the **direct** external inputs to pool state, after the solve has run,
   so they are not transported until the following step;
5. apply precision control.

Steps 2 and 4 are the two points at which the reference applies external
inputs, and keeping them apart is the entire purpose of the two-array driver
contract. Collapsing them would move gap-mortality, harvest and fire inputs
into a solve they never entered.

The continuous mode has no such sequence: it hands the cascade and both input
paths to `make_compute_exp_tendency` and the same transport discretization to
`make_compute_imp_tendency`.
"""
function make_legacy_step(
    model::CLM5BGCSoilModel{FT, PS, D, DR, LegacyDaily},
) where {FT, PS, D, DR}
    update_aux! = ClimaLand.make_update_aux(model)
    transport! = make_transport_step(model)
    name = ClimaLand.name(model)
    function legacy_step!(Y, p, t, dt)
        update_aux!(p, Y, t)
        cache = getproperty(p, name)
        state = getproperty(Y, name)
        fluxes = cache.cascade_fluxes
        transported = cache.transported_carbon_input
        @. cache.legacy_transport_source =
            legacy_source_increment(transported, fluxes, FT(dt))
        function transported_source(index)
            @. cache.transport_source =
                getindex(cache.legacy_transport_source, index)
            return cache.transport_source
        end
        transport!(Y, p, t, dt, transported_source)
        # Direct inputs bypass transport: the reference writes them into pool
        # state after the solve has already run.
        for (index, pool) in enumerate(POOL_NAMES)
            field = getproperty(state, Symbol(:c_, pool))
            @. field += FT(dt) * getindex(cache.direct_carbon_input, index)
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
