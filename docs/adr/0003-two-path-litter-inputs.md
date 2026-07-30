---
status: accepted
---

# Aggregate the external litter inputs into two arrays, split by code path rather than by source process

The soil pools receive external carbon and nitrogen from roughly sixteen
separate flux terms — phenology, gap mortality, harvest, fire removal, dynamic
landuse, plus the nitrogen deposition, fixation, and fertilization inputs.
Instrumenting each one individually makes a large tape and requires the Julia
side to reassemble them in the correct order, which is a silent failure mode.
We therefore instrument aggregates. But we deliberately keep **two** aggregate
arrays rather than one, because CLM applies these inputs through two different
code paths:

- `decomp_cpools_sourcesink_col`, written only by `CNCStateUpdate1Mod`
  (phenology), is consumed by `SoilBiogeochemLittVertTranspMod` and enters the
  right-hand side of the implicit transport solve — these inputs are
  transport-coupled within the timestep.
- Gap mortality, harvest, fire, and dynamic landuse write directly into
  `decomp_cpools_vr_col` *after* the solve has run (`CNGapMortality` at
  `CNDriverMod.F90:606`, the solve at `:591`), bypassing transport entirely.

Aggregating *within* a path is exactly lossless: those terms are already summed
into the same array at the same point in the sequence, so their sum carries
everything the module ever sees. Aggregating *across* paths would move the
gap-mortality and fire inputs into the transport solve, which is a genuine
numerical change.

## Consequences

Twenty-eight fields (C and N, seven pools) rather than fourteen, and the Julia
`PrescribedDrivers` carries two input fields per pool which the temporal modes
apply at the two corresponding points in the sequence.

The magnitude of the error avoided is small but systematic. Transport is pure
diffusion — `som_adv_flux = 0` — with `som_diffus = 1e-4 m²/yr` and
`cryoturb_diffusion_k = 5e-4 m²/yr`, giving `D·dt/dz²` of 1.4e-5 to 7.1e-5 at
the 2 cm layer. A misrouted increment would gain or lose exactly one timestep of
that operator. It was kept separate anyway because it is a bias rather than
noise, it falls on CWD — the dominant input to the slowest pool — and the split
costs fourteen fields.

## Update: the bias, measured

The Julia side now applies each path where the reference does, and the
difference has been measured rather than argued. Over a 30-day driven case on
the reference geometry, collapsing the two arrays into one moves the profile by
2.6e-7 to 4.4e-7 relative across the transported pools.

One expectation above needs correcting. The bias does **not** fall on coarse
woody debris: CWD is the one pool `SoilBiogeochemLittVertTransp` does not
transport (`if (.not. is_cwd(s))`), so routing its input through the transport
step is the same arithmetic as applying it afterwards, and the measured
difference for CWD is 2.7e-14 — roundoff. The bias falls on the litter and soil
pools instead. The split is still worth its fourteen fields for the reason
given above: gap mortality, harvest and fire write litter as well as CWD on the
direct path, and that part is transported.

This defers a real problem: a coupled ClimaLand run still needs something to
distribute canopy litterfall over depth and split it metabolic/cellulose/lignin.
That belongs in the canopy-to-soil coupling layer, not in this model.
Reconstructing the distribution inside the translation was rejected for
validation because the profile needs patch-level `crootfr` and `patch%wtcol`,
which are vegetation internals unavailable in history output.

See [[0001-instrumented-cesm-reference-for-clm5bgc]],
[[0004-vertically-resolved-on-clm-grid]].
