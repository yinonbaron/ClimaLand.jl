# CLASSIC Stage C trajectory bundle

`schema.toml` freezes the `stage_c_v1` replay contract. It contains all 101
raw Stage C fields plus four derived clamp and turbation conservation audits,
for exactly 105 fields. Derived fields are computed by the bundle generator
and are never presented as Fortran payloads.

`initial.delzw` is a daily outer-CLASS driver. Source tracing shows that
`classGather` reloads it from the fixed CLASS layer geometry on every step,
while `classScatter` does not retain the value produced by `peatDayEnd`.
Peat depth and soil depth remain recurrent Stage C state.

## Real three-site calibration

The checked `tolerances.toml` is derived from fresh, non-perturbing CA-Mer
(365-day Bog/Sphagnum), CA-WP1 (366-day Fen/Sphagnum), and GF-Guy (366-day)
captures. Together, these sites cover Bog and Fen peat pathways plus active
mineral turbation. Per-field ceilings are ten times the maximum measured
Float64 difference across the three sites; fields measured exactly remain
exact. Carbon closure and seasonal drift use the compensated-roundoff analytic
bound without a fixed floor.

Set `CLASSIC_STAGE_C_EVIDENCE_ROOT` to the external `replaceable/runs`
directory. Regenerate and validate the checked contract with:

```bash
STAGE_C_TOLERANCE_CANDIDATE_DIRECTORY="$(mktemp -d)"
julia --project=.buildkite --startup-file=no \
  test/testbed_validation/classic_reference_workspace/stage_c_trajectory_bundle/derive_stage_c_tolerances.jl \
  "$STAGE_C_TOLERANCE_CANDIDATE_DIRECTORY/tolerances.toml" \
  "$CLASSIC_STAGE_C_EVIDENCE_ROOT" \
  test/testbed_validation/classic_reference_workspace/stage_c_trajectory_bundle/schema.toml \
  "$CLASSIC_STAGE_C_EVIDENCE_ROOT/issue-108-stage-c-ca-mer-v1/measurement_replay_receipt.toml" \
  "$CLASSIC_STAGE_C_EVIDENCE_ROOT/issue-108-stage-c-ca-wp1-v3/measurement_replay_receipt.toml" \
  "$CLASSIC_STAGE_C_EVIDENCE_ROOT/issue-110-gf-guy-stage-c-diagnostic-v2/measurement_replay_receipt.toml"
cmp "$STAGE_C_TOLERANCE_CANDIDATE_DIRECTORY/tolerances.toml" \
  test/testbed_validation/classic_reference_workspace/stage_c_trajectory_bundle/tolerances.toml
```

The contract SHA-256 is
`80b90e3ca60a525cdc1dfdfbad25bda7c2efea2ac7cf3a93a38f8abddcf55f5a`.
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

The earlier two-site acceptance receipts are not acceptance evidence for this
three-site contract. Fresh acceptance receipts must bind the contract SHA-256
above. The payloads remain external and non-redistributable; the checked code
contains only schemas, root-relative evidence identifiers, and hashes.
