# JULES Soil Biogeochemistry Translation

This context defines the language used to reproduce JULES soil biogeochemistry in Julia and connect it to ClimaLand.

## Language

**Soil-biogeochemistry boundary**:
The model-owned transformations from soil environmental response and litter partitioning through four-pool transfers and respiration, excluding vegetation dynamics that produce the external litter inputs.
_Avoid_: JULES vegetation, TRIFFID translation

**Fresh reference**:
A newly executed, source-pinned JULES Fortran run whose toolchain, configuration, inputs, and instrumentation are recorded.
_Avoid_: Archived run, downloaded output

**Instrumented reference**:
A fresh reference with an opt-in observational writer around each soil-biogeochemistry update, accepted only after its ordinary trajectory is proven equivalent to the stock build.
_Avoid_: Modified model, replacement driver

**Boundary trace**:
An ordered record of the soil-biogeochemistry state immediately before and after one JULES update, together with every externally owned value read by that update.
_Avoid_: Forcing file, diagnostic dump

**Atmospheric-step trace**:
The raw environmental drivers, modifiers, and potential pool decomposition recorded at every JULES atmospheric step before accumulation for a soil-carbon update.
_Avoid_: Period-mean respiration

**Soil-carbon update record**:
The litter inputs, accumulated decomposition, stock-changing transfers, deferred corrections, and pool states recorded at one JULES soil-carbon call.
_Avoid_: Atmospheric-step trace

**Reference trajectory**:
A time series from a real-site fresh reference containing the complete in-scope stocks and fluxes needed to evaluate Julia reproduction over time.
_Avoid_: Sample output, smoke-test output

**Fortran parity**:
Agreement between Julia soil biogeochemistry and a real-site JULES reference trajectory under the same recorded boundary inputs; it is distinct from agreement with site observations.
_Avoid_: Observational validation

**Exact JULES map**:
The discrete soil-biogeochemistry update with JULES call cadence, operator ordering, clipping, and timestep semantics preserved.
_Avoid_: JULES equations

**Continuous representation**:
A simultaneous continuous-time formulation of the same scientific processes, without a claim that it preserves the exact JULES update map.
_Avoid_: Exact mode, reference mode

**Offline parity**:
Reproduction of boundary traces and reference trajectories by the Julia model while externally owned values are replayed from JULES.
_Avoid_: Coupled validation

**JULES litter forcing**:
The time-varying litter carbon inputs produced by JULES vegetation and replayed unchanged into both the Fortran and Julia soil models for offline parity.
_Avoid_: JULES vegetation model

**CASA litter coupling**:
Native carbon coupling in which CASA vegetation replaces JULES litter forcing as the source of litter carbon inputs to the validated Julia soil model.
_Avoid_: CASA-CNP, offline parity, JULES vegetation translation

**CASA-CN litter coupling**:
The later carbon–nitrogen coupling in which CASA supplies both litter carbon and litter nitrogen to a nitrogen-enabled Julia soil model.
_Avoid_: CASA-CNP

**Spin-up**:
A reference preparation run that brings soil-biogeochemistry stocks into a quantitatively defined repeating regime before a reference trajectory begins.
_Avoid_: Warm-up, arbitrary initialization
