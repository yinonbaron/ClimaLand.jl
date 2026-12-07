# JSBACH Soil Carbon Translation

This context defines the language used to reproduce and translate the standard JSBACH4 soil-carbon formulation in ClimaLand.

## Language

**JSBACH Soil Carbon**:
The carbon-only soil-carbon formulation in standard JSBACH4, including its Yasso07 litter and soil-carbon dynamics. It is the initial translation target.
_Avoid_: JSBACH soil biogeochemistry, JSBACH module

**QUINCY Soil Biogeochemistry**:
The vertically explicit carbon-nitrogen-phosphorus soil-biogeochemistry formulation available in ICON-Land. It is a future translation target, not part of JSBACH Soil Carbon.
_Avoid_: JSBACH Soil Carbon, QUINCY soil carbon

**Reference Model**:
The authoritative original model execution from which validation evidence is obtained.
_Avoid_: Ground truth, baseline model

**Driver Tape**:
A time-ordered record of quantities owned outside JSBACH Soil Carbon and supplied at its process boundary.
_Avoid_: Forcing file, reference output

**Initial State**:
The prognostic JSBACH Soil Carbon state at the start of a replay, stored separately from its Driver Tape and Reference Trajectory.
_Avoid_: First output record, forcing state

**Reference Trajectory**:
The time-ordered prognostic JSBACH Soil Carbon states produced by the Reference Model for comparison with a replay.
_Avoid_: Driver Tape, initial conditions

**Discrete Reference Semantics**:
The process ordering, timestep interpretation, and state-update rules followed by the Reference Model.
_Avoid_: Equivalent equations, native semantics

**Reference Restart**:
A validated checkpoint of the Reference Model that supplies the Initial State for a replay.
_Avoid_: First output record, generic initialization

**Environmental Modifier**:
A rate-adjustment factor derived from environmental state owned outside JSBACH Soil Carbon.
_Avoid_: Raw driver, parameter

**One-Way Replay**:
An execution in which a Driver Tape controls JSBACH Soil Carbon without feeding its resulting fluxes back into the systems that produced the drivers.
_Avoid_: Coupled run, offline spin-up

**Seasonal Reference Validation**:
A comparison against a Reference Trajectory long enough to exercise the target site's seasonal environmental cycle.
_Avoid_: Short trajectory, site smoke test
