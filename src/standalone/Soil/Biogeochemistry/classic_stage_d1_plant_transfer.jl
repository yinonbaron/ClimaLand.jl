"""
    CLASSICStageD1PlantTransferForcing{FT}

Store the 14 plant-owned carbon transfers read by the CLASSIC D1 nitrogen
transition. Every field uses the 12 source PFT categories and remains external
to the soil prognostic state.

# Fields
- `leaf_carbon_allocation`:
  Represent the leaf carbon allocation value from Fortran `ntchlveg`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `umol CO2 m-2 s-1`.
- `stem_carbon_allocation`:
  Represent the stem carbon allocation value from Fortran `ntchsveg`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `umol CO2 m-2 s-1`.
- `root_carbon_allocation`:
  Represent the root carbon allocation value from Fortran `ntchrveg`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `umol CO2 m-2 s-1`.
- `leaf_carbon_litterfall`:
  Represent the leaf carbon litterfall value from Fortran `tltrleaf`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `umol CO2 m-2 s-1`.
- `stem_carbon_litterfall`:
  Represent the stem carbon litterfall value from Fortran `tltrstem`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `umol CO2 m-2 s-1`.
- `root_carbon_litterfall`:
  Represent the root carbon litterfall value from Fortran `tltrroot`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `umol CO2 m-2 s-1`.
- `stem_root_to_leaf_carbon_reallocation`:
  Represent the stem root to leaf carbon reallocation value from Fortran
  `re_alloc_sr2l`. Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `g C m-2
  day-1`.
- `green_leaf_area_index`:
  Represent the green leaf area index value from Fortran `ailcg`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `1`.
- `leaf_status_threshold`:
  Represent the leaf status threshold value from Fortran `lfthrs`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `1`.
- `leaf_nonstructural_to_structural_carbon`:
  Represent the leaf nonstructural to structural carbon value from Fortran `leafns2s`.
  Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `umol CO2 m-2 s-1`.
- `stem_nonstructural_to_structural_carbon`:
  Represent the stem nonstructural to structural carbon value from Fortran `stemns2s`.
  Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `umol CO2 m-2 s-1`.
- `root_nonstructural_to_structural_carbon`:
  Represent the root nonstructural to structural carbon value from Fortran `rootns2s`.
  Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `umol CO2 m-2 s-1`.
- `grass_green_to_brown_leaf_carbon`:
  Represent the grass green to brown leaf carbon value from Fortran `gl2bl_grass_cflux`.
  Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `kg C m-2 day-1`.
- `grass_brown_leaf_to_litter_carbon`:
  Represent the grass brown leaf to litter carbon value from Fortran
  `bl2ltr_grass_cflux`. Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `kg C
  m-2 day-1`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1PlantTransferForcing)
```
"""
struct CLASSICStageD1PlantTransferForcing{FT <: AbstractFloat}
    leaf_carbon_allocation::Matrix{FT}
    stem_carbon_allocation::Matrix{FT}
    root_carbon_allocation::Matrix{FT}
    leaf_carbon_litterfall::Matrix{FT}
    stem_carbon_litterfall::Matrix{FT}
    root_carbon_litterfall::Matrix{FT}
    stem_root_to_leaf_carbon_reallocation::Matrix{FT}
    green_leaf_area_index::Matrix{FT}
    leaf_status_threshold::Matrix{FT}
    leaf_nonstructural_to_structural_carbon::Matrix{FT}
    stem_nonstructural_to_structural_carbon::Matrix{FT}
    root_nonstructural_to_structural_carbon::Matrix{FT}
    grass_green_to_brown_leaf_carbon::Matrix{FT}
    grass_brown_leaf_to_litter_carbon::Matrix{FT}
    function CLASSICStageD1PlantTransferForcing(
        leaf_carbon_allocation::Matrix{FT},
        stem_carbon_allocation::Matrix{FT},
        root_carbon_allocation::Matrix{FT},
        leaf_carbon_litterfall::Matrix{FT},
        stem_carbon_litterfall::Matrix{FT},
        root_carbon_litterfall::Matrix{FT},
        stem_root_to_leaf_carbon_reallocation::Matrix{FT},
        green_leaf_area_index::Matrix{FT},
        leaf_status_threshold::Matrix{FT},
        leaf_nonstructural_to_structural_carbon::Matrix{FT},
        stem_nonstructural_to_structural_carbon::Matrix{FT},
        root_nonstructural_to_structural_carbon::Matrix{FT},
        grass_green_to_brown_leaf_carbon::Matrix{FT},
        grass_brown_leaf_to_litter_carbon::Matrix{FT},
    ) where {FT <: AbstractFloat}
        values = (
            leaf_carbon_allocation,
            stem_carbon_allocation,
            root_carbon_allocation,
            leaf_carbon_litterfall,
            stem_carbon_litterfall,
            root_carbon_litterfall,
            stem_root_to_leaf_carbon_reallocation,
            green_leaf_area_index,
            leaf_status_threshold,
            leaf_nonstructural_to_structural_carbon,
            stem_nonstructural_to_structural_carbon,
            root_nonstructural_to_structural_carbon,
            grass_green_to_brown_leaf_carbon,
            grass_brown_leaf_to_litter_carbon,
        )
        labels = (
            "leaf_carbon_allocation",
            "stem_carbon_allocation",
            "root_carbon_allocation",
            "leaf_carbon_litterfall",
            "stem_carbon_litterfall",
            "root_carbon_litterfall",
            "stem_root_to_leaf_carbon_reallocation",
            "green_leaf_area_index",
            "leaf_status_threshold",
            "leaf_nonstructural_to_structural_carbon",
            "stem_nonstructural_to_structural_carbon",
            "root_nonstructural_to_structural_carbon",
            "grass_green_to_brown_leaf_carbon",
            "grass_brown_leaf_to_litter_carbon",
        )
        for (field, label) in zip(values, labels)
            _check_stage_c_shape(field, label, (1, N_PFTS))
        end
        return new{FT}(values...)
    end
end
