# CASA-forced CESM branch case

This directory owns the isolated two-day CESM experiment for issue #86. It
does not modify or rerun the frozen annual CLM5BGC reference. The case branches
from the accepted `0021-01-01` restart and installs all source changes under the
new case's `SourceMods/src.clm`.

## Boundary behavior

`stage_forcing.py` validates the four-site issue #85 manifest and tapes, pins
their checksums and the year-21 restart checksum, and emits the compact
`casa_litter_forcing.dat` runtime file. `CASALitterForcingMod.F90` matches the
four accepted f19 gridcell identities and the natural-vegetation landunit. At
each 1800-second endpoint it:

- replaces native vegetation-to-soil carbon with the corresponding tape record
  before CLM adds decomposition terms;
- retains native nitrogen state evolution only to produce the recorded Fortran
  FPI used by the carbon-only replay;
- leaves the implicit vertical transport solve and all environmental drivers
  active;
- requires `do_harvest = .false.` and suppresses dynamic-land-use soil writes on
  forced columns, so no native disturbance carbon reaches soil or product pools; and
- restores the post-transport carbon state after gap mortality, harvest, and
  fire, with the direct-path diagnostic reset to exact zero.

Unforced columns retain stock CLM behavior. The existing diagnostic patch is
installed first and remains a separate, unchanged file.

## Run

```bash
bash create_case.sh \
  --days 2 \
  --manifest /path/to/casa_litter_tape_manifest.toml
```

The launcher refuses a restart whose SHA-256 differs from the accepted local
year-21 restart. Use `--no-submit` to stop after the build.

`--days` accepts 1--365; issue #86 uses the two-day default. Ten-day and
annual modes write one 48-record history file per day so completed global
files can be reduced promptly under `/work` by
`package_forced_reference.py`.

The history tape uses CLM's every-timestep `A` mode. This does not average pool
states across a window: the pinned experiment in the parent reference README,
section 3, and `scripts/verify_tape_semantics.py` shows that `A` and `I` records
are bit-identical at this frequency, and that pool states equal the restart at
the record endpoint exactly. Fluxes are the mean over that single 1800-second
step. The reduced manifest records this evidence as part of its contract.

After the two-day run, create the portable reduced bundle:

```bash
$CLM5BGC_PYTHON reduce_output.py reduce \
  --history /path/to/CLM5BGCREF_f19_casa_forced.clm2.h0.FILE.nc \
  --casa-manifest /path/to/casa_litter_tape_manifest.toml \
  --forcing-provenance /path/to/casa_litter_forcing_provenance.json \
  --restart /path/to/CLM5REF_BgcCrop_f19.clm2.r.0021-01-01-00000.nc \
  --output-dir /path/to/casa_clm5bgc_two_day_bundle

$CLM5BGC_PYTHON reduce_output.py validate \
  /path/to/casa_clm5bgc_two_day_bundle/casa_forced_output_manifest.json
```

Consumers discover an accepted external bundle through
`CLIMALAND_CASA_CLM5BGC_TWO_DAY_BUNDLE`. The root contains the four natural
column products, four compact year-21 initial-pool files,
`casa_forced_output_manifest.json`, forcing provenance, and an `input/` copy
of the issue #85 manifest and tapes. The validator pins exact chronology,
identity, dimensions, required driver/state fields, input equality, zero
direct input, the accepted restart digest, and every product and initial-state
checksum.

## Bounded verification

```bash
$CLM5BGC_PYTHON test_tools.py -v
```

The synthetic test covers tape staging, unique case-local source transforms,
natural-column reduction, and standalone bundle validation. A scientific run
still requires the validated issue #85 CASA checkpoints and resulting four-site
tape bundle; those external assets are not synthesized by this workflow.
