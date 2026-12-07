# Context

Glossary for this repository. Terms here are the canonical ones — use them in
issue titles, test names, docstrings, and proposals rather than synonyms.

This file is a glossary only. Decisions belong in `docs/adr/`; structure belongs
in [docs/src/repo_structure.md](docs/src/repo_structure.md).

## Grid and subgrid vocabulary

Several words mean different things in CLM and in ClimaLand. Always qualify.

- **CLM column** — a subgrid soil tile within a CLM gridcell, carrying its own
  vertical profile. Not a spatial column in the ClimaLand sense.
- **ClimaLand Column** — the 1-D vertical `ClimaLand.Domains.Column` domain.
  When both senses are in play, write *CLM column* and *Column domain*.
- **CLM patch** — a plant-functional-type tile inside a CLM column. Vegetation
  quantities live here; soil quantities live on the CLM column. No ClimaLand
  equivalent; a patch-level CLM field must be stated as such.
- **levsoi / levgrnd / levdcmp** — CLM's three vertical axes: 20 hydrologically
  active layers to 8.6 m, 25 layers to 49.6 m including bedrock, and the
  decomposition axis. They are not interchangeable, and a single CLM history
  file mixes them.

## Soil biogeochemistry

- **Decomposition cascade** — the directed set of transitions between soil
  organic matter pools, each with a donor pool, a receiver pool, a respired
  fraction, and a rate constant. CLM builds it at initialization; pool count
  and transitions depend on configuration, so pool names are not literals in
  the source.
- **Pool** — one stock of soil organic C or N in the cascade. Distinct from a
  *stock* or *reservoir*; prefer *pool*.
- **Rate modifier scalar** — a dimensionless multiplier on the base
  decomposition rate constant. CLM has four: temperature, water, oxygen, and
  depth. Refer to them individually, not as "the environmental scalars".
- **Anoxia limitation** — the oxygen rate modifier. Materially large, not a
  correction: it reaches a factor of four suppression in wet soils.
- **Fraction of potential immobilization (FPI)** — the degree to which
  decomposition is throttled because mineral N is insufficient to meet
  immobilization demand. **FPG** is the plant-side counterpart: the fraction of
  plant N demand actually met.
- **Soil matric potential** — ambiguous in CLM and must be qualified. The
  quantity driving the water rate modifier is *soilpsi*: MPa, computed from
  liquid water only, clamped to [-15, 0]. The quantity written to history as
  `SMP` is *smp_l*: mm, a different variable. Never treat them as the same.

- **CLM5BGC** — CLM5's soil biogeochemistry: a vertically resolved,
  CENTURY-style decomposition cascade with nitrification/denitrification and
  plant/decomposer nitrogen competition. Always carries the `BGC` qualifier,
  because a bare "CLM5 soil model" is ambiguous with CLM5 soil physics, which
  this repository also references.
- **Transported input** vs **direct input** — the two ways external carbon and
  nitrogen reach the soil pools. A transported input enters the implicit
  vertical transport solve in the same timestep; a direct input is applied to
  pool state after the solve. The distinction is a property of CLM's sequence,
  not of the source process, and the two are never summed together.
- **Surface litter flux** — an area-normalized transfer of carbon or nitrogen
  from vegetation to soil, expressed per unit horizontal ground area.
- **Volumetric pool input** — a layer-resolved transfer into named soil pools,
  expressed per unit soil volume. Its depth integral is the corresponding
  surface litter flux.
- **Litter routing profile** — layer weights that convert a surface litter flux
  into volumetric pool inputs while preserving its column-integrated mass.
- **Root exudation** — transfer of recent photosynthate released by living roots
  into the rhizosphere. It is a soluble, rapidly processed input rather than
  dead-root litter.
- **Potential decomposition** — carbon decomposition evaluated without
  prognostic nitrogen limitation. For the carbon-only CLM5BGC coupling this
  means FPI is fixed to one; do not describe the result as nitrogen coupled.
- **Relaxation run** — repeated forcing used to reduce transient drift after
  changing a model boundary or coupling. It is not an equilibrium spin-up
  unless a stated convergence criterion has actually been met.

## Temporal modes

- **Fixed-interval transition** — a discrete state transition defined for one
  declared interval and applied as a single map. It is neither a continuous
  tendency nor repeated fractional application of a map defined for a longer
  interval.
- **Replicating mode** — reproduces a reference implementation's discrete
  sequence: the same step size, the same operator ordering, the same points at
  which inputs are applied. Exists to make parity claims meaningful.
- **Continuous-rate mode** — exposes tendencies to ClimaLand's timestepper.
  Legitimately differs from the reference at the integrator's order, so it
  carries its own acceptance criterion rather than the replicating mode's.

## Reference data

- **Reference bundle** — the frozen, checksummed CLM5 output that a translation
  is validated against. Portable and immutable once assembled.
- **Driver tape** — CLM history output collected specifically to *force* an
  offline translation, at the frequency the Fortran model itself ran. Distinct
  from a reference bundle: a bundle is what you compare to, a tape is what you
  feed in. The same run can produce both.
- **Prescribed driver** — a boundary condition read from a driver tape rather
  than computed by the model. The set of prescribed drivers defines where the
  translation's boundary sits, so it is a design decision, not a detail.
- **Component parity** — agreement between a standalone Julia component and
  its source implementation when both receive the same prescribed boundary.
- **Coupling equivalence** — agreement between a component inside an integrated
  model and the same standalone component replaying the recorded coupling
  boundary. It tests integration without claiming an external scientific truth.
- **Hybrid-model validation** — comparison in which a boundary generated by one
  implementation drives two implementations of a downstream component. It
  validates the boundary adapter and downstream component, not the upstream
  boundary generator.
