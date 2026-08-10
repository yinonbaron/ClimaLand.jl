# CLASSIC Stage C trajectory bundle

`schema.toml` freezes the `stage_c_v1` replay contract. It contains all 101
raw Stage C fields plus four derived clamp and turbation conservation audits,
for exactly 105 fields. Derived fields are computed by the bundle generator
and are never presented as Fortran payloads.

`initial.delzw` is a daily outer-CLASS driver. Source tracing shows that
`classGather` reloads it from the fixed CLASS layer geometry on every step,
while `classScatter` does not retain the value produced by `peatDayEnd`.
Peat depth and soil depth remain recurrent Stage C state.

## Real two-site acceptance

The checked `tolerances.toml` is derived from fresh, non-perturbing CA-Mer
(365-day Bog/Sphagnum) and CA-WP1 (366-day Fen/Sphagnum) captures. Per-field
ceilings are ten times the maximum measured Float64 difference across those
two sites; fields measured exactly remain exact. Carbon closure and seasonal
drift use the compensated-roundoff analytic bound without a fixed floor.

Set `CLASSIC_STAGE_C_EVIDENCE_ROOT` to the external `replaceable/runs`
directory. Regenerate and validate the checked contract with:

```bash
julia --project=.buildkite --startup-file=no \
  test/testbed_validation/classic_reference_workspace/stage_c_trajectory_bundle/derive_stage_c_tolerances.jl \
  test/testbed_validation/classic_reference_workspace/stage_c_trajectory_bundle/tolerances.toml \
  "$CLASSIC_STAGE_C_EVIDENCE_ROOT" \
  test/testbed_validation/classic_reference_workspace/stage_c_trajectory_bundle/schema.toml \
  "$CLASSIC_STAGE_C_EVIDENCE_ROOT/issue-108-stage-c-ca-mer-v1/measurement_replay_receipt.toml" \
  "$CLASSIC_STAGE_C_EVIDENCE_ROOT/issue-108-stage-c-ca-wp1-v3/measurement_replay_receipt.toml"
```

The contract SHA-256 is
`10689686ad45a4df8a6b1109a4b44379d70e51ae0f3299190dec45f2b01673e1`.
The final seasonal acceptance receipts are:

- CA-Mer:
  `issue-108-stage-c-ca-mer-v1/stage_c_acceptance_receipt.toml`, SHA-256
  `ad5d7203d9452f6e952dc43fd6ec15bb31e0fbe8c7d74ad4ad4938da2fef7121`.
- CA-WP1:
  `issue-108-stage-c-ca-wp1-v3/stage_c_acceptance_receipt.toml`, SHA-256
  `10f94c3f6b757d628cb82e3a452bac30fdbe37e2d0bb4ce1f94674019357fe36`.

Both receipts report complete state, checkpoint, diagnostic, lifecycle, and
carbon-budget acceptance. The payloads remain external and
non-redistributable; the checked code contains only schemas, root-relative
evidence identifiers, and hashes.
