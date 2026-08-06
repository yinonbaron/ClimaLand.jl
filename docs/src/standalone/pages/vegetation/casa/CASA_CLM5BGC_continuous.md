# Continuous CASA-CLM5BGC coupling

`CASAPlantCLM5BGCSoilModel` supports a continuous-rate configuration only
when both components select continuous semantics: CASA uses
`Vegetation.CASA.ContinuousRate()` and CLM5BGC uses
`ClimaLand.ContinuousRate()`. Mixing a continuous component with a
fixed-interval or reference-replicating component is rejected during model
construction.

In this mode, CASA turnover is evaluated from the current timestepper stage,
mapped to normalized CLM volumetric pool inputs, and applied as a transported
source rate. CASA pool tendencies and the CLM decomposition cascade are
explicit. CLM vertical transport uses its implicit tendency and tridiagonal
Jacobian, so the combined model runs through the standard ClimaLand IMEX
timestepper lifecycle. There is no ordered fixed-interval transition inside a
continuous step.

## Numerical acceptance

Continuous-rate results have their own numerical contract:

- plant, soil, and combined carbon-budget residuals close at the coupling
  boundary;
- accepted test trajectories retain nonnegative prognostic pools;
- checkpoint restart reproduces uninterrupted integration; and
- successive timestep halving reduces errors in both stocks and cumulative
  gross primary production, autotrophic respiration, labile loss, litter
  transfer, and heterotrophic respiration.

The fixed-interval model is not an exact-trajectory oracle for this mode. The
test suite reports the stock-vector distance between continuous and fixed
trajectories over the same forcing window and requires it to be finite and
measurably nonzero. That difference reflects the distinct integrator and
operator-order semantics; timestep refinement is the continuous model's
acceptance evidence.

`casa_clm5bgc_temporal_provenance(model)` records
`temporal_mode = "continuous_rate"`, both component modes, the
`"timestep_convergence"` acceptance policy, and
`fixed_interval_relation = "measured_difference"`. Fixed-interval provenance
instead records its declared interval and reference-replicating soil policy.

The current CLM5BGC component remains carbon-only. Continuous native runs with
unity FPI represent potential decomposition without prognostic nitrogen
limitation; unity anoxia represents CLM with methane disabled. Prescribed FPI
or anoxia policies must be retained separately in run provenance.
