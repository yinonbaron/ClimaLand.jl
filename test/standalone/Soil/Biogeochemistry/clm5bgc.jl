using Test
import ClimaLand
import ClimaComms
import ClimaCore
import ForwardDiff
import StaticArrays
ClimaComms.@import_required_backends
using ClimaLand.Soil.Biogeochemistry
using ClimaLand: AbstractTemporalMode, ContinuousRate, LegacyDaily

include("../../../testbed_validation/model_architecture.jl")

const CLM5BGC = Biogeochemistry.CLM5BGC

"""
CLM's `20SL_8.5m` layer thicknesses (m), as the reference writes them to
`DZSOI`. Held as data rather than regenerated from the piecewise-linear
formula that produced them.
"""
function clm_20sl_layer_thicknesses(::Type{FT}) where {FT}
    return FT[
        0.02,
        0.04,
        0.06,
        0.08,
        0.12,
        0.16,
        0.20,
        0.24,
        0.28,
        0.32,
        0.36,
        0.40,
        0.44,
        0.54,
        0.64,
        0.74,
        0.84,
        0.94,
        1.04,
        1.14,
    ]
end

"""
CLM's `ZSOI` for the same structure: the midpoint of each layer's interfaces.
"""
function clm_20sl_node_depths(::Type{FT}) where {FT}
    thicknesses = clm_20sl_layer_thicknesses(FT)
    interfaces = cumsum(thicknesses)
    return FT.((vcat(zero(FT), interfaces[1:(end - 1)]) .+ interfaces) ./ 2)
end

function clm5bgc_test_model(
    ::Type{FT};
    temporal_mode = LegacyDaily(),
    drivers = nothing,
) where {FT}
    domain = CLM5BGC.clm5bgc_column(
        FT;
        layer_thicknesses = clm_20sl_layer_thicknesses(FT),
    )
    used_drivers =
        isnothing(drivers) ?
        CLM5BGC.PrescribedDrivers(;
            soil_temperature = (z, t) -> FT(285) + FT(5) * z,
            soil_matric_potential = (z, t) -> FT(-0.05) + FT(0.01) * z,
        ) : drivers
    return CLM5BGC.CLM5BGCSoilModel{FT}(;
        domain = domain,
        drivers = used_drivers,
        temporal_mode = temporal_mode,
    )
end

@testset "CLM5BGC layer geometry" begin
    for FT in (Float32, Float64)
        thicknesses = clm_20sl_layer_thicknesses(FT)
        domain = CLM5BGC.clm5bgc_column(FT; layer_thicknesses = thicknesses)

        @test domain isa ClimaLand.Domains.Column{FT}
        @test domain.nelements == (20,)
        @test domain.zlim[1] ≈ -sum(thicknesses)
        @test domain.zlim[2] == zero(FT)
        # 20 hydrologically active layers to 8.60 m.
        @test sum(thicknesses) ≈ FT(8.6)

        z_centers =
            Array(parent(ClimaLand.Domains.coordinates(domain).subsurface.z))[:]
        # ClimaLand orders subsurface fields bottom-up; CLM orders them
        # top-down. Layer centres must equal CLM's ZSOI exactly.
        @test reverse(-z_centers) ≈ clm_20sl_node_depths(FT) rtol = 8eps(FT)

        z_faces = Array(
            parent(
                ClimaCore.Fields.coordinate_field(
                    domain.space.subsurface_face,
                ).z,
            ),
        )[:]
        @test reverse(diff(z_faces)) ≈ thicknesses rtol = 8eps(FT)

        @test_throws "must all be positive" CLM5BGC.layer_interfaces(
            FT[0.1, -0.1],
        )
    end
end

@testset "CLM5BGC rate modifiers" begin
    for FT in (Float32, Float64)
        parameters = CLM5BGC.CLM5BGCSoilModelParameters{FT}()

        # The temperature form carries a constant normalization to CENTURY's
        # hyperbolic response; dropping it offsets every decomposition rate.
        factor = CLM5BGC.temperature_normalization_factor(parameters)
        @test factor ≈ FT(0.8203) rtol = FT(1e-3)
        @test factor < one(FT)

        freezing = parameters.freezing_temperature
        # At 25 C the unnormalized Q10 response is exactly one.
        @test CLM5BGC.temperature_modifier(parameters, freezing + FT(25)) ≈
              factor
        # Q10 = 1.5 means a ten-degree drop scales the response by 1/1.5.
        @test CLM5BGC.temperature_modifier(parameters, freezing + FT(15)) ≈
              CLM5BGC.temperature_modifier(parameters, freezing + FT(25)) /
              FT(1.5)
        # The two branches agree at the freezing point.
        @test CLM5BGC.temperature_modifier(parameters, freezing) ≈
              CLM5BGC.temperature_modifier(parameters, prevfloat(freezing)) rtol =
            FT(1e-5)
        @test CLM5BGC.temperature_modifier(parameters, freezing - FT(10)) <
              CLM5BGC.temperature_modifier(parameters, freezing)

        # Water: log-linear in soilpsi (MPa) between minpsi and maxpsi.
        minpsi = parameters.minimum_matric_potential
        maxpsi = parameters.maximum_matric_potential
        @test CLM5BGC.water_modifier(parameters, maxpsi) ≈ one(FT)
        # Wetter than maxpsi saturates rather than exceeding one.
        @test CLM5BGC.water_modifier(parameters, FT(0)) ≈ one(FT)
        @test CLM5BGC.water_modifier(parameters, minpsi) == zero(FT)
        @test CLM5BGC.water_modifier(parameters, FT(-15)) == zero(FT)
        midpoint = -sqrt(minpsi * maxpsi)
        @test CLM5BGC.water_modifier(parameters, midpoint) ≈ FT(0.5) rtol =
            FT(1e-5)

        # Depth: pure geometry on ClimaLand's negative-downward coordinate.
        @test CLM5BGC.depth_modifier(parameters, FT(0)) ≈ one(FT)
        @test CLM5BGC.depth_modifier(
            parameters,
            -parameters.decomp_depth_efolding,
        ) ≈ exp(-one(FT))
        @test CLM5BGC.depth_modifier(parameters, FT(-1)) <
              CLM5BGC.depth_modifier(parameters, FT(-0.5))

        # Anoxia is prescribed, and unity is the documented coupled fallback.
        @test CLM5BGC.anoxia_modifier(FT(0.26)) == FT(0.26)
        @test CLM5BGC.unity_anoxia(FT(-1), FT(0)) == one(FT)

        combined = CLM5BGC.rate_modifier(
            parameters,
            freezing + FT(10),
            FT(-0.1),
            FT(-0.5),
            FT(0.4),
        )
        @test combined ≈
              CLM5BGC.temperature_modifier(parameters, freezing + FT(10)) *
              CLM5BGC.water_modifier(parameters, FT(-0.1)) *
              CLM5BGC.depth_modifier(parameters, FT(-0.5)) *
              FT(0.4)
    end
end

@testset "CLM5BGC drivers" begin
    FT = Float64
    # Defaults document the coupled-run fallbacks.
    drivers = CLM5BGC.PrescribedDrivers(;
        soil_temperature = (z, t) -> FT(280),
        soil_matric_potential = (z, t) -> FT(-0.1),
    )
    @test drivers.anoxia(FT(-1), FT(0)) == one(FT)
    @test drivers.immobilization_fraction(FT(-1), FT(0)) == one(FT)

    # The two input paths are carried separately, per pool, and never summed.
    transported = drivers.transported_carbon_input(FT(-1), FT(0))
    direct = drivers.direct_carbon_input(FT(-1), FT(0))
    @test length(transported) == CLM5BGC.N_POOLS
    @test length(direct) == CLM5BGC.N_POOLS
    @test drivers.transported_carbon_input !== drivers.direct_carbon_input ||
          all(iszero, transported)
    @test :transported_carbon_input in fieldnames(typeof(drivers))
    @test :direct_carbon_input in fieldnames(typeof(drivers))
    @test :transported_nitrogen_input in fieldnames(typeof(drivers))
    @test :direct_nitrogen_input in fieldnames(typeof(drivers))
    @test CLM5BGC.N_POOLS == length(CLM5BGC.POOL_NAMES) == 7
end

@testset "CLM5BGC standalone model" begin
    for FT in (Float32, Float64)
        for temporal_mode in (LegacyDaily(), ContinuousRate())
            model = clm5bgc_test_model(FT; temporal_mode)
            @test model isa Biogeochemistry.AbstractSoilBiogeochemistryModel{FT}
            @test ClimaLand.name(model) == :clm5bgc_soil
            @test model.temporal_mode isa AbstractTemporalMode

            # Pools are prognostic subsurface variables, one per pool.
            @test length(ClimaLand.prognostic_vars(model)) == CLM5BGC.N_POOLS
            @test all(ClimaLand.prognostic_domain_names(model) .== :subsurface)

            Y, p, _ = ClimaLand.initialize(model)
            for (index, variable) in enumerate(ClimaLand.prognostic_vars(model))
                getproperty(Y.clm5bgc_soil, variable) .= FT(index)
            end
            @test size(Array(parent(Y.clm5bgc_soil.c_litter_metabolic)), 1) ==
                  20

            ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))

            z = Array(parent(model.domain.fields.z))[:]
            expected_depth = CLM5BGC.depth_modifier.(model.parameters, z)
            @test Array(parent(p.clm5bgc_soil.depth_modifier))[:] ≈
                  expected_depth
            @test all(Array(parent(p.clm5bgc_soil.anoxia_modifier)) .== one(FT))
            @test Array(parent(p.clm5bgc_soil.rate_modifier))[:] ≈
                  Array(parent(p.clm5bgc_soil.temperature_modifier))[:] .*
                  Array(parent(p.clm5bgc_soil.water_modifier))[:] .*
                  Array(parent(p.clm5bgc_soil.depth_modifier))[:] .*
                  Array(parent(p.clm5bgc_soil.anoxia_modifier))[:]

            # A tendency evaluation runs; the pools hold still for now.
            dY = similar(Y)
            ClimaLand.make_exp_tendency(model)(dY, Y, p, zero(FT))
            for variable in ClimaLand.prognostic_vars(model)
                values = Array(parent(getproperty(dY.clm5bgc_soil, variable)))
                @test all(isfinite, values)
                @test all(iszero, values)
            end

            FT == Float64 && test_checkpoint_roundtrip(model, Y, Float64(86400))
        end
    end
end

@testset "CLM5BGC ContinuousRate differentiability" begin
    FT = Float64
    parameters = CLM5BGC.CLM5BGCSoilModelParameters{FT}()
    for temperature in (FT(260), FT(275), FT(300))
        derivative = ForwardDiff.derivative(
            T -> CLM5BGC.temperature_modifier(parameters, T),
            temperature,
        )
        @test isfinite(derivative)
        @test derivative > 0
    end
    for psi in (FT(-1.5), FT(-0.1), FT(-0.01))
        derivative = ForwardDiff.derivative(
            ψ -> CLM5BGC.water_modifier(parameters, ψ),
            psi,
        )
        @test isfinite(derivative)
    end
    derivative = ForwardDiff.derivative(
        anoxia -> CLM5BGC.rate_modifier(
            parameters,
            FT(285),
            FT(-0.1),
            FT(-0.5),
            anoxia,
        ),
        FT(0.5),
    )
    @test isfinite(derivative)
    @test derivative > 0

    # Differentiation agrees with a central difference, so the kernels are
    # genuinely smooth rather than accidentally finite.
    combined(T) =
        CLM5BGC.rate_modifier(parameters, T, FT(-0.1), FT(-0.5), one(FT))
    step = cbrt(eps(FT)) * FT(285)
    @test ForwardDiff.derivative(combined, FT(285)) ≈
          (combined(FT(285) + step) - combined(FT(285) - step)) / (2step) rtol =
        FT(2e-3)
end
