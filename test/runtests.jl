using SafeTestsets

import ClimaComms

# Performance and code quality tests
@safetestset "Aqua tests" begin
    include("aqua.jl")
end

# Shared ClimaLand utilities tests
@safetestset "Richards model implicit timestepping tests" begin
    include("shared_utilities/implicit_timestepping/richards_model.jl")
end
@safetestset "Full soil model implicit timestepping tests" begin
    include("shared_utilities/implicit_timestepping/energy_hydrology_model.jl")
end
@safetestset "Domains module tests" begin
    include("shared_utilities/domains.jl")
end
@safetestset "General utilities tests" begin
    include("shared_utilities/utilities.jl")
end
@safetestset "Checkpoint grid compatibility" begin
    include("shared_utilities/checkpoints.jl")
end
@safetestset "Variable types tests" begin
    include("shared_utilities/variable_types.jl")
end
@safetestset "Driver tests" begin
    include("shared_utilities/drivers.jl")
    include("shared_utilities/coupled_fluxes.jl")
end

# Standalone Bucket model tests
@safetestset "Bucket albedo types tests" begin
    include("standalone/Bucket/albedo_types.jl")
end
@safetestset "Bucket snow tests" begin
    include("standalone/Bucket/snow_bucket_tests.jl")
end
@safetestset "Bucket soil tests" begin
    include("standalone/Bucket/soil_bucket_tests.jl")
end
@safetestset "Restart tests" begin
    include("standalone/Bucket/restart.jl")
end

@safetestset "Inland water" begin
    include("standalone/InlandWater/unit_tests.jl")
end

# Standalone Snow model tests
@safetestset "Snow parameterization tests" begin
    include("standalone/Snow/parameterizations.jl")
    include("standalone/Snow/snow.jl")
end
#@safetestset "Neural Snow model tools tests" begin
#    include("standalone/Snow/tool_tests.jl")
#end
@safetestset "Snow integrated water and energy content" begin
    include("standalone/Snow/conservation.jl")
end

@safetestset "Snow parameter constructors" begin
    include("standalone/Snow/parameters.jl")
end


# Standalone Soil model tests
@safetestset "Soil Biogeochemistry module tests" begin
    include("standalone/Soil/Biogeochemistry/biogeochemistry_module.jl")
end
@safetestset "CASA biogeochemistry kernels" begin
    include("standalone/Soil/Biogeochemistry/casa.jl")
end
@safetestset "MIMICS biogeochemistry kernels" begin
    include("standalone/Soil/Biogeochemistry/mimics.jl")
end
@safetestset "CORPSE biogeochemistry kernels" begin
    include("standalone/Soil/Biogeochemistry/corpse.jl")
end
@safetestset "CLM5BGC biogeochemistry kernels" begin
    include("standalone/Soil/Biogeochemistry/clm5bgc.jl")
end
@safetestset "CLM5BGC carbon-only parity" begin
    include("standalone/Soil/Biogeochemistry/clm5bgc_parity.jl")
end
@safetestset "Biogeochemical testbed reference harness" begin
    include("testbed_validation/runtests.jl")
end
@safetestset "CASA plant-soil litter coupling" begin
    include("integrated/casa_biogeochemistry.jl")
end
@safetestset "CASA to CLM5BGC litter adapter" begin
    include("integrated/casa_clm5bgc_litter.jl")
end
@safetestset "CASA-CLM5BGC fixed integrated model" begin
    include("integrated/casa_clm5bgc.jl")
end
@safetestset "CASA-CLM5BGC continuous integrated model" begin
    include("integrated/casa_clm5bgc_continuous.jl")
end
@safetestset "CASA-CLM5BGC native EnergyHydrology model" begin
    include("integrated/casa_clm5bgc_energy_hydrology.jl")
end
@safetestset "CASA-CLM5BGC native active-layer memory" begin
    include("integrated/casa_clm5bgc_active_layer.jl")
end
@safetestset "CASA-CLM5BGC bounded hybrid parity" begin
    include("integrated/casa_clm5bgc_hybrid_parity.jl")
end
@safetestset "CASA-CLM5BGC annual hybrid reductions" begin
    include("integrated/casa_clm5bgc_annual_hybrid.jl")
end
@safetestset "CASA-CLM5BGC annual runner contracts" begin
    include("clm5bgc_reference/casa_hybrid_annual/test_annual_runner.jl")
end
@safetestset "CASA-CLM5BGC ten-day runner contracts" begin
    include("clm5bgc_reference/casa_hybrid_ten_day_gate/test_ten_day_runner.jl")
end
@safetestset "CASA-CLM5BGC native year runner contract" begin
    include(
        "../experiments/integrated/casa_clm5bgc_relaxation/test_native_year_runner.jl",
    )
end
@safetestset "CASA-CLM5BGC local phase split contracts" begin
    include(
        "../experiments/integrated/casa_clm5bgc_relaxation/test_local_phase_split.jl",
    )
end
@safetestset "CASA-CLM5BGC native restart stager contracts" begin
    include(
        "../experiments/integrated/casa_clm5bgc_relaxation/test_stage_native_restart.jl",
    )
end
@safetestset "CASA to CLM5BGC litter tape" begin
    include("clm5bgc_reference/scripts/test_casa_litter_tape.jl")
end
@safetestset "CASA litter-tape production contract" begin
    include("clm5bgc_reference/scripts/test_casa_litter_tape_production.jl")
end
@safetestset "CASA checkpoint production contract" begin
    include("clm5bgc_reference/scripts/test_casa_checkpoint_production.jl")
end
@safetestset "CASA litter-tape concrete provider" begin
    include("clm5bgc_reference/scripts/test_casa_litter_tape_provider.jl")
end
@safetestset "Soil CO2 parameterization tests" begin
    include("standalone/Soil/Biogeochemistry/co2_parameterizations.jl")
end

@safetestset "Soil CO2 saturation stability tests" begin
    include("standalone/Soil/Biogeochemistry/saturation_stability_test.jl")
end

@safetestset "Soil climate drivers tests" begin
    include("standalone/Soil/climate_drivers.jl")
end
@safetestset "Soil runoff tests" begin
    include("standalone/Soil/runoff.jl")
end
@safetestset "Soil boundary condition tests" begin
    include("standalone/Soil/soil_bc.jl")
end
@safetestset "Soil parameterization tests" begin
    include("standalone/Soil/soil_parameterizations.jl")
end
@safetestset "Local conservative soil phase change" begin
    include("standalone/Soil/local_phase_change.jl")
end
@safetestset "Soil 3D domain tests" begin
    include("standalone/Soil/soil_test_3d.jl")
    include("standalone/Soil/mask_test.jl")
end
@safetestset "Soil integration tests" begin
    include("standalone/Soil/soiltest.jl")
end
@safetestset "Soil integrated water and energy content" begin
    include("standalone/Soil/conservation.jl")
end

@safetestset "Soil spatial parameters and parameter constructors" begin
    include("standalone/Soil/parameters.jl")
end

# Standalone Surface Water model tests
@safetestset "Pond module tests" begin
    include("standalone/SurfaceWater/pond_test.jl")
end

# Standalone Vegetation model tests
@safetestset "CASA plant module tests" begin
    include("standalone/Vegetation/casa.jl")
end

@safetestset "Canopy module tests" begin
    include("standalone/Vegetation/canopy_model.jl")
end

@safetestset "Canopy module tests" begin
    include("standalone/Vegetation/test_soil_moisture_stress.jl")
end
@safetestset "Canopy PlantHydraulics tests" begin
    include("standalone/Vegetation/plant_hydraulics_test.jl")
end
@safetestset "Big Leaf model tests" begin
    include("standalone/Vegetation/test_bigleaf_parameterizations.jl")
end
@safetestset "Two Stream model tests" begin
    include("standalone/Vegetation/test_two_stream.jl")
end
@safetestset "Canopy integrated water and energy content" begin
    include("standalone/Vegetation/conservation.jl")
end
@safetestset "Canopy spatial parameters" begin
    include("standalone/Vegetation/spatial_parameters.jl")
end
@safetestset "Canopy spatially varying height" begin
    include("standalone/Vegetation/test_spatially_varying_canopy_height.jl")
end
@safetestset "P model tests" begin
    include("standalone/Vegetation/test_pmodel.jl")
end
@safetestset "PFT tests" begin
    include("standalone/Vegetation/test_pfts.jl")
end

# Integrated LSM tests
@safetestset "Integrated LSM unit tests" begin
    include("integrated/lsms.jl")
end
@safetestset "Integrated soil/canopy unit tests" begin
    include("integrated/soil_canopy_lsm.jl")
end
@safetestset "Integrated pond/soil LSM tests" begin
    include("integrated/pond_soil_lsm.jl")
end
@safetestset "Integrated soil energy/hydrology/biogeochem LSM tests" begin
    include("integrated/soil_energy_hydrology_biogeochemistry.jl")
end
@safetestset "Integrated soil and snow" begin
    include("integrated/soil_snow.jl")
end
@safetestset "Full land" begin
    include("integrated/full_land.jl")
end

# FluxnetSimulations extension tests
@safetestset "Fluxnet simulation setup unit tests" begin
    include("integrated/fluxnet_sim.jl")
end

# Diagnostics
@safetestset "Diagnostics" begin
    include("diagnostics/diagnostics_tests.jl")
end
@safetestset "CASA-CLM5BGC diagnostics" begin
    include("diagnostics/casa_clm5bgc_diagnostics.jl")
end

@safetestset "ILAMB setup" begin
    include("../experiments/ilamb/tests/test_ilamb_setup.jl")
end

@safetestset "Testbed candidate reconstruction" begin
    include("testbed_validation/candidate_runtests.jl")
end
