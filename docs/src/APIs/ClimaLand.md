# ClimaLand

```@meta
CurrentModule = ClimaLand
```
## Integrated Land Model Types and methods

```@docs
ClimaLand.LandModel
ClimaLand.LandModel{FT}(
    forcing,
    LAI,
    toml_dict::CP.ParamDict,
    domain::Union{
        ClimaLand.Domains.Column,
        ClimaLand.Domains.SphericalShell,
        ClimaLand.Domains.HybridBox,
    },
    Δt;
) where {FT}
ClimaLand.SoilCanopyModel
ClimaLand.SoilCanopyModel{FT}(
    forcing,
    LAI,
    toml_dict::CP.ParamDict,
    domain::Union{ClimaLand.Domains.Column, ClimaLand.Domains.SphericalShell};
) where {FT}
ClimaLand.LandSoilBiogeochemistry
ClimaLand.LandSoilBiogeochemistry{FT}(
    forcing,
    toml_dict::CP.ParamDict,
    domain::Union{
        ClimaLand.Domains.Column,
        ClimaLand.Domains.SphericalShell,
        ClimaLand.Domains.HybridBox,
    };
) where {FT}
ClimaLand.CASAPlantSoilModel
ClimaLand.CASAPlantEnergyHydrologyModel
ClimaLand.LitterCouplingParameters
ClimaLand.CASATurnoverSnapshot
ClimaLand.CLM5BGCLitterCouplingParameters
ClimaLand.CASACLM5BGCLitterAdapter
ClimaLand.map_casa_litter!
ClimaLand.CASAPlantCLM5BGCSoilModel
ClimaLand.casa_clm5bgc_temporal_provenance
ClimaLand.CASAPlantEnergyHydrologyCLM5BGCSoilModel
ClimaLand.UnityFPI
ClimaLand.PrescribedFPI
ClimaLand.UnityAnoxia
ClimaLand.PrescribedAnoxia
ClimaLand.casa_clm5bgc_native_provenance
ClimaLand.CLM5BGCActiveLayerState
ClimaLand.active_layer_depth
ClimaLand.update_active_layer_memory!
ClimaLand.SoilSnowModel
ClimaLand.SoilSnowModel{FT}(
    forcing,
    toml_dict::CP.ParamDict,
    domain::Union{ClimaLand.Domains.Column, ClimaLand.Domains.SphericalShell},
    Δt;
) where {FT}
ClimaLand.LandHydrology
ClimaLand.land_components
ClimaLand.lsm_aux_vars
ClimaLand.lsm_aux_types
ClimaLand.lsm_aux_domain_names
```

## Land Hydrology

```@docs
ClimaLand.infiltration_capacity
ClimaLand.infiltration_at_point
ClimaLand.PrognosticRunoff
ClimaLand.RunoffBC
```

## SoilCanopyModel

```@docs
ClimaLand.RootExtraction
```

## SoilSnowModel

```@docs
ClimaLand.snow_T_bottom
```

## LandSoilBiogeochemistry

```@docs
ClimaLand.PrognosticMet
```
