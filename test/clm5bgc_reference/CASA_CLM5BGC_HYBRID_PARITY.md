# Bounded CASA-CLM5BGC hybrid parity

The two-day, four-site harness is **hybrid-model validation of the CASA litter
boundary and downstream CLM5BGC component; it is not coupled-equilibrium
validation**. The four accepted sites and 96 half-hour records are fixed by the
forced-case output contract.

Ordinary package tests run a bounded synthetic trajectory through the public
`CASAPlantCLM5BGCSoilModel` lifecycle. At every step the mapped transported
input is replayed through the standalone CLM5BGC public step and the harness
checks all seven carbon pools, heterotrophic respiration, column inventory,
minimum pool value, carbon budgets, and checkpoint restart. Pool and
respiration criteria are the existing standalone replicating-mode tolerances;
the synthetic trajectory does not claim to be a Fortran reference.

Set `CLIMALAND_CASA_CLM5BGC_TWO_DAY_BUNDLE` to an external issue-#86 reduced
bundle to enable the real fixture checks. The harness first runs the bundle's
`reduce_output.py validate` contract, which verifies the manifest, provenance,
SHA-256 digests, four natural-column identities, exact 96-by-20 products,
transported CASA boundary, zero direct input, and finite environmental
drivers. It then checks the recorded seven-pool trajectory, respiration,
inventory, minimum, and consecutive-step column budget.

The reduced bundle intentionally records the accepted restart digest rather
than duplicating the full restart, and a CASA litter tape cannot reconstruct a
plant state or its held daily drivers. A complete public integrated rerun must
therefore also set `CLIMALAND_CASA_CLM5BGC_PLANT_PROVIDER` to a Julia provider
backed by the independently validated CASA checkpoint, forcing, and accepted
CLM restart. The file must define
`hybrid_site_setup(site, reference)`, returning a named tuple with the public
integrated `model` and an `initialize_state!(Y)` callback; the model's
prescribed drivers must read the same end-of-step environmental records in
`reference`. Until those external scientific assets exist, the harness reports
that upstream regeneration is blocked and does not infer plant state from the
litter tape or claim that the real integrated trajectory ran.

A completed external run writes
`casa_clm5bgc_two_day_hybrid_report.toml` (schema
`climaland-casa-clm5bgc-hybrid-parity-v1`) under
`CLIMALAND_CASA_CLM5BGC_HYBRID_OUTPUT`, or
`casa_clm5bgc_two_day_results/` by default. It records the forced-output
manifest digest, fixed site order and tolerance source, per-pool Fortran and
standalone-coupling errors, respiration and inventory errors, minimum pool,
maximum budget residual, and exact checkpoint-restart status. The checkpoint
itself is the standard ClimaLand HDF5 prognostic `FieldVector` at record 48;
the bounded test uses it transiently rather than treating it as reference
data.
