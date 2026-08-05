# CLM5BGC reference

Tooling that produces the CLM5 soil biogeochemistry reference the ClimaLand
CLM5BGC translation is validated against, and the small fixtures the test suite
uses. The reference itself (tens of GB) lives outside the repository; everything
needed to regenerate it lives here.

This extends the existing CLM5 *soil physics* reference at
`~/clm5_soil_reference`, which supplies the environment fixes, the site
definitions, and the bundle format. Read that project's `README.md` first: the
machine setup (§3.1), the four reference columns (§2) and the branch-versus-
continuation constraint (§3.2) are not repeated here.

See [ADR 0001](../../docs/adr/0001-instrumented-cesm-reference-for-clm5bgc.md)
for why this reference exists at all, and `CONTEXT.md` for the vocabulary —
in particular the `levsoi` / `levgrnd` / `levdcmp` distinction and `soilpsi`
versus `SMP`, both of which appear throughout.

## 1. Layout

```
clm5bgc_external_inputs.patch      the CLM instrumentation (§6)
scripts/clm5bgc_env.sh             shared paths; source before anything else
scripts/hist_fields.sh             the history field lists, checked against source
scripts/create_tstep_case.sh       the timestep-frequency branch case (§2)
scripts/verify_tape_semantics.py   what a tape record means, from data (§3)
scripts/create_singlepoint_cases.sh  the PTS_MODE cases (§5)
scripts/compare_singlepoint_global.py  single-point versus global (§5)
scripts/apply_patch.sh             install the patch into a case's SourceMods
scripts/create_instrumented_case.sh  the patched case (§6)
scripts/verify_external_inputs.py  aggregate closure checks (§6)
scripts/create_production_case.sh  the production window (§7)
scripts/extract_bgc_columns.py     global tape -> per-site columns
scripts/extract_carbon_fixtures.py bounded natural-column fixtures for #76
scripts/assemble_bgc_bundle.sh     build the bundle and its manifest
scripts/validate_bgc_bundle.py     internal-consistency checks on the bundle
scripts/test_reference_tools.py    synthetic extraction and closure tests
namelists/<case>/                  the exact namelists each case ran with
fixtures/                          small per-site files the test suite reads
```

## 2. The timestep-frequency case

`CLM5BGCREF_f19_tstep` is a **branch** of the 20-year `CLM5REF_BgcCrop_f19`
spinup at model date `0021-01-01`. It must be a branch: CLM stores the
history-tape configuration inside the restart and rejects a change to it on a
continuation (`histFileMod.F90:4065`, guarded by `is_restart()`, which is true
only for `nsrContinue`). A branch starts from the same restart and is free to
define new tapes, while preserving the full prognostic state and the forcing
sequence.

Regenerate with:

```bash
bash scripts/create_tstep_case.sh --days 2
```

### Configuration

| | |
|---|---|
| Model | CESM 2.1.5, `release-clm5.0.37` (commit `547ae9643`) |
| Compset | `I1850Clm50BgcCrop` |
| Resolution | `f19_g17` (1.9° × 2.5°, 96 × 144) |
| Timestep | `dtime = 1800` s |
| Soil column | `soil_layerstruct = '20SL_8.5m'` |
| Vertical axes | `nlevsoi = 20`, `nlevgrnd = 25`, `nlevdecomp = 20`, `nlevdecomp_full = 25` |
| Decomposition | `use_century_decomp = .true.`, `use_vertsoilc = .true.` |
| Nitrogen | `use_cn = .true.`, `use_nitrif_denitrif = .true.`, `use_fun = .true.` |
| Methane | `use_lch4 = .true.` — so `o_scalar` is a `ch4Mod` internal (ADR 0002) |
| Crop | `use_crop = .true.` |
| Bedrock | `use_bedrock = .true.` |
| Spinup state | `spinup_state = 0` (not accelerated); 20 years from the published 1850 f09 BgcCrop state, regridded by `use_init_interp` |
| Initial state | branch from `CLM5REF_BgcCrop_f19.clm2.r.0021-01-01-00000.nc` |

`use_fun = .true.` means `FPG` is never registered as a history field, and
mineral N deposition and fixation go to `smin_nh4_vr` rather than `sminn_vr`.

### Tapes

| Tape | Frequency | Subgrid | Precision | Purpose |
|---|---|---|---|---|
| `h0` | monthly | gridcell | single | CLM's default BGC field set: context, and the published column totals |
| `h1` | **every timestep** | **CLM column** | **double** | the driver tape and the reference trajectory |
| `h2` | every timestep, instantaneous | CLM column | double | verification only |
| `h3` | daily mean | CLM column | double | verification only |

Two choices differ from the soil-physics reference and both are deliberate.

**`hist_dov2xy = .false.` on the timestep tapes.** With `use_crop = .true.` a
gridcell holds a natural-vegetation soil column *and* separate crop columns,
each carrying its own carbon and nitrogen state. At the `temperate_freezethaw`
site the crop landunit is 29.4% of the gridcell across three columns, so the
gridcell mean is not any soil column and cannot serve as a single-column
reference. The column counts at the four reference cells, from the spinup
restart:

| Site | Columns in cell | Natural-vegetation weight | Crop weight |
|---|---|---|---|
| `temperate_freezethaw` | 14 | 0.701 | 0.294 (3 columns) |
| `semiarid_drydown` | 15 | 0.954 | 0.044 (4 columns) |
| `wet_tropical` | 6 | 1.000 | 0.00002 |
| `boreal_permafrost` | 1 | 1.000 | — |

Writing on the CLM column also puts the tape on the same subgrid axis as the
restart, which is where the translation's initial condition comes from.

**`hist_ndens = 1` on the timestep tapes** writes double precision. The
acceptance criterion for a driven comparison is eps-level agreement, so a
single-precision tape would set the floor rather than the model.

## 3. What a tape record means

`verify_tape_semantics.py` establishes this from the data rather than asserting
it. Run it against a completed short run:

```bash
RD=/gpfs01/work/yinonmb/CESM2/scratch/CLM5BGCREF_f19_tstep/run
$CLM5BGC_PYTHON scripts/verify_tape_semantics.py \
  --rundir $RD --case CLM5BGCREF_f19_tstep --days 2 \
  --initial-restart $RD/CLM5REF_BgcCrop_f19.clm2.r.0021-01-01-00000.nc
```

Measured on the 2-day run (2026-07-30), every check passed:

| Check | Result |
|---|---|
| One record per timestep | 96 records for 2 days at `dtime = 1800` |
| Averaging window | exactly 1800.000000 s on every record |
| `'A'` record equals `'I'` record | bit-identical for `SOIL1C_vr`, `LITR1C_vr`, `TSOI`, `HR_vr`, `T_SCALAR` |
| Records tile the day | mean of 48 `h1` records reproduces the `h3` daily mean to 1.5e-16 |
| State is end-of-timestep | `SOIL1C_vr` and `LITR1C_vr` at the end of day 1 equal the restart written at that instant **exactly** (relative difference 0.0 across all 40327 columns) |
| State is not beginning-of-timestep | first record differs from the initial restart by up to 2.2 gC/m³ |
| Fluxes are per-step | `HR_vr` is not monotonically increasing across records |

The end-of-timestep result is exact rather than within a tolerance because the
tape is written on the CLM column at double precision: the tape and the restart
are then literally the same numbers.

**Contract for anything driven by this tape:** a record at time *T* holds the
state at the end of the timestep that ended at *T*, and the flux averaged over
that single timestep — that is, that timestep's flux. A translation stepping
from record *k* to record *k+1* should apply the fluxes reported at *k+1*.

## 4. Storage

Measured on the 2-day global run:

| Tape | Per simulated day | Per simulated year |
|---|---|---|
| `h1` (driver tape) | 9.35 GiB | 3.34 TiB |
| `h2` (verification) | 1.53 GiB | 0.55 TiB |
| `h3` (verification) | 0.04 GiB | 0.01 TiB |

A global year of the driver tape is not storable, which is what motivates the
single-point production window and the equivalence measurement that justifies
it (ADR 0001).

## 5. Single-point mode: measured, and rejected

ADR 0001 planned the long driven comparison as four `PTS_MODE` single-point
cases, on the assumption — to be measured — that a single-point column
reproduces the corresponding column of the global run. It was measured. It does
not, and in this CLM version it cannot even be set up as specified.

### Configuration differences forced by single-point mode

**1. It cannot be started from the global spun-up state.** A branch is
impossible: a branch reads the global restart on the global column
decomposition, and a single-point case has a different, much smaller column
list. The documented alternative, `finidat` + `use_init_interp`, aborts. It gets
as far as matching every output subgrid element to exactly one input element and
then dies setting up the multi-level interpolators, reading `COL_Z` back from
its own destination template:

```
NetCDF: Start+count exceeds dimension bound
pio_support::pio_die: pionfget_mod.F90:289
  initInterp2dvar.F90:185 <- initInterpMultilevelContainer.F90:274
```

It fails identically at all four sites and under both `init_interp_method`
values, `general` and `use_finidat_areas`.

**2. The active river and glacier components abort the coupler.** With the
reference compset's `MOSART` and `CISM2`, a `PTS_MODE` run dies because those
components remain on the full 13824-cell grid while the land is one cell:

```
MCT::m_SparseMatrixPlus:: FATAL -- length of vector y different from row count
of sMat.  Length of y = 1   Number of rows in sMat = 13824
```

Stubbing them (`SROF`, `SGLC`) fixes it, but that is a different compset from
the one the spinup and the global reference ran.

**3. The atmospheric forcing is not the same.** With the cases run cold and with
stub river and glacier — the only way they run at all — the forcing echoed back
by CLM at the natural-vegetation soil column, over the same 2-day window,
compared against the same column of the global run:

| Field | temperate | semi-arid | wet tropical | boreal |
|---|---|---|---|---|
| `RAIN` | identical | identical | 2.7e-04 mm/s | identical |
| `SNOW` | 1.1e-05 mm/s | identical | identical | 2.1e-05 mm/s |
| `TBOT` | 2.09 K | 1.75 K | 1.88 K | 3.35 K |
| `QBOT` | 4.6e-04 kg/kg | 5.1e-05 | 1.9e-03 | 8.9e-05 |
| `WIND` | 0.32 m/s | 0.16 m/s | 0.22 m/s | 0.39 m/s |
| `FSDS` | 154 W/m² | 264 W/m² | 255 W/m² | 5.3 W/m² |
| `FLDS` | 13.1 W/m² | 3.0 W/m² | 4.9 W/m² | 6.8 W/m² |
| `PBOT` | 192 Pa | 73 Pa | 49 Pa | 233 Pa |

Precipitation is bit-identical at three of four sites, so DATM's remapping of
the precipitation stream to a single point is exact there. The state variables
are not: up to 3.35 K in air temperature.

This is an **upper bound** on the interpolation difference rather than an
isolated measurement of it, because the cases also differ by a cold start (the
DATM stream time-interpolation state is restored from the restart on a branch
and begins afresh on a cold start) and by the stub components. Separating those
would require fixing blocker 1 first.

### Recommendation

**Fall back to a shorter global-only window.** Even the upper bound above is
orders of magnitude larger than the eps-level agreement the parity criterion
needs, so a single-point tape could not stand in for the global column even if
blocker 1 were fixed; and blocker 1 means the single-point case cannot start
from the reference state at all. A global window is bounded by storage rather
than by fidelity, and at 42 GiB per simulated day of instrumented tape (§7)
a window of days to weeks is affordable on this filesystem.

Re-run the measurement after any configuration change with:

```bash
bash scripts/create_singlepoint_cases.sh --days 2
$CLM5BGC_PYTHON scripts/compare_singlepoint_global.py \
  --global-rundir $CESM_SCRATCH/CLM5BGCREF_f19_tstep/run \
  --global-case CLM5BGCREF_f19_tstep \
  --pts-rundir-root $CESM_SCRATCH \
  --sites $CLM5REF_ROOT/scripts/sites.json
```

Note that CLM echoes the atmospheric forcing at **column** level, not gridcell
level, when `hist_dov2xy = .false.`. Selecting by gridcell index on a column
axis silently compares two unrelated columns; the comparison script selects the
natural-vegetation soil column explicitly.

## 6. The instrumentation patch

`clm5bgc_external_inputs.patch` adds the soil biogeochemistry input boundary to
CLM's history output. None of these fluxes is registered as a history field in
stock CLM at any frequency, which is the single reason the existing reference
cannot force an offline translation.

Apply it to a case with:

```bash
bash scripts/apply_patch.sh /path/to/case      # install into SourceMods/src.clm
bash scripts/apply_patch.sh                    # check it applies, install nothing
```

The CESM sandbox is never modified: the affected files are copied out, patched,
and installed into the case's `SourceMods/src.clm`. Verified to apply cleanly to
`release-clm5.0.37`.

### What it adds

**Two aggregate arrays per species, split by CLM's code path**, per pool and per
layer, in `gC/m^3/s` and `gN/m^3/s`:

| Field | Path |
|---|---|
| `<POOL>C_EXT_TRANSP_vr`, `<POOL>N_EXT_TRANSP_vr` | accumulated into `decomp_[cn]pools_sourcesink_col`, which `SoilBiogeochemLittVertTransp` consumes as the right-hand side of the implicit transport solve |
| `<POOL>C_EXT_DIRECT_vr`, `<POOL>N_EXT_DIRECT_vr` | written straight into `decomp_[cn]pools_vr_col`, bypassing the solve |

The transported aggregate is a **snapshot** of the source-sink array at the
point in `C/NStateUpdate1` where it holds external inputs and nothing else, so
it needs no enumeration of contributing terms and cannot miss one. The direct
aggregate accumulates at every site that writes pool state from outside the
module: dynamic landuse (`C/NStateUpdateDynPatch`), gap mortality and harvest
(`C/NStateUpdate2`, `2h`), and fire (`C/NStateUpdate3`) — including fire
combustion out of the pools, as a removal.

Aggregating within a path is exactly lossless. Aggregating across paths would
move the gap-mortality and fire inputs into a solve they never entered. See
[ADR 0003](../../docs/adr/0003-two-path-litter-inputs.md); do not merge them.

**`SMINN_EXT_INPUT_vr`** carries the external mineral nitrogen input —
deposition, fixation, fertilization — with its vertical profile already applied.
That is an input to `smin_nh4_vr`, not to a decomposing pool, so it is neither
of the two paths.

The direct-path accumulators are reset in `DynamicAreaConservation`, not in the
flux types' `SetValues`. `SetValues` runs at the top of `CNDriverNoLeaching`,
which is *after* the dynamic-landuse contribution has been applied, and would
zero it away.

The instrumentation is diagnostic-only: it reads state CLM already computes and
never writes back into it.

### Fields requested rather than patched

Several vertically resolved diagnostics already exist in CLM but are registered
`default='inactive'`. They are requested by namelist (`hist_fields.sh`), not
patched in: `FPI_vr`, the per-transition cascade respiration and transfer fluxes
(C and N), the per-transition mineralization/immobilization fluxes, the
transport tendencies, leaching, fire loss, `NDEP_PROF`, `NFIXATION_PROF`,
`SOM_ADV_COEF`, `SOM_DIFFUS_COEF`, and **`SOILPSI`**.

`SOILPSI` is the quantity that drives `W_SCALAR`: MPa, computed from **liquid
water only**, clamped to [-15, 0], on `levgrnd`
(`HydrologyNoDrainageMod.F90:447-467`). The `SMP` field CLM writes by default is
`smp_l`: mm, and it does not distinguish ice from water. They are different
variables and must never be substituted for one another. Measured on the
instrumented run: `SOILPSI` spans [-15.0000, -0.0002] MPa while `SMP` spans
[-1.0e+08, -10.1] mm.

Two naming traps, both confirmed against output:

- CLM builds history field names into a `character(24)`, so
  `<POOL>C_TNDNCY_VERT_TRANSPORT` is **truncated** to
  `<POOL>C_TNDNCY_VERT_TRANS`. The truncated form is what must be requested.
- `SOYFIXN_TO_SMINN` is registered only when `use_crop .and. .not. use_fun`.
  This configuration has `use_fun = .true.`, so the field does not exist and
  requesting it aborts the run in `htapes_fieldlist`. Under FUN soybean fixation
  goes to the plant, so the flux is identically zero.

### Verification

`verify_external_inputs.py` closes the aggregates against quantities CLM
computes by a different route, so a missing term cannot pass silently. Measured
on a 1-day global instrumented run:

| Check | Result |
|---|---|
| All 29 instrumented fields present | pass |
| Coverage | finite on exactly the 17843 columns where CLM runs decomposition, matching `T_SCALAR` and `FPI_vr` exactly |
| Pool mass closure, layers 1-6 | **0 exceedances of 5,031,726 points, for all seven carbon and all seven nitrogen pools**; median carbon relative residual 3.5e-17 |
| Pool mass closure, layers 7-20 | worst absolute residual 1.8e-02 gC/m³, i.e. 2e-07 of the pool |
| Mineral N input | depth integral reconciles against `NDEP_TO_SMINN`, `FERT_TO_SMINN` and `FFIX_TO_SMINN` through CLM's own published profiles |
| `SOILPSI` is `soilpsi` | clamped to [-15, 0] MPa, and distinct from `SMP` |

The residual in the deep layers is not an instrumentation error, and the reason
matters for the translation. `SoilBiogeochemLittVertTranspMod.F90:482-486` moves
carbon that leaked below `nbedrock` back into the bedrock layer **after**
`trcr_tendency_ptr` has been computed, so the published transport tendency does
not include that correction. Failures begin at layer 7 and vanish by layer 20,
with none at all in layers 1-6 — exactly where bedrock interfaces sit. **A
translation must apply the bedrock correction itself rather than trusting
`*_TNDNCY_VERT_TRANS`.**

## 7. The production window and the bundle

Following §5's recommendation the production window is global.

```bash
bash scripts/create_production_case.sh --days 10
bash scripts/assemble_bgc_bundle.sh --extract
```

Cost of the instrumented timestep tape, measured: **42 GiB per simulated day**
globally, so a 10-day window is about 420 GiB of raw tape. The raw tape is
disposable; the bundle, a few hundred MB, is the deliverable.

The 10-day production run completed on 2026-07-30. It produced ten daily `h1`
files of 44,296,180,072 bytes each from the branch restart at `0021-01-01`.
The portable bundle was assembled on 2026-08-05 at
`$CLM5REF_ROOT/bundle_clm5bgc`: 40 daily site extracts, four restart extracts,
and the supporting provenance files occupy 160,186,247 bytes in 68 files
(including the manifest). The internal-consistency validator passed for all
four sites and all 67 payload checksums in `MANIFEST.txt` verify.

The bundle serves two roles that must not be conflated. As a **driver tape** it
supplies the prescribed drivers and both external input paths that force the
translation. As a **reference** it supplies the pool trajectories the
translation is compared against. Both come from the same run; they are different
uses of it.

The **initial condition is neither**. It comes from the restart, which carries
every pool at double precision on the CLM column, rather than from the tape.
`extract_bgc_columns.py` subsets the restart alongside the tape for exactly this
reason.

### What the bundle contains

```
bundle_clm5bgc/
  columns/clm5bgcref_<site>.h1.NNN.nc   timestep tape, all CLM columns of the cell
  columns/clm5bgcref_<site>.restart.nc  initial condition, double precision
  clm5_soil_parameters.nc               per-layer soil parameters and layer geometry
  clm5bgc_external_inputs.patch         the instrumentation that produced it
  namelists/<case>/                     the exact namelists the run used
  scripts/                              copies of the scripts that produced this
  sites.json, README.md
  MANIFEST.txt                          SHA-256 of every file
```

Every field carries a `clm_vertical_axis` attribute (`levsoi`, `levdcmp` or
`levgrnd`) and a `clm_subgrid_axis` attribute (`gridcell`, `column` or `pft`),
because neither is uniform across the tape and both are load-bearing: carbon
pools are on `levsoi`, nitrogen pools on `levdcmp`, `TSOI` and `SOILPSI` on
`levgrnd`.

Verify integrity after copying with the command printed in `MANIFEST.txt`, and
re-run `validate_bgc_bundle.py` to confirm completeness, carbon-pool mass
closure, external mineral-N input reconciliation, finite values, physical
bounds, and the initial-condition relationship.

### Small carbon-only fixtures

The full per-site bundle remains too large for ordinary package tests. Extract
a bounded fixture for issue #76 from the first production tape file with:

```bash
$CLM5BGC_PYTHON scripts/extract_carbon_fixtures.py \
  --rundir $CESM_SCRATCH/CLM5BGCREF_f19_prod/run \
  --case CLM5BGCREF_f19_prod \
  --sites $CLM5REF_ROOT/scripts/sites.json \
  --restart $CESM_SCRATCH/CLM5REF_BgcCrop_f19/run/CLM5REF_BgcCrop_f19.clm2.r.0021-01-01-00000.nc \
  --out fixtures/carbon_parity --steps 4
```

Each site receives a four-timestep carbon driver file and a double-precision
restart extract. Only the natural-vegetation soil column is retained; `WIND`
and `FSDS` are reduced to the site's 1×1 latitude/longitude cell. The selected
fields cover the seven carbon pools, both external-input paths, cascade and
transport fluxes, rate modifiers, soil and hydrologic drivers, and echoed
atmospheric forcing. The `--steps` bound is restricted to 1–48 so the fixture
cannot accidentally become a production-tape copy. The checked-in extraction,
its hashes, and the measured per-field criteria are documented in
`fixtures/carbon_parity/README.md`.

Run the synthetic tooling tests with:

```bash
$CLM5BGC_PYTHON scripts/test_reference_tools.py -v
```
