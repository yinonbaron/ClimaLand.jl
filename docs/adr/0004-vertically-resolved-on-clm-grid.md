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

## Update: the fallback was taken, in a narrowed form

Implementing transport confirmed that two idiosyncrasies are not boundary
conditions and so cannot be expressed through the operator API. The
bottom-boundary quirk overrides *interior* row coefficients from `nbedrock+1`
downward, and the `0:nlevdecomp+1` ghost rows are solved as part of the system
rather than closing it. The tridiagonal is therefore hand-rolled — but only the
*solve*, not the discretization.

What is shared is the discretization itself: one `layer_diffusivity` and one
`interface_coefficients` produce the distance-weighted harmonic-mean interface
diffusivities, from which the replicating mode assembles CLM's tridiagonal and
the continuous mode obtains the face-valued diffusivity for
`DivergenceF2C(D ⋅ GradientC2F(C))` with zero-flux ends, handed to
ClimaTimeSteppers with a `TridiagonalMatrixRow` Jacobian. So the continuous
mode's transport is genuinely implicit in the timestepper rather than a stiff
explicit term, and neither mode has its own diffusivities.

The concern that "parity evidence covers a path that differs from the shipped
one" is answered by measurement rather than assertion: a test asserts that one
step of the hand-rolled tridiagonal and one step of the ClimaCore operator
agree, measured at **5.5e-14** relative. The two are expressions of the same
operator, and the test fails if they drift apart. The one place they
deliberately differ is the bottom-boundary quirk, which the face-valued form
cannot carry; it touches only rows below bedrock where the diffusivity sits at
its `1e-30` floor, so the difference is unmeasurable.

Transport is additionally verified against an analytic diffusion solution on a
uniform grid, independently of any reference output: cosine modes with
zero-flux ends decay as `exp(-D k² t)`, reproduced to 2.3e-4 and 4.7e-4
relative for the first two modes, consistent with first-order backward Euler.

See [[0001-instrumented-cesm-reference-for-clm5bgc]],
[[0003-two-path-litter-inputs]].
