# CLASSIC Stage C synthetic oracle proposal

This text-only proposal is derived by compiling and running the pinned CLASSIC
Fortran routines. Numeric records carry the source-native indices, a round-trip
decimal value, and the exact IEEE-754 binary64 bit pattern. The repository is
not modified and the fixture is not promoted.

## Fixture and source order

The fixture is one tile, 20 layers, `peatlandType='Bog'`,
`mossPresent='Sphagnum'`, `wtable=0.25 m`, static peat depth
`4.442978444578085 m`, nonzero shared/peat/moss pools, and external
`nppmosstep=0.00125 kg C m^-2 step^-1`. The driver executes:

1. `heterotrophicRespiration`
2. `updatePoolsHetResp`
3. `updateMossC`
4. the static-depth `peatStorage` reset
5. `peatDayEnd`

For each layer, peat moisture is evaluated in source order as
`psi=psisat*(thliq/(thpor-thice))^(-bi)` unless the frozen-peat branch sets
`psi=0.001`; litter/soil moisture branches then execute and both are finally
clamped to `[0.2,1]`. The temperature scalar is
`q10=tanhq10[1]+tanhq10[2]*tanh(tanhq10[3]*(tanhq10[4]-(tbar-TFREZ)))`, then
`q10^(0.1*(tbar-TFREZ-15))`, with `frozered` only when
`tbar-TFREZ <= tcrit`. Depth reduction is `exp(-zbotw/r_depthredu)` because
the fixture enables the source turbation switch.

For Sphagnum, only moss-litter layer 1 respires:
`litresmoss[1]=ltrmoscl[1]*litrmsmoss[1]*bsratelt_moss[1]*2.64*q10funcLitr[1]`.
Shared PFT litter respiration uses `bsratelt[sort[j]]`; shared PFT soil
respiration uses the peat-specific `bsratesc_peat[sort[j]]`, retaining the
left-to-right Fortran multiplication order.

For the Bog branch with `0 <= wtable < 0.30`, oxic and anoxic rate constants
are computed in source order as
`0.009*(1-exp(-20*wtable))+0.015*wtable` and
`abs(0.009*exp(-20*wtable)-0.183*exp(-18*peatdep)-0.015*wtable+0.0044)`.
Each is multiplied by `2.64`. Carbon compartments are
`Cso=peatStorage(min(wtable,peatdep))` and
`Csa=peatStorage(peatdep)-Cso`, where
`peatStorage(d)=(4056.6*d^2+72067*d)*0.487/1000`. Outputs are
`resoxic=ratescpo*Cso*fto`, `resanoxic=ratescpa*Csa*fta*0.025`, and
`socres_peat=resoxic+resanoxic`.

`updatePoolsHetResp` accumulates PFT/layer fluxes in its loop order, then adds
peat respiration and moss respiration. It converts a rate to a daily pool
loss with `rate*deltat/963.62`. For every shared pool element,
`litrmass -= ltrestep*(1+humicfac)` and
`soilcmas += spinfast*(humicfac*ltrestep-screstep)`, followed by the source
`< zero` clamps. For Sphagnum,
`litrfallmoss=Cmossmas*rmortmoss[1]/365*deltat`,
`ltrestepmoss=litresmoss*(1/963.62)*deltat`, and
`humstepmoss=humicfacmoss[1]*ltrestepmoss`. Layer 1 moss litter gains
`litrfallmoss`; every layer loses respiration and humification. Peat soil C
then changes by
`spinfast*(sum(humstepmoss)-socres_peat*(1/963.62)*deltat)`.
`socrestep` is the total tile `socres*deltat/963.62`, not a peat-only flux.

`updateMossC` next applies `Cmossmas += nppmosstep-litrfallmoss`. Static-depth
logic then assigns `peatdep=soildpth` and
`peatSoilC=peatStorage(peatdep)`. Finally, `peatDayEnd` scans `zbot` in source
order, writes only `delzw[botlyr]=peatdep-zbot[botlyr-1]`, and assigns
`soildpth=peatdep`.

## Source behavior that must remain exact

- `soilCResPeat` line 507 uses
  `zbotw(lewtable) - (i)`, where `(i)` is the tile index, rather than subtracting
  the water table. This source defect is exercised and preserved by the oracle.
- `peatDayEnd` leaves other permeable-layer thicknesses unchanged and updates
  the layer indexed by the last bottom below peat depth. For this fixture the
  final layer-15 thickness is `2.04297844457808475` (hex
  `40005805152F2AA5`), while layer 16 retains its prior value.
- The moss, pool, and aggregate expressions preserve Fortran grouping and loop
  order. No algebraic reassociation should be used for exact comparison.

## Record mapping

- `pre.*` -> complete input owned state.
- `forcing.*`, `static.*`, `input.*`, `parameter.*` -> complete numeric input
  and parameter inventory.
- `respiration.*` -> `CLASSICStageCAudit` respiration components and shared
  `ltresveg/scresveg`.
- `after_pool.*` -> shared and peat/moss checkpoint immediately after
  `updatePoolsHetResp`.
- `pool_flux.*` -> shared and specialized audit fluxes. Map
  `pool_flux.socrestep` to `total_soil_respired_step`.
- `after_moss.Cmossmas` -> living-moss checkpoint after `updateMossC`.
- `final_reset.*` -> static peat-carbon reset checkpoint and correction.
- `final_geometry.*` -> recurrent geometry after `peatDayEnd`.
- `final.*` -> complete recurrent state returned by the transition.

The existing Stage B `_copy_state!`, transfer application, shape validators,
cache storage, and `_update_pools_cached!` element-wise shared-pool recurrence
can be reused. If `_update_pools_cached!` is used, Stage C must supply the
peat-specific `scresveg`, then append peat/moss contributions and recompute
the affected tile aggregates in pinned order. Do not reuse
`_moisture_scalars` or `_respiration!` unchanged: both encode mineral moisture
and mineral `bsratesc` behavior. Do not call `advance_stage_b`, because it
would apply the Stage B-only forcing/lifecycle and turbation path.
