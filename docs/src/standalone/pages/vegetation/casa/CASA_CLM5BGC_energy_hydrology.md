# Native EnergyHydrology CASA-CLM5BGC coupling

`CASAPlantEnergyHydrologyModel{FT}(energy_hydrology, casa_clm5bgc)` composes
the continuous CASA-CLM5BGC model with prognostic soil energy and hydrology.
The EnergyHydrology and CLM5BGC components must share the same column domain,
including every layer interface. Any positive layer count and nonuniform
layer-thickness sequence accepted by `clm5bgc_column` is supported.

The native model participates in the standard ClimaLand IMEX lifecycle.
EnergyHydrology and CLM5BGC vertical transport remain implicit; CASA turnover,
the CLM decomposition cascade, and explicit EnergyHydrology sources remain
explicit.

## Layer drivers

At every cache update, CLM receives EnergyHydrology's layer temperature in K.
Its `soilpsi` driver is derived only from the true volumetric liquid-water
fraction `p.soil.θ_l`:

```math
S_l = \mathrm{clamp}\left(\frac{\theta_l - \theta_r}{\nu - \theta_r},
\epsilon, 1\right), \qquad
\mathrm{soilpsi}_{MPa} = \mathrm{clamp}\left(
\psi(S_l)\rho_w g / 10^6, -15, 0\right).
```

Here `ψ(S_l)` is the EnergyHydrology retention curve in metres of water head.
The conversion uses the water density and gravitational acceleration from the
model's Earth parameter set. Frozen-water history is not added to this driver.
CLM's `minimum_matric_potential` and `maximum_matric_potential` parameters
then shape the decomposition response; they are not driver-clamping bounds.

## FPI and anoxia policies

FPI and anoxia are explicit typed policies rather than quantities inferred
from hydrologic state:

- `UnityFPI()` is the default. It removes nitrogen limitation, so the result is
  a **potential decomposition** diagnostic, not nitrogen-resolved
  decomposition.
- `PrescribedFPI(provider)` evaluates a dimensionless `(z, t)` provider.
- `UnityAnoxia()` is the default and matches CLM with methane disabled.
- `PrescribedAnoxia(provider)` evaluates a dimensionless `(z, t)` provider.

Prescribed values must be finite and in `[0, 1]`. The coupling never derives
an oxygen scalar from saturation, air-filled porosity, or oxygen diffusivity.

The integrated cache exposes the exact layer drivers used as
`clm5bgc_native_soil_temperature`,
`clm5bgc_native_soil_matric_potential`, `clm5bgc_native_fpi`, and
`clm5bgc_native_anoxia`.

## Active-layer memory and cryoturbation

The instantaneous active-layer depth is the contiguous thawed interval from
the surface. A frozen surface layer therefore gives zero even if a deeper
layer is warm. The first thawed-to-frozen crossing is linearly interpolated
between EnergyHydrology layer nodes and capped at the bedrock interface.

`clm5bgc_active_layer.current_year_maximum_active_layer_depth` and
`previous_year_maximum_active_layer_depth` are prognostic surface fields in
meters. A model callback accumulates the current maximum after accepted steps.
At absolute model times divisible by `365 * 86400 s`, it moves the completed
maximum to the previous-year field and starts the new maximum from the current
thermal depth. This is an explicit no-leap calendar policy. Both maxima are
checkpointed, so restarting during the year or at rollover preserves the
cryoturbation history without mutable callback state.

`p.clm5bgc_active_layer.active_layer_depth` records instantaneous depth and
`layer_diffusivity` records the native layer transport coefficient. The
current-year maximum, previous-year maximum, and CLM thresholds select
cryoturbation or bioturbation. Litter input is zero below bedrock, layer
diffusivity diagnostics are zero there, and every transport face at or below
the bedrock boundary is forced to exact zero.

## Provenance

`casa_clm5bgc_native_provenance(model)` returns serializable metadata for the
temporal and nitrogen modes, FPI and anoxia policies, decomposition meaning,
shared mesh and layer thicknesses, and temperature and matric-potential driver
sources. It also records the active-layer interpolation, no-leap rollover,
checkpoint memory, and exact bedrock transport policies. Native runs should
retain this value with their output so unity-FPI
potential decomposition cannot be mistaken for nitrogen-limited results.
