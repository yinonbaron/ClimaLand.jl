"""
    CLASSICStageD1PlantCarbonForcing{FT}

Store the ten plant-owned carbon pools read by the CLASSIC D1 nitrogen
transition. Each field uses the 12 source PFT categories and remains external
to the soil prognostic state.

# Fields
- `green_leaf`:
  Represent the green leaf value from Fortran `gleafmas`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `kg C m-2`.
- `green_leaf_nonstructural`:
  Represent the green leaf nonstructural value from Fortran `gleafmas_ns`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `kg C m-2`.
- `green_leaf_structural`:
  Represent the green leaf structural value from Fortran `gleafmas_s`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `kg C m-2`.
- `brown_leaf`:
  Represent the brown leaf value from Fortran `bleafmas`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `kg C m-2`.
- `stem`:
  Represent the stem value from Fortran `stemmass`. Schema dimensions `[tile,pft]`,
  shape `[1,12]`, and units `kg C m-2`.
- `stem_nonstructural`:
  Represent the stem nonstructural value from Fortran `stemmass_ns`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `kg C m-2`.
- `stem_structural`:
  Represent the stem structural value from Fortran `stemmass_s`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `kg C m-2`.
- `root`:
  Represent the root value from Fortran `rootmass`. Schema dimensions `[tile,pft]`,
  shape `[1,12]`, and units `kg C m-2`.
- `root_nonstructural`:
  Represent the root nonstructural value from Fortran `rootmass_ns`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `kg C m-2`.
- `root_structural`:
  Represent the root structural value from Fortran `rootmass_s`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `kg C m-2`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1PlantCarbonForcing)
```
"""
struct CLASSICStageD1PlantCarbonForcing{FT <: AbstractFloat}
    green_leaf::Matrix{FT}
    green_leaf_nonstructural::Matrix{FT}
    green_leaf_structural::Matrix{FT}
    brown_leaf::Matrix{FT}
    stem::Matrix{FT}
    stem_nonstructural::Matrix{FT}
    stem_structural::Matrix{FT}
    root::Matrix{FT}
    root_nonstructural::Matrix{FT}
    root_structural::Matrix{FT}
    function CLASSICStageD1PlantCarbonForcing(
        green_leaf::Matrix{FT},
        green_leaf_nonstructural::Matrix{FT},
        green_leaf_structural::Matrix{FT},
        brown_leaf::Matrix{FT},
        stem::Matrix{FT},
        stem_nonstructural::Matrix{FT},
        stem_structural::Matrix{FT},
        root::Matrix{FT},
        root_nonstructural::Matrix{FT},
        root_structural::Matrix{FT},
    ) where {FT <: AbstractFloat}
        for (field, label) in (
            (green_leaf, "green_leaf"),
            (green_leaf_nonstructural, "green_leaf_nonstructural"),
            (green_leaf_structural, "green_leaf_structural"),
            (brown_leaf, "brown_leaf"),
            (stem, "stem"),
            (stem_nonstructural, "stem_nonstructural"),
            (stem_structural, "stem_structural"),
            (root, "root"),
            (root_nonstructural, "root_nonstructural"),
            (root_structural, "root_structural"),
        )
            _check_stage_c_shape(field, label, (1, N_PFTS))
        end
        return new{FT}(
            green_leaf,
            green_leaf_nonstructural,
            green_leaf_structural,
            brown_leaf,
            stem,
            stem_nonstructural,
            stem_structural,
            root,
            root_nonstructural,
            root_structural,
        )
    end
end
