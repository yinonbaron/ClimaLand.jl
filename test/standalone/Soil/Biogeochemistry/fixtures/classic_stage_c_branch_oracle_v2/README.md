# CLASSIC Stage C branch-oracle fixture v2

This deterministic text-only fixture contains four one-day source-backed
CLASSIC branch cases. Every numeric record has source indices, round-trip
decimal text, and exact Float64 bits. No Julia-generated golden value appears
in the package.

`dynamic_bog_sphagnum.fixture` adds the `useStaticPeatDep=false` branch. The peat
pool changes during `updatePoolsHetResp`; after `updateMossC`, the driver calls
`peatDepth` on that post-pool carbon without resetting the pool, then calls
`peatDayEnd`. The validator proves peat carbon changed, reset correction is
exactly zero, final peat/soil depth equals the source `peatDepth` expression,
and layer-15 `delzw` equals `peatdep-zbot[14]`.

The retained cases cover static Fen+Sphagnum partial/deep water table,
Feather upland including the unconverted `socres_moss` pool update, and
no-moss mineral soil with exact-zero specialized fluxes and nonzero shared
turbation.

`audit_manifest.toml` is the complete contract for all 20 emitted meaningful
audit fields. Each entry binds the source record name, intended Julia field,
source-native shape/count, and units. Per-case active and exact-zero sets are
disjoint and exhaustive. The validator rejects any missing or extra audit,
checks every mapped count, and proves the stated activity semantics. Notably,
source `hetrsveg` has shape `(1,13)` because it excludes the LUC product
category, while `ltresveg`, `scresveg`, `humtrsvg`, and turbation deltas use
`(1,14,20)`. Source `socrestep` maps to total tile soil respiration, not a
peat-only diagnostic.
