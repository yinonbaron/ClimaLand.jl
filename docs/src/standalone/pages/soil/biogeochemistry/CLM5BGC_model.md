# CLM5BGC soil carbon model

`CLM5BGCSoilModel` is a translation of CLM5's soil biogeochemistry: a
vertically resolved, CENTURY-style decomposition cascade on CLM's own layer
geometry. Always write **CLM5BGC** with the `BGC` qualifier — a bare "CLM5 soil
model" is ambiguous with CLM5 soil physics, which this repository also
references.

## Where it sits among the soil carbon models

`CASASoilModel`, `MIMICSSoilModel`, and `CORPSESoilModel` are bulk models whose
state lives on `:surface`. CLM5's soil biogeochemistry is inherently vertical —
seven pools across twenty layers with an implicit transport solve — so its
prognostic pools are `:subsurface` variables, which makes it structurally a
sibling of [`SoilCO2Model`](@ref
ClimaLand.Soil.Biogeochemistry.SoilCO2Model) rather than of MIMICS.

## Layer geometry

The model runs on CLM's grid, not on an interpolation of it. CLM's
`'20SL_8.5m'` structure is piecewise linear in layer *thickness* — the
thickness grows by 2 cm per layer over layers 1–4, by 4 cm over 5–13, and by
10 cm over 14–20, reaching 8.60 m over twenty layers — which neither uniform
spacing nor `GeneralizedExponentialStretching` can express. `Column` therefore
accepts explicit layer interfaces, and `clm5bgc_column` builds them from the
thicknesses the reference supplies as `DZSOI`:

```julia
using ClimaLand
CLM5BGC = ClimaLand.Soil.Biogeochemistry.CLM5BGC

domain = CLM5BGC.clm5bgc_column(Float64; layer_thicknesses = dzsoi)
```

Because CLM sets `zsoi(j) = 0.5 * (zisoi(j-1) + zisoi(j))`, the resulting layer
centres coincide with CLM's `ZSOI` exactly. Note that ClimaLand orders
subsurface fields bottom-up while CLM orders them top-down.

Comparing interpolated profiles on ClimaLand's own discretization was rejected:
after an interpolation step a translation error and a regridding artifact are
indistinguishable.

## CASA litter adapter

`CASATurnoverSnapshot` records start-of-step leaf, wood, fine-root, and root
exudate surface fluxes in kg C m⁻² s⁻¹. The carbon-only CLM5BGC adapter
requires root exudate to be exactly zero; it does not reinterpret soluble
rhizodeposition as dead litter.

`CLM5BGCLitterCouplingParameters` supplies separate leaf and fine-root
metabolic fractions and lignin fractions. Metabolic material enters LITR1.
For the remaining structural material, the lignin fraction enters LITR3 and
the balance enters LITR2. Wood turnover enters CWD. Leaf litter and wood use a
CLM-compatible exponential surface profile, while fine-root litter uses the
CASA/ClimaLand exponential root distribution. Both profiles are normalized
over layers at or above bedrock.

After `map_casa_litter!`, `CASACLM5BGCLitterAdapter.surface_flux` holds the
seven pool fluxes in kg C m⁻² s⁻¹ and `volumetric_flux` holds the corresponding
pool-by-layer transported inputs in kg C m⁻³ s⁻¹, in CLM's top-down layer
order. The depth integral of every row equals its surface flux, and excluded
layers remain zero. The adapter itself is callable as a one-column
`transported_carbon_input`; direct input remains zero.

This adapter is deliberately a host-side, one-column mapping and driver-tape
boundary. Its arrays and callable are not a GPU field-driver implementation.
A spatial integrated model must own backend-compatible coupling fields rather
than silently broadcasting this adapter over a general domain.

When a CLM column has shallow bedrock, model initialization conservatively
moves any initial carbon below bedrock into the deepest active layer and zeros
the excluded layers. This correction happens during initialization only;
normalized litter input cannot repopulate excluded layers.

## Fixed CASA-CLM5BGC composition

`CASAPlantCLM5BGCSoilModel` is the supported one-column carbon-only
composition. Its replicating policy accepts only CASA `FixedInterval(1800)`
with CLM5BGC `LegacyDaily`, zero root exudation, and zero direct carbon input.
At every half-hour boundary it evaluates held CASA drivers from the plant
start state, snapshots and maps that state's turnover, then applies one CLM
legacy step with the mapped material on the transported-input path. CLM's
layer drivers use the end-of-step record time, matching the standalone driver
tape contract.

The model implements `initialize`, `make_set_initial_cache`, and
`make_exp_tendency`. The explicit tendency evaluates the CLM discrete map on
a fresh scratch state and returns its 1800 s difference quotient, leaving the
caller's state unchanged. Advance it only with one-stage explicit Euler at
`dt = 1800`; a multistage or fractional-step method would evaluate the
discrete map more than once and is not a replicating configuration. The
implicit tendency is identically zero because CLM transport is already part
of that ordered legacy map.

The integrated cache exposes start-state leaf, wood, and fine-root turnover,
an explicitly zero root-exudate field, surface and depth-resolved transported
inputs, and plant, soil, and combined carbon-budget residuals. Checkpoints
contain all prognostic CASA and CLM5BGC pools, including CLM's truncation
accumulator; reconstructing the same model and cache therefore resumes the
same half-hour sequence.

## Diagnostics

`default_diagnostics` supports standalone `CLM5BGCSoilModel`, fixed-interval
`CASAPlantCLM5BGCSoilModel`, and native
`CASAPlantEnergyHydrologyCLM5BGCSoilModel` configurations. The long set
combines CASA plant stocks and fluxes (`casa_plant_*`), every CLM5BGC pool and
process field (`clm5bgc_soil_*`), and mapped litter and carbon-budget residuals
(`casa_clm5bgc_*`). Native models also include EnergyHydrology diagnostics such
as `swc`, `si`, `sie`, and `tsoil`. Use `output_vars = :long` for the full set;
`:short` retains the highlighted plant and soil fields plus coupling
diagnostics.

## Rate modifiers

CLM multiplies every base decomposition rate constant by four dimensionless
scalars. Three are translated here; the fourth is prescribed.

### Temperature

With `use_century_tfunc = .false.`, the response is a Q10 form about 25 °C,
continued below freezing with a separate `froz_q10`:

```math
t_\text{scalar} =
\begin{cases}
Q_{10}^{(T - (T_\text{frz} + 25))/10}, & T \ge T_\text{frz} \\
Q_{10}^{-2.5}\, Q_{10,\text{froz}}^{(T - T_\text{frz})/10}, & T < T_\text{frz}
\end{cases}
```

Because `normalize_q10_to_century_tfunc = .true.`, this is then multiplied by a
**constant** chosen so that the Q10 form agrees with CENTURY's original
hyperbolic response at 15 °C:

```math
f = \frac{\text{catanf}(15)/\text{catanf}(30)}{Q_{10}^{(15-25)/10}} \approx 0.8203
```

This constant is easy to overlook and dropping it offsets every decomposition
rate by about 18%. It is exposed as
[`temperature_normalization_factor`](@ref
ClimaLand.Soil.Biogeochemistry.CLM5BGC.temperature_normalization_factor).

### Water

Log-linear in matric potential between `minpsi_hr = -2` MPa and
`maxpsi_hr = -0.002` MPa, zero at or below `minpsi_hr`:

```math
w_\text{scalar} = \frac{\log(\psi_\text{min}/\psi)}{\log(\psi_\text{min}/\psi_\text{max})},
\qquad \psi = \min(\text{soilpsi}, \psi_\text{max})
```

The driving quantity is **`soilpsi`**: MPa, computed from *liquid water only*,
clamped to `[-15, 0]`. It is **not** the history field `SMP`, which is `smp_l`:
millimeters, a different variable that does not distinguish ice from water.
Passing `SMP` here is the single most likely error in a driven run.

Because `anoxia_wtsat = .false.` in the reference configuration, the
`finundated` blend is skipped and the water modifier has no CH₄ dependency at
all.

### Depth

Pure geometry, `exp(-\text{depth} / \text{decomp\_depth\_efolding})` with an
e-folding depth of 10 m for `clm5_0`. ClimaLand's vertical coordinate is
negative downward, so the implementation evaluates `exp(z / efolding)`.

### Anoxia

The oxygen modifier `o_scalar` depends on `o2stress_unsat`, an internal of
CLM's methane module that is never a history field, so it is a **prescribed
driver** rather than a translated quantity. It is not negligible: per-site
minima at the reference columns are 0.26, 0.40, 0.49, and 0.999, i.e. up to
fourfold suppression, so it is retained during validation.

For coupled ClimaLand runs where no driver tape exists, the documented fallback
is `o_scalar = 1`. This is not a degradation invented for convenience: it is
CLM's own `use_lch4 = .false.` branch, which sets `o_scalar` to unity
identically, so the coupled configuration remains a faithful CLM
configuration.

## The decomposition cascade

Seven pools and ten transitions. CLM builds both at initialization rather than
carrying them as literals, so [`decomposition_cascade`](@ref
ClimaLand.Soil.Biogeochemistry.CLM5BGC.decomposition_cascade) assembles them
from named quantities too.

| # | Step | Donor | Receiver | Respired fraction | Path fraction |
|---|------|-------|----------|-------------------|---------------|
| 1 | L1S1 | metabolic litter | active soil | 0.55 | 1 |
| 2 | L2S1 | cellulose litter | active soil | 0.5 | 1 |
| 3 | L3S2 | lignin litter | slow soil | 0.5 | 1 |
| 4 | S1S2 | active soil | slow soil | texture | 1 − f |
| 5 | S1S3 | active soil | passive soil | texture | f |
| 6 | S2S1 | slow soil | active soil | 0.55 | 0.42/0.45 |
| 7 | S2S3 | slow soil | passive soil | 0.55 | 0.03/0.45 |
| 8 | S3S1 | passive soil | active soil | 0.55 | 1 |
| 9 | CWDL2 | coarse woody debris | cellulose litter | 0 | 0.76 |
| 10 | CWDL3 | coarse woody debris | lignin litter | 0 | 0.24 |

Here `texture = 0.85 − 0.0068 (100 − cellsand)` and `f = 0.004/(1 − texture)`.
Coarse woody debris respires nothing, because that step is fragmentation
rather than decomposition.

Each transition moves `C_donor · k_donor · pathfrac` out of its donor pool,
respires `rf` of it and transfers the remainder. Carbon is therefore conserved
by construction: the pool tendencies sum to minus the total heterotrophic
respiration. Base rate constants come from the CENTURY turnover times
(18.5, 4.9, 4.9, 0.3, 7.3, 0.2, 0.0045 yr⁻¹, with the cellulose and lignin
litter pools sharing one), and every one of them is multiplied by the product
of the four rate modifiers.

### Nitrogen limitation

The fraction of potential immobilization (FPI) throttles only the transitions
that consume mineral nitrogen — those with a positive potential mineral N flux,
`1 − rf − C:N_receiver/C:N_donor > 0`. With the reference C:N ratios (8, 11, 11
for the soil pools; 90 for the floating-ratio litter and CWD pools) that is
exactly the three litter-to-soil transitions. The soil-to-soil transitions
mineralize, and the two coarse-woody-debris transitions have a floating-ratio
receiver, so CLM gives them no mineral N flux at all.

FPI is a **prescribed driver** here. Keeping it prescribed is what lets a
carbon-only comparison isolate the cascade from the nitrogen solve; making it
emergent is a later ticket.

### Precision control

CLM zeroes any pool value whose magnitude is below `ccrit` (1e-8 gC m⁻³, i.e.
1e-11 kg C m⁻³) and accumulates what it removed in `ctrunc_vr`. This is a
*state modification*, not a rate: omitting it lets trajectories drift apart at
the small end for reasons that have nothing to do with the cascade. The
truncated carbon is tracked in the prognostic variable `c_truncation` so that
mass can still be closed.

## Vertical transport

Soil organic matter mixes between layers by bioturbation, and where the active
layer permits, by cryoturbation. Transport is **pure diffusion**: the
reference's advective flux parameter `som_adv_flux` is zero.

Three regimes select the layer diffusivity, using the larger of this year's and
the previous year's maximum thaw depth:

| Condition | Diffusivity |
|---|---|
| Active layer ≤ 2 m and > 0 | Cryoturbation, 5 cm² yr⁻¹, constant through the active layer then linear to zero at 3 m |
| Active layer > 2 m | Bioturbation, 1 cm² yr⁻¹, constant |
| Never thaws | No mixing |

A reference replay can instead prescribe CLM's derived per-layer
`SOM_DIFFUS_COEF` directly. The production tape records that coefficient but
does not record the active-layer history needed to reconstruct it; prescribing
the coefficient therefore preserves the same operator without inventing a
thaw history. Coupled runs continue to use the active-layer formulation above.

Layers below bedrock do not mix, and every value is floored at 1e-30. The floor
is not cosmetic: it is what keeps the harmonic mean well defined everywhere
rather than falling through to an arithmetic fallback.

Interface diffusivity is a **distance-weighted harmonic mean**, not an
arithmetic one — the weight on each neighbour's reciprocal diffusivity is the
fraction of the internode distance lying inside that layer. An arithmetic mean
would let a highly diffusive layer dominate an interface it only touches.

Boundaries are zero-flux at both ends, imposed by the two ghost rows of CLM's
`0:nlevdecomp+1` system, so mass is conserved to roundoff in the absence of
sources. Coarse woody debris is **not** transported: the reference adds its
source term and leaves it in place.

The reference has a quirk at the bottom: from `nbedrock + 1` downward it sets
the coefficient below a layer equal to the one above it rather than computing
it. That is an override of interior row coefficients rather than a boundary
condition, and it is reproduced explicitly.

### One discretization, two solves

`layer_diffusivity` and `interface_coefficients` are the discretization, and
both temporal modes use them. The replicating mode assembles CLM's tridiagonal
from them and solves it directly at CLM's timestep. The continuous mode takes
the same interface diffusivities as a face-valued field and hands
`DivergenceF2C(D ⋅ GradientC2F(C))` with zero-flux ends to ClimaLand's
timestepper, with a `TridiagonalMatrixRow` Jacobian, so transport is solved
implicitly rather than carried as a stiff explicit term.

The tridiagonal solve is hand-rolled because the bottom-boundary quirk and the
ghost rows are not boundary conditions and no boundary-condition API expresses
them. That the two solves are the same operator is *measured*, not asserted: a
test compares one step of each and finds them equal to **5.5e-14** relative.
Transport is separately verified against the analytic decay `exp(-D k² t)` of
cosine modes on a uniform grid, independently of any reference output.

## Prescribed drivers

The set of prescribed drivers defines where the translation's boundary sits, so
it is a design decision rather than a detail.
[`PrescribedDrivers`](@ref
ClimaLand.Soil.Biogeochemistry.CLM5BGC.PrescribedDrivers) carries soil
temperature, `soilpsi`, the anoxia modifier, the fraction of potential
immobilization (FPI), either the recorded soil-organic-matter diffusivity or the
active layer thicknesses that select where cryoturbation applies, and the
external carbon and nitrogen inputs.

The inputs are carried on **two arrays per element, split by code path rather
than by source process**, and the two are never summed:

- **Transported inputs** are what `CNCStateUpdate1Mod` writes into
  `decomp_cpools_sourcesink_col`. They are consumed by the vertical transport
  routine and enter the right-hand side of the implicit solve, so they are
  redistributed within the same timestep.
- **Direct inputs** — gap mortality, harvest, fire, dynamic landuse — are
  written straight into `decomp_cpools_vr_col` *after* the solve has run, and
  are not transported until the following timestep.

Aggregating within a path is exactly lossless. Aggregating across paths would
move gap-mortality, harvest and fire inputs into a solve they never entered:
a small but systematic bias, gaining exactly one timestep of the transport
operator per step.

The bias is *demonstrated*, not asserted. Running the same 30-day driven case
with the paths split and with them collapsed into the transported array changes
the profile by 2.6e-7 to 4.4e-7 relative across the transported pools. Coarse
woody debris is the one exception, and it is worth naming: CWD is not
transported at all, so routing its input through the transport step is the same
arithmetic as applying it afterwards, and its difference sits at roundoff
(2.7e-14). The bias therefore falls on the litter and soil pools rather than on
CWD itself; what CWD contributes is that gap mortality, its dominant source,
also writes litter on the same direct path.

Column stock is nearly unchanged — transport conserves mass — so the difference
is a redistribution with depth, with a residual stock change of order 1e-9
relative from the redistributed profile decomposing at a slightly different
depth-weighted rate.

### Where each path is applied

The replicating mode's sequence is:

1. update the rate modifiers and the cascade from the pool values at the start
   of the step;
2. assemble `decomp_cpools_sourcesink` = cascade increment + **transported**
   inputs;
3. solve the implicit vertical transport with that on the right-hand side;
4. apply the **direct** inputs to pool state, after the solve;
5. apply precision control.

In the continuous mode there is no operator-split sequence to place them
within, so **both paths enter the explicit tendency as source rates** and are
transported by whatever the timestepper does next. This is a deliberate choice
rather than an oversight: the distinction is a property of the reference's
discrete sequence, not of the physics, so it has no continuous analogue. It is
also why the replicating mode is the one that carries parity claims.

## Temporal modes

Both modes share one spatial discretization, which is the point of the design.

- `LegacyDaily()` is the replicating mode: it applies backward Euler at CLM's
  own timestep in CLM's operator order. Because a backward-Euler step of a
  matched discretization *is* CLM's tridiagonal system, parity is reachable
  without a second numerical path.
- `ContinuousRate()` hands the same operator to ClimaLand's timestepper, and so
  legitimately differs from the reference at the integrator's order. It carries
  its own acceptance criterion rather than the replicating mode's.

Both use the shared [`AbstractTemporalMode`](@ref
ClimaLand.AbstractTemporalMode) types from shared utilities.

The two modes share **one tendency expression**. CLM computes every potential
decomposition loss from the pool values at the start of its step, so the
replicating mode's ordered map and the continuous mode's rate are the same
function of state; the modes differ in how that rate is integrated, and in
that only the replicating mode applies precision control.
`make_legacy_step(model)` makes the replicating mode's operator ordering
explicit, and is the seam that vertical transport and the two external-input
paths extend.

That difference is measured, not assumed small. Over a 30-day undriven
decomposition run on the reference geometry, the replicating mode at
`dt = 1800` and the continuous mode at `dt = 450` differ by **1.5e-7 relative
L1** across the pool profile — eight orders above roundoff, so it is a genuine
integrator difference rather than noise, and four orders below the profile
itself.

## Units

Pool state is kg C m⁻³ and kg N m⁻³; inputs are kg m⁻³ s⁻¹. CLM works in grams;
the cascade is linear in the pool vector, so the unit scaling is exact.

## Example

```julia
using ClimaLand
CLM5BGC = ClimaLand.Soil.Biogeochemistry.CLM5BGC

domain = CLM5BGC.clm5bgc_column(Float64; layer_thicknesses = dzsoi)
drivers = CLM5BGC.PrescribedDrivers(;
    soil_temperature = (z, t) -> tsoi(z, t),
    soil_matric_potential = (z, t) -> soilpsi(z, t),  # MPa, NOT `SMP`
)
model = CLM5BGC.CLM5BGCSoilModel{Float64}(;
    domain,
    drivers,
    temporal_mode = LegacyDaily(),
)
Y, p, _ = ClimaLand.initialize(model)
```
