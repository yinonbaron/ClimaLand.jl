---
status: accepted
---

# Validate the CLM5BGC translation against an instrumented CESM re-run, not the frozen bundle

The existing CLM5 reference bundle cannot force an offline soil biogeochemistry
translation: it is monthly means of a model that ran at `dtime = 1800`, and the
litter and CWD input fluxes have no `hist_addfld` registration anywhere in CLM,
so they are unavailable at any output frequency. We therefore patch CLM to
register the missing boundary fluxes, request the several `_vr` fields that
exist but are `default='inactive'`, and re-run the BGC case writing a driver
tape at `hist_nhtfrq = 1` — the frequency the Fortran model itself stepped at.

## Considered options

Reconstructing the inputs from `LITFALL`, `LEAFC_LOSS`, and `FROOTC_LOSS` plus
PFT parameters was rejected: it would validate the reconstruction as much as the
translation, and a mismatch would not localise. Driving from monthly means was
rejected because the temperature and water rate modifiers are nonlinear in
`TSOI` and `soilpsi`, so monthly-mean forcing is a different experiment.

## Consequences

A global f19 tape at 1800 s costs ~1.0 TB/yr, which is prohibitive, so the long
driven comparison runs as four `PTS_MODE` single-point cases at the reference
columns (~286 MB/yr). `PTS_MODE` selects a point of the global grid and so
reuses the f19 surface dataset, but DATM interpolates GSWP3 to a single target
point rather than to the whole grid, and a stub river model is likely forced.
That equivalence is therefore *measured*, not assumed: a short global 1800 s
window is run over an overlapping period and its extracted columns compared
against the `PTS_MODE` output. If they disagree beyond roundoff, the fallback is
a short global window with a correspondingly shorter driven comparison.

Acceptance follows the convention already in `test/testbed_validation`:
`measured_fortran_tolerance` measures the achieved agreement and pins it with
5% headroom as a regression bound, rather than asserting a physical tolerance.
Because the driven cascade is linear and contracting in the pool vector,
roundoff does not amplify, so eps-level agreement is expected to hold across the
whole window rather than degrading. The knife-edge branch at
`SoilBiogeochemCompetitionMod.F90:323` can flip and produce a discrete jump;
such timesteps are enumerated as named exceptions rather than handled by
widening the bound. The `LegacyCLM` and continuous-rate modes carry separate
measured criteria, since a different integrator legitimately differs at its own
order.

See [[0002-prescribed-driver-boundary]], [[0003-two-path-litter-inputs]],
[[0004-vertically-resolved-on-clm-grid]].
