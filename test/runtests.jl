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
@safetestset "Biogeochemical testbed reference harness" begin
    include("testbed_validation/runtests.jl")
end
@safetestset "CASA plant-soil litter coupling" begin
    include("integrated/casa_biogeochemistry.jl")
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

@safetestset "ILAMB setup" begin
    include("../experiments/ilamb/tests/test_ilamb_setup.jl")
end

@safetestset "Testbed candidate reconstruction" begin
    include("testbed_validation/candidate_runtests.jl")
end
@safetestset "CLASSIC biogeochemistry kernels" begin
    include("standalone/Soil/Biogeochemistry/classic.jl")
end
@safetestset "CLASSIC Stage C carbon state" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_c.jl")
end
@safetestset "CLASSIC Stage C Fortran oracle" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_c_oracle.jl")
end
@safetestset "CLASSIC Stage D1 nitrogen state" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1.jl")
end
@safetestset "CLASSIC Stage D1 public advance" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_advance.jl")
end
@safetestset "CLASSIC Stage D1 zero-process public advance" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_advance_zero_day.jl")
end
@safetestset "CLASSIC Stage D1 Stage-C-first execution" begin
    include(
        "standalone/Soil/Biogeochemistry/classic_stage_d1_advance_stage_c_first.jl",
    )
end
@safetestset "CLASSIC Stage D1 replay-only intercall delta" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_replay_delta.jl")
end
@safetestset "CLASSIC Stage D1 late-failure atomicity" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_advance_atomicity.jl")
end
@safetestset "CLASSIC Stage D1 mutating state alias safety" begin
    include(
        "standalone/Soil/Biogeochemistry/classic_stage_d1_advance_mutating_alias.jl",
    )
end
@safetestset "CLASSIC Stage D1 public advance documentation" begin
    include(
        "standalone/Soil/Biogeochemistry/classic_stage_d1_advance_documentation.jl",
    )
end
@safetestset "CLASSIC Stage D1 environmental forcing" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_environment.jl")
end
@safetestset "CLASSIC Stage D1 forcing" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_forcing.jl")
end
@safetestset "CLASSIC Stage D1 guard coverage" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_guards.jl")
end
@safetestset "CLASSIC Stage D1 global parameters" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_parameters_global.jl")
end
@safetestset "CLASSIC Stage D1 plant carbon forcing" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_plant_carbon.jl")
end
@safetestset "CLASSIC Stage D1 plant transfer forcing" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_plant_transfer.jl")
end
@safetestset "CLASSIC Stage D1 result contracts" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_results.jl")
end
@safetestset "CLASSIC Stage D1 Phase A initialization" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_a.jl")
end
@safetestset "CLASSIC Stage D1 Phase B initialization" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_b.jl")
end
@safetestset "CLASSIC Stage D1 Phase D free-living BNF" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_d.jl")
end
@safetestset "CLASSIC Stage D1 Phase E fertilizer and deposition" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_e.jl")
end
@safetestset "CLASSIC Stage D1 Phase E fertilizer-grid balance" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_e_balance.jl")
end
@safetestset "CLASSIC Stage D1 Phase F volatilization" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_f.jl")
end
@safetestset "CLASSIC Stage D1 Phase G nitrification" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_g.jl")
end
@safetestset "CLASSIC Stage D1 Phase H denitrification" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_h.jl")
end
@safetestset "CLASSIC Stage D1 Phase I leaching" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_i.jl")
end
@safetestset "CLASSIC Stage D1 Phase J plant uptake" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_j.jl")
end
@safetestset "CLASSIC Stage D1 Phase K1 symbiotic BNF" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_k1.jl")
end
@safetestset "CLASSIC Stage D1 Phase K2 allocation fluxes" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_k2.jl")
end
@safetestset "CLASSIC Stage D1 Phase K3 plant allocation" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_k3.jl")
end
@safetestset "CLASSIC Stage D1 Phase K3 readiness" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_k3_readiness.jl")
end
@safetestset "CLASSIC Stage D1 Phase L litterfall" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_l.jl")
end
@safetestset "CLASSIC Stage D1 Phase M humification" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_m.jl")
end
@safetestset "CLASSIC Stage D1 Phase N mineralization and immobilization" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_n.jl")
end
@safetestset "CLASSIC Stage D1 Phase N guards and cache" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_n_guards.jl")
end
@safetestset "CLASSIC Stage D1 Phase O finalization" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_o.jl")
end
@safetestset "CLASSIC Stage D1 Phase O ownership and cache guards" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_o_guards.jl")
end
@safetestset "CLASSIC Stage D1 Phase O exact contract guards" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_o_contract_guards.jl")
end
@safetestset "CLASSIC Stage D1 Phase O cache alias guard" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_o_alias_guard.jl")
end
@safetestset "CLASSIC Stage D1 Phase O cross-field alias guard" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_o_cross_alias_guard.jl")
end
@safetestset "CLASSIC Stage D1 Phase O readiness" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_o_readiness.jl")
end
@safetestset "CLASSIC Stage D1 Phase P diagnostics" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_p.jl")
end
@safetestset "CLASSIC Stage D1 Phase P expression order" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_p_expression_order.jl")
end
@safetestset "CLASSIC Stage D1 Phase P2a grid soil" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_p_grid_soil.jl")
end
@safetestset "CLASSIC Stage D1 Phase P2b balance guards" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_p_balance_guards.jl")
end
@safetestset "CLASSIC Stage D1 Phase P2b reviewed contract" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_p_balance_contract.jl")
end
@safetestset "CLASSIC Stage D1 Phase Q ratio update" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_q_review_guards.jl")
end
@safetestset "CLASSIC Stage D1 Phase R Vcmax reduction" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_r.jl")
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_r_guards.jl")
end
@safetestset "CLASSIC Stage D1 Phase S frozen budgets" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_s.jl")
end
@safetestset "CLASSIC Stage D1 Phase S source balance" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_s_source_balance.jl")
end
@safetestset "CLASSIC Stage D1 Phase S failure order and exact guards" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_s_exact_guards.jl")
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_s_grid_order.jl")
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_phase_s_alias_atomic.jl")
end
@safetestset "CLASSIC Stage D1 Phase S final hardening" begin
    include(
        "standalone/Soil/Biogeochemistry/classic_stage_d1_phase_s_final_hardening.jl",
    )
end
@safetestset "CLASSIC Stage D1 result inventory" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_results_inventory.jl")
end
@safetestset "CLASSIC Stage D1 public documentation" begin
    include(
        "standalone/Soil/Biogeochemistry/classic_stage_d1_documentation_contract_tests.jl",
    )
end
@safetestset "CLASSIC Stage D1 manual documentation" begin
    include("standalone/Soil/Biogeochemistry/classic_stage_d1_manual_docs.jl")
end
