# One-year CASA-CLM5BGC hybrid parity

This directory contains the conditional annual workflow for issue #89. It is
separate from the pre-existing standalone annual scripts under `../scripts/`.
Those scripts and their outputs are not modified or reclassified by this
workflow.

The scientific claim is deliberately narrow: this is hybrid-model validation
using an independently generated CASA litter boundary and the downstream
CLM5BGC component. It is not coupled-equilibrium validation.

## Required inputs

The annual run is enabled only when all of these variables are set:

```bash
export CLIMALAND_CASA_CLM5BGC_TEN_DAY_GATE=/path/to/accepted/ten_day_gate
export CLIMALAND_CASA_CLM5BGC_ANNUAL_BUNDLE=/path/to/annual/reference
export CLIMALAND_CASA_CLM5BGC_ANNUAL_LITTER_MANIFEST=/path/to/casa_litter_tape_manifest.toml
export CLIMALAND_CASA_CLM5BGC_ANNUAL_PROVIDER=/path/to/annual_provider.jl
export CLIMALAND_CASA_CLM5BGC_ANNUAL_OUTPUT=/path/to/output
```

`annual_manifest.json` in the annual reference root must use schema
`climaland-casa-clm5bgc-hybrid-annual-input-v1`. It records a 365-day,
17,520-record, four-site no-leap trajectory; SHA-256 entries for every daily
history file; the accepted gate report and restart digests; the annual litter
manifest digest; either scientifically shared or explicit per-site
pre-historical CASA checkpoint and forcing provenance; an independently
generated CASA source description; and
bundle-relative, checksummed forcing and reference-run provenance files. The
issue-89 validator itself verifies every history file, natural-column identity,
shape, clock, finite value, and checksum, so the workflow is complete in a
clean checkout. The manifest's `history_files` array contains exactly one entry
for each canonical site and zero-based day index. Each entry records `path`,
`sha256`, `record_count = 48`, `layer_count = 20`, and `column_count = 1`.

The annual CASA manifest must use the issue #85 public tape schema with a
validated pre-historical CASA checkpoints, canonical site order, 17,520
contiguous half-hourly records per site, and identically zero direct input. A
shared-provenance tape manifest retains the legacy
`casa_initial_checkpoint_sha256`; a `provenance_scope = "site"` manifest instead
requires canonical `casa_site_provenance` entries in `annual_manifest.json`.
The validator rejects a singular checkpoint hash for site-scoped tapes. Every
site checkpoint must differ from `accepted_restart_sha256`, and the receipt and
annual report preserve every checkpoint hash and forcing list. The
ten-day gate is recalculated by
`../casa_hybrid_ten_day_gate/ten_day_gate.py validate` before the annual runner
starts.

The provider file defines:

```julia
annual_hybrid_site_setup(site, fixture) = (;
    model,
    initialize_state!,
    set_record!,
    accepted_restart_sha256,
    casa_initial_checkpoint_sha256,
    independent_casa_source,
)
```

`model` must be the public fixed-step `CASAPlantCLM5BGCSoilModel` on the tape
geometry. `initialize_state!` restores the accepted CLM restart into the
integrated state. `set_record!(record)` selects the independently forced CASA
and CLM environmental record before each tendency evaluation. The CLM restart hash, the current site's CASA checkpoint hash, and the
CASA source must exactly match the validated annual inputs.

## Execution and output

Run with the Buildkite environment:

```bash
julia --project=.buildkite test/clm5bgc_reference/casa_hybrid_annual/run_annual_hybrid.jl
```

The input validator first writes `validated_annual_input_receipt.toml`. A
successful scientific run then writes
`casa_clm5bgc_hybrid_annual_report.toml`, containing daily, monthly, seasonal,
and cumulative summaries for all pools, heterotrophic respiration, carbon
inventory, minimum pool, transported input, and all three coupling budgets.
The report's `evidence/` directory contains checksummed copies of its annual
manifest, CASA litter manifest, ten-day gate report, validation receipt, and
forcing and reference-run provenance, so downstream native workflows can
resolve the evidence chain from the report directory alone.
The issue #87 standalone parity envelopes are unchanged; the budget envelopes
are `1e-15 kg C m-2 s-1` per record and `1e-12 kg C m-2` for the cumulative
soil residual.

The repository includes only synthetic structural/report tests. Their passage
does not assert that any external annual simulation was run or accepted.
