# Ten-day CASA-CLM5BGC hybrid gate

This is the mandatory bounded gate between the two-day hybrid harness in issue
#87 and any annual production submission. It is separate from the pre-existing
standalone `scripts/run_ten_day_parity.jl` workflow and does not edit or consume
that script's outputs.

The external bundle root is selected with
`CLIMALAND_CASA_CLM5BGC_TEN_DAY_GATE` and contains:

- `ten_day_driver_manifest.json`, with forty checksummed daily natural-column
  NetCDF files in canonical site/day order plus the source restart checksum and
  a checksummed CASA forcing-provenance artifact;
- `ten_day_result_manifest.json`, with four checksummed hybrid result files and
  a pinned copy of `casa_clm5bgc_two_day_hybrid_report.toml`; and
- `casa_clm5bgc_ten_day_acceptance_report.json`, the deterministic compact gate
  report.

Driver files have 48 records, 20 soil layers, and one natural column. They carry
explicit `gate_step`, `gate_time_seconds`, and `time_bounds_seconds` variables,
so the gate verifies the full 480-record chronology without interpreting a
model-calendar epoch. It also verifies site identity, finite environmental
drivers and states, and exact-zero direct input.

Per-site result JSON files retain one compact metric record per timestep. The
gate applies the exact pool and respiration envelopes pinned by the issue #87
report, derives the inventory envelope from layer thickness, checks
nonnegativity and both budget envelopes, verifies all ten daily handoffs, and
requires an exact standard ClimaLand checkpoint restart at record 240. The
acceptance report identifies each site/pool's worst error and step/day plus the
worst respiration, inventory, budget, and minimum-pool records per site. Budget
output preserves the raw inventory residual and the signed cumulative numerical
transport adjustment derived from the per-step soil budget residual. Acceptance
uses their reconciled absolute residual while independently requiring every
per-step residual to remain within the pinned budget envelope.

## Stage and run the real gate

`stage_ten_day_driver.py` consumes a checksummed
`climaland-casa-clm5bgc-ten-day-fortran-source-v1` manifest. That source
manifest lists the accepted restart, CASA forcing provenance, CASA tape
manifest, and forty reduced Fortran daily columns in canonical site/day order.
The stager verifies the source clocks and checksums, proves every transported
input against the pinned CASA tape, writes the explicit gate clock variables,
and emits `ten_day_driver_manifest.json`.

```bash
ROOT=/work/yinonmb/climaland-casa-clm5bgc
MANIFEST=/path/to/accepted/casa_litter_tape_manifest.toml
RESTART=/gpfs01/work/yinonmb/CESM2/scratch/CLM5REF_BgcCrop_f19/run/CLM5REF_BgcCrop_f19.clm2.r.0021-01-01-00000.nc

bash ../casa_forced_case/create_case.sh --days 10 \
  --case CLM5BGCREF_f19_casa_forced_10d --manifest "$MANIFEST"

# Run this only after the PBS case completes successfully.
$CLM5BGC_PYTHON ../casa_forced_case/package_forced_reference.py ten-day \
  --rundir "$CESM_SCRATCH/CLM5BGCREF_f19_casa_forced_10d/run" \
  --case CLM5BGCREF_f19_casa_forced_10d \
  --casa-manifest "$MANIFEST" \
  --forcing-provenance "$CLM5REF_ROOT/cases/CLM5BGCREF_f19_casa_forced_10d/casa_litter_forcing_provenance.json" \
  --restart "$RESTART" \
  --output "$ROOT/issue88_ten_day_fortran_source"

$CLM5BGC_PYTHON stage_ten_day_driver.py \
  --source-manifest "$ROOT/issue88_ten_day_fortran_source/ten_day_fortran_source_manifest.json" \
  --output "$ROOT/issue88_ten_day_gate"

export CLIMALAND_CASA_CLM5BGC_TWO_DAY_BUNDLE="$ROOT/issue86_two_day_bundle"
julia --project=.buildkite run_ten_day_hybrid.jl \
  --gate-root "$ROOT/issue88_ten_day_gate" \
  --provider ../casa_forced_case/production_site_provider.jl \
  --two-day-report "$ROOT/issue87_two_day_hybrid/casa_clm5bgc_two_day_hybrid_report.toml" \
  --python "$CLM5BGC_PYTHON"
```

The runner accepts the issue #87 `hybrid_site_setup(site, reference)` provider
(or the equivalent `ten_day_hybrid_site_setup` name), requires the public
`CASAPlantCLM5BGCSoilModel`, and checks the accepted restart, CASA transported
boundary, and every prescribed environmental driver at each record. It writes
four compact site results, replays records 241-480 from a transient standard
ClimaLand HDF5 checkpoint, and invokes `ten_day_gate.py evaluate`. A successful
synthetic test does not create or accept a scientific ten-day result.

Evaluate and then independently revalidate a bundle with:

```bash
$CLM5BGC_PYTHON ten_day_gate.py evaluate "$CLIMALAND_CASA_CLM5BGC_TEN_DAY_GATE"
$CLM5BGC_PYTHON ten_day_gate.py validate "$CLIMALAND_CASA_CLM5BGC_TEN_DAY_GATE"
```

An annual submission must go through the guard:

```bash
bash guard_annual_submission.sh --gate /path/to/gate -- ./submit_annual_case.sh
```

The guard recalculates the report from every source artifact and fails before
executing the supplied command if a file, checksum, dimension, provenance
field, handoff, restart result, or parity envelope is invalid.

Real execution is conditional on the external ten-day driver, the validated
CASA plant provider, and the issue #87 two-day report. Synthetic tests exercise
both acceptance and rejection without claiming those scientific assets exist.
