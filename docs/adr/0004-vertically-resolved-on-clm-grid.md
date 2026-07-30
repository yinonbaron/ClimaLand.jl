---
status: accepted
---

# Put CLM5BGC on subsurface variables on CLM's exact grid, with one discretization and two time integrators

`CASASoilModel`, `MIMICSSoilModel`, and `CORPSESoilModel` are all
`:surface`-only bulk models. CLM5's soil biogeochemistry is inherently
vertical — seven pools across twenty layers with an implicit transport solve —
so structurally this model is a sibling of `SoilCO2Model`, not of `mimics.jl`.
Its prognostic variables are therefore `:subsurface`, on CLM's own layer
geometry.

That geometry cannot be expressed by the existing domain constructors.
CLM's `'20SL_8.5m'` is piecewise-linear in `dz` — 2 cm increments for layers
1-4, 4 cm for 5-13, 10 cm for 14-20 (`initVerticalMod.F90:259-280`) — while
`ClimaLand.Domains.Column` offers only uniform spacing or
`GeneralizedExponentialStretching`. `Column` is therefore extended to accept
explicit layer interfaces, built from `DZSOI`/`ZSOI`.

The transport discretization is built **once** and shared: face-valued
distance-weighted harmonic-mean diffusivity matching
`SoilBiogeochemLittVertTranspMod.F90:337-345`, zero-flux boundaries, expressed
with ClimaCore operators. A `LegacyCLM <: TemporalMode` applies backward Euler
at `dt = 1800` in CLM's operator order; the continuous-rate mode hands the same
operator to ClimaTimeSteppers. Because a backward-Euler step of a matched
discretization *is* CLM's tridiagonal system, parity is reachable without a
second numerical path — and the code path that is validated is the code path
that ships.

## Consequences

Running on ClimaLand's own discretization and comparing interpolated profiles
was rejected: after an interpolation step a translation error and a regridding
artifact are indistinguishable, which is the failure mode the reference dataset
was designed to avoid. Packing the layers into `:surface` variables was rejected
because the layers would not be the same layers as the hydrology's, so coupling
would mean a rewrite.

The risk accepted is that CLM's idiosyncrasies may not all be expressible
through ClimaCore's operator and boundary-condition API — the `epsilon` floor on
diffusivity, the bottom-boundary quirk where `d_p1_zp1` is set equal to
`d_m1_zm1`, and the ghost rows of the `0:nlevdecomp+1` system. The agreed
fallback is to hand-roll CLM's tridiagonal solve for the transport step alone,
leaving everything else shared, accepting that parity evidence then covers a
path that differs from the shipped one.

See [[0001-instrumented-cesm-reference-for-clm5bgc]],
[[0003-two-path-litter-inputs]].
