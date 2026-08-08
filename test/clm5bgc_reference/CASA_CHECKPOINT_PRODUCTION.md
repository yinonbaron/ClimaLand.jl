# CASA pre-historical checkpoints

Issue 85 starts each CASA litter-tape site from the carbon-only CASA state at
the end of `normal_spin`, before historical forcing begins. The production
driver runs the established selected-cell reconstruction once over a four-point
field and then writes four fixed-interval CASA-plant-only point checkpoints. Every split
checkpoint is read back with its one-point model and checked exactly against
the corresponding point in the source checkpoint.

The established reconstruction API completes its historical stage after
writing `normal_spin`. This preserves the validated workflow and its boundary
checks. `checkpoint_bundle.toml` records only `normal_spin` as the handoff;
historical state is never used to initialize a litter tape.

## Pinned inputs

The checked-in example config pins:

- biogeochemical-testbed commit
  `27ae1a0b673411642cd780ecad66d1c8f84e6a58`;
- the 13,399,060,965-byte GSWP3 archive with MD5
  `7b2a438bf095e1133fdf966327167171`;
- all extracted 1901-2014 archive members through a streamed archive/extraction
  comparison;
- exact committed grid, soil, CASA-C parameter, and phenology files; and
- cells/PFTs/grid indices 10630/12/111/70, 152/10/2/56,
  11568/2/121/48, and 3923/7/41/83 in canonical site order.

The fixture step extracts only those cells and audits the packed NetCDF against
direct indexing of every annual source file. The run is fixed to CASA
carbon-only; a different source revision, handoff stage, site, PFT, or grid
index is rejected.

## Commands

From the repository root:

```bash
JULIA=/work/yinonmb/software/Julia/julia-1.12.6/bin/julia
CONFIG=test/clm5bgc_reference/scripts/casa_checkpoint_production.example.toml

$JULIA --project=.buildkite \
  test/clm5bgc_reference/scripts/casa_checkpoint_production.jl \
  --config "$CONFIG" --check-assets

$JULIA --project=.buildkite \
  test/clm5bgc_reference/scripts/casa_checkpoint_production.jl \
  --config "$CONFIG" --prepare-only

$JULIA --project=.buildkite \
  test/clm5bgc_reference/scripts/casa_checkpoint_production.jl \
  --config "$CONFIG"
```

The final command performs roughly 7.3 million daily steps over the four-point
field plus the established 114-year historical verification. It has not been
run merely by testing this driver. A complete result exists only when
`checkpoint_bundle.toml` reports all four exact, checksummed, round-tripped
