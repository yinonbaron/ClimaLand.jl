# CLASSIC Stage C trajectory bundle

`schema.toml` freezes the `stage_c_v1` replay contract. It contains all 101
raw Stage C fields plus four derived clamp and turbation conservation audits,
for exactly 105 fields. Derived fields are computed by the bundle generator
and are never presented as Fortran payloads.

`initial.delzw` is a daily outer-CLASS driver. Source tracing shows that
`classGather` reloads it from the fixed CLASS layer geometry on every step,
while `classScatter` does not retain the value produced by `peatDayEnd`.
Peat depth and soil depth remain recurrent Stage C state.

## Real four-site calibration

The checked `tolerances.toml` is derived from fresh, non-perturbing CA-Mer
(365-day Bog/Sphagnum), CA-WP1 (366-day Fen/Sphagnum), GF-Guy (366-day), and
BR-Sa1 (365-day) captures. Together, these sites cover Bog and Fen peat
pathways plus active mineral turbation across two mineral-soil trajectories.
Stage-C-only per-field ceilings are ten times the maximum measured Float64
difference across the four sites; fields measured exactly remain exact. The 21
state and flux fields shared with Stage B use the greater of that four-site
ceiling and the mapped ceiling in the accepted Stage B tolerance contract. This
preserves the already-approved 59-site Stage B envelope without adding sites to
the Stage C calibration set. Carbon closure and seasonal drift use the
compensated-roundoff analytic bound without a fixed floor.

These four sites are the final frozen calibration set; no further widening is
allowed without explicit scientific review.

The inheritance authority is the checked Stage B tolerance contract, SHA-256
`855799de948f87ee10e95dc1a90065e844095f69cfc12868816025b70ca56018`,
and the promoted 59-site Stage B acceptance report, SHA-256
`e2144f9e4596087c1c326f17026cdb99aec6fbf40e5e9091c9b630134ed2aec5`.
Every inherited record names its Stage B source field and records both the
four-site Stage C candidate and accepted Stage B candidate. Exactly seven of
the 21 inherited fields select the Stage B candidate; all Stage-C-only fields
remain solely four-site-derived.

Set `CLASSIC_STAGE_C_EVIDENCE_ROOT` to the external `replaceable/runs`
directory. Regenerate and validate the checked contract with:

```bash
STAGE_C_TOLERANCE_CANDIDATE_DIRECTORY="$(mktemp -d)"
julia --project=.buildkite --startup-file=no \
  test/testbed_validation/classic_reference_workspace/stage_c_trajectory_bundle/derive_stage_c_tolerances.jl \
  "$STAGE_C_TOLERANCE_CANDIDATE_DIRECTORY/tolerances.toml" \
  "$CLASSIC_STAGE_C_EVIDENCE_ROOT" \
  test/testbed_validation/classic_reference_workspace/stage_c_trajectory_bundle/schema.toml \
  test/testbed_validation/classic_reference_workspace/process_stress_matrix/tolerances.toml \
  "$CLASSIC_STAGE_C_EVIDENCE_ROOT/issue-103-all-sites-stage-b-v5-campaign-v8/all-site-stage-b-acceptance-v2.toml" \
  "$CLASSIC_STAGE_C_EVIDENCE_ROOT/issue-108-stage-c-ca-mer-v1/measurement_replay_receipt.toml" \
  "$CLASSIC_STAGE_C_EVIDENCE_ROOT/issue-108-stage-c-ca-wp1-v3/measurement_replay_receipt.toml" \
  "$CLASSIC_STAGE_C_EVIDENCE_ROOT/issue-110-gf-guy-stage-c-diagnostic-v2/measurement_replay_receipt.toml" \
  "$CLASSIC_STAGE_C_EVIDENCE_ROOT/issue-110-br-sa1-stage-c-diagnostic-v3/measurement_replay_receipt.toml"
cmp "$STAGE_C_TOLERANCE_CANDIDATE_DIRECTORY/tolerances.toml" \
  test/testbed_validation/classic_reference_workspace/stage_c_trajectory_bundle/tolerances.toml
```

The contract SHA-256 is
`9f972382dae6fd2c94514351f180f460c8dc5b8147d4ec19410d3d33e785a2ea`.
Its measurement receipts are:

- CA-Mer:
  `issue-108-stage-c-ca-mer-v1/measurement_replay_receipt.toml`, SHA-256
  `6ac21ceccb4d1745b4d11e4eb111784dd1f54c576993fcb2748d6abdfcda24c6`.
- CA-WP1:
  `issue-108-stage-c-ca-wp1-v3/measurement_replay_receipt.toml`, SHA-256
  `7e7d3720222c2f04098f35694560d3d3bdbdaeacb3f51f438862fab42ab7bc89`.
- GF-Guy:
  `issue-110-gf-guy-stage-c-diagnostic-v2/measurement_replay_receipt.toml`,
  SHA-256
  `35910db836bd55f1c24f06941ed41b10086625949607830438c3de89b4e8b3b5`.
- BR-Sa1:
  `issue-110-br-sa1-stage-c-diagnostic-v3/measurement_replay_receipt.toml`,
  SHA-256
  `1d9e81792700d6627d1f7cf99dbc0a3fc19bbd8c9b6ffd3396d7b219216f7d83`.

The earlier two-, three-, and four-site acceptance receipts are not acceptance
evidence for this inherited contract. Fresh acceptance receipts must bind the
contract SHA-256 above. The payloads remain external and non-redistributable;
the checked code contains only schemas, root-relative evidence identifiers,
and hashes.
