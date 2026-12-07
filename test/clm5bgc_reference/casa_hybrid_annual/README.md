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
export CLIMALAND_CASA_CLM5BGC_TEN_DAY_GATE=/work/yinonmb/climaland-casa-clm5bgc/issue88_ten_day_gate
export CLIMALAND_CASA_CLM5BGC_TWO_DAY_BUNDLE=/work/yinonmb/climaland-casa-clm5bgc/issue86_two_day_bundle
export CLIMALAND_CASA_CLM5BGC_ANNUAL_BUNDLE=/work/yinonmb/climaland-casa-clm5bgc/issue89_annual_fortran_reference
export CLIMALAND_CASA_CLM5BGC_ANNUAL_LITTER_MANIFEST=/path/to/casa_litter_tape_manifest.toml
export CLIMALAND_CASA_CLM5BGC_ANNUAL_PROVIDER=test/clm5bgc_reference/casa_forced_case/production_site_provider.jl
export CLIMALAND_CASA_CLM5BGC_ANNUAL_OUTPUT=/work/yinonmb/climaland-casa-clm5bgc/issue89_annual_hybrid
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
shape, clock, finite soil and atmospheric driver value, and checksum, so the
workflow is complete in a clean checkout. The manifest's `history_files` array
contains exactly one entry for each canonical site and zero-based day index. Each
entry records `path`,
`sha256`, `record_count = 48`, `layer_count = 20`, and `column_count = 1`. Each
daily file also retains the native single-site
`RAIN`, `SNOW`, `TBOT`, `QBOT`, `WIND`, `FSDS`, `FLDS`, and `PBOT`
records required by downstream EnergyHydrology replay.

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
and CLM environmental record before each tendency evaluation. The CLM restart
hash, the current site's CASA checkpoint hash, and the
CASA source must exactly match the validated annual inputs.

## Produce the annual Fortran reference

Create the case without submitting it, then submit only through the accepted
ten-day guard:

```bash
ROOT=/work/yinonmb/climaland-casa-clm5bgc
MANIFEST=/path/to/accepted/casa_litter_tape_manifest.toml
CASE=CLM5BGCREF_f19_casa_forced_365d
RESTART=/gpfs01/work/yinonmb/CESM2/scratch/CLM5REF_BgcCrop_f19/run/CLM5REF_BgcCrop_f19.clm2.r.0021-01-01-00000.nc
LINEAGE=/path/to/validated_annual_run_lineage.json

bash ../casa_forced_case/create_case.sh --days 365 --case "$CASE" \
  --manifest "$MANIFEST" --no-submit
bash ../casa_hybrid_ten_day_gate/guard_annual_submission.sh \
  --gate "$ROOT/issue88_ten_day_gate" -- \
  "$CLM5REF_ROOT/cases/$CASE/case.submit"

# Run this only after the PBS case completes successfully.
$CLM5BGC_PYTHON ../casa_forced_case/package_forced_reference.py annual \
  --rundir "$CESM_SCRATCH/$CASE/run" --case "$CASE" \
  --casa-manifest "$MANIFEST" \
  --forcing-provenance "$CLM5REF_ROOT/cases/$CASE/casa_litter_forcing_provenance.json" \
  --restart "$RESTART" --gate "$ROOT/issue88_ten_day_gate" \
  --run-lineage "$LINEAGE" \
  --output "$ROOT/issue89_annual_fortran_reference"
```

The packager reduces every completed global day to four natural columns and revalidates the accepted gate, CASA tapes, chronology, dimensions, identities, and checksums. The required run-lineage document records every failed or successful scheduler attempt, the contiguous record ranges each successful output segment supplies, the source and forcing checksums, and the final restart checksum; incomplete or rehashed lineage fails closed. Use the checked-in real provider
`../casa_forced_case/production_site_provider.jl` for Julia replay; it restores
the exact #86 CLM initial state and site-scoped #85 CASA checkpoint.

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
The issue #87 standalone parity envelopes are unchanged. The soil budget preserves the raw inventory residual and the signed cumulative numerical transport adjustment separately; acceptance uses their reconciled absolute error. `c_truncation` retains its CLM precision-control meaning. The unchanged budget envelopes are `1e-15 kg C m-2 s-1` per record and `1e-12 kg C m-2` for the reconciled annual soil residual. The report validator recomputes both raw and reconciled relationships and rejects nonfinite or tampered fields.

The repository includes only synthetic structural/report tests. Their passage
does not assert that any external annual simulation was run or accepted.
