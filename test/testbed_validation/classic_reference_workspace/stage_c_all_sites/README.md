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

The campaign configuration must set `contract_version = "stage_c_v1"`,
`stop_on_failure = true`, and an explicit `policy_inventory_path` naming the
tracked `all_sites/site_policy_inventory.toml` in the configured clean
checkout. The extraction plan must explicitly set `real_acceptance = true`;
missing or false acceptance controls are rejected before creating either
output root. Before creating either output root, the producer validates the
inventory's 59-site policy metadata and requires its byte SHA-256 to equal the
plan's `policy_inventory_sha256`. All site workspaces, TARs, and receipts must
remain outside the repository. Run the campaign from the repository root with:

```sh
julia --project=.buildkite --startup-file=no \
  test/testbed_validation/classic_reference_workspace/stage_c_all_sites/run_real_campaign.jl \
  /absolute/path/to/campaign-config.toml
```

`stage_c_archive_consumer.jl` is the independent second-pass gate. It rejects
unsafe or unexpected TAR members, verifies the outer and embedded receipts,
validates the bundle, and reruns the Julia callback from the packed bytes.
Run it only after the producer reports 59 packed sites and no failures. The
receipt destination must be new and outside the producer's archive root:

```sh
julia --project=.buildkite --startup-file=no \
  test/testbed_validation/classic_reference_workspace/stage_c_all_sites/run_stage_c_archive_consumer.jl \
  /absolute/path/to/campaign-config.toml \
  /absolute/path/to/independent-audit/strict-consumer-receipt.toml
```

The command requires the exact checked 59-site policy inventory and its hash,
a complete producer summary and package inventory, and exactly 59
TAR/outer-receipt pairs in plan order. The producer summary and package
inventory must contain `plan_sha256` and
`campaign_config_sha256` values matching the files supplied to the consumer,
and both must carry `producer_repository_commit` exactly equal to the verified
configuration commit. The producer requires that configured commit to equal
the actual repository `HEAD` and refuses any tracked or untracked checkout
change before site work begins.
The summary must bind the package inventory by path and SHA-256 and reproduce
its exact ordered package records. Every record's archive/receipt hash and byte
count is revalidated against the packed files.
The consumer validates the producer commit as an ancestor of its checkout; the
two commits are recorded separately because the audit implementation may be
committed after the producer run.

The configuration must also name the promoted Stage B all-site acceptance
report and its exact SHA-256. The consumer independently verifies its canonical
59-site inventory, 57 active mineral classifications, CA-Mer/CA-WP1 inactive
lineage, approval status, archive inventory, package receipts, and package
hashes. For all 57 mineral sites it then compares the exact bytes and dates of
the 66 shared raw source fields. This uses the checked Stage B trajectory-to-raw
name mapping, including `static.delzw` to every daily `initial.delzw`; the four
derived trajectory audits are outside this source-field denominator. CA-Mer and
CA-WP1 remain lineage-only here because their specialized Stage C pathways are
active while Stage B classified the mineral kernel as inapplicable.

Every packed `field_activity.toml` is validated against the 105-field schema.
Expected activity is evaluated per site from the validated static payloads and
the promoted Stage B activity authority. CA-Mer must be Bog/Sphagnum with peat
and moss active, CA-WP1 must be Fen/Sphagnum with peat and moss active, and all
57 other sites must be mineral with specialized paths inactive. Mineral
turbation is expected only when both the Stage C switch and promoted Stage B
activity say it is active. The receipt publishes expected and observed status
for every site/path pair, plus pathway site lists, counts, and an ordered
site/activity-report inventory hash. A misplaced, missing, or unexpected
activation is a hard failure.

The command fails before writing a receipt for missing, extra, substituted,
duplicated, reordered, unsafe, synthetic, or scientifically failing evidence.
A passing receipt records full coverage; the canonical policy, producer
config, plan, summary, schema, and tolerance hashes; distinct producer and
consumer commits; and a source-manifest hash covering the CLI, replay tooling,
Julia environment, and complete ClimaLand `src` tree. It also retains all five
scientific-gate statuses, state/checkpoint/flux maxima, compensated carbon
closure, daily and seasonal roundoff bounds and ratios, accumulated drift, and
the corresponding per-site archive, activity, chronology, and error evidence.
It additionally records the Stage B report and package-inventory hashes, exact
57-site/66-field comparison counts, zero maximum shared-field error, per-site
comparison inventory hashes, and the two inactive lineage package hashes.
