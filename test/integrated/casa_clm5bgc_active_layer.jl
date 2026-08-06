using Test

using ClimaLand
import ClimaTimeSteppers as CTS
import ForwardDiff

include("casa_clm5bgc_test_utils.jl")

const Soil = ClimaLand.Soil

function active_layer_native_model(
    ::Type{FT};
    layer_thicknesses = FT[0.04, 0.11, 0.23, 0.37],
    bedrock_layer = nothing,
) where {FT}
    carbon = coupled_model(
        FT;
        plant_temporal_mode = PlantCASA.ContinuousRate(),
        soil_temporal_mode = ContinuousRate(),
        layer_thicknesses,
        bedrock_layer,
    )
    toml_dict = ClimaLand.Parameters.create_toml_dict(FT)
    atmos, radiation = ClimaLand.prescribed_analytic_forcing(FT; toml_dict)
    energy_hydrology = Soil.EnergyHydrology{FT}(
        carbon.clm5bgc_soil.domain,
        (; atmos, radiation),
        toml_dict,
    )
    return CASAPlantEnergyHydrologyModel{FT}(
        energy_hydrology,
        carbon;
        rooting_depth = FT(0.5),
    )
end

function set_active_layer_temperature!(Y, model, top_down_temperature)
    FT = eltype(Y)
    Y.soil.ϑ_l .= FT(0.22)
    Y.soil.θ_i .= zero(FT)
    temperature = similar(Y.soil.ρe_int)
    data = reshape(parent(temperature), size(parent(temperature), 1), :)
    data[:, 1] .= reverse(top_down_temperature)
    heat_capacity = @. Soil.volumetric_heat_capacity(
        Y.soil.ϑ_l,
        Y.soil.θ_i,
        model.soil.parameters.ρc_ds,
        model.soil.parameters.earth_param_set,
    )
    @. Y.soil.ρe_int = Soil.volumetric_internal_energy(
        Y.soil.θ_i,
        heat_capacity,
        temperature,
        model.soil.parameters.earth_param_set,
    )
    return nothing
end

function initialize_active_layer_state!(Y, model, top_down_temperature)
    set_coupled_initial_state!(Y, eltype(Y))
    Y.clm5bgc_active_layer .= zero(eltype(Y))
    set_active_layer_temperature!(Y, model, top_down_temperature)
    return nothing
end

function checkpoint_file(directory)
    return only(
        filter(path -> endswith(path, ".hdf5"), readdir(directory; join = true)),
    )
end

active_layer_memory(Y) = (
    Y.clm5bgc_active_layer.current_year_maximum_active_layer_depth[],
    Y.clm5bgc_active_layer.previous_year_maximum_active_layer_depth[],
)

function clm_pool_values(model, Y)
    values = eltype(Y)[]
    for variable in ClimaLand.prognostic_vars(model.clm5bgc_soil)
        append!(
            values,
            vec(Array(parent(getproperty(Y.clm5bgc_soil, variable)))),
        )
    end
    return values
end

function deterministic_clm_step!(
    model,
    Y,
    p,
    time,
    dt,
    top_down_temperature,
)
    set_active_layer_temperature!(Y, model, top_down_temperature)
    explicit = similar(Y)
    implicit = similar(Y)
    ClimaLand.make_exp_tendency(model)(explicit, Y, p, time)
    ClimaLand.make_update_implicit_cache(model)(p, Y, time)
    ClimaLand.make_compute_imp_tendency(model)(implicit, Y, p, time)
    for variable in ClimaLand.prognostic_vars(model.clm5bgc_soil)
        state = getproperty(Y.clm5bgc_soil, variable)
        explicit_rate = getproperty(explicit.clm5bgc_soil, variable)
        implicit_rate = getproperty(implicit.clm5bgc_soil, variable)
        @. state += dt * (explicit_rate + implicit_rate)
    end
    depth = active_layer_depth(p.soil.T, model.clm5bgc_active_layer)
    p.clm5bgc_active_layer.active_layer_depth .= depth
    update_active_layer_memory!(
        Y,
        p,
        time,
        model.clm5bgc_active_layer,
    )
    return vec(Array(parent(p.clm5bgc_soil.face_diffusivity)))
end

@testset "CLM5BGC active-layer depth semantics" begin
    for FT in (Float32, Float64)
        geometry = CLM5BGC.layer_geometry(FT[0.04, 0.11, 0.23, 0.37])
        freezing = FT(273.15)
        @test active_layer_depth(FT[270, 280, 280, 280], geometry, freezing) ==
              zero(FT)
        @test active_layer_depth(FT[280, 279, 278, 277], geometry, freezing) ==
              sum(geometry.thickness)

        profile = FT[278, 276, 270, 268]
        fraction = (profile[2] - freezing) / (profile[2] - profile[3])
        expected = geometry.node_depth[2] +
                   fraction * (geometry.node_depth[3] - geometry.node_depth[2])
        @test active_layer_depth(profile, geometry, freezing) ≈ expected

        derivative = ForwardDiff.derivative(FT(270)) do lower_temperature
            active_layer_depth(
                [FT(278), FT(276), lower_temperature, FT(268)],
                geometry,
                freezing,
            )
        end
        @test isfinite(derivative)
        @test derivative > zero(FT)
    end
end

@testset "Native thermal active layer and bedrock transport mask" begin
    FT = Float64
    thicknesses = FT[0.04, 0.11, 0.23, 0.37]
    model = active_layer_native_model(
        FT;
        layer_thicknesses = thicknesses,
        bedrock_layer = 2,
    )
    Y, p, _ = ClimaLand.initialize(model)
    initialize_active_layer_state!(Y, model, FT[280, 279, 278, 277])
    ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))

    bedrock_depth = sum(thicknesses[1:2])
    @test p.clm5bgc_active_layer.active_layer_depth[] == bedrock_depth
    layer_diffusivity = reverse(
        vec(Array(parent(p.clm5bgc_active_layer.layer_diffusivity))),
    )
    @test all(>(zero(FT)), layer_diffusivity[1:2])
    @test all(iszero, layer_diffusivity[3:4])
    faces = vec(Array(parent(p.clm5bgc_soil.face_diffusivity)))
    @test all(iszero, faces[1:3])
    @test all(iszero, model.litter_adapter.volumetric_flux[:, 3:4])
    input_parent = parent(p.clm5bgc_soil.transported_carbon_input)
    input_data = reshape(input_parent, size(input_parent, 1), :)
    @test all(iszero, input_data[1:2, :])

    set_active_layer_temperature!(Y, model, FT[270, 269, 268, 267])
    ClimaLand.make_update_implicit_cache(model)(p, Y, FT(86400))
    @test iszero(p.clm5bgc_active_layer.active_layer_depth[])
    @test all(
        iszero,
        vec(Array(parent(p.clm5bgc_soil.face_diffusivity)))[1:3],
    )
end

@testset "No-leap active-layer rollover and checkpoint restart" begin
    FT = Float64
    day = FT(86400)
    year = FT(365) * day
    model = active_layer_native_model(FT)
    Y, p, _ = ClimaLand.initialize(model)
    initialize_active_layer_state!(Y, model, FT[270, 269, 268, 267])
    ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))
    callback = only(ClimaLand.get_model_callbacks(model; t0 = zero(FT), Δt = day))
    z = model.clm5bgc_soil.domain.fields.z
    @. Y.clm5bgc_soil.c_soil_slow = FT(0.02) * exp(z / FT(0.2))
    geometry = model.clm5bgc_soil.geometry
    freezing = model.clm5bgc_active_layer.freezing_temperature
    frozen_profile = FT[270, 269, 268, 267]
    thawing_profile = FT[278, 276, 270, 268]
    maximum_profile = FT[280, 279, 278, 277]
    thawing_depth = active_layer_depth(thawing_profile, geometry, freezing)
    maximum_depth = sum(geometry.thickness)
    update_cache! = ClimaLand.make_update_cache(model)

    for (phase, time, profile, expected_depth, expected_maximum) in (
        (:frozen, FT(60) * day, frozen_profile, zero(FT), zero(FT)),
        (
            :thawing,
            FT(140) * day,
            thawing_profile,
            thawing_depth,
            thawing_depth,
        ),
        (
            :maximum_thaw,
            FT(220) * day,
            maximum_profile,
            maximum_depth,
            maximum_depth,
        ),
    )
        @testset "$phase" begin
            set_active_layer_temperature!(Y, model, profile)
            update_cache!(p, Y, time)
            callback.affect!((; u = Y, p, t = time))
            @test p.clm5bgc_active_layer.active_layer_depth[] ≈ expected_depth
            @test Y.clm5bgc_active_layer.current_year_maximum_active_layer_depth[] ≈
                  expected_maximum
        end
    end

    mktempdir() do directory
        ClimaLand.save_checkpoint(Y, FT(220) * day, directory; model)
        restarted, restart_time = ClimaLand.read_checkpoint(
            checkpoint_file(directory);
            model,
        )
        restarted_p = ClimaLand.initialize(model)[2]
        ClimaLand.make_set_initial_cache(model)(
            restarted_p,
            restarted,
            restart_time,
        )

        original_faces = deterministic_clm_step!(
            model,
            Y,
            p,
            FT(320) * day,
            FT(60),
            frozen_profile,
        )
        restarted_faces = deterministic_clm_step!(
            model,
            restarted,
            restarted_p,
            FT(320) * day,
            FT(60),
            frozen_profile,
        )
        @test restarted_faces == original_faces
        @test clm_pool_values(model, restarted) == clm_pool_values(model, Y)
        @test active_layer_memory(restarted) == active_layer_memory(Y)
        @test first(active_layer_memory(Y)) == maximum_depth
        @test iszero(p.clm5bgc_active_layer.active_layer_depth[])
        @test iszero(restarted_p.clm5bgc_active_layer.active_layer_depth[])

        for cache in (p, restarted_p)
            cache.clm5bgc_active_layer.active_layer_depth .= zero(FT)
        end
        update_active_layer_memory!(
            Y,
            p,
            year,
            model.clm5bgc_active_layer,
        )
        update_active_layer_memory!(
            restarted,
            restarted_p,
            year,
            model.clm5bgc_active_layer,
        )
        @test Y.clm5bgc_active_layer.previous_year_maximum_active_layer_depth[] ==
              maximum_depth
        @test Y.clm5bgc_active_layer.current_year_maximum_active_layer_depth[] ==
              zero(FT)
        @test active_layer_memory(restarted) == active_layer_memory(Y)

        boundary_directory = joinpath(directory, "boundary")
        mkpath(boundary_directory)
        ClimaLand.save_checkpoint(Y, year, boundary_directory; model)
        boundary_restart, _ = ClimaLand.read_checkpoint(
            checkpoint_file(boundary_directory);
            model,
        )
        @test active_layer_memory(boundary_restart) == active_layer_memory(Y)
        boundary_p = ClimaLand.initialize(model)[2]
        ClimaLand.make_set_initial_cache(model)(boundary_p, boundary_restart, year)

        restarted_callback = only(
            ClimaLand.get_model_callbacks(model; t0 = year, Δt = day),
        )
        @test !restarted_callback.condition(
            nothing,
            year,
            (; t = year),
        )
        @test restarted_callback.condition(
            nothing,
            year + day,
            (; t = year + day),
        )
        set_active_layer_temperature!(
            boundary_restart,
            model,
            FT[270, 269, 268, 267],
        )
        restarted_callback.affect!(
            (; u = boundary_restart, p = boundary_p, t = year + day),
        )
        @test active_layer_memory(boundary_restart) ==
              (zero(FT), maximum_depth)

        original_faces = deterministic_clm_step!(
            model,
            Y,
            p,
            year + FT(120) * day,
            FT(60),
            FT[279, 277, 270, 268],
        )
        restarted_faces = deterministic_clm_step!(
            model,
            boundary_restart,
            boundary_p,
            year + FT(120) * day,
            FT(60),
            FT[279, 277, 270, 268],
        )
        @test restarted_faces == original_faces
        @test clm_pool_values(model, boundary_restart) ==
              clm_pool_values(model, Y)
        @test active_layer_memory(boundary_restart) == active_layer_memory(Y)
    end
end
