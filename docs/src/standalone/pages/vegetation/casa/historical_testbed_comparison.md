# Historical coupled-biogeochemistry comparison at cell 10997

This workflow runs CASA vegetation coupled to each supported testbed soil
biogeochemistry configuration from an already spun-up state. It advances only
the 1901--2014 historical forcing and compares the Julia trajectory with the
Fortran evidence retained in immutable Representative artifacts. Running it
does **not** build or run Fortran, repeat a spinup stage, or change reference
data.

The executable walkthrough is
[Historical coupled biogeochemistry at a Representative site](@ref). For the
coupling equations and component interface, see
[Coupling CASA vegetation to soil biogeochemistry](@ref).

## Why cell 10997?

Cell 10997 is at 8.53 degrees north, 285 degrees east (75 degrees west), with
plant functional type 14. It belongs to both the 11-cell Core scope and the
80-cell Representative scope and is eligible for every configuration below.
The frozen selection metadata describes it as productive non-woody vegetation
and as the productive representative for PFT 14. Its historical mean GPP is
9.3135 g C m^-2 day^-1, so it exercises active plant--soil exchange rather
than a nearly dormant trajectory.

| Configuration | Spun-up state restored | Carbon output | Flux output | Nitrogen output |
|:--|:--|:--:|:--:|:--:|
| CASA-C | CASA plant and CASA soil C pools | plant, litter, microbial, slow, and passive pools | GPP, NPP, autotrophic and heterotrophic respiration, litter transfer | no |
| CASA-CN | CASA plant and CASA soil C/N pools, including mineral N | all CASA-C pools | C fluxes plus N deposition, fixation, uptake, mineralization, leaching, and gaseous loss | plant, litter, soil, and mineral N |
| MIMICS-C | CASA plant and MIMICS C pools | plant, litter, microbial, available, chemically protected, and physically protected pools | plant fluxes, litter transfer, microbial turnover, and respiration | no |
| MIMICS-CN | CASA plant and MIMICS C/N pools, including mineral N | all MIMICS-C pools | C fluxes plus MIMICS nutrient transfers and losses | plant, litter, microbial, protected, and mineral N |
| CORPSE-C | CASA plant, fixed CORPSE cohorts, cumulative fields, and original-carbon bookkeeping | plant and cohort-resolved soil pools | plant fluxes, decomposition, protected-C transfer, rhizosphere and bulk respiration | no |

Model-specific soil pools are shown separately in the tutorial. They should
not be interpreted as equivalent merely because they appear in the same
figure or table. Cross-model plots are limited to quantities with compatible
physical meanings: plant C, total soil C, GPP, autotrophic respiration, and
heterotrophic respiration. Pool plots use annual means for every model; flux
plots use annual totals. Nitrogen panels include only CASA-CN and MIMICS-CN.

## Historical boundary and time semantics

Each adapter verifies that cell 10997 is in the immutable Representative
scope, resolves its own reference artifact, and restores the boundary handed
to the historical stage after all model-specific spinup handoffs and passive
or bookkeeping restorations. A C-only state is never used to initialize a CN
configuration, and CASA, MIMICS, and CORPSE states are not interchangeable.

The forcing file contains 114 no-leap years, 1901 through 2014. `LegacyDaily`
means one ordered 86,400-second Forward Euler update per forcing record, with
the same daily cache/update ordering used by the archived testbed workflow.
It is a compatibility mode for this comparison, not a recommendation about
the timestep or integration method for new scientific experiments.

Julia pool diagnostics use kg C m^-2 and, for CN models, kg N m^-2. Daily
rates use kg C or N m^-2 s^-1; annual totals use kg C or N m^-2 year^-1.
The CORPSE retained reference stores some reduced quantities in g C m^-2 or
g C m^-2 year^-1; its comparison adapter performs the documented unit
conversion before applying the policy.

## Immutable artifacts and provenance

The bindings live in
`test/testbed_validation/validation/Artifacts.toml` and point to the
`representative-linux-v1` release. Artifact installation verifies the archive
SHA-256 and Julia's artifact system verifies the unpacked Git tree. The
workflow also verifies each payload manifest before loading it.

| Binding | Git-tree SHA-1 | Download SHA-256 |
|:--|:--|:--|
| `representative_forcing` | `40bfe53967c9fa3bd25d82d862f7e0e6d5196df3` | `b28ef777cf49d3b64c2bbf0ce5f4edeee98e142c6c5edc9ba697d77ab9782550` |
| `representative_casa_c_reference` | `701afc982e84c82c51c020b5f177cc4dee5e5a03` | `4241bd003a3b4fb50d7a3eade9723d655b122f3ac58905fae5fe4f27f83aaf27` |
| `representative_casa_cn_reference` | `a3a4bfca744162bd550cf27c1f9a581d735f1c4c` | `e1a8e58f39ef7a51bc38f0fc2a017ca1531c508648da486416079e2fc3b2ee7e` |
| `representative_mimics_c_reference` | `0ea35ac9cf7fbc833c1d67fce3642b340e9dd805` | `9e20d077534e85c032d202fe956af8291baf9fe4d2702fd033e7101fdfed8171` |
| `representative_mimics_cn_reference` | `d4c30559c61fcbb6a6ee23249f25c40bc722534c` | `b5fb1e74fdea98607bd530eb615850991f85380fc99e2df53c45defebddf6beb` |
| `representative_corpse_reference` | `1426e867e98d06206142ee2b9643ca6f80c27fd6` | `afee167571ee50643f5f584cc5864e2a2d46435e754d3cf9cae417116da40b87` |

The forcing payload `forcing_1901_2014.nc` has SHA-256
`7f78f6ac31e58466b6e85667b64f8a9b85b1b4403a910b982eddfb0d7e0b38d3`.
The machine-readable result records the resolved artifact hashes, payload
paths and hashes, selected boundary, site metadata, and the statement that no
Fortran or spinup stage was executed.

## Comparisons and tolerances

The workflow does not invent a tutorial-specific tolerance. It loads the
published variable-aware policies from:

- `comparison_policy.toml` and the CASA full-grid calibration manifests;
- the MIMICS-C and MIMICS-CN boundary and historical calibration manifests;
- `corpse_c_representative_calibration.toml`.

For every retained pair, acceptance has the form
`abs(Julia - Fortran) <= atol + rtol * abs(Fortran)`. Non-finite values at an
eligible cell fail. State pools use annual means and/or end-of-year values;
fluxes use annual totals. The artifacts also retain fixed daily samples and
final-state or stage-boundary evidence. Carbon budgets are reported for all
models and nitrogen budgets for CN models. The compact tutorial table reports
the observed error, applicable `atol` and `rtol`, and pass/fail result for
each retained comparison rather than reducing unlike pools to one score.

Retained evidence is intentionally smaller than a complete daily archive.
For example, policies use selected daily windows or fixed days plus annual
reducers and final-state evidence. This limits what can be diagnosed after
the fact, but does not weaken the listed comparisons. In particular, the
current CASA-C artifact retains the fresh-Fortran final state but not a
fresh-Fortran daily or annual historical series; its report marks those two
coverage fields false instead of substituting native or regenerated data. For
CORPSE, the fresh Fortran Representative artifact is authoritative. The older
unreproducible legacy mean is recorded only with an `informational_only`
status and is never compared, used as an oracle, or made an acceptance
condition.

## Run the tutorial

From the repository root, instantiate the simulation environment once:

```sh
julia --project=.buildkite -e 'using Pkg; Pkg.instantiate()'
```

Then run the tutorial:

```sh
julia --threads=1 --project=.buildkite docs/src/tutorials/integrated/historical_testbed_comparison.jl
```

The command runs all five configurations serially for cell 10997. Artifact
installation and Julia compilation can make the first invocation noticeably
slower; the 114-year trajectories themselves can also take several minutes.
The pinned CORPSE oracle requires one Julia thread; the entry point also sets
the BLAS thread count to one before any simulation starts.
The output directory contains one subdirectory per model, NetCDF diagnostics,
machine-readable TOML comparison reports, a common-quantity figure, a
model-specific-pool figure, a CN nitrogen figure, a Julia--Fortran annual-mean
soil-carbon time-series figure, and a compact comparison table.

If artifact resolution fails, check that the machine can reach the release
URL, that the depot is writable, and that
`test/testbed_validation/validation/Artifacts.toml` has not been locally
modified. Do not replace a missing artifact by running Fortran or regenerating
spinup. Restore or install the pinned artifact and rerun the same command.
Checksum or manifest errors indicate a corrupt or incompatible payload and
must remain hard failures.
