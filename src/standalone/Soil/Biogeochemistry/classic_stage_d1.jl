"""
    CLASSICSoilNitrogenState{FT}

Store the recurrent, soil-owned nitrogen pools for one CLASSIC D1 tile. The
four vascular and bare-ground pools use the 13 active source categories; the
land-use product category declared by the Fortran oracle remains outside D1.

# Fields
- `organic_litter`:
  Represent the organic litter value from Fortran `nlitrmass`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2`.
- `organic_soil`:
  Represent the organic soil value from Fortran `soilnmas`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2`.
- `ammonium`:
  Represent the ammonium value from Fortran `nh4_mass`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2`.
- `nitrate`:
  Represent the nitrate value from Fortran `no3_mass`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2`.
- `moss_litter`:
  Represent the moss litter value from Fortran `litrmsmossN`. Schema dimensions
  `[tile]`, shape `[1]`, and units `g N m-2`.
- `upland_moss_soil`:
  Represent the upland moss soil value from Fortran `upMossSoilN`. Schema dimensions
  `[tile]`, shape `[1]`, and units `g N m-2`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICSoilNitrogenState)
```
"""
struct CLASSICSoilNitrogenState{FT <: AbstractFloat}
    organic_litter::Matrix{FT}
    organic_soil::Matrix{FT}
    ammonium::Matrix{FT}
    nitrate::Matrix{FT}
    moss_litter::Vector{FT}
    upland_moss_soil::Vector{FT}
    function CLASSICSoilNitrogenState(
        organic_litter::Matrix{FT},
        organic_soil::Matrix{FT},
        ammonium::Matrix{FT},
        nitrate::Matrix{FT},
        moss_litter::Vector{FT},
        upland_moss_soil::Vector{FT},
    ) where {FT <: AbstractFloat}
        for (field, label) in (
            (organic_litter, "organic_litter"),
            (organic_soil, "organic_soil"),
            (ammonium, "ammonium"),
            (nitrate, "nitrate"),
        )
            _check_stage_c_shape(field, label, (1, N_CATEGORIES))
        end
        _check_stage_c_shape(moss_litter, "moss_litter", (1,))
        _check_stage_c_shape(upland_moss_soil, "upland_moss_soil", (1,))
        return new{FT}(
            organic_litter,
            organic_soil,
            ammonium,
            nitrate,
            moss_litter,
            upland_moss_soil,
        )
    end
end

"""
    CLASSICPlantNitrogenState{FT}

Store the plant-owned nitrogen snapshot exchanged across the D1 seam. These
pools are inputs and results of a soil transition, not soil prognostics. The
ten vascular pools use the 12 source PFT categories and live moss is tile
level.

# Fields
- `green_leaf`:
  Represent the green leaf value from Fortran `ngleafmas`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `g N m-2`.
- `green_leaf_nonstructural`:
  Represent the green leaf nonstructural value from Fortran `ngleafmas_ns`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2`.
- `green_leaf_structural`:
  Represent the green leaf structural value from Fortran `ngleafmas_s`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2`.
- `brown_leaf`:
  Represent the brown leaf value from Fortran `nbleafmas`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `g N m-2`.
- `stem`:
  Represent the stem value from Fortran `nstemmass`. Schema dimensions `[tile,pft]`,
  shape `[1,12]`, and units `g N m-2`.
- `stem_nonstructural`:
  Represent the stem nonstructural value from Fortran `nstemmass_ns`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `g N m-2`.
- `stem_structural`:
  Represent the stem structural value from Fortran `nstemmass_s`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `g N m-2`.
- `root`:
  Represent the root value from Fortran `nrootmass`. Schema dimensions `[tile,pft]`,
  shape `[1,12]`, and units `g N m-2`.
- `root_nonstructural`:
  Represent the root nonstructural value from Fortran `nrootmass_ns`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `g N m-2`.
- `root_structural`:
  Represent the root structural value from Fortran `nrootmass_s`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `g N m-2`.
- `moss_biomass`:
  Represent the moss biomass value from Fortran `Nmossmas`. Schema dimensions `[tile]`,
  shape `[1]`, and units `g N m-2`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICPlantNitrogenState)
```
"""
struct CLASSICPlantNitrogenState{FT <: AbstractFloat}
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
    moss_biomass::Vector{FT}
    function CLASSICPlantNitrogenState(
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
        moss_biomass::Vector{FT},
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
        _check_stage_c_shape(moss_biomass, "moss_biomass", (1,))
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
            moss_biomass,
        )
    end
end

"""
    CLASSICStageD1State{FT}

Compose frozen Stage C recurrent state with D1 soil-owned nitrogen. Plant
nitrogen remains outside this recurrent soil state and crosses the D1 seam
through forcing and transition results.

# Fields
- `stage_c`:
  Bundle the stage c component as `CLASSICStageCState`; nested fields retain their
  documented source mappings, shapes, and units.
- `soil_nitrogen`:
  Bundle the soil nitrogen component as `CLASSICSoilNitrogenState`; nested fields retain
  their documented source mappings, shapes, and units.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1State)
```
"""
struct CLASSICStageD1State{FT <: AbstractFloat}
    stage_c::CLASSICStageCState{FT}
    soil_nitrogen::CLASSICSoilNitrogenState{FT}
end
