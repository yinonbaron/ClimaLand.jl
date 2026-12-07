---
status: accepted
---

# Phase CASA–CLM coupling through a forced Fortran soil reference

Build a supported `CASA-C + CLM5BGC-C` integrated model before undertaking the
separate CLM nitrogen translation. First generalize CASA's replicating update
into a fixed-interval transition and compose it with CLM5BGC at 1800 s under
prescribed layerwise soil drivers; then develop the continuous-rate coupling
and native EnergyHydrology integration. Validate the first stage with a new
branch CESM case that reads a Julia-CASA litter tape at CLM's pre-transport
source boundary, suppresses native vegetation-to-soil writes on the forced
columns, and otherwise retains and records Fortran soil drivers for replay in
Julia. This is hybrid-model validation of the litter adapter and downstream
soil component, while CASA's existing fresh-Fortran daily workflows remain the
independent vegetation gate; the validated annual CLM case stays immutable.

Map CASA turnover into CLM inputs with explicit, mass-conserving routing:

- send aboveground leaf litter through CLM's native exponential surface profile
  and send wood turnover to coarse woody debris;
- distribute root litter with the CASA/ClimaLand root profile by default;
- require explicit leaf and root lignin fractions, routing metabolic litter to
  `LITR1` and splitting structural litter between `LITR2` and `LITR3`;
- require root exudation to be zero in this parity phase, while retaining an
  explicitly zero exudate field and receiver-policy metadata in the tape; and
- treat all CASA turnover as transported input and require direct input to be
  zero while disturbance processes remain out of scope.

For every half-hour step, update the held drivers, snapshot turnover from the
same CASA start state used to construct the litter input, advance CASA through
its 1800 s transition, advance CLM with that transported input, and record the
end state. Apply CLM-compatible bedrock semantics: remap any initial mass below
bedrock once, prohibit later input and transport below bedrock, and exclude
those layers from active state rather than repeatedly remapping after each
step.

Expose this as `CASAPlantCLM5BGCSoilModel` with CLM-specific litter-coupling
parameters. Keep CASA's exact daily reference map, add a fixed-interval 1800 s
mode, and reject incompatible plant/soil temporal-mode combinations during
construction. The later continuous-rate model must pair continuous modes on
both sides; it is tested for conservation, restart equivalence, nonnegativity,
and timestep convergence rather than exact trajectory equality with the
fixed-interval model.

The forced annual comparison is a hybrid parity experiment rather than a
coupled-equilibrium experiment. Start CASA from its validated pre-historical
checkpoint, start Fortran and Julia CLM from the same existing year-21 CLM
restart, and align the independent model calendars by day-of-year and
timestep. Run a ten-day gate before the one-year, four-site comparison. Keep a
bounded two-day, four-site fixture and the complete annual bundle externally
under `/work`, each with checksummed provenance. This storage requirement
supersedes the original issue #87 request to commit the bounded fixture to Git.

Acceptance requires exact column-integrated litter conservation, exact CASA
daily-reference behavior at a 86400 s interval, 1800 s CASA carbon-budget and
restart tests, integrated-versus-standalone coupling equivalence, and forced
Fortran-versus-Julia CLM agreement within the existing standalone parity
envelopes at all four sites. No new tolerance is introduced merely because the
litter source changed.

In parity experiments, prescribe FPI from the Fortran driver tape. In native
EnergyHydrology experiments, the carbon-only model defaults FPI to one (no
nitrogen limitation) and may accept an explicitly prescribed FPI driver. Model
documentation and output provenance must distinguish these policies and state
that the native carbon-only result represents potential decomposition until
the prognostic CLM nitrogen model is implemented.

The native EnergyHydrology coupling uses one shared subsurface domain for soil
physics and biogeochemistry. The public model accepts arbitrary layer counts
and thicknesses, while the Fortran parity configuration requires CLM's exact
20-layer geometry. EnergyHydrology supplies layerwise temperature and
liquid-water matric potential. Native runs default the anoxia modifier to one,
the CLM configuration with methane disabled, and may instead prescribe it;
they do not infer a replacement `o_scalar` from saturation. Derive current
active-layer depth from the thermal state and checkpoint the previous year's
maximum so that cryoturbation survives annual rollover and restart.

Do not spin up either side of the hybrid parity comparison. For the later
native scientific experiment, repeat one forcing year for an initial decade,
measure annual stock and flux drift, and continue according to a declared
convergence criterion rather than calling ten years an equilibrium by
assumption. Preserve the converged relaxation checkpoint and run a separate
seasonal production year from it.

The coupled diagnostic contract includes every CASA plant-carbon pool, all
seven depth-resolved CLM carbon pools, production and respiration fluxes,
turnover, surface and volumetric litter transfers, environmental modifiers,
transport diffusivity, truncation correction, and plant, soil, and combined
carbon-budget residuals. Timestep output is limited to bounded parity
fixtures; annual workflows store daily and monthly reductions.
