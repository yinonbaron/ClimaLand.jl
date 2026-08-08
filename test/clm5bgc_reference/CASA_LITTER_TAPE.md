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

## Production driver

`scripts/casa_litter_tape_production.jl` is the public four-site entry point. It
loads a TOML contract, verifies every declared SHA-256, confirms the exact CASA
cell/PFT/grid identity in the coverage grid, and confirms that every
role-`meteorology` NetCDF contains the same active land cell. It restores the
CASA plant checkpoint itself; provider code cannot replace checkpoint loading
with an arbitrary initializer. It also converts half-hour lifecycle calls into
one forcing update per no-leap day, so daily values remain held for all 48
transitions.

The canonical identities are:

| Site | CASA cell | PFT | longitude index | latitude index |
| --- | ---: | ---: | ---: | ---: |
| `temperate_freezethaw` | 10630 | 12 | 111 | 70 |
| `semiarid_drydown` | 152 | 10 | 2 | 56 |
| `wet_tropical` | 11568 | 2 | 121 | 48 |
| `boreal_permafrost` | 3923 | 7 | 41 | 83 |

A production config has this shape; the four `[[site]]` tables must appear in
the order above.

```toml
schema = "climaland-casa-clm5bgc-litter-tape-production"
schema_version = 1
output_directory = "output"
nsteps = 17520
calendar_alignment = "CASA day-of-year 1 and CLM timestep zero; no-leap calendar"

[provider]
path = "provider.jl"
sha256 = "<64 lowercase hex digits>"

[[site]]
id = "temperate_freezethaw"
cell_id = 10630
pft = 12
grid_i = 111
grid_j = 70

[site.coverage_grid]
path = "gridinfo_igbpz_CLM5_GSWP3.csv"
sha256 = "<64 lowercase hex digits>"

[site.checkpoint]
path = "temperate_freezethaw.hdf5"
sha256 = "<64 lowercase hex digits>"

[[site.forcing]]
role = "meteorology"
path = "forcing_1901_2014.nc"
sha256 = "<64 lowercase hex digits>"

[[site.forcing]]
role = "soil"
path = "soil_four_sites.csv"
sha256 = "<64 lowercase hex digits>"

[[site.forcing]]
role = "casa_c_parameters"
path = "pftlookup_igbp_updated4_exud0.csv"
sha256 = "<64 lowercase hex digits>"

[[site.forcing]]
role = "phenology"
path = "modis_phenology_wtundra.txt"
sha256 = "<64 lowercase hex digits>"

[[site.forcing]]
role = "fixture_manifest"
path = "fixture.toml"
sha256 = "<64 lowercase hex digits>"

[[site.forcing]]
role = "checkpoint_bundle"
path = "checkpoint_bundle.toml"
sha256 = "<64 lowercase hex digits>"
```

The checked-in concrete provider is `scripts/casa_litter_tape_provider.jl`. For each site it requires exactly one checksummed asset with each role:
`meteorology`, `soil`, `casa_c_parameters`, `phenology`, `fixture_manifest`, and
`checkpoint_bundle`; unknown, missing, and duplicate roles are rejected. Paths are resolved relative to the config. The provider file
returns a value with `build_site(site)`. That function
must construct the checkpoint-compatible public CASA model and litter adapter
and return:

```julia
(;
    model,
    adapter,
    layer_geometry,
    update_daily_forcing! = day_of_year -> update_buffers!(day_of_year),
    close! = () -> close_inputs!(), # optional
)
```

`build_site` receives the verified paths and canonical grid coordinates in its
`SiteAssets` argument. It uses `selected_casa_workflow.jl` for the one-cell
carbon-only CASA parameters and held-daily drivers, then constructs the
CLM 20-layer 8.6 m geometry with the 10 m decomposition e-folding depth. Bedrock is
layer 20 for the temperate, semiarid, and wet-tropical sites and layer 9 for the
boreal site. Generation records checkpoint and role-preserving forcing
provenance per site.

Validate assets without generating a tape:

```bash
julia --project=.buildkite test/clm5bgc_reference/scripts/casa_litter_tape_production.jl \
  --config /path/to/production.toml --check-assets
```

Omit `--check-assets` to generate and validate all four tapes and the bundle
manifest.

The bounded synthetic test is:

```bash
julia --project=test test/clm5bgc_reference/scripts/test_casa_litter_tape.jl
julia --project=.buildkite test/clm5bgc_reference/scripts/test_casa_litter_tape_production.jl
julia --project=.buildkite test/clm5bgc_reference/scripts/test_casa_litter_tape_provider.jl
```

## Acceptance boundary

The audited 4,263-row CASA grid contains all four canonical cells, and the full
GSWP3 forcing archive contains them as active land cells. The currently
validated representative checkpoint covers 80 different cells and has no
overlap with these four sites. The production validator therefore rejects that
representative grid rather than silently selecting a nearby or unrelated cell.

Passing `--check-assets` proves exact site coverage, file integrity, and the
declared provenance contract. It does not independently establish scientific
acceptance of a checkpoint. No four-site tape is accepted until independently
validated checkpoints for these exact cells are supplied, generation is run,
and the resulting checksummed bundle is reviewed.

The checkpoint producer and concrete provider are connected through
`checkpoint_bundle.toml`. For every `[[site]]`, copy the exact identity and the
`checkpoint`/`checkpoint_sha256` pair into the production config. Resolve the
bundle top-level `fixture_manifest`, then map its `[file]` entries as follows:
`grid` becomes `site.coverage_grid`; `forcing`, `soil`, `casa_c_parameters`, and
`phenology` become `site.forcing` records with the corresponding roles. Add the
fixture manifest itself as role `fixture_manifest` and the originating
`checkpoint_bundle.toml` as role `checkpoint_bundle`; their recorded hashes keep
the packed inputs tied to the pinned 1901-2014 archive and normal-spin handoff.
Set `[provider].path` to `scripts/casa_litter_tape_provider.jl` and compute its
SHA-256. Do not substitute the source four-point checkpoint: each site must use
its emitted plant-only point checkpoint.

Producing the accepted scientific four-site bundle additionally requires the
external validated CASA checkpoints and pinned forcing files. Those assets and
their resulting checksums are deliberately not generated or changed by the
repository test.
