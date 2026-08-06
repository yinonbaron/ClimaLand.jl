using Test

import ClimaComms
ClimaComms.@import_required_backends
import ClimaCore
import ClimaTimeSteppers as CTS
import StaticArrays

using ClimaLand

include("casa_clm5bgc_test_utils.jl")

function coupled_checkpoint_path(output_dir)
    return only(
        filter(
            path -> endswith(path, ".hdf5"),
            readdir(output_dir; join = true),
        ),
    )
end

@testset "CASA-CLM5BGC fixed constructor contract" begin
    FT = Float64
    model = coupled_model(FT)
    @test model isa ClimaLand.AbstractLandModel{FT}
    @test ClimaLand.land_components(model) == (:casa_plant, :clm5bgc_soil)
    @test PlantCASA.transition_interval(model.temporal_mode) == FIXED_STEP
    @test model.casa_plant.domain ==
          ClimaLand.Domains.obtain_surface_domain(model.clm5bgc_soil.domain)
    @test model.clm5bgc_soil.drivers.transported_carbon_input ===
          model.litter_adapter
    @test model.clm5bgc_soil.drivers.direct_carbon_input ===
          CLM5BGC.no_pool_input

    @test_throws "FixedInterval(1800" coupled_model(
        FT;
        plant_temporal_mode = PlantCASA.FixedInterval(FT(3600)),
    )
    @test_throws "FixedInterval(1800" coupled_model(
        FT;
        plant_temporal_mode = PlantCASA.LegacyDaily(),
    )
    @test_throws "FixedInterval(1800" coupled_model(
        FT;
        plant_temporal_mode = PlantCASA.ContinuousRate(),
    )
    @test_throws "LegacyDaily" coupled_model(
        FT;
        soil_temporal_mode = ContinuousRate(),
    )
    mismatched_surface = ClimaLand.Domains.Point(;
        z_sfc = FT(1),
        context = ClimaComms.context(),
    )
    @test_throws "surface domain" coupled_model(
        FT;
        plant_domain = mismatched_surface,
    )
    @test_throws "root exudation" coupled_model(
        FT;
        root_exudate_fraction = FT(0.01),
    )
    nonzero_input = (z, t) -> StaticArrays.SVector{CLM5BGC.N_POOLS, FT}(
        ntuple(_ -> one(FT), Val(CLM5BGC.N_POOLS)),
    )
    @test_throws "direct carbon input" coupled_model(
        FT;
        direct_carbon_input = nonzero_input,
    )
end

@testset "CASA-CLM5BGC fixed lifecycle and budgets" begin
    FT = Float64
    model = coupled_model(FT)
    Y, p, _ = ClimaLand.initialize(model)
    set_coupled_initial_state!(Y, FT)
    ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))

    tendency! = ClimaLand.make_exp_tendency(model)
    dY = similar(Y)
    initial_state = copy(Y)
    tendency!(dY, Y, p, zero(FT))
    first_tendency = copy(dY)
    tendency!(dY, Y, p, zero(FT))
    for component in ClimaLand.land_components(model)
        component_model = getproperty(model, component)
        for variable in ClimaLand.prognostic_vars(component_model)
            @test Array(
                parent(getproperty(getproperty(Y, component), variable)),
            ) == Array(
                parent(
                    getproperty(
                        getproperty(initial_state, component),
                        variable,
                    ),
                ),
            )
            @test Array(
                parent(getproperty(getproperty(dY, component), variable)),
            ) == Array(
                parent(
                    getproperty(
                        getproperty(first_tendency, component),
                        variable,
                    ),
                ),
            )
        end
    end
    plant_fluxes = p.casa_plant.carbon_fluxes[]
    @test p.casa_leaf_turnover[] == plant_fluxes[8]
    @test p.casa_wood_turnover[] == plant_fluxes[9]
    @test p.casa_fine_root_turnover[] == plant_fluxes[10]
    @test iszero(p.casa_root_exudate[])
    @test p.clm5bgc_surface_input[] ≈
          StaticArrays.SVector{CLM5BGC.N_POOLS, FT}(
        model.litter_adapter.surface_flux,
    )
    @test all(
        iszero,
        Array(parent(p.clm5bgc_soil.direct_carbon_input)),
    )
    @test Array(parent(p.clm5bgc_transported_input)) ==
          Array(parent(p.clm5bgc_soil.transported_carbon_input))

    mapped_total = sum(p.clm5bgc_surface_input[])
    turnover_total = sum(plant_fluxes[8:10])
    @test mapped_total ≈ turnover_total rtol = 32eps(FT)
    @test abs(p.casa_plant_carbon_budget_residual[]) <= FT(1e-18)
    @test abs(p.clm5bgc_soil_carbon_budget_residual[]) <= FT(1e-18)
    @test abs(p.coupled_carbon_budget_residual[]) <= FT(1e-18)

    timing_model = coupled_model(FT; soil_temperature = (z, t) -> FT(t))
    timing_Y, timing_p, _ = ClimaLand.initialize(timing_model)
    set_coupled_initial_state!(timing_Y, FT)
    ClimaLand.make_set_initial_cache(timing_model)(
        timing_p,
        timing_Y,
        zero(FT),
    )
    timing_dY = similar(timing_Y)
    ClimaLand.make_exp_tendency(timing_model)(
        timing_dY,
        timing_Y,
        timing_p,
        zero(FT),
    )
    @test all(
        ==(FT(FIXED_STEP)),
        Array(parent(timing_p.clm5bgc_soil.soil_temperature)),
    )

    initial = copy(Y)
    uninterrupted, uninterrupted_p = step_coupled(
        model,
        initial,
        zero(FT),
        4,
    )
    @test all(
        isfinite,
        (
            uninterrupted_p.casa_plant_carbon_budget_residual[],
            uninterrupted_p.clm5bgc_soil_carbon_budget_residual[],
            uninterrupted_p.coupled_carbon_budget_residual[],
        ),
    )
    for component in ClimaLand.land_components(model)
        for variable in ClimaLand.prognostic_vars(getproperty(model, component))
            @test all(
                >=(zero(FT)),
                vec(
                    Array(
                        parent(
                            getproperty(
                                getproperty(uninterrupted, component),
                                variable,
                            ),
                        ),
                    ),
                ),
            )
        end
    end

    checkpoint_steps = 2
    checkpoint_time = checkpoint_steps * FIXED_STEP
    checkpoint_state, _ =
        step_coupled(model, initial, zero(FT), checkpoint_steps)
    mktempdir() do output_dir
        ClimaLand.save_checkpoint(
            checkpoint_state,
            checkpoint_time,
            output_dir;
            model,
        )
        restored, restored_time = ClimaLand.read_checkpoint(
            coupled_checkpoint_path(output_dir);
            model,
        )
        @test restored_time == checkpoint_time
        restarted, _ = step_coupled(
            model,
            restored,
            restored_time,
            4 - checkpoint_steps,
        )
        for component in ClimaLand.land_components(model)
            component_model = getproperty(model, component)
            for variable in ClimaLand.prognostic_vars(component_model)
                @test Array(
                    parent(getproperty(getproperty(restarted, component), variable)),
                ) == Array(
                    parent(
                        getproperty(
                            getproperty(uninterrupted, component),
                            variable,
                        ),
                    ),
                )
            end
        end
    end
end
