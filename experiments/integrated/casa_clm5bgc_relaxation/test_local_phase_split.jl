using Test

import Dates
import ClimaCore
import ClimaTimeSteppers as CTS
import ClimaUtilities.TimeManager: ITime, seconds
using ClimaLand

const Soil = ClimaLand.Soil

include("native_year_runner.jl")
using .CASACLM5BGCNativeYearRunner

include("../../../test/integrated/casa_clm5bgc_test_utils.jl")

const PROVIDER_CONTAINER = Module(gensym(:CASACLM5BGCLocalPhaseProviderTest))
Base.include(PROVIDER_CONTAINER, joinpath(@__DIR__, "native_site_provider.jl"))
const PROVIDER_MODULE =
    getfield(PROVIDER_CONTAINER, :CASACLM5BGCNativeSiteProvider)

function layer_field(space, values)
    field = ClimaCore.Fields.zeros(space)
    vec(parent(field)) .= values
    return field
end

point_value(value::ClimaCore.Fields.Field, layer) =
    ClimaCore.Fields.field_values(value)[layer]
point_value(value, _) = value

test_van_genuchten(α::FT, n::FT) where {FT <: AbstractFloat} =
    ClimaLand.Soil.vanGenuchten{FT}(; @NamedTuple{α::FT, n::FT}((α, n))...)

function independent_local_phase_parameters(model, layer)
    parameters = model.soil.parameters
    earth = parameters.earth_param_set
    return Soil.LocalPhaseChangeParameters(;
        ν = point_value(parameters.ν, layer),
        θ_r = point_value(parameters.θ_r, layer),
        ρc_ds = point_value(parameters.ρc_ds, layer),
        κ_dry = point_value(parameters.κ_dry, layer),
        κ_sat_unfrozen = point_value(parameters.κ_sat_unfrozen, layer),
        κ_sat_frozen = point_value(parameters.κ_sat_frozen, layer),
        α = parameters.α,
        β = parameters.β,
        ν_ss_om = point_value(parameters.ν_ss_om, layer),
        ν_ss_quartz = point_value(parameters.ν_ss_quartz, layer),
        ν_ss_gravel = point_value(parameters.ν_ss_gravel, layer),
        hydrology_cm = point_value(parameters.hydrology_cm, layer),
        ρ_i = Soil.LP.ρ_cloud_ice(earth),
        ρ_l = Soil.LP.ρ_cloud_liq(earth),
        cp_i = Soil.LP.cp_i(earth),
        cp_l = Soil.LP.cp_l(earth),
        T_0 = Soil.LP.T_0(earth),
        LH_f0 = Soil.LP.LH_f0(earth),
        T_freeze = Soil.LP.T_freeze(earth),
        grav = Soil.LP.grav(earth),
    )
end

function independent_failure_endpoint_residual(
    transfer,
    initial_liquid,
    initial_ice,
    energy,
    timestep,
    layer_thickness,
    parameters,
)
    density_ratio = parameters.ρ_i / parameters.ρ_l
    water_equivalent = initial_liquid + density_ratio * initial_ice
    lower = -density_ratio * initial_ice
    upper = initial_liquid - parameters.θ_r
    if transfer == lower
        liquid = water_equivalent
        ice = 0.0
    elseif transfer == upper
        liquid = parameters.θ_r
        ice = (water_equivalent - parameters.θ_r) / density_ratio
    else
        liquid = initial_liquid - transfer
        ice = (water_equivalent - liquid) / density_ratio
    end
    physical_liquid = Soil.volumetric_liquid_fraction(
        liquid,
        parameters.ν - ice,
        parameters.θ_r,
    )
    heat_capacity =
        parameters.ρc_ds +
        physical_liquid * parameters.ρ_l * parameters.cp_l +
        ice * parameters.ρ_i * parameters.cp_i
    temperature =
        parameters.T_0 +
        (energy + ice * parameters.ρ_i * parameters.LH_f0) / heat_capacity
    conductivity = Soil.thermal_conductivity(
        parameters.κ_dry,
        Soil.kersten_number(
            ice,
            Soil.relative_saturation(physical_liquid, ice, parameters.ν),
            parameters.α,
            parameters.β,
            parameters.ν_ss_om,
            parameters.ν_ss_quartz,
            parameters.ν_ss_gravel,
        ),
        Soil.κ_sat(
            physical_liquid,
            ice,
            parameters.κ_sat_unfrozen,
            parameters.κ_sat_frozen,
        ),
    )
    source = Soil.phase_change_source(
        physical_liquid,
        ice,
        temperature,
        Soil.thermal_time(heat_capacity, layer_thickness, conductivity),
        parameters.ν,
        parameters.θ_r,
        parameters.hydrology_cm,
        parameters.ρ_i,
        parameters.ρ_l,
        parameters.LH_f0,
        parameters.T_freeze,
        parameters.grav,
    )
    return transfer - timestep * source
end

function build_local_phase_model(; field_parameters = true)
    FT = Float64
    thickness = FT[0.13, 0.31, 0.56]
    carbon = coupled_model(
        FT;
        plant_temporal_mode = PlantCASA.ContinuousRate(),
        soil_temporal_mode = ClimaLand.ContinuousRate(),
        layer_thicknesses = thickness,
        soil_organic_matter_diffusivity = (z, t) -> FT(1e-9),
    )
    domain = carbon.clm5bgc_soil.domain
    space = domain.space.subsurface
    parameters = ClimaLand.Parameters.create_toml_dict(FT)
    atmosphere, radiation =
        ClimaLand.prescribed_analytic_forcing(FT; toml_dict = parameters)
    bottom_up_porosity = FT[0.43, 0.47, 0.51]
    bottom_up_residual = FT[0.06, 0.07, 0.08]
    bottom_up_conductivity = FT[8e-7, 1e-6, 1.2e-6]
    closures = (
        Soil.vanGenuchten{Float64}(; α = 2.1, n = 1.35),
        Soil.vanGenuchten{Float64}(; α = 2.4, n = 1.43),
        Soil.vanGenuchten{Float64}(; α = 2.8, n = 1.52),
    )
    hydrology_cm =
        test_van_genuchten.(
            layer_field(space, Float64[2.1, 2.4, 2.8]),
            layer_field(space, Float64[1.35, 1.43, 1.52]),
        )
    retention_parameters = (;
        ν = layer_field(space, bottom_up_porosity),
        hydrology_cm,
        K_sat = layer_field(space, bottom_up_conductivity),
        θ_r = layer_field(space, bottom_up_residual),
    )
    composition_parameters = (;
        ν_ss_om = layer_field(space, FT[0.04, 0.03, 0.02]),
        ν_ss_quartz = layer_field(space, FT[0.30, 0.35, 0.40]),
        ν_ss_gravel = layer_field(space, FT[0.05, 0.04, 0.03]),
    )
    original_soil = if field_parameters
        Soil.EnergyHydrology{FT}(
            domain,
            (; atmos = atmosphere, radiation),
            parameters;
            albedo = Soil.ConstantTwoBandSoilAlbedo{FT}(),
            runoff = Soil.Runoff.NoRunoff(),
            S_s = layer_field(space, fill(FT(1e-3), 3)),
            retention_parameters,
            composition_parameters,
        )
    else
        Soil.EnergyHydrology{FT}(
            domain,
            (; atmos = atmosphere, radiation),
            parameters;
            column_energy_hydrology_kwargs(FT)...,
        )
    end
    split_soil = Base.invokelatest(
        getfield(PROVIDER_MODULE, :without_explicit_phase_change),
        original_soil,
    )
    model = ClimaLand.CASAPlantEnergyHydrologyModel{FT}(
        split_soil,
        carbon;
        rooting_depth = FT(0.5),
        fpi_policy = ClimaLand.PrescribedFPI((z, t) -> FT(0.9)),
        anoxia_policy = ClimaLand.PrescribedAnoxia((z, t) -> FT(0.95)),
    )
    return (;
        model,
        original_soil,
        split_soil,
        thickness,
        bottom_up_porosity,
        bottom_up_residual,
        closures,
    )
end

function initialize_local_phase_state!(Y, model)
    FT = eltype(Y)
    set_coupled_initial_state!(Y, FT)
    Y.clm5bgc_active_layer.current_year_maximum_active_layer_depth .= zero(FT)
    Y.clm5bgc_active_layer.previous_year_maximum_active_layer_depth .= zero(FT)
    liquid = FT[0.24, 0.25, 0.26]
    ice = FT[0.08, 0.06, 0.04]
    temperature = FT[269.0, 272.5, 273.3]
    vec(parent(Y.soil.ϑ_l)) .= liquid
    vec(parent(Y.soil.θ_i)) .= ice
    physical_liquid = @. Soil.volumetric_liquid_fraction(
        Y.soil.ϑ_l,
        model.soil.parameters.ν - Y.soil.θ_i,
        model.soil.parameters.θ_r,
    )
    heat_capacity = @. Soil.volumetric_heat_capacity(
        physical_liquid,
        Y.soil.θ_i,
        model.soil.parameters.ρc_ds,
        model.soil.parameters.earth_param_set,
    )
    vec(parent(Y.soil.ρe_int)) .=
        Soil.volumetric_internal_energy.(
            vec(parent(Y.soil.θ_i)),
            vec(parent(heat_capacity)),
            temperature,
            Ref(model.soil.parameters.earth_param_set),
        )
    return Y
end

function initialized_state(model, time = 0.0)
    Y, p, _ = ClimaLand.initialize(model)
    initialize_local_phase_state!(Y, model)
    ClimaLand.make_set_initial_cache(model)(p, Y, time)
    return Y, p
end

function save_state(Y, model, time, directory)
    mkpath(directory)
    ClimaLand.save_checkpoint(Y, time, directory; model)
    return only(
        filter(
            path -> endswith(path, ".hdf5"),
            readdir(directory; join = true),
        ),
    )
end

function soil_with_sources(soil::Soil.EnergyHydrology{FT}, sources) where {FT}
    return Soil.EnergyHydrology{
        FT,
        typeof(soil.parameters),
        typeof(soil.domain),
        typeof(soil.boundary_conditions),
        typeof(sources),
    }(
        soil.parameters,
        soil.domain,
        soil.boundary_conditions,
        sources,
        soil.lateral_flow,
    )
end

function fieldvector_snapshot(value)
    result = Dict{String, Any}()
    for component in propertynames(value)
        component_value = getproperty(value, component)
        try
            result[String(component)] = Array(parent(component_value))
            continue
        catch
        end
        for variable in propertynames(component_value)
            field = getproperty(component_value, variable)
            result["$component.$variable"] = Array(parent(field))
        end
    end
    return result
end

function advance_native_step!(simulation, model, invariant_record)
    ClimaLand.Simulations.step!(simulation)
    ClimaLand.make_update_cache(model)(
        simulation._integrator.p,
        simulation._integrator.u,
        simulation._integrator.t,
    )
    update_state_invariant!(invariant_record, model, simulation._integrator.u)
    return nothing
end

@testset "experiment soil sources exclude only explicit phase change" begin
    setup = build_local_phase_model()
    original = setup.original_soil.sources
    expected =
        Tuple(source for source in original if !(source isa Soil.PhaseChange))
    @test count(source -> source isa Soil.PhaseChange, original) == 1
    @test count(
        source -> source isa Soil.PhaseChange,
        setup.split_soil.sources,
    ) == 0
    @test length(setup.split_soil.sources) == length(original) - 1
    @test all(
        setup.split_soil.sources[index] === expected[index] for
        index in eachindex(expected)
    )
    @test setup.model.soil.sources === setup.split_soil.sources
    @test setup.split_soil.parameters === setup.original_soil.parameters
    @test setup.split_soil.domain === setup.original_soil.domain
    @test setup.split_soil.boundary_conditions ===
          setup.original_soil.boundary_conditions
    @test setup.split_soil.lateral_flow === setup.original_soil.lateral_flow
    layer_thickness = local_phase_change_layer_thicknesses(setup.model)
    @test layer_thickness == reverse(setup.thickness)
    @test setup.model.soil.parameters.hydrology_cm isa ClimaCore.Fields.Field
    for layer in 1:3
        scalarized = local_phase_change_parameters(setup.model, layer)
        independent = independent_local_phase_parameters(setup.model, layer)
        @test scalarized == independent
        @test scalarized.ν == setup.bottom_up_porosity[layer]
        @test scalarized.θ_r == setup.bottom_up_residual[layer]
        @test scalarized.hydrology_cm === setup.closures[layer]
        @test scalarized.hydrology_cm.α == (2.1, 2.4, 2.8)[layer]
        @test scalarized.hydrology_cm.n == (1.35, 1.43, 1.52)[layer]
    end
    remove_phase = getfield(PROVIDER_MODULE, :without_explicit_phase_change)
    @test_throws ErrorException Base.invokelatest(
        remove_phase,
        setup.split_soil,
    )
    phase = only(source for source in original if source isa Soil.PhaseChange)
    duplicate = soil_with_sources(setup.original_soil, (original..., phase))
    @test_throws ErrorException Base.invokelatest(remove_phase, duplicate)
end
GC.gc()

@testset "bottom-up local phase solve is atomic and conservative" begin
    setup = build_local_phase_model(; field_parameters = false)
    model = setup.model
    Y, _ = initialized_state(model)
    dt = 225.0
    layer_thickness = local_phase_change_layer_thicknesses(model)
    @test layer_thickness == reverse(setup.thickness)

    initial_liquid = copy(vec(parent(Y.soil.ϑ_l)))
    initial_ice = copy(vec(parent(Y.soil.θ_i)))
    initial_energy = copy(vec(parent(Y.soil.ρe_int)))
    density_ratio =
        Soil.LP.ρ_cloud_ice(model.soil.parameters.earth_param_set) /
        Soil.LP.ρ_cloud_liq(model.soil.parameters.earth_param_set)
    initial_water = initial_liquid .+ density_ratio .* initial_ice
    expected = map(eachindex(layer_thickness)) do layer
        parameters = independent_local_phase_parameters(model, layer)
        Soil.local_phase_change_update(
            initial_liquid[layer],
            initial_ice[layer],
            initial_energy[layer],
            dt,
            layer_thickness[layer],
            parameters,
        )
    end
    record = new_local_phase_change_record(dt, length(layer_thickness))
    results = apply_local_phase_change!(record, model, Y, dt)
    @test results == expected
    @test vec(parent(Y.soil.ϑ_l)) ==
          getproperty.(expected, :augmented_liquid_fraction)
    @test vec(parent(Y.soil.θ_i)) == getproperty.(expected, :ice_fraction)
    @test vec(parent(Y.soil.ρe_int)) == initial_energy
    @test vec(parent(Y.soil.ϑ_l)) .+ density_ratio .* vec(parent(Y.soil.θ_i)) ≈
          initial_water rtol = 8eps(Float64) atol = 8eps(Float64)
    @test minimum(vec(parent(Y.soil.ϑ_l))) >= minimum(
        independent_local_phase_parameters(model, layer).θ_r for layer in 1:3
    )
    @test minimum(vec(parent(Y.soil.θ_i))) >= 0
    @test record["completed_step_count"] == 1
    @test record["layer_solve_count"] == 3
    @test record["maximum_iterations"] ==
          maximum(result.iterations for result in results)
    @test record["maximum_absolute_residual"] ==
          maximum(abs(result.residual) for result in results)
    @test record["maximum_absolute_phase_transfer_liquid_fraction"] == maximum(
        abs(result.phase_transfer_liquid_fraction) for result in results
    )
    @test record["phase_active_count"] ==
          count(result.phase_active for result in results)
    @test record["bound_active_count"] ==
          count(result.bound_active for result in results)
    @test record["variational_inequality_bound_count"] == 0
    @test record["upper_bound_variational_inequality_count"] == 0
    @test record["lower_bound_variational_inequality_count"] == 0
    @test record["cumulative_absolute_bound_active_phase_transfer_liquid_fraction"] ==
          0
    @test record["maximum_absolute_bound_active_phase_transfer_liquid_fraction"] ==
          0
    @test record["cumulative_signed_complementarity_reaction"] == 0
    @test record["cumulative_absolute_complementarity_reaction"] == 0
    @test record["maximum_absolute_complementarity_reaction"] == 0
    @test record["cumulative_signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] ==
          0
    @test record["cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] ==
          0
    @test record["maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] ==
          0
    @test record["cumulative_signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] ==
          0
    @test record["cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] ==
          0
    @test record["maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] ==
          0
    @test isnothing(
        record["maximum_depth_weighted_variational_inequality_certificate"],
    )
    @test isnothing(record["maximum_variational_inequality_certificate"])
    @test record["representability_limited_count"] == 0
    @test record["representability_certificate_checked_count"] == 0
    @test record["representability_certificate_invalid_count"] == 0
    @test record["residual_tolerance_exceeded_count"] == 0
    @test record["certified_representability_residual_tolerance_exceeded_count"] ==
          0
    @test record["uncertified_residual_tolerance_exceeded_count"] == 0
    @test record["maximum_representability_residual_to_tolerance_ratio"] == 0
    @test isnothing(record["maximum_representability_certificate"])
    final_water =
        vec(parent(Y.soil.ϑ_l)) .+ density_ratio .* vec(parent(Y.soil.θ_i))
    @test record["maximum_absolute_water_equivalent_error"] ==
          maximum(abs.(final_water .- initial_water))
    @test record["maximum_absolute_internal_energy_error_J_m3"] ==
          maximum(abs.(vec(parent(Y.soil.ρe_int)) .- initial_energy))
    @test record["schema"] == "climaland-casa-clm5bgc-local-phase-change-v1"
    @test record["policy"] == Dict(
        "enabled" => true,
        "method" => "local_conservative_backward_euler",
        "splitting" => "first_order_lie_after_accepted_nonphase_ars111_step",
        "execution" => "cpu_only_scalar_bound_constrained_bisection",
        "phase_source" => "ClimaLand.Soil.phase_change_source",
        "water_policy" => "fixed_water_equivalent_storage",
        "energy_policy" => "fixed_internal_energy",
        "root_solver" => "deterministic_bisection_for_interior_roots",
        "tolerance_policy" => "16eps_scale_aware_transfer_and_residual",
        "iteration_limit_policy" => "twice_floating_point_precision_bits",
        "representability_policy" => "adjacent_finite_opposite_sign_bracket_minimum_residual_endpoint",
        "bound_constraint_policy" => "finite_endpoint_variational_inequality",
        "complementarity_policy" => "exact_bound_equality_and_oriented_nonnegative_multiplier",
        "depth_weighted_variational_inequality_diagnostics" => Dict(
            "scope" => "accepted_variational_inequality_events_only",
            "layer_orientation" => "bottom_up",
            "mass_scale" => "rho_l_kg_m3_times_layer_thickness_m",
            "phase_transfer_quantity" => "phase_transfer_liquid_fraction_q",
            "complementarity_reaction_quantity" => "discrete_residual_F_equals_q_minus_dt_times_phase_source",
            "sign_convention" => "positive_q_and_F_are_freezing",
            "units" => "kg_liquid_water_equivalent_m-2",
            "commit_order" => "after_result_certificate_water_and_energy_validation",
        ),
    )
    @test record["residual_acceptance_policy"] ==
          "residual_tolerance_or_adjacent_sign_change_or_finite_endpoint_variational_inequality_certificate"
    @test record["expected_layer_count"] == 3
    @test record["removed_explicit_phase_change_source_count"] == 1

    regression_parameters = Soil.LocalPhaseChangeParameters(;
        ν = 0.399474561214447,
        θ_r = 0.07724496722221375,
        ρc_ds = 1.2332190682440428e6,
        κ_dry = 0.20859587282579414,
        κ_sat_unfrozen = 1.3934638904785375,
        κ_sat_frozen = 2.3943820961568494,
        α = 0.24,
        β = 18.3,
        ν_ss_om = 0.0871334820985794,
        ν_ss_quartz = 0.18120750784873962,
        ν_ss_gravel = 0.02459433116018772,
        hydrology_cm = Soil.vanGenuchten{Float64}(;
            α = 0.9305630922317505,
            n = 1.4591776132583618,
        ),
        ρ_i = 916.7,
        ρ_l = 1000.0,
        cp_i = 2070.0,
        cp_l = 4181.0,
        T_0 = 273.16,
        LH_f0 = 333600.0,
        T_freeze = 273.15,
        grav = 9.81,
    )
    certified = Soil.local_phase_change_update(
        0.21449685424645426,
        0.17906464756365997,
        -6.166451402293574e7,
        900.0,
        0.02,
        regression_parameters,
    )
    @test certified.representability_limited
    @test valid_local_phase_result(certified)
    certificate = local_phase_representability_certificate(certified, 3, 20)
    @test certificate["completed_step"] == 3
    @test certificate["bottom_up_layer"] == 20
    @test certificate["convergence_reason"] == "representability_limited"
    @test certificate["final_bracket_lower"] === certified.final_bracket_lower
    @test certificate["final_bracket_upper"] === certified.final_bracket_upper
    @test certificate["final_lower_residual"] === certified.final_lower_residual
    @test certificate["final_upper_residual"] === certified.final_upper_residual
    @test certificate["selected_bracket_endpoint"] == "lower"
    @test certificate["phase_transfer_liquid_fraction"] ===
          certified.phase_transfer_liquid_fraction
    @test certificate["residual"] === certified.residual
    @test certificate["residual_tolerance"] === certified.residual_tolerance
    @test certificate["residual_to_tolerance_ratio"] ===
          abs(certified.residual) / certified.residual_tolerance
    @test !valid_local_phase_result(
        merge(certified, (; representability_bracket_adjacent = false)),
    )
    @test !valid_local_phase_result(
        merge(
            certified,
            (; final_bracket_upper = nextfloat(certified.final_bracket_upper)),
        ),
    )
    @test !valid_local_phase_result(
        merge(
            certified,
            (; final_upper_residual = -certified.final_upper_residual),
        ),
    )
    @test !valid_local_phase_result(
        merge(certified, (; final_lower_residual = NaN)),
    )
    @test !valid_local_phase_result(
        merge(
            certified,
            (;
                phase_transfer_liquid_fraction = certified.final_bracket_upper,
                residual = certified.final_upper_residual,
                selected_bracket_endpoint = :upper,
            ),
        ),
    )
    @test !valid_local_phase_result(
        merge(certified, (; residual_tolerance = abs(certified.residual))),
    )

    invalid_Y, _ = initialized_state(model)
    vec(parent(invalid_Y.soil.θ_i)) .= initial_ice
    vec(parent(invalid_Y.soil.θ_i))[2] = -0.01
    before = fieldvector_snapshot(invalid_Y)
    invalid_record = new_local_phase_change_record(dt, 3)
    @test_throws DomainError apply_local_phase_change!(
        invalid_record,
        model,
        invalid_Y,
        dt,
    )
    @test fieldvector_snapshot(invalid_Y) == before
    @test invalid_record["completed_step_count"] == 0
    @test invalid_record["layer_solve_count"] == 0
    for name in (
        "cumulative_signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
        "cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
        "maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
        "cumulative_signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
        "cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
        "maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
    )
        @test invalid_record[name] == 0
    end
    @test isnothing(
        invalid_record["maximum_depth_weighted_variational_inequality_certificate"],
    )

    constrained_Y, _ = initialized_state(model)
    constrained_layer = 1
    constrained_parameters =
        independent_local_phase_parameters(model, constrained_layer)
    constrained_liquid = constrained_parameters.θ_r - 0.001
    constrained_ice = 0.05
    vec(parent(constrained_Y.soil.ϑ_l))[constrained_layer] = constrained_liquid
    vec(parent(constrained_Y.soil.θ_i))[constrained_layer] = constrained_ice
    constrained_energy =
        vec(parent(constrained_Y.soil.ρe_int))[constrained_layer]
    constrained_record = new_local_phase_change_record(dt, 3)
    constrained_results =
        apply_local_phase_change!(constrained_record, model, constrained_Y, dt)
    constrained_result = constrained_results[constrained_layer]
    @test constrained_result.convergence_reason ==
          :upper_bound_variational_inequality
    @test constrained_result.variational_inequality_limited
    @test constrained_result.variational_inequality_bound == :upper
    @test constrained_result.variational_inequality_satisfied
    @test constrained_result.augmented_liquid_fraction ===
          constrained_parameters.θ_r
    @test constrained_result.internal_energy === constrained_energy
    @test constrained_record["variational_inequality_bound_count"] == 1
    @test constrained_record["upper_bound_variational_inequality_count"] == 1
    @test constrained_record["lower_bound_variational_inequality_count"] == 0
    @test constrained_record["cumulative_absolute_bound_active_phase_transfer_liquid_fraction"] ===
          abs(constrained_result.phase_transfer_liquid_fraction)
    @test constrained_record["maximum_absolute_bound_active_phase_transfer_liquid_fraction"] ===
          abs(constrained_result.phase_transfer_liquid_fraction)
    @test constrained_record["cumulative_signed_complementarity_reaction"] ===
          constrained_result.signed_complementarity_reaction
    @test constrained_record["cumulative_absolute_complementarity_reaction"] ===
          abs(constrained_result.signed_complementarity_reaction)
    @test constrained_record["maximum_absolute_complementarity_reaction"] ===
          abs(constrained_result.signed_complementarity_reaction)
    liquid_water_density = 1000.0
    constrained_layer_thickness = 0.56
    phase_transfer_mass =
        liquid_water_density *
        constrained_layer_thickness *
        constrained_result.phase_transfer_liquid_fraction
    discrete_reaction_mass =
        liquid_water_density *
        constrained_layer_thickness *
        constrained_result.signed_complementarity_reaction
    @test independent_local_phase_parameters(model, constrained_layer).ρ_l ===
          liquid_water_density
    @test layer_thickness[constrained_layer] === constrained_layer_thickness
    @test constrained_record["cumulative_signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] ===
          phase_transfer_mass
    @test constrained_record["cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] ===
          abs(phase_transfer_mass)
    @test constrained_record["maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] ===
          abs(phase_transfer_mass)
    @test constrained_record["cumulative_signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] ===
          discrete_reaction_mass
    @test constrained_record["cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] ===
          abs(discrete_reaction_mass)
    @test constrained_record["maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] ===
          abs(discrete_reaction_mass)
    constrained_certificate =
        constrained_record["maximum_variational_inequality_certificate"]
    @test constrained_certificate["completed_step"] == 1
    @test constrained_certificate["bottom_up_layer"] == constrained_layer
    @test constrained_certificate["bound"] == "upper"
    @test constrained_certificate["convergence_reason"] ==
          "upper_bound_variational_inequality"
    @test constrained_certificate["initial_bracket_lower"] ===
          constrained_result.initial_bracket_lower
    @test constrained_certificate["initial_bracket_upper"] ===
          constrained_result.initial_bracket_upper
    @test constrained_certificate["zero_transfer_in_physical_bracket"] ==
          constrained_result.zero_transfer_in_physical_bracket
    @test constrained_certificate["residual"] === constrained_result.residual
    @test constrained_certificate["phase_transfer_liquid_fraction"] ===
          constrained_result.phase_transfer_liquid_fraction
    @test constrained_certificate["absolute_bound_active_phase_transfer_liquid_fraction"] ===
          constrained_result.absolute_bound_active_phase_transfer_liquid_fraction
    @test constrained_certificate["residual_tolerance"] ===
          constrained_result.residual_tolerance
    @test constrained_certificate["residual_to_tolerance_ratio"] ===
          abs(constrained_result.residual) /
          constrained_result.residual_tolerance
    @test constrained_certificate["signed_complementarity_reaction"] ===
          constrained_result.signed_complementarity_reaction
    @test constrained_certificate["complementarity_multiplier"] ===
          constrained_result.complementarity_multiplier
    @test constrained_certificate["absolute_complementarity_reaction"] ===
          constrained_result.absolute_complementarity_reaction
    @test constrained_certificate["complementarity_slack"] === 0.0
    @test constrained_certificate["complementarity_violation"] === 0.0
    @test constrained_certificate["complementarity_product"] === 0.0
    constrained_weighted_certificate =
        constrained_record["maximum_depth_weighted_variational_inequality_certificate"]
    @test !haskey(constrained_certificate, "liquid_water_density_kg_m3")
    @test constrained_weighted_certificate["liquid_water_density_kg_m3"] ===
          liquid_water_density
    @test constrained_weighted_certificate["layer_thickness_m"] ===
          constrained_layer_thickness
    @test constrained_weighted_certificate["signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] ===
          phase_transfer_mass
    @test constrained_weighted_certificate["absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"] ===
          abs(phase_transfer_mass)
    @test constrained_weighted_certificate["signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] ===
          discrete_reaction_mass
    @test constrained_weighted_certificate["absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] ===
          abs(discrete_reaction_mass)

    weighted_Y, _ = initialized_state(model)
    weighted_layers = (1, 3)
    weighted_deficits = (0.001, 0.002)
    for (layer, deficit) in zip(weighted_layers, weighted_deficits)
        parameters = independent_local_phase_parameters(model, layer)
        vec(parent(weighted_Y.soil.ϑ_l))[layer] = parameters.θ_r - deficit
        vec(parent(weighted_Y.soil.θ_i))[layer] = 0.05
    end
    weighted_record = new_local_phase_change_record(dt, 3)
    weighted_results =
        apply_local_phase_change!(weighted_record, model, weighted_Y, dt)
    @test all(
        weighted_results[layer].variational_inequality_limited for
        layer in weighted_layers
    )
    raw_reactions = map(
        layer ->
            abs(weighted_results[layer].signed_complementarity_reaction),
        weighted_layers,
    )
    weighted_reactions = map(weighted_layers) do layer
        1000.0 * (0.56, 0.31, 0.13)[layer] * raw_reactions[layer == 1 ? 1 : 2]
    end
    @test raw_reactions[2] > raw_reactions[1]
    @test weighted_reactions[1] > weighted_reactions[2]
    raw_certificate =
        weighted_record["maximum_variational_inequality_certificate"]
    depth_weighted_certificate =
        weighted_record["maximum_depth_weighted_variational_inequality_certificate"]
    @test raw_certificate["bottom_up_layer"] == 3
    @test depth_weighted_certificate["bottom_up_layer"] == 1
    @test depth_weighted_certificate["absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"] ===
          weighted_record["maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"]
    @test !valid_local_phase_result(
        merge(constrained_result, (; variational_inequality_bound = :lower)),
    )
    @test !valid_local_phase_result(
        merge(constrained_result, (; residual = -constrained_result.residual)),
    )
    @test !valid_local_phase_result(
        merge(
            constrained_result,
            (;
                phase_transfer_liquid_fraction = prevfloat(
                    constrained_result.phase_transfer_liquid_fraction,
                ),
            ),
        ),
    )
    @test !valid_local_phase_result(
        merge(
            constrained_result,
            (;
                final_bracket_lower = prevfloat(
                    constrained_result.final_bracket_lower,
                )
            ),
        ),
    )
    @test !valid_local_phase_result(
        merge(
            constrained_result,
            (;
                absolute_bound_active_phase_transfer_liquid_fraction = prevfloat(
                    constrained_result.absolute_bound_active_phase_transfer_liquid_fraction,
                ),
            ),
        ),
    )
    @test !valid_local_phase_result(
        merge(constrained_result, (; solver = :bisection)),
    )
    @test !valid_local_phase_result(
        merge(constrained_result, (; converged = false)),
    )
    @test !valid_local_phase_result(
        merge(
            constrained_result,
            (;
                signed_complementarity_reaction = -constrained_result.signed_complementarity_reaction,
            ),
        ),
    )
    @test !valid_local_phase_result(
        merge(
            constrained_result,
            (;
                complementarity_multiplier = -constrained_result.complementarity_multiplier,
            ),
        ),
    )
    @test !valid_local_phase_result(
        merge(constrained_result, (; complementarity_slack = eps(Float64))),
    )
    @test !valid_local_phase_result(
        merge(constrained_result, (; variational_inequality_satisfied = false)),
    )
    @test !valid_local_phase_result(
        merge(
            constrained_result,
            (;
                absolute_complementarity_reaction = prevfloat(
                    constrained_result.absolute_complementarity_reaction,
                ),
            ),
        ),
    )
    @test !valid_local_phase_result(
        merge(constrained_result, (; complementarity_violation = eps(Float64))),
    )
    @test !valid_local_phase_result(
        merge(constrained_result, (; complementarity_product = eps(Float64))),
    )

    failure_Y, _ = initialized_state(model)
    failure_layer = 1
    failure_parameters =
        independent_local_phase_parameters(model, failure_layer)
    failure_liquid = failure_parameters.θ_r - 0.001
    failure_ice = 0.0001
    vec(parent(failure_Y.soil.ϑ_l))[failure_layer] = failure_liquid
    vec(parent(failure_Y.soil.θ_i))[failure_layer] = failure_ice
    failure_energy = vec(parent(failure_Y.soil.ρe_int))[failure_layer]
    failure_before = fieldvector_snapshot(failure_Y)
    failure_record = new_local_phase_change_record(dt, 3)
    caught = try
        apply_local_phase_change!(
            failure_record,
            model,
            failure_Y,
            dt;
            attempted_step = 7,
            attempted_time_seconds = 1575.0,
        )
        nothing
    catch error
        error
    end
    @test caught isa DomainError
    @test occursin(
        "water-equivalent storage is infeasible",
        sprint(showerror, caught),
    )
    @test isequal(fieldvector_snapshot(failure_Y), failure_before)
    @test failure_record["completed_step_count"] == 0
    @test failure_record["layer_solve_count"] == 0
    @test failure_record["phase_active_count"] == 0
    @test failure_record["maximum_absolute_residual"] == 0

    context = failure_record["failure"]
    density_ratio = failure_parameters.ρ_i / failure_parameters.ρ_l
    water_equivalent = failure_liquid + density_ratio * failure_ice
    lower = -density_ratio * failure_ice
    upper = failure_liquid - failure_parameters.θ_r
    @test context["schema"] ==
          "climaland-casa-clm5bgc-local-phase-change-failure-v1"
    @test context["attempted_step"] == 7
    @test context["attempted_time_seconds"] == 1575.0
    @test context["bottom_up_layer"] == failure_layer
    @test context["top_down_layer"] == 3
    @test context["layer_count"] == 3
    @test context["error_type"] == "DomainError"
    @test context["state_unchanged_on_failure"] === true
    @test occursin(
        "water-equivalent storage is infeasible",
        context["error_message"],
    )
    @test context["residual_liquid_fraction"] === failure_parameters.θ_r
    @test context["augmented_liquid_fraction"] === failure_liquid
    @test context["ice_fraction"] === failure_ice
    @test context["internal_energy_J_m3"] === failure_energy
    @test context["density_ratio_ice_to_liquid"] === density_ratio
    @test context["water_equivalent_fraction"] === water_equivalent
    @test context["water_equivalent_feasible"] ===
          (water_equivalent >= failure_parameters.θ_r)
    @test context["liquid_storage_feasible"] === false
    @test context["physical_transfer_lower"] === lower
    @test context["physical_transfer_upper"] === upper
    @test context["zero_transfer_in_physical_bracket"] === (lower <= 0 <= upper)
    @test context["endpoint_residuals"]["lower"]["evaluated"] === true
    @test context["endpoint_residuals"]["upper"]["evaluated"] === true
    expected_lower_residual = independent_failure_endpoint_residual(
        lower,
        failure_liquid,
        failure_ice,
        failure_energy,
        dt,
        layer_thickness[failure_layer],
        failure_parameters,
    )
    expected_upper_residual = independent_failure_endpoint_residual(
        upper,
        failure_liquid,
        failure_ice,
        failure_energy,
        dt,
        layer_thickness[failure_layer],
        failure_parameters,
    )
    @test context["endpoint_residuals"]["lower"]["value"] ===
          expected_lower_residual
    @test context["endpoint_residuals"]["upper"]["value"] ===
          expected_upper_residual
    @test context["endpoint_residuals"]["lower"]["finite"] ===
          isfinite(expected_lower_residual)
    @test context["endpoint_residuals"]["upper"]["finite"] ===
          isfinite(expected_upper_residual)
    @test context["endpoint_residuals"]["strict_opposite_signs"] === (
        signbit(context["endpoint_residuals"]["lower"]["value"]) !=
        signbit(context["endpoint_residuals"]["upper"]["value"])
    )

    nonfinite_Y, _ = initialized_state(model)
    vec(parent(nonfinite_Y.soil.ρe_int))[failure_layer] = NaN
    nonfinite_before = fieldvector_snapshot(nonfinite_Y)
    nonfinite_record = new_local_phase_change_record(dt, 3)
    nonfinite_error = try
        apply_local_phase_change!(
            nonfinite_record,
            model,
            nonfinite_Y,
            dt;
            attempted_step = 8,
            attempted_time_seconds = 1800.0,
        )
        nothing
    catch error
        error
    end
    @test nonfinite_error isa DomainError
    @test occursin(
        "local phase-change inputs must be finite",
        sprint(showerror, nonfinite_error),
    )
    @test isequal(fieldvector_snapshot(nonfinite_Y), nonfinite_before)
    @test nonfinite_record["completed_step_count"] == 0
    @test nonfinite_record["layer_solve_count"] == 0
    @test nonfinite_record["failure"]["endpoint_residuals"]["lower"]["evaluated"] ===
          false
    @test nonfinite_record["failure"]["endpoint_residuals"]["upper"]["evaluated"] ===
          false
    for endpoint in ("lower", "upper")
        endpoint_record =
            nonfinite_record["failure"]["endpoint_residuals"][endpoint]
        @test endpoint_record["finite"] === false
        @test endpoint_record["value"] === nothing
        @test endpoint_record["error_type"] == "DomainError"
        @test occursin("finite", endpoint_record["error_message"])
    end
end
GC.gc()

@testset "local phase callback uses the accepted integrator timestep" begin
    setup = build_local_phase_model(; field_parameters = false)
    model = setup.model
    Y, _ = initialized_state(model)
    configured_dt = 225.0
    mktempdir() do directory
        checkpoint = save_state(Y, model, 0.0, joinpath(directory, "initial"))
        phase_record = new_local_phase_change_record(configured_dt, 3)
        simulation = CASACLM5BGCNativeYearRunner.native_simulation(
            model,
            checkpoint,
            0.0,
            225.001,
            phase_record,
        )
        CTS.set_dt!(
            simulation._integrator,
            ITime(112500; period = Dates.Millisecond(1)),
        )
        ClimaLand.Simulations.step!(simulation)
        @test Float64(seconds(simulation._integrator.t)) == configured_dt / 2
        @test phase_record["configured_timestep_seconds"] == configured_dt
        @test phase_record["last_callback_timestep_seconds"] ==
              configured_dt / 2
        @test phase_record["completed_step_count"] == 1
    end
end
GC.gc()

@testset "pre-phase observer records the accepted ARS111 water increment" begin
    setup = build_local_phase_model(; field_parameters = false)
    model = setup.model
    Y, _ = initialized_state(model)
    dt = 225.0
    mktempdir() do directory
        checkpoint = save_state(Y, model, 0.0, joinpath(directory, "initial"))
        phase_record = new_local_phase_change_record(dt, 3)
        pre_liquid = last(vec(parent(Y.soil.ϑ_l)))
        pre_ice = last(vec(parent(Y.soil.θ_i)))
        observations = Dict{String, Any}[]
        observer =
            (integrator, observed_model) -> push!(
                observations,
                capture_nonphase_water_budget(
                    integrator,
                    observed_model,
                    pre_liquid,
                    pre_ice,
                    0.0,
                ),
            )
        simulation = CASACLM5BGCNativeYearRunner.native_simulation(
            model,
            checkpoint,
            0.0,
            dt,
            phase_record;
            pre_phase_observer = observer,
        )
        ClimaLand.Simulations.step!(simulation)
        @test length(observations) == 1
        record = only(observations)
        @test record["schema"] ==
              "climaland-casa-clm5bgc-nonphase-water-budget-v1"
        @test record["timing"] == Dict(
            "pre_step_accepted_time_seconds" => 0.0,
            "callback_entry_post_nonphase_time_seconds" => dt,
            "integration_timestep_seconds" => dt,
            "observer_order" => "first_statement_before_local_phase_and_active_layer_read",
        )
        state = record["state_fraction"]
        ars = record["actual_ars111_increment_fraction"]
        @test state["liquid_increment"] ===
              ars["explicit_liquid"] +
              ars["implicit_liquid_aggregate_richards_and_subsurface_runoff"]
        @test state["ice_increment"] ===
              ars["explicit_ice"] + ars["implicit_ice"]
        @test state["water_equivalent_increment"] ===
              state["liquid_increment"] +
              record["site_layer"]["ice_to_liquid_density_ratio"] *
              state["ice_increment"]
        @test record["closure"]["accepted"] === true
        @test record["closure"]["maximum_error_to_tolerance_ratio"] <= 1
        mass = record["mass_per_area_kg_m2"]
        scale =
            record["site_layer"]["liquid_water_density_kg_m3"] *
            record["site_layer"]["layer_thickness_m"]
        @test mass["scale_kg_m2_per_fraction"] === scale
        @test mass["water_equivalent_increment"] ===
              scale * state["water_equivalent_increment"]
        context = record["instantaneous_context"]
        @test occursin("not time integrated", context["interpretation"])
        @test context["vertical_richards_divergence"] ==
              "not separately evaluated; included in aggregate implicit liquid increment"
        @test context["surface_runoff_flux_m_s"] === nothing
        @test context["subsurface_runoff_flux_m_s"] === nothing
        @test context["saturated_height_m"] === nothing
        @test context["retained_nonphase_soil_sources"] ==
              [Dict("type" => "SoilSublimation", "explicit" => true)]
        @test phase_record["completed_step_count"] == 1
    end
end
GC.gc()

@testset "local phase callback precedes active-layer memory" begin
    setup = build_local_phase_model(; field_parameters = false)
    model = setup.model
    Y, _ = initialized_state(model)
    dt = 225.0
    mktempdir() do directory
        checkpoint = save_state(Y, model, 0.0, joinpath(directory, "initial"))
        phase_record = new_local_phase_change_record(dt, 3)
        simulation = CASACLM5BGCNativeYearRunner.native_simulation(
            model,
            checkpoint,
            0.0,
            dt,
            phase_record,
        )
        invariant_record = new_state_invariant_record(dt)
        update_state_invariant!(
            invariant_record,
            model,
            simulation._integrator.u,
        )
        advance_native_step!(simulation, model, invariant_record)

        @test phase_record["completed_step_count"] == 1
        @test phase_record["last_callback_timestep_seconds"] == dt
        @test phase_record["last_pre_phase_active_layer_depth_m"] !=
              phase_record["last_post_phase_active_layer_depth_m"]
        memory = only(
            parent(
                simulation._integrator.u.clm5bgc_active_layer.current_year_maximum_active_layer_depth,
            ),
        )
        @test memory == phase_record["last_post_phase_active_layer_depth_m"]
        @test memory != phase_record["last_pre_phase_active_layer_depth_m"]
        @test invariant_record["checked_state_count"] == 2
    end
end
GC.gc()

@testset "local phase split is checkpoint restart neutral" begin
    dt = 225.0
    mktempdir() do directory
        initial_setup = build_local_phase_model(; field_parameters = false)
        initial_Y, _ = initialized_state(initial_setup.model)
        initial_checkpoint = save_state(
            initial_Y,
            initial_setup.model,
            0.0,
            joinpath(directory, "initial"),
        )

        uninterrupted_setup =
            build_local_phase_model(; field_parameters = false)
        uninterrupted_record = new_local_phase_change_record(dt, 3)
        uninterrupted = CASACLM5BGCNativeYearRunner.native_simulation(
            uninterrupted_setup.model,
            initial_checkpoint,
            0.0,
            dt,
            uninterrupted_record,
        )
        uninterrupted_invariants = new_state_invariant_record(dt)
        update_state_invariant!(
            uninterrupted_invariants,
            uninterrupted_setup.model,
            uninterrupted._integrator.u,
        )
        for _ in 1:2
            advance_native_step!(
                uninterrupted,
                uninterrupted_setup.model,
                uninterrupted_invariants,
            )
        end

        first_chunk_setup = build_local_phase_model(; field_parameters = false)
        first_chunk_record = new_local_phase_change_record(dt, 3)
        first_chunk = CASACLM5BGCNativeYearRunner.native_simulation(
            first_chunk_setup.model,
            initial_checkpoint,
            0.0,
            dt,
            first_chunk_record,
        )
        first_chunk_invariants = new_state_invariant_record(dt)
        update_state_invariant!(
            first_chunk_invariants,
            first_chunk_setup.model,
            first_chunk._integrator.u,
        )
        advance_native_step!(
            first_chunk,
            first_chunk_setup.model,
            first_chunk_invariants,
        )
        chunk_checkpoint = save_state(
            first_chunk._integrator.u,
            first_chunk_setup.model,
            dt,
            joinpath(directory, "chunk"),
        )

        restarted_setup = build_local_phase_model(; field_parameters = false)
        restarted_record = new_local_phase_change_record(dt, 3)
        restarted = CASACLM5BGCNativeYearRunner.native_simulation(
            restarted_setup.model,
            chunk_checkpoint,
            dt,
            dt,
            restarted_record,
        )
        restarted_invariants = new_state_invariant_record(dt)
        update_state_invariant!(
            restarted_invariants,
            restarted_setup.model,
            restarted._integrator.u,
        )
        advance_native_step!(
            restarted,
            restarted_setup.model,
            restarted_invariants,
        )

        @test fieldvector_snapshot(restarted._integrator.u) ==
              fieldvector_snapshot(uninterrupted._integrator.u)
        @test isequal(
            fieldvector_snapshot(restarted._integrator.p),
            fieldvector_snapshot(uninterrupted._integrator.p),
        )
        @test uninterrupted_record["completed_step_count"] == 2
        @test first_chunk_record["completed_step_count"] == 1
        @test restarted_record["completed_step_count"] == 1
        @test Float64(uninterrupted._integrator.t) == 2dt
        @test Float64(restarted._integrator.t) == 2dt
    end
end
GC.gc()

@testset "production site diagnostics expose local phase evidence" begin
    runner_source = read(joinpath(@__DIR__, "native_year_runner.jl"), String)
    @test occursin(
        r"run_site_setup[\s\S]*new_local_phase_change_record[\s\S]*native_simulation\([\s\S]*phase_record",
        runner_source,
    )
    @test occursin(r"\"local_phase_change\"\s*=>\s*phase_record", runner_source)
end
