"""
    CLASSICStageD1EnvironmentalForcing{FT}

Store the 14 environmental inputs read by the CLASSIC D1 nitrogen transition.
`soil_ph` is treated as read-only at this seam despite the upstream Fortran
`intent(inout)` declaration.

# Fields
- `day_of_year`:
  Represent the day of year value from Fortran `iday`. Schema dimensions `[tile]`, shape
  `[1]`, and units `day of year`.
- `latitude_radians`:
  Represent the latitude radians value from Fortran `radj`. Schema dimensions `[tile]`,
  shape `[1]`, and units `rad`.
- `leaf_status`:
  Represent the leaf status value from Fortran `lfstatus`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `1`.
- `field_capacity`:
  Represent the field capacity value from Fortran `THFC`. Schema dimensions
  `[tile,soil_layer]`, shape `[1,20]`, and units `m3 m-3`.
- `wilting_point`:
  Represent the wilting point value from Fortran `THLW`. Schema dimensions
  `[tile,soil_layer]`, shape `[1,20]`, and units `m3 m-3`.
- `baseflow`:
  Represent the baseflow value from Fortran `ROFB`. Schema dimensions `[tile]`, shape
  `[1]`, and units `kg H2O m-2 s-1`.
- `aerodynamic_conductance`:
  Represent the aerodynamic conductance value from Fortran `CFLUX_GA`. Schema dimensions
  `[tile]`, shape `[1]`, and units `m s-1`.
- `friction_velocity`:
  Represent the friction velocity value from Fortran `USTARBS_GA`. Schema dimensions
  `[tile]`, shape `[1]`, and units `m s-1`.
- `transpiration_water_flux`:
  Represent the transpiration water flux value from Fortran `QFC`. Schema dimensions
  `[tile,soil_layer]`, shape `[1,20]`, and units `kg H2O m-2 s-1`.
- `root_depth`:
  Represent the root depth value from Fortran `rootdpth`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `m`.
- `soil_ph`:
  Represent the soil ph value from Fortran `soilpH`. Schema dimensions `[tile]`, shape
  `[1]`, and units `1`.
- `fertilizer_nitrogen`:
  Represent the fertilizer nitrogen value from Fortran `nfertil`. Schema dimensions
  `[tile]`, shape `[1]`, and units `g N m-2 yr-1`.
- `deposition_nitrogen`:
  Represent the deposition nitrogen value from Fortran `ndeposit`. Schema dimensions
  `[tile]`, shape `[1]`, and units `g N m-2 yr-1`.
- `atmospheric_co2`:
  Represent the atmospheric co2 value from Fortran `co2conc`. Schema dimensions
  `[tile]`, shape `[1]`, and units `ppm`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1EnvironmentalForcing)
```
"""
struct CLASSICStageD1EnvironmentalForcing{FT <: AbstractFloat}
    day_of_year::Int32
    latitude_radians::Vector{FT}
    leaf_status::Matrix{Int32}
    field_capacity::Matrix{FT}
    wilting_point::Matrix{FT}
    baseflow::Vector{FT}
    aerodynamic_conductance::Vector{FT}
    friction_velocity::Vector{FT}
    transpiration_water_flux::Matrix{FT}
    root_depth::Matrix{FT}
    soil_ph::Vector{FT}
    fertilizer_nitrogen::Vector{FT}
    deposition_nitrogen::Vector{FT}
    atmospheric_co2::Vector{FT}
    function CLASSICStageD1EnvironmentalForcing(
        day_of_year::Int32,
        latitude_radians::Vector{FT},
        leaf_status::Matrix{Int32},
        field_capacity::Matrix{FT},
        wilting_point::Matrix{FT},
        baseflow::Vector{FT},
        aerodynamic_conductance::Vector{FT},
        friction_velocity::Vector{FT},
        transpiration_water_flux::Matrix{FT},
        root_depth::Matrix{FT},
        soil_ph::Vector{FT},
        fertilizer_nitrogen::Vector{FT},
        deposition_nitrogen::Vector{FT},
        atmospheric_co2::Vector{FT},
    ) where {FT <: AbstractFloat}
        for (field, label) in (
            (latitude_radians, "latitude_radians"),
            (baseflow, "baseflow"),
            (aerodynamic_conductance, "aerodynamic_conductance"),
            (friction_velocity, "friction_velocity"),
            (soil_ph, "soil_ph"),
            (fertilizer_nitrogen, "fertilizer_nitrogen"),
            (deposition_nitrogen, "deposition_nitrogen"),
            (atmospheric_co2, "atmospheric_co2"),
        )
            _check_stage_c_shape(field, label, (1,))
        end
        for (field, label) in (
            (field_capacity, "field_capacity"),
            (wilting_point, "wilting_point"),
            (transpiration_water_flux, "transpiration_water_flux"),
        )
            _check_stage_c_shape(field, label, (1, N_SOIL_LAYERS))
        end
        _check_stage_c_shape(leaf_status, "leaf_status", (1, N_PFTS))
        _check_stage_c_shape(root_depth, "root_depth", (1, N_PFTS))
        1 <= day_of_year <= 366 ||
            throw(ArgumentError("day_of_year must be in 1:366"))
        return new{FT}(
            day_of_year,
            latitude_radians,
            leaf_status,
            field_capacity,
            wilting_point,
            baseflow,
            aerodynamic_conductance,
            friction_velocity,
            transpiration_water_flux,
            root_depth,
            soil_ph,
            fertilizer_nitrogen,
            deposition_nitrogen,
            atmospheric_co2,
        )
    end
end
