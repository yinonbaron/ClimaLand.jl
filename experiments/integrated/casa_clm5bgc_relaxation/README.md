# Native CASA-CLM5BGC repeated-year relaxation

This issue #93 experiment runs the public continuous-rate native coupling under
one checksummed 365-day forcing cycle. It always completes an initial decade,
then continues year by year until the configured stock and cumulative-flux
relative-drift thresholds pass for the declared number of consecutive annual
transitions. Reaching the maximum year without convergence fails closed and
does not start production.

The accepted relaxation restart is preserved byte for byte as a four-site
bundle of standard ClimaLand HDF5 prognostic states. A separate production year
starts from that preserved bundle. Its diagnostics and restart are recorded,
but the production year is never included in the convergence decision.
The configured initial checkpoint time must be an exact no-leap-year boundary,
which keeps the active-layer rollover tied to absolute model time.

## Evidence and claim boundaries

The configuration pins the accepted issue #89
`casa_clm5bgc_hybrid_annual_report.toml`. Validation requires its top-level and
four site-level acceptance flags and re-hashes its annual manifest, CASA litter
manifest, ten-day gate, input receipt, forcing provenance, and CESM reference
run provenance. That report is fixed-interval hybrid parity evidence. It is not
an exact trajectory oracle for the native continuous-rate run.

The relaxation claim is narrower: annual stocks and cumulative carbon fluxes
changed by no more than the declared relative thresholds under repeated
forcing. It is not a claim of coupled equilibrium, observational skill, or
parity with CESM. Production means only that one post-relaxation year completed
from the preserved restart.

Every native year pins these policy boundaries:

- `CASAPlantEnergyHydrologyModel` with native
  `CASAPlantCLM5BGCSoilModel`, paired continuous-rate temporal modes, and
  timestep-convergence numerical acceptance;
- carbon-only CLM5BGC, forcing-cycle-prescribed FPI and anoxia, exact-zero root
  exudation, and the identical checksummed no-leap forcing cycle each year; and
- the checkpointed `clm5bgc_active_layer` state from issue #92, using contiguous
  surface thaw with a linear node crossing, current and previous annual maximum
  memory, and exact-zero transport and input below bedrock.

Potential decomposition, prescribed limitation, and anoxia are distinct
claims. `UnityFPI()` means potential decomposition without nitrogen
limitation. This experiment instead replays the checksummed, layerwise FPI
from the forcing cycle; that is a prescribed limiter and does not make the
carbon-only state prognostic nitrogen. `UnityAnoxia()` is the methane-disabled
CLM fallback. This experiment instead replays the checksummed anoxia modifier,
so it makes neither a methane-process claim nor a unity-anoxia claim.

The initial native state uses the declared
`exact-clm-phase-mass-native-parameter-relaxation-v1` transfer. CLM liquid and
ice masses and their phase partition are preserved exactly, and internal
energy is reconstructed at the source temperature with EnergyHydrology's
runtime physical-liquid partition. Native soil parameters determine pressure,
which is deliberately not preserved. This is a mass-preserving native
relaxation initialization, not clipping and not a pressure-preserving remap.
The restart bundle, every year-runner provenance receipt, and the final report
carry the complete per-site mass, temperature, energy, and mapping receipt.

The native experiment removes the generic explicit phase-change source from
its soil source tuple and applies a conservative local backward-Euler phase
solve after each accepted nonphase ARS111 step. The point solve preserves
water-equivalent storage and internal energy and normally requires its residual
to meet the unchanged scale-aware `16eps` tolerance. When bisection reaches two
adjacent floating-point values that retain finite opposite-sign residuals, it
selects the endpoint with the smaller residual and records that exact
representability certificate. The runner independently validates every such
certificate; it does not loosen the tolerance or increase the iteration limit.

## Native year-runner contract

The long simulation is conditional on an external forcing cycle, initial native
restart, accepted #89 evidence bundle, and a site setup appropriate to those
assets. The executable named by `CLIMALAND_CASA_CLM5BGC_NATIVE_YEAR_RUNNER`
receives:

```text
--config CONFIG --phase relaxation|production --year N
--input-restart RESTART_BUNDLE --input-restart-sha256 SHA256
--start-time-seconds SECONDS --output YEAR_DIRECTORY
```

The bundled `run_native_year.sh` is that executable. It launches the checked-in
Julia runner in the repository `.buildkite` environment. The forcing-cycle
manifest must use schema `climaland-casa-clm5bgc-native-forcing-cycle-v1`,
declare the `365_day` calendar and canonical four-site order, and pin a Julia
site-provider source file by path and SHA-256. That source defines
`native_year_site_setup(site, forcing_manifest, config)` and returns a named
tuple containing the public continuous `CASAPlantEnergyHydrologyModel` and an
exact-day-dividing `dt_seconds`. The provider owns the real per-site domain,
parameters, atmospheric and radiative forcing drivers, prescribed FPI and
anoxia drivers, and the repeating no-leap forcing data.

The forcing manifest owns the 1800-second input-record cadence. The
configuration separately owns `time_stepping.integration_timestep_seconds`
and pins ARS111, three Newton iterations, and Jacobian refresh on every Newton
iteration. The integration step must divide both a forcing interval and a
no-leap day exactly, and the provider's setup value must equal it. This keeps
forcing cadence and integration accuracy separate in configuration and
provenance without changing the currently declared integrator policy.

A setup that owns files or other resources may also return `close!`; the runner
calls it exactly once in a `finally` block after that site succeeds or fails.

The Julia runner owns the standard `LandSimulation` lifecycle: ARS111 IMEX
integration, the native driver and active-layer callbacks, daily state and flux
sampling, and standard ClimaLand HDF5 checkpoint reads and writes. It rejects
the wrong model family, temporal mode, scientific policy, checksum, calendar,
site order, timestep, or restart representation before emitting evidence.

The runner reconstructs soil temperature from internal energy and the runtime
physical liquid/ice partition for the initial state and after every completed
step. Internal energy, augmented liquid, ice, and reconstructed temperature
must remain finite; liquid and ice may be negative only within the documented
`64 * eps(Float64)` machine-roundoff allowance. The evidence records checked
state counts and temperature extrema. Temperature extrema have no acceptance
range here; they are retained for a later, explicitly approved scientific
policy.

It must use the standard ClimaLand IMEX lifecycle and write
`year_manifest.json`, a checksummed runner-provenance receipt, four checksummed
HDF5 restart states plus `restart_bundle.json`, and one checksummed diagnostic
JSON per canonical site. The provenance-v2 receipt pins the Git HEAD together
with checksummed copies of the exact porcelain-v1 worktree status and full
binary tracked diff against HEAD. It also records sorted SHA-256 hashes for
untracked Julia, Python, Fortran, C/C++, shell, notebook, configuration, and
Markdown source. This distinguishes execution from a dirty worktree from the
clean HEAD commit. The runner rechecks the source state, runner, and provider
after every native year and rejects evidence if any changed during execution.
Year output must therefore be outside the ClimaLand checkout.

The supplied `synthetic_year_runner.py` implements the artifact contract only
for tests; it does not run Julia or create scientific evidence.

Passing `workflow.py` validates chronology, checksums, diagnostic reductions,
restart handoff, and the declared policy. By itself it does not show that real
forcing was supplied, that the provider represents the intended sites, or that
a scientifically accepted relaxation or production run occurred. Those claims
require the pinned real forcing/provider/restart assets and accepted #89 input.

Each diagnostic records its surface-to-bedrock layer and face geometry,
including layer centers and thicknesses, face depths, bedrock depth, and the
exact layer and blocked-face masks. Daily, monthly, and annual tables include:

- all four CASA stocks and the areal totals and depth profiles of the seven CLM
  pools plus truncation;
- surface and mapped volumetric metabolic, cellulose, lignin, and coarse-wood
  litter inputs;
- soil temperature and water potential, temperature, water, depth, anoxia, and
  FPI modifiers, the resulting decomposition-rate profile, and face
  diffusivity;
- GPP, autotrophic respiration, labile loss, three litter transfers, root
  exudation, heterotrophic respiration, all three coupling budgets, minimum
  pool, and active-layer state.

Stocks and depth pools use end-of-period sampling. Litter inputs, carbon fluxes,
and budget residuals are period sums; environmental fields and diffusivity are
period means; active-layer extrema and minimum pool use their named reduction.
The validator reconstructs every monthly and annual reduction from the daily
arrays, checks that each depth profile integrates to its areal stock, and checks
that mapped and surface litter conserve the three CASA litter transfers. It
also requires exact zero pools, mapped inputs, and decomposition rate below
bedrock and exact zero diffusivity at blocked faces before using annual stocks
and fluxes in a drift report.

## Running

Stage the real native forcing only after the annual CLM source bundle and CASA
litter bundle validate independently. The stager re-hashes every one of the
1,460 daily site files, extracts the complete half-hour chronology, and pins
the year-21 CLM restart and CASA bundle. Sand fraction comes from the pinned
CLM surface dataset and follows CLM's `20SL_8.5m` remapping of its ten input
texture layers; it is not filled with the CLM5BGC placeholder.

```bash
$CLM5BGC_PYTHON stage_native_forcing.py \
  --annual-root "$CLIMALAND_CASA_CLM5BGC_ANNUAL_BUNDLE" \
  --clm-restart "$CLIMALAND_CASA_CLM5BGC_CLM_RESTART" \
  --surface-dataset "$CLIMALAND_CASA_CLM5BGC_SURFACE_DATASET" \
  --sites "$CLIMALAND_CASA_CLM5BGC_SITES" \
  --casa-litter-manifest "$CLIMALAND_CASA_CLM5BGC_ANNUAL_LITTER_MANIFEST" \
  --site-provider native_site_provider.jl \
  --output "$CLIMALAND_CASA_CLM5BGC_NATIVE_INPUTS"

$JULIA --project=../../../.buildkite --startup-file=no \
  stage_native_restart.jl \
  --forcing-manifest \
    "$CLIMALAND_CASA_CLM5BGC_NATIVE_INPUTS/native_forcing_cycle_manifest.json" \
  --output "$CLIMALAND_CASA_CLM5BGC_NATIVE_INPUTS/initial_restart"
```

The workflow rejects a launch unless the staged annual manifest, CASA litter
manifest, and CLM restart SHA-256 values match the corresponding accepted
issue #89 evidence exactly.

The checked-in production provider uses the real CASA parameters and daily
drivers, the half-hour atmospheric and radiative series, prescribed CLM FPI
and anoxia, and the shared 20-layer CLM geometry. Canonical site coordinates
and sand fractions are derived from the pinned CLM surface dataset. Coordinates
are retained as site-identity metadata; the solver uses the exact Cartesian
vertical column so the authoritative CLM interfaces remain bitwise unchanged.
The restart stager converts the pinned CLM pool,
temperature, liquid-water, ice, and active-layer-memory state and the CASA
plant checkpoint into four standard ClimaLand HDF5 states, then verifies the
round trip.

Populate a copy of `relaxation_config.template.json` with the staged manifest,
restart bundle, accepted issue #89 report, and their real SHA-256 digests, then
set:

```bash
export CLIMALAND_CASA_CLM5BGC_RELAXATION_CONFIG=/path/to/config.json
export CLIMALAND_CASA_CLM5BGC_RELAXATION_OUTPUT=/path/to/output
export CLIMALAND_CASA_CLM5BGC_NATIVE_YEAR_RUNNER=/path/to/executable-runner
bash experiments/integrated/casa_clm5bgc_relaxation/run_relaxation.sh
```

The workflow is resumable: an existing year is revalidated and reused; a
missing year is submitted to the runner. Any changed checksum, chronology,
aggregation, policy, restart handoff, convergence report, or production
boundary stops validation.

Contract and restart-staging tests run with:

```bash
$CLM5BGC_PYTHON experiments/integrated/casa_clm5bgc_relaxation/test_workflow.py -v
$JULIA --project=.buildkite --startup-file=no \
  experiments/integrated/casa_clm5bgc_relaxation/test_stage_native_restart.jl
```

These tests deliberately exercise continuation, non-convergence, production
separation, diagnostic-field completeness, bedrock masking, and tamper
rejection. They do not claim that a real relaxation or production year has run
or converged.
