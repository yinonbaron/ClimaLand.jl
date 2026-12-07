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

The bounded scientific fixture remains external under
`/work/$USER/climaland-casa-clm5bgc`; it is not committed to Git. This explicit
storage policy supersedes issue #87's original checked-in-fixture criterion so
large CASA tapes and reference products do not consume the repository's home
filesystem. Ordinary CI retains the synthetic lifecycle coverage described
above, while real acceptance remains checksummed and fail-closed under `/work`.

The reduced bundle carries compact per-site pool states extracted from the
accepted year-21 restart; it records the full restart digest without
duplicating that 576 MiB source. The checked-in
`casa_forced_case/hybrid_site_provider.jl` is used automatically. It verifies
the #85 manifest's pinned CASA provider, checkpoint, coverage grid, and
role-preserving forcing hashes, reconstructs the public
`CASAPlantCLM5BGCSoilModel`, and prescribes the reduced Fortran drivers at
their recorded endpoints. `CLIMALAND_CASA_CLM5BGC_PLANT_PROVIDER` remains an
explicit development override, not a requirement for the production path.
Missing or changed scientific assets fail the run; the harness does not infer
plant state from litter fluxes and does not claim that real parity ran until
the #85 tape and #86 bundle exist.

A completed external run writes
`casa_clm5bgc_two_day_hybrid_report.toml` (schema
`climaland-casa-clm5bgc-hybrid-parity-v1`) under
`CLIMALAND_CASA_CLM5BGC_HYBRID_OUTPUT`, or under
`/work/$USER/climaland-casa-clm5bgc/issue87_two_day_hybrid` by default. It
records the forced-output manifest digest, fixed site order and tolerance
source, per-pool Fortran and
standalone-coupling errors, respiration and inventory errors, minimum pool,
maximum budget residual, and exact checkpoint-restart status. The checkpoint
itself is the standard ClimaLand HDF5 prognostic `FieldVector` at record 48;
the bounded test uses it transiently rather than treating it as reference
data.
