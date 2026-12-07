"""
    CLASSICStageD1Forcing{FT}

Compose one day of frozen Stage C forcing with the environmental, plant
carbon, plant nitrogen, and plant-transfer inputs read by the D1 transition.
Every component shares `FT`; each component remains visible at its scientific
ownership seam.

The source `iday=366` value is valid only when the composed Stage C
`leap_year` (`leapnow`) switch is one.

# Fields
- `stage_c`:
  Bundle the stage c component as `CLASSICStageCForcing`; nested fields retain their
  documented source mappings, shapes, and units.
- `environment`:
  Bundle the environment component as `CLASSICStageD1EnvironmentalForcing`; nested
  fields retain their documented source mappings, shapes, and units.
- `plant_carbon`:
  Bundle the plant carbon component as `CLASSICStageD1PlantCarbonForcing`; nested fields
  retain their documented source mappings, shapes, and units.
- `plant_nitrogen`:
  Bundle the plant nitrogen component as `CLASSICPlantNitrogenState`; nested fields
  retain their documented source mappings, shapes, and units.
- `plant_transfer`:
  Bundle the plant transfer component as `CLASSICStageD1PlantTransferForcing`; nested
  fields retain their documented source mappings, shapes, and units.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1Forcing)
```
"""
struct CLASSICStageD1Forcing{FT <: AbstractFloat}
    stage_c::CLASSICStageCForcing{FT}
    environment::CLASSICStageD1EnvironmentalForcing{FT}
    plant_carbon::CLASSICStageD1PlantCarbonForcing{FT}
    plant_nitrogen::CLASSICPlantNitrogenState{FT}
    plant_transfer::CLASSICStageD1PlantTransferForcing{FT}
    function CLASSICStageD1Forcing(
        stage_c::CLASSICStageCForcing{FT},
        environment::CLASSICStageD1EnvironmentalForcing{FT},
        plant_carbon::CLASSICStageD1PlantCarbonForcing{FT},
        plant_nitrogen::CLASSICPlantNitrogenState{FT},
        plant_transfer::CLASSICStageD1PlantTransferForcing{FT},
    ) where {FT <: AbstractFloat}
        environment.day_of_year == Int32(366) &&
            stage_c.leap_year != Int32(1) &&
            throw(
                ArgumentError(
                    "day_of_year 366 requires leap_year equal to one",
                ),
            )
        return new{FT}(
            stage_c,
            environment,
            plant_carbon,
            plant_nitrogen,
            plant_transfer,
        )
    end
end
