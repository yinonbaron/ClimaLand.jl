# CLASSIC Stage D1 trajectory bundle

The `stage_d1_v1` bundle contains the sealed 332-field daily call snapshot,
one derived intercall litter-nitrogen delta, four inherited Stage C
conservation audits, and five independently recomputed nitrogen-budget
residuals. Its 342-field ordering and metadata are frozen by `schema.toml`.

Plant nitrogen crosses the transition as forcing and reference output. The
recurrent state consists of the Stage C carbon state plus six soil-owned
nitrogen pools. Acceptance uses `spinfast=1` mineral soil without moss; the
moss whole-system nitrogen budget remains deferred.

Generate the accepted DE-Hai 2000 bundle into a fresh external path with:

```bash
julia --project=.buildkite --startup-file=no \
  test/testbed_validation/classic_reference_workspace/stage_d1_trajectory_bundle/generate_accepted.jl \
  /fresh/external/issue-111-stage-d1-trajectory-v1 \
  /fresh/external/issue-111-stage-d1-publication-receipt.toml
```

The second argument is the required `PUBLICATION_RECEIPT` output path.
The production entry point pins sealed raw-evidence receipt SHA-256
`f4609a100cd6f73f14127d4f714b15e7c3bab05290bc718ebc44d0929b5a18a8`.
The reusable generator verifies the seal, records its hash in the portable
bundle, validates the moved bundle, and seals the publication receipt. It does
not overwrite an existing destination or receipt.
