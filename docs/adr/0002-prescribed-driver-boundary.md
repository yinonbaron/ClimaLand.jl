---
status: accepted
---

# Cut the CLM5BGC boundary at prescribed drivers, and compute three rate modifiers but prescribe the fourth

CLM does not call soil biogeochemistry once per timestep — `CNDriverMod` enters
it at five separate points interleaved with vegetation, and the plant/decomposer
nitrogen competition is a two-way coupling inside the 1800 s step. The cut is
nonetheless narrow: `SoilBiogeochemCompetitionMod` reads only
`plant_ndemand_col`, one column-level scalar, and distributes it vertically from
`sminn_vr` itself. Prescribing that scalar closes the competition without
translating FUN. The translation is staged carbon-only first with `FPI_vr`
prescribed, then carbon-nitrogen with prognostic mineral N and the competition
solved, reusing the existing `CarbonOnly`/`CarbonNitrogen` configuration types.

Of the four decomposition rate modifiers, three are translated and one is
prescribed. `t_scalar` is a function of `TSOI` alone, `depth_scalar` is pure
geometry, and `w_scalar` is a function of `soilpsi` alone — because
`anoxia_wtsat = .false.` in this configuration, the `finundated` blend is
skipped and `w_scalar` has no CH4 dependency at all. `o_scalar` depends on
`o2stress_unsat`, a `ch4Mod` internal that is never a history field, so it is
prescribed from the driver tape.

## Consequences

Anoxia is not negligible — per-site minima are 0.26, 0.40, 0.49, and 0.999, so
up to fourfold suppression — and it is retained during validation for that
reason. For coupled ClimaLand runs where no tape exists, `o_scalar = 1` is the
documented fallback. This is not a degradation invented for convenience: it is
CLM's own `use_lch4 = .false.` branch, which sets `o_scalar` to unity
identically, so the coupled configuration remains a faithful CLM configuration.

Translating `ch4Mod`'s oxygen budget was rejected as a larger translation than
the soil module itself for the sake of one scalar. Prescribing all four
modifiers was rejected because the model could then never respond to soil state,
making it a validation artifact rather than something integrable. Re-running the
reference with `use_lch4 = .false.` — which would make the validated and
integrable code paths identical — was rejected because it removes a first-order
control at exactly the wet and permafrost columns the site selection exists to
stress.

Note that the driving quantity for `w_scalar` is `soilpsi`: MPa, liquid water
only, clamped to [-15, 0]. The history field `SMP` is a different variable in
different units. See the glossary entry in `CONTEXT.md`.

See [[0001-instrumented-cesm-reference-for-clm5bgc]],
[[0003-two-path-litter-inputs]].
