# CASA litter driver tape

`scripts/casa_litter_tape.jl` records the fixed-interval boundary between an
independently initialized CASA plant and CLM5BGC soil carbon. The tape is an
input product for both the forced CESM case and Julia replay; it is not an
independent validation of CASA.

## Record contract

Each record describes the 1800-second interval ending at `time`:

- `surface_litter_flux(source, time)` is the CASA leaf, wood, and fine-root
  turnover sampled from the start-of-interval plant state, in kg C m-2 s-1;
- `mapped_transported_carbon_input(layer, pool, source, time)` retains the
  source-resolved result returned by `CASACLM5BGCLitterAdapter`, in
  kg C m-3 s-1;
- `transported_carbon_input(layer, pool, time)` is the sum over source and is
  the input supplied at CLM's pre-transport boundary;
- `direct_carbon_input` and `root_exudation` are present and identically zero;
  and
- `active_layer` identifies layers at or above bedrock. No input is permitted
  in excluded layers.

For every source and record, integrating the mapped volumetric input over
layer thickness and summing over receiving pools must reproduce the surface
flux. The writer rejects a record before creating a file if this closure,
transported-path, exudation, chronology, or bedrock contract is violated.

The CLM pool order is metabolic litter, cellulose litter, lignin litter, CWD,
active soil, slow soil, and passive soil. Its serialized identifiers are
`metabolic_litter`, `cellulose_litter`, `lignin_litter`,
`coarse_woody_debris`, `active_soil`, `slow_soil`, and `passive_soil`; the
forced CESM staging tool validates that exact order. Mapping is performed only
by the public `CASACLM5BGCLitterAdapter`; the tape tooling contains no
duplicate litter-routing rules.

## Provenance and bundle

Each tape records the site identity, 365-day calendar, temporal semantics,
receiver policy, layer geometry, accepted pre-historical CASA checkpoint and
SHA-256, and every forcing source and SHA-256. The sorted TOML bundle manifest
records those policies plus the path, dimensions, site identity, geometry, and
SHA-256 of all four reference-site tapes.

`generate_litter_tape` advances a single-point public CASA model configured
with `CASA.FixedInterval(1800)` through the standard ClimaLand initialization
and Forward Euler lifecycle. Its `initialize_state!` callback must load the
validated pre-historical state. Its `update_forcing!` callback updates the
held daily drivers before the start-state turnover snapshot. The manifest's
calendar-alignment statement must describe the day-of-year and timestep
alignment with CLM without claiming a shared historical year.

The bounded synthetic test is:

```bash
julia --project=test test/clm5bgc_reference/scripts/test_casa_litter_tape.jl
```

Producing the accepted scientific four-site bundle additionally requires the
external validated CASA checkpoints and pinned forcing files. Those assets and
their resulting checksums are deliberately not generated or changed by the
repository test.
