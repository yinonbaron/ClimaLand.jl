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

## Prescribed drivers

The set of prescribed drivers defines where the translation's boundary sits, so
it is a design decision rather than a detail.
[`PrescribedDrivers`](@ref
ClimaLand.Soil.Biogeochemistry.CLM5BGC.PrescribedDrivers) carries soil
temperature, `soilpsi`, the anoxia modifier, the fraction of potential
immobilization (FPI), the active layer thicknesses that select where
cryoturbation applies, and the external carbon and nitrogen inputs.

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
move gap-mortality and fire inputs into a solve they never entered: a small but
systematic bias, falling on coarse woody debris, which is the dominant input to
the slowest pool.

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
