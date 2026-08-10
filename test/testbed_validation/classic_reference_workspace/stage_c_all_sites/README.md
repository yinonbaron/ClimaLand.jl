# CLASSIC Stage C all-site acceptance

This subtree extends the generic sequential extraction and safe-packing engine
with the `stage_c_v1` scientific contract. It does not alter the published
Stage B receipt or applicability semantics.

For every site, `run_real_campaign.jl`:

1. runs the Stage C instrumented Fortran executable for the oracle's first
   complete calendar year;
2. verifies exact non-perturbation across all 57 NetCDF outputs;
3. seals the 101 raw fields into the 105-field trajectory bundle;
4. advances the Julia model through its public daily callback without replacing
   recurrent state;
5. evaluates all state, checkpoint, flux, and compensated-budget gates using
   the checked Stage C tolerance contract; and
6. packs and hashes the site before starting the next one.

The campaign configuration must set `contract_version = "stage_c_v1"` and
`stop_on_failure = true`. All site workspaces, TARs, and receipts must remain
outside the repository. Run the campaign from the repository root with:

```sh
julia --project=.buildkite --startup-file=no \
  test/testbed_validation/classic_reference_workspace/stage_c_all_sites/run_real_campaign.jl \
  /absolute/path/to/campaign-config.toml
```

`stage_c_archive_consumer.jl` is the independent second-pass gate. It rejects
unsafe or unexpected TAR members, verifies the outer and embedded receipts,
validates the bundle, and reruns the Julia callback from the packed bytes.
