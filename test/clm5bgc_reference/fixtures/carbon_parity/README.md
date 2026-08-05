# CLM5BGC carbon-only parity fixtures

These eight bounded NetCDF files contain four 1800-second records for the
natural-vegetation soil column at each reference site, plus the matching
full-precision restart pools at 0021-01-01 00:00:00. They were extracted from
the completed `CLM5BGCREF_f19_prod` run with
`scripts/extract_carbon_fixtures.py`; they are not a copy of the full driver
tape. The regression test verifies the files against `SHA256SUMS` before
opening them and requires every initial pool variable to retain its restart's
Float64 storage type.

The parity test compares all seven carbon pools through the shared
driven-trajectory seam and checks layerwise heterotrophic respiration at every
record. Respiration is checked alongside the seam because it is diagnostic,
while the seam is deliberately restricted to prognostic state. The test also
uses the recorded temperature, matric potential, anoxia, FPI, separate
transported/direct carbon inputs, and `SOM_DIFFUS_COEF` as prescribed drivers.
Soil texture and bedrock-layer values come from the reference parameter bundle
and are pinned in the test.

## Measured criteria

The following maxima are over all four sites and all four output records. The
test pins absolute tolerances per field because several legitimate deep-layer
reference values are exactly zero. Units are kg C m⁻³ for pools and kg C m⁻³
s⁻¹ for respiration.

| Field | Legacy observed | Legacy criterion | Continuous observed | Continuous criterion |
|---|---:|---:|---:|---:|
| metabolic litter | 4.56e-12 | 1e-11 | 2.54e-10 | 5e-10 |
| cellulose litter | 2.65e-11 | 5e-11 | 1.02e-9 | 2e-9 |
| lignin litter | 1.09e-11 | 2e-11 | 4.92e-10 | 1e-9 |
| coarse woody debris | 3.03e-11 | 5e-11 | 3.03e-11 | 5e-11 |
| active soil | 1.56e-11 | 3e-11 | 4.21e-8 | 1e-7 |
| slow soil | 1.28e-11 | 3e-11 | 3.23e-6 | 5e-6 |
| passive soil | 2.58e-13 | 5e-13 | 1.32e-5 | 2e-5 |
| truncation accumulator | 1.91e-11 | 3e-11 | 0 | 0 |
| layerwise respiration | 4.87e-15 | 1e-14 | 4.87e-15 | 1e-14 |

The test independently reconstructs `T_SCALAR` and `W_SCALAR` from `TSOI` and
`SOILPSI` to four machine epsilons, ruling out driver reconstruction as the
source of the remaining Legacy residual. The largest Legacy pool residual is
the same scale as four timesteps of the measured cascade-flux residual; this
is the independent Julia/Fortran arithmetic path and CLM operator ordering,
not a widened forcing tolerance.

Continuous mode deliberately has separate pool and respiration criteria. Its
non-bedrock sites remain within 3e-10 kg C m⁻³. The larger boreal difference
occurs with zero respiration and therefore isolates transport: CLM's Legacy
sequence moves any post-solve carbon below `nbedrock` back into the deepest
transporting layer, whereas the continuous face-flux tendency has no
corresponding post-step state map. That known temporal-mode distinction reaches
1.32e-5 kg C m⁻³ in the passive pool over this four-step window.

SHA-256:

```text
85a8fbd3fcbab82cda8dfe0c6704e692bf11edf42649e22ff744345542ed2b7b  clm5bgc_boreal_permafrost_carbon_driver.nc
d542ad5aa6f6bf9d247d606e2dab640a4b5f8ae521fbd0ba0426e75aa6b1750f  clm5bgc_boreal_permafrost_carbon_initial.nc
13116505206ea28168c47e158fe0b2a2bca7388dc9fb90d53d34092d07eceb5b  clm5bgc_semiarid_drydown_carbon_driver.nc
7e078ac08f9e6b884ed3e5143ada3edd26f740d5df8292de3c97e38f1d6dfbdb  clm5bgc_semiarid_drydown_carbon_initial.nc
48ceed7a1276daf985d2ac02759a80217bfbe71b113048abd479a28c02c4efa0  clm5bgc_temperate_freezethaw_carbon_driver.nc
f63523af4160dcae33d413f10ade3e8e381c3efb4f5d08d575b0c39adfde50d9  clm5bgc_temperate_freezethaw_carbon_initial.nc
b788930fa46ff25c804f76f2d2781db20095da94c8f393b33c7b6d95edcaac33  clm5bgc_wet_tropical_carbon_driver.nc
7a7ee638e28f7c51a178a99f0af9237d7f859935e568c87f74cabedf33e5b495  clm5bgc_wet_tropical_carbon_initial.nc
```
