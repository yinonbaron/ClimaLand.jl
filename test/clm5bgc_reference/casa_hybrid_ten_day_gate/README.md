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
worst respiration, inventory, budget, and minimum-pool records per site.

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
