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
scripts/clm5bgc_env.sh          shared paths; source before anything else
scripts/hist_fields.sh          the history field lists, checked against source
scripts/create_tstep_case.sh    the timestep-frequency branch case
scripts/verify_tape_semantics.py  what a tape record means, established from data
namelists/<case>/               the exact namelists each case ran with
fixtures/                       small per-site files the test suite reads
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
