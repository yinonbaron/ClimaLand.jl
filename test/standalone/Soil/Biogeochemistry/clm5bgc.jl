using Test
import ClimaLand
import ClimaComms
import ClimaCore
import ForwardDiff
import StaticArrays
import ClimaTimeSteppers as CTS
import ClimaCore.MatrixFields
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

        drivers = CLM5BGC.PrescribedDrivers(;
            soil_temperature = (z, t) -> FT(285),
            soil_matric_potential = (z, t) -> FT(-0.05),
        )
        geometry = CLM5BGC.layer_geometry(thicknesses; bedrock_layer = 17)
        model = CLM5BGC.CLM5BGCSoilModel{FT}(; domain, drivers, geometry)
        @test model.geometry === geometry
        @test model.geometry.thickness == thicknesses
        mismatched = copy(thicknesses)
        mismatched[1] += FT(0.001)
        mismatched_domain =
            CLM5BGC.clm5bgc_column(FT; layer_thicknesses = mismatched)
        @test_throws "geometry interfaces must match" CLM5BGC.CLM5BGCSoilModel{
            FT,
        }(;
            domain = mismatched_domain,
            drivers,
            geometry,
        )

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
    @test isnothing(drivers.soil_organic_matter_diffusivity)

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

    prescribed_diffusivity = (z, t) -> abs(z) * FT(1e-8)
    prescribed_drivers = CLM5BGC.PrescribedDrivers(;
        soil_temperature = (z, t) -> FT(280),
        soil_matric_potential = (z, t) -> FT(-0.1),
        soil_organic_matter_diffusivity = prescribed_diffusivity,
    )
    prescribed_model = clm5bgc_test_model(FT; drivers = prescribed_drivers)
    @test CLM5BGC.driven_layer_diffusivity(prescribed_model, zero(FT)) ≈
          prescribed_diffusivity.(
        -prescribed_model.geometry.node_depth,
        zero(FT),
    )
end

@testset "CLM5BGC standalone model" begin
    for FT in (Float32, Float64)
        for temporal_mode in (LegacyDaily(), ContinuousRate())
            model = clm5bgc_test_model(FT; temporal_mode)
            @test model isa Biogeochemistry.AbstractSoilBiogeochemistryModel{FT}
            @test ClimaLand.name(model) == :clm5bgc_soil
            @test model.temporal_mode isa AbstractTemporalMode

            # Pools are prognostic subsurface variables, one per pool, plus
            # the precision-control truncation accumulator CLM also carries.
            @test length(ClimaLand.prognostic_vars(model)) ==
                  CLM5BGC.N_POOLS + 1
            @test ClimaLand.prognostic_vars(model)[1:(CLM5BGC.N_POOLS)] ==
                  map(pool -> Symbol(:c_, pool), CLM5BGC.POOL_NAMES)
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

            # A tendency evaluation runs, and both modes share one tendency
            # expression: they differ in how it is integrated, not in what it
            # is.
            dY = similar(Y)
            ClimaLand.make_exp_tendency(model)(dY, Y, p, zero(FT))
            for variable in ClimaLand.prognostic_vars(model)
                values = Array(parent(getproperty(dY.clm5bgc_soil, variable)))
                @test all(isfinite, values)
            end
            @test !all(iszero, Array(parent(dY.clm5bgc_soil.c_soil_active)))
            @test all(iszero, Array(parent(dY.clm5bgc_soil.c_truncation)))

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

@testset "CLM5BGC cascade structure" begin
    for FT in (Float32, Float64)
        parameters = CLM5BGC.CLM5BGCSoilModelParameters{FT}()
        cascade = CLM5BGC.decomposition_cascade(parameters, FT(30))

        @test length(cascade) == CLM5BGC.N_TRANSITIONS == 10
        @test length(CLM5BGC.TRANSITION_NAMES) == 10

        donors = collect(getfield.(cascade, :donor))
        receivers = collect(getfield.(cascade, :receiver))
        # CLM's cascade, in CLM's order.
        @test donors == [1, 2, 3, 5, 5, 6, 6, 7, 4, 4]
        @test receivers == [5, 5, 6, 6, 7, 5, 7, 5, 2, 3]

        respired = collect(getfield.(cascade, :respired_fraction))
        @test respired[1] == FT(0.55)   # L1S1
        @test respired[2] == FT(0.5)    # L2S1
        @test respired[3] == FT(0.5)    # L3S2
        @test respired[6] == FT(0.55)   # S2S1
        @test respired[7] == FT(0.55)   # S2S3
        @test respired[8] == FT(0.55)   # S3S1
        # Fragmentation, not decomposition: CWD respires nothing.
        @test respired[9] == zero(FT)
        @test respired[10] == zero(FT)
        # Texture-dependent respired fraction out of the active pool.
        texture = FT(0.85) - FT(0.68) * FT(0.01) * (FT(100) - FT(30))
        @test respired[4] ≈ texture
        @test respired[5] ≈ texture

        paths = collect(getfield.(cascade, :path_fraction))
        # Everything leaving a pool with a single outlet takes that outlet.
        @test paths[1] == paths[2] == paths[3] == paths[8] == one(FT)
        @test paths[4] + paths[5] ≈ one(FT)
        @test paths[5] ≈ FT(0.004) / (one(FT) - texture)
        @test paths[6] ≈ FT(0.42) / FT(0.45)
        @test paths[7] ≈ FT(0.03) / FT(0.45)
        @test paths[9] ≈ FT(0.76)
        @test paths[10] ≈ FT(0.24)
        @test paths[9] + paths[10] ≈ one(FT)

        # With the reference C:N ratios, exactly the three litter-to-soil
        # transitions immobilize; the soil-to-soil ones mineralize and the
        # coarse-woody-debris ones have a floating-ratio receiver.
        @test collect(getfield.(cascade, :immobilizing)) == [
            true,
            true,
            true,
            false,
            false,
            false,
            false,
            false,
            false,
            false,
        ]

        # Base rates use the promoted values stored in the CLM parameter file.
        rates = CLM5BGC.base_rate_constants(parameters)
        seconds_per_year = FT(86400) * FT(365)
        parameter_turnover = (
            parameters.turnover_time_litter_metabolic,
            parameters.turnover_time_litter_cellulose_lignin,
            parameters.turnover_time_cwd,
            parameters.turnover_time_soil_active,
            parameters.turnover_time_soil_slow,
            parameters.turnover_time_soil_passive,
        )
        if FT === Float64
            @test parameter_turnover == (
                0.0540540553629398,
                0.204081624746323,
                3.33333325386047,
                0.136986300349236,
                5.0,
                222.222229003906,
            )
            @test parameters.turnover_time_cwd != 1 / 0.3
        end
        pool_turnover = FT[
            parameter_turnover[1],
            parameter_turnover[2],
            parameter_turnover[2],
            parameter_turnover[3],
            parameter_turnover[4],
            parameter_turnover[5],
            parameter_turnover[6],
        ]
        @test collect(rates) == one(FT) ./ (seconds_per_year .* pool_turnover)
        @test rates[2] == rates[3]
        # The passive pool is the slowest by three orders of magnitude.
        @test rates[7] < rates[6] < rates[5]
    end
end

@testset "CLM5BGC cascade conserves carbon" begin
    for FT in (Float32, Float64)
        parameters = CLM5BGC.CLM5BGCSoilModelParameters{FT}()
        pools = FT.((1.2, 3.4, 2.1, 5.6, 8.7, 40.0, 120.0))
        for (rate, fpi, sand) in (
            (FT(1.0), FT(1.0), FT(30)),
            (FT(0.31), FT(0.62), FT(5)),
            (FT(2.7), FT(0.05), FT(92)),
        )
            fluxes =
                CLM5BGC.cascade_fluxes(parameters, sand, pools..., rate, fpi)
            tendencies = CLM5BGC.pool_tendencies(fluxes)
            pathways = CLM5BGC.pathway_respiration(fluxes)

            # Respired plus transferred plus retained equals the starting
            # stock: what leaves the pools is exactly what is respired.
            @test sum(tendencies) + sum(pathways) ≈ zero(FT) atol =
                64eps(FT) * sum(abs, tendencies)
            @test all(pathways .>= zero(FT))
            @test sum(pathways) > zero(FT)
            # Every pool with no inflow can only lose carbon.
            @test tendencies[CLM5BGC.I_CWD] < zero(FT)
            @test tendencies[CLM5BGC.I_LITTER_METABOLIC] < zero(FT)
        end

        # Zero pools produce no fluxes at all.
        zero_fluxes = CLM5BGC.cascade_fluxes(
            parameters,
            FT(30),
            ntuple(_ -> zero(FT), 7)...,
            one(FT),
            one(FT),
        )
        @test all(iszero, zero_fluxes)

        # A zero rate modifier -- frozen, dry, or anoxic soil -- stops
        # everything.
        stopped = CLM5BGC.cascade_fluxes(
            parameters,
            FT(30),
            pools...,
            zero(FT),
            one(FT),
        )
        @test all(iszero, stopped)
    end
end

@testset "CLM5BGC legacy source preserves Fortran mutation order" begin
    FT = Float64
    parameters = CLM5BGC.CLM5BGCSoilModelParameters{FT}()
    pools = FT.((0.076, 2.01, 0.73, 32.7, 0.99, 21.1, 13.1))
    bundle = CLM5BGC.cascade_flux_bundle(
        parameters,
        FT(28),
        pools...,
        FT(0.83),
        FT(0.47),
    )
    transported = StaticArrays.SVector{CLM5BGC.N_POOLS, FT}(
        3.1e-10,
        1.7e-9,
        8.2e-10,
        4.3e-7,
        0,
        0,
        0,
    )
    dt = FT(1800)
    actual = CLM5BGC.legacy_source_increment(transported, bundle, dt)
    expected = transported .* dt
    respiration = CLM5BGC.pathway_respiration(bundle)
    transfers = CLM5BGC.pathway_transfers(bundle)
    cascade = CLM5BGC.decomposition_cascade(parameters, FT(28))
    for index in eachindex(cascade)
        donor = cascade[index].donor
        expected = StaticArrays.setindex(
            expected,
            expected[donor] - (respiration[index] + transfers[index]) * dt,
            donor,
        )
    end
    for index in eachindex(cascade)
        receiver = cascade[index].receiver
        expected = StaticArrays.setindex(
            expected,
            expected[receiver] + transfers[index] * dt,
            receiver,
        )
    end
    @test actual == expected
end

@testset "CLM5BGC immobilization throttle" begin
    FT = Float64
    parameters = CLM5BGC.CLM5BGCSoilModelParameters{FT}()
    pools = FT.((1.2, 3.4, 2.1, 5.6, 8.7, 40.0, 120.0))
    unlimited = CLM5BGC.pathway_respiration(
        CLM5BGC.cascade_fluxes(parameters, FT(30), pools..., one(FT), one(FT)),
    )
    limited = CLM5BGC.pathway_respiration(
        CLM5BGC.cascade_fluxes(parameters, FT(30), pools..., one(FT), FT(0.25)),
    )
    cascade = CLM5BGC.decomposition_cascade(parameters, FT(30))
    for index in 1:(CLM5BGC.N_TRANSITIONS)
        if cascade[index].immobilizing
            @test limited[index] ≈ FT(0.25) * unlimited[index]
        else
            @test limited[index] == unlimited[index]
        end
    end
    # The throttle is real: it cuts total respiration.
    @test sum(limited) < sum(unlimited)
end

@testset "CLM5BGC precision control" begin
    for FT in (Float32, Float64)
        model = clm5bgc_test_model(FT)
        Y, p, _ = ClimaLand.initialize(model)
        critical = model.parameters.critical_carbon
        for pool in CLM5BGC.POOL_NAMES
            getproperty(Y.clm5bgc_soil, Symbol(:c_, pool)) .= FT(1)
        end
        Y.clm5bgc_soil.c_truncation .= zero(FT)
        # Negligible values, of both signs, in two pools.
        Y.clm5bgc_soil.c_litter_metabolic .= critical / 10
        Y.clm5bgc_soil.c_cwd .= -critical / 10

        CLM5BGC.precision_control!(Y, model)

        @test all(iszero, Array(parent(Y.clm5bgc_soil.c_litter_metabolic)))
        @test all(iszero, Array(parent(Y.clm5bgc_soil.c_cwd)))
        # A pool above the threshold is untouched.
        @test all(Array(parent(Y.clm5bgc_soil.c_soil_slow)) .== FT(1))
        # What was removed is tracked rather than discarded.
        @test all(
            Array(parent(Y.clm5bgc_soil.c_truncation)) .≈
            (critical / 10 - critical / 10),
        )

        # A value just above the threshold survives.
        Y.clm5bgc_soil.c_litter_lignin .= critical * 2
        CLM5BGC.precision_control!(Y, model)
        @test all(
            Array(parent(Y.clm5bgc_soil.c_litter_lignin)) .== critical * 2,
        )
    end
end

@testset "CLM5BGC standalone cascade run" begin
    FT = Float64
    seconds_per_day = FT(86400)
    clm_timestep = FT(1800)

    # A plausible initial profile: litter concentrated near the surface,
    # passive soil carbon distributed through the column.
    function seed_pools!(Y, domain)
        z = ClimaLand.Domains.coordinates(domain).subsurface.z
        @. Y.clm5bgc_soil.c_litter_metabolic = FT(0.05) * exp(z / FT(0.1))
        @. Y.clm5bgc_soil.c_litter_cellulose = FT(0.10) * exp(z / FT(0.1))
        @. Y.clm5bgc_soil.c_litter_lignin = FT(0.05) * exp(z / FT(0.1))
        @. Y.clm5bgc_soil.c_cwd = FT(0.20) * exp(z / FT(0.3))
        @. Y.clm5bgc_soil.c_soil_active = FT(0.5) * exp(z / FT(0.5))
        @. Y.clm5bgc_soil.c_soil_slow = FT(4.0) * exp(z / FT(1.0))
        @. Y.clm5bgc_soil.c_soil_passive = FT(8.0) * exp(z / FT(2.0))
        Y.clm5bgc_soil.c_truncation .= zero(FT)
        return nothing
    end

    column_stock(Y, thicknesses) = sum(
        sum(
            reverse(
                Array(parent(getproperty(Y.clm5bgc_soil, Symbol(:c_, pool))))[:],
            ) .* thicknesses,
        ) for pool in CLM5BGC.POOL_NAMES
    )

    thicknesses = clm_20sl_layer_thicknesses(FT)
    legacy = clm5bgc_test_model(FT; temporal_mode = LegacyDaily())
    Y, p, _ = ClimaLand.initialize(legacy)
    seed_pools!(Y, legacy.domain)
    initial_stock = column_stock(Y, thicknesses)
    initial_passive = copy(Array(parent(Y.clm5bgc_soil.c_soil_passive)))
    initial_metabolic =
        maximum(Array(parent(Y.clm5bgc_soil.c_litter_metabolic)))

    step! = CLM5BGC.make_legacy_step(legacy)
    respired = zero(FT)
    steps = Int(30 * seconds_per_day ÷ clm_timestep)
    for n in 1:steps
        t = (n - 1) * clm_timestep
        step!(Y, p, t, clm_timestep)
        respired +=
            clm_timestep * sum(
                reverse(
                    Array(parent(p.clm5bgc_soil.heterotrophic_respiration))[:],
                ) .* thicknesses,
            )
    end
    final_stock = column_stock(Y, thicknesses)

    # Carbon closes: the stock lost equals the carbon respired, up to the
    # first-order splitting error of the explicit step.
    @test respired > zero(FT)
    @test isapprox(initial_stock - final_stock, respired; rtol = 1e-3)
    # Physically plausible: pools shrink, the passive pool barely moves, the
    # metabolic litter pool moves most.
    @test all(x -> x >= 0, Array(parent(Y.clm5bgc_soil.c_soil_passive)))
    passive_change =
        maximum(
            abs.(
                Array(parent(Y.clm5bgc_soil.c_soil_passive)) .- initial_passive
            ),
        ) / maximum(initial_passive)
    @test passive_change < 1e-2
    @test all(isfinite, Array(parent(Y.clm5bgc_soil.c_litter_metabolic)))
    @test maximum(Array(parent(Y.clm5bgc_soil.c_litter_metabolic))) <
          initial_metabolic

    # Both temporal modes run, and the difference between them is measured
    # rather than assumed.
    continuous = clm5bgc_test_model(FT; temporal_mode = ContinuousRate())
    Yc, pc, _ = ClimaLand.initialize(continuous)
    seed_pools!(Yc, continuous.domain)
    update_cache! = ClimaLand.make_set_initial_cache(continuous)
    tendency! = ClimaLand.make_exp_tendency(continuous)
    dY = similar(Yc)
    substeps = 4
    dt = clm_timestep / substeps
    for n in 1:(steps * substeps)
        t = (n - 1) * dt
        update_cache!(pc, Yc, t)
        tendency!(dY, Yc, pc, t)
        for pool in CLM5BGC.POOL_NAMES
            name = Symbol(:c_, pool)
            state = getproperty(Yc.clm5bgc_soil, name)
            rate = getproperty(dY.clm5bgc_soil, name)
            @. state += dt * rate
        end
    end

    numerator = zero(FT)
    denominator = zero(FT)
    for pool in CLM5BGC.POOL_NAMES
        name = Symbol(:c_, pool)
        a = Array(parent(getproperty(Y.clm5bgc_soil, name)))
        b = Array(parent(getproperty(Yc.clm5bgc_soil, name)))
        numerator += sum(abs.(a .- b))
        denominator += sum(abs.(a))
    end
    mode_difference = numerator / denominator
    @info "CLM5BGC temporal-mode difference over 30 days" mode_difference
    # The two modes share one tendency expression, so they differ only at the
    # integrator's order. Measured at 1.54e-7 relative L1 for a four-fold
    # refinement of the explicit step over 30 days: eight orders above
    # roundoff, so it is a real integrator difference and not noise, and four
    # orders below the profile itself. Gated by order of magnitude rather than
    # pinned, because the value moves with the driver profile.
    @test mode_difference > 1e-8
    @test mode_difference < 1e-6
end

"""
A uniform column of `n` layers of thickness `dz`, for tests that need an
analytic diffusion solution rather than CLM's stretched geometry.
"""
function uniform_transport_model(
    ::Type{FT};
    n = 40,
    dz = FT(0.05),
    temporal_mode = LegacyDaily(),
    drivers = nothing,
) where {FT}
    thicknesses = fill(dz, n)
    domain = CLM5BGC.clm5bgc_column(FT; layer_thicknesses = thicknesses)
    used_drivers =
        isnothing(drivers) ?
        CLM5BGC.PrescribedDrivers(;
            soil_temperature = (z, t) -> FT(273.15),
            soil_matric_potential = (z, t) -> FT(-15),
            active_layer_thickness = t -> FT(100),
            previous_year_maximum_active_layer_thickness = t -> FT(100),
        ) : drivers
    return CLM5BGC.CLM5BGCSoilModel{FT}(;
        domain = domain,
        drivers = used_drivers,
        temporal_mode = temporal_mode,
    )
end

@testset "CLM5BGC transport discretization" begin
    for FT in (Float32, Float64)
        parameters = CLM5BGC.CLM5BGCSoilModelParameters{FT}()
        thicknesses = clm_20sl_layer_thicknesses(FT)
        geometry = CLM5BGC.layer_geometry(thicknesses)

        # CLM's own geometry relations.
        @test length(geometry) == 20
        @test geometry.node_depth[1] ≈ thicknesses[1] / 2
        @test CLM5BGC.zisoi(geometry, 20) ≈ FT(8.6)
        @test geometry.node_spacing[1] ≈ geometry.node_depth[1]
        @test geometry.node_spacing[5] ≈
              geometry.node_depth[5] - geometry.node_depth[4]

        # Transport is pure diffusion: the advective parameter is zero.
        @test parameters.advective_flux == zero(FT)

        # A thawed column mixes by bioturbation at a constant rate; a column
        # that never thaws does not mix at all, down to the floor.
        deep = CLM5BGC.layer_diffusivity(parameters, geometry, FT(100), FT(100))
        @test all(deep .≈ parameters.bioturbation_diffusivity)
        layer_workspace = similar(deep)
        @test CLM5BGC.layer_diffusivity!(
            layer_workspace,
            parameters,
            geometry,
            FT(100),
            FT(100),
        ) === layer_workspace
        @test layer_workspace == deep
        face_workspace = similar(deep)
        @test CLM5BGC.interface_diffusivity!(
            face_workspace,
            parameters,
            geometry,
            deep,
        ) === face_workspace
        @test face_workspace ==
              CLM5BGC.interface_diffusivity(parameters, geometry, deep)
        frozen = CLM5BGC.layer_diffusivity(parameters, geometry, FT(0), FT(0))
        @test all(frozen .== parameters.diffusivity_floor)
        # The floor is applied rather than leaving a bare zero, which is what
        # keeps the harmonic mean well defined.
        @test parameters.diffusivity_floor > zero(FT)

        # Cryoturbation: constant through the active layer, then linear to
        # zero, and driven by the larger of this year's and last year's thaw.
        shallow =
            CLM5BGC.layer_diffusivity(parameters, geometry, FT(0.5), FT(0))
        @test shallow[1] ≈ parameters.cryoturbation_diffusivity
        @test shallow[end] < shallow[1]
        @test issorted(shallow; rev = true)
        # Cryoturbation mixes five times faster than bioturbation.
        @test parameters.cryoturbation_diffusivity ≈
              5 * parameters.bioturbation_diffusivity
        # Last year's deeper thaw wins.
        @test CLM5BGC.layer_diffusivity(parameters, geometry, FT(0), FT(0.5)) ==
              shallow
        # Above the cryoturbation threshold, the column bioturbates instead.
        just_over = CLM5BGC.layer_diffusivity(
            parameters,
            geometry,
            parameters.maximum_cryoturbation_active_layer + FT(0.1),
            FT(0),
        )
        @test all(just_over .≈ parameters.bioturbation_diffusivity)

        # Interface diffusivity is a distance-weighted *harmonic* mean.
        contrast = copy(deep)
        contrast[3] = parameters.bioturbation_diffusivity * FT(100)
        above, below =
            CLM5BGC.interface_coefficients(parameters, geometry, contrast)
        weight =
            (CLM5BGC.zisoi(geometry, 2) - geometry.node_depth[2]) /
            geometry.node_spacing[3]
        expected_harmonic =
            one(FT) / ((one(FT) - weight) / contrast[3] + weight / contrast[2])
        @test above[3] ≈ expected_harmonic / geometry.node_spacing[3]
        arithmetic = (one(FT) - weight) * contrast[3] + weight * contrast[2]
        # The harmonic mean is strictly below the arithmetic one whenever the
        # neighbours differ, so the two cannot be confused.
        @test expected_harmonic < arithmetic

        # The reference's bottom-boundary quirk: from nbedrock+1 down, the
        # coefficient below a layer is set equal to the one above it.
        shallow_bedrock =
            CLM5BGC.layer_geometry(thicknesses; bedrock_layer = 12)
        rock_above, rock_below = CLM5BGC.interface_coefficients(
            parameters,
            shallow_bedrock,
            CLM5BGC.layer_diffusivity(
                parameters,
                shallow_bedrock,
                FT(100),
                FT(100),
            ),
        )
        for j in 13:21
            @test rock_below[j] == rock_above[j]
        end
        # Above bedrock the two are genuinely different.
        @test rock_below[8] != rock_above[8]

        @test_throws "bedrock_layer" CLM5BGC.layer_geometry(
            thicknesses;
            bedrock_layer = 0,
        )
    end
end

@testset "CLM5BGC legacy transport uses native gC arithmetic" begin
    FT = Float64
    parameters = CLM5BGC.CLM5BGCSoilModelParameters{FT}()
    geometry = CLM5BGC.layer_geometry(fill(FT(0.1), 3))
    diffusivity = fill(parameters.bioturbation_diffusivity, 4)
    above, below =
        CLM5BGC.interface_coefficients(parameters, geometry, diffusivity)
    initial_concentration =
        [12.916231777184528, 198.11090778249613, 32.71064563850561]
    concentration = copy(initial_concentration)
    source =
        [-3.576962995998714e-6, -3.12012423685033e-7, -9.679169297047375e-7]
    CLM5BGC.transport_solve!(
        concentration,
        source,
        parameters,
        geometry,
        above,
        below,
        FT(1800),
        CLM5BGC.transport_workspace(FT, 3),
    )
    @test concentration ==
          [12.916333904772591, 198.11070735955803, 32.71073907696327]
end

@testset "CLM5BGC transport conserves mass" begin
    for FT in (Float32, Float64)
        model = uniform_transport_model(FT)
        Y, p, _ = ClimaLand.initialize(model)
        thicknesses = fill(FT(0.05), 40)
        # A spike in the middle of the column, in a transported pool.
        Y.clm5bgc_soil.c_soil_slow .= zero(FT)
        column = CLM5BGC.column_matrix(Y.clm5bgc_soil.c_soil_slow)
        column[20, 1] = one(FT)
        Y.clm5bgc_soil.c_cwd .= FT(0.3)

        stock(field) =
            sum(vec(Array(CLM5BGC.column_matrix(field))) .* thicknesses)
        initial = stock(Y.clm5bgc_soil.c_soil_slow)
        initial_cwd = stock(Y.clm5bgc_soil.c_cwd)

        transport! = CLM5BGC.make_transport_step(model)
        for n in 1:200
            transport!(Y, p, FT(1800) * (n - 1), FT(1800))
        end

        # Zero-flux boundaries, no sources: mass is conserved to roundoff.
        @test stock(Y.clm5bgc_soil.c_soil_slow) ≈ initial rtol = 256eps(FT)
        # The spike has spread.
        spread = vec(Array(CLM5BGC.column_matrix(Y.clm5bgc_soil.c_soil_slow)))
        @test count(x -> x > FT(1e-6), spread) > 1
        @test all(x -> x >= -eps(FT), spread)
        # Coarse woody debris is not transported.
        @test stock(Y.clm5bgc_soil.c_cwd) ≈ initial_cwd
        @test all(
            Array(CLM5BGC.column_matrix(Y.clm5bgc_soil.c_cwd)) .== FT(0.3),
        )
    end
end

@testset "CLM5BGC transport against an analytic diffusion solution" begin
    FT = Float64
    # A cosine mode of pure diffusion on a uniform grid with zero-flux ends
    # decays as exp(-D k^2 t) with k = pi m / L. Verified against the analytic
    # solution, independently of any reference output.
    n = 60
    dz = FT(0.05)
    depth = n * dz
    model = uniform_transport_model(FT; n = n, dz = dz)
    diffusivity = model.parameters.bioturbation_diffusivity

    Y, p, _ = ClimaLand.initialize(model)
    z_centers = vec(
        Array(
            CLM5BGC.column_matrix(
                ClimaCore.Fields.coordinate_field(
                    model.domain.space.subsurface,
                ).z,
            ),
        ),
    )
    # Depth measured downward from the surface.
    depths = -z_centers
    for mode in (1, 2)
        wavenumber = FT(pi) * mode / depth
        initial = cos.(wavenumber .* depths)
        column = CLM5BGC.column_matrix(Y.clm5bgc_soil.c_soil_slow)
        column[:, 1] .= initial

        # Diffusion at this rate is glacial, so integrate for long enough to
        # decay the mode appreciably.
        total_time = FT(0.35) / (diffusivity * wavenumber^2)
        steps = 400
        dt = total_time / steps
        transport! = CLM5BGC.make_transport_step(model)
        for step in 1:steps
            transport!(Y, p, dt * (step - 1), dt)
        end

        analytic = exp(-diffusivity * wavenumber^2 * total_time) .* initial
        numerical =
            vec(Array(CLM5BGC.column_matrix(Y.clm5bgc_soil.c_soil_slow)))
        error = maximum(abs.(numerical .- analytic)) / maximum(abs.(analytic))
        @info "CLM5BGC analytic diffusion check" mode error
        # Backward Euler is first order in time and the grid is uniform, so
        # the error is dominated by the time discretization.
        @test error < 2e-3
    end
end

@testset "CLM5BGC transport shares one discretization" begin
    FT = Float64
    # The replicating mode's hand-rolled tridiagonal and the continuous mode's
    # ClimaCore operator are two expressions of the same discretization. A
    # single backward-Euler step of the operator must reproduce the
    # tridiagonal solve, or the validated path is not the shipped path.
    model = uniform_transport_model(FT; n = 30, dz = FT(0.1))
    Y, p, _ = ClimaLand.initialize(model)
    for pool in CLM5BGC.POOL_NAMES
        getproperty(Y.clm5bgc_soil, Symbol(:c_, pool)) .= zero(FT)
    end
    column = CLM5BGC.column_matrix(Y.clm5bgc_soil.c_soil_slow)
    column[:, 1] .= [exp(-((k - 10) / FT(4))^2) for k in 1:30]
    reference = copy(vec(Array(column)))

    ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))

    # The operator's explicit tendency, one small forward step.
    dY = similar(Y)
    ClimaLand.make_compute_imp_tendency(model)(dY, Y, p, zero(FT))
    dt = FT(3600)
    operator_step =
        reference .+
        dt .* vec(Array(CLM5BGC.column_matrix(dY.clm5bgc_soil.c_soil_slow)))

    # The tridiagonal solve, same step.
    transport! = CLM5BGC.make_transport_step(model)
    transport!(Y, p, zero(FT), dt)
    tridiagonal_step =
        vec(Array(CLM5BGC.column_matrix(Y.clm5bgc_soil.c_soil_slow)))

    # Forward and backward Euler on the same operator differ at O(dt^2 L^2);
    # with this diffusivity that is far below the profile, so agreement here
    # is evidence that the two assemble the same spatial operator.
    difference =
        maximum(abs.(tridiagonal_step .- operator_step)) / maximum(reference)
    @info "CLM5BGC operator vs tridiagonal" difference
    @test difference < 1e-9
    # Coarse woody debris has no implicit transport in either expression.
    @test all(iszero, Array(parent(dY.clm5bgc_soil.c_cwd)))
    @test all(iszero, Array(parent(dY.clm5bgc_soil.c_truncation)))
end

@testset "CLM5BGC continuous mode steps transport implicitly" begin
    FT = Float64
    model = uniform_transport_model(
        FT;
        n = 20,
        dz = FT(0.1),
        temporal_mode = ContinuousRate(),
    )
    Y, p, _ = ClimaLand.initialize(model)
    for pool in CLM5BGC.POOL_NAMES
        getproperty(Y.clm5bgc_soil, Symbol(:c_, pool)) .= zero(FT)
    end
    column = CLM5BGC.column_matrix(Y.clm5bgc_soil.c_soil_slow)
    column[:, 1] .= [exp(-((k - 7) / FT(3))^2) for k in 1:20]
    initial = copy(vec(Array(column)))

    ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))

    # Transport is stepped by the timestepper rather than carried as a stiff
    # explicit term, so the model supplies an implicit tendency and its
    # tridiagonal Jacobian.
    @test model isa ClimaLand.AbstractImExModel
    jacobian = ClimaLand.initialize_jacobian(Y)
    ClimaLand.make_compute_jacobian(model)(jacobian, Y, p, FT(1800), zero(FT))
    transported = MatrixFields.@name(clm5bgc_soil.c_soil_slow)
    block = jacobian.matrix[transported, transported]
    @test eltype(block) <: MatrixFields.TridiagonalMatrixRow
    @test all(isfinite, vec(Array(parent(block))))
    # Coarse woody debris is not transported, so its block stays the explicit
    # minus-identity.
    untransported = MatrixFields.@name(clm5bgc_soil.c_cwd)
    @test !(
        eltype(jacobian.matrix[untransported, untransported]) <:
        MatrixFields.TridiagonalMatrixRow
    )

    timestepper = CTS.ARS111()
    ode_algorithm = CTS.IMEXAlgorithm(
        timestepper,
        CTS.NewtonsMethod(
            max_iters = 1,
            update_j = CTS.UpdateEvery(CTS.NewNewtonIteration),
        ),
    )
    dt = FT(86400 * 30)
    problem = CTS.ODEProblem(
        CTS.ClimaODEFunction(
            T_exp! = ClimaLand.make_exp_tendency(model),
            T_imp! = CTS.ODEFunction(
                ClimaLand.make_compute_imp_tendency(model);
                jac_prototype = ClimaLand.initialize_jacobian(Y),
                Wfact = ClimaLand.make_compute_jacobian(model),
            ),
            dss! = ClimaLand.dss!,
            cache_imp! = (Y, p, t) ->
                ClimaLand.make_update_implicit_cache(model)(p, Y, t),
        ),
        Y,
        (zero(FT), 20dt),
        p,
    )
    integrator = CTS.init(problem, ode_algorithm; dt = dt)
    CTS.solve!(integrator)

    final =
        vec(Array(CLM5BGC.column_matrix(integrator.u.clm5bgc_soil.c_soil_slow)))
    @test all(isfinite, final)
    # Twenty steps twenty times longer than CLM's would be catastrophically
    # unstable for an explicit diffusion term; the implicit solve is stable
    # and the peak has spread rather than blown up.
    @test maximum(final) < maximum(initial)
    @test all(x -> x > -1e-12, final)
end

"""
Litter, coarse woody debris and soil inputs on the two reference code paths.
`transported` inputs are what phenology writes into
`decomp_cpools_sourcesink_col`; `direct` inputs are what gap mortality,
harvest, fire and dynamic landuse write straight into `decomp_cpools_vr_col`
after the transport solve. They are never summed.
"""
function driven_input_model(
    ::Type{FT};
    temporal_mode = LegacyDaily(),
    collapse = false,
) where {FT}
    surface_profile(z) = exp(z / FT(0.2))
    transported(z, t) = StaticArrays.SVector{7, FT}(
        FT(4e-8) * surface_profile(z),
        FT(6e-8) * surface_profile(z),
        FT(2e-8) * surface_profile(z),
        zero(FT),
        zero(FT),
        zero(FT),
        zero(FT),
    )
    # Gap mortality feeds litter as well as coarse woody debris.
    direct(z, t) = StaticArrays.SVector{7, FT}(
        FT(1e-8) * surface_profile(z),
        FT(3e-8) * surface_profile(z),
        FT(1e-8) * surface_profile(z),
        FT(9e-8) * surface_profile(z),
        zero(FT),
        zero(FT),
        zero(FT),
    )
    drivers = CLM5BGC.PrescribedDrivers(;
        soil_temperature = (z, t) -> FT(288) + FT(4) * z,
        soil_matric_potential = (z, t) -> FT(-0.05) + FT(0.01) * z,
        active_layer_thickness = t -> FT(100),
        previous_year_maximum_active_layer_thickness = t -> FT(100),
        transported_carbon_input = collapse ?
                                   (z, t) ->
            transported(z, t) .+ direct(z, t) : transported,
        direct_carbon_input = collapse ? CLM5BGC.no_pool_input : direct,
    )
    return clm5bgc_test_model(FT; temporal_mode, drivers)
end

@testset "CLM5BGC driven run closes mass" begin
    FT = Float64
    model = driven_input_model(FT)
    Y, p, _ = ClimaLand.initialize(model)
    thicknesses = clm_20sl_layer_thicknesses(FT)

    z = ClimaLand.Domains.coordinates(model.domain).subsurface.z
    @. Y.clm5bgc_soil.c_litter_metabolic = FT(0.02) * exp(z / FT(0.1))
    @. Y.clm5bgc_soil.c_litter_cellulose = FT(0.05) * exp(z / FT(0.1))
    @. Y.clm5bgc_soil.c_litter_lignin = FT(0.03) * exp(z / FT(0.1))
    @. Y.clm5bgc_soil.c_cwd = FT(0.10) * exp(z / FT(0.3))
    @. Y.clm5bgc_soil.c_soil_active = FT(0.4) * exp(z / FT(0.5))
    @. Y.clm5bgc_soil.c_soil_slow = FT(3.0) * exp(z / FT(1.0))
    @. Y.clm5bgc_soil.c_soil_passive = FT(6.0) * exp(z / FT(2.0))
    Y.clm5bgc_soil.c_truncation .= zero(FT)

    integrate(field) =
        sum(reverse(vec(Array(CLM5BGC.column_matrix(field)))) .* thicknesses)
    pool_stock(Y) = sum(
        integrate(getproperty(Y.clm5bgc_soil, Symbol(:c_, pool))) for
        pool in CLM5BGC.POOL_NAMES
    )

    initial_stock = pool_stock(Y)
    step! = CLM5BGC.make_legacy_step(model)
    dt = FT(1800)
    steps = Int(60 * 86400 ÷ 1800)
    respired = zero(FT)
    supplied = zero(FT)
    for n in 1:steps
        t = (n - 1) * dt
        step!(Y, p, t, dt)
        respired += dt * integrate(p.clm5bgc_soil.heterotrophic_respiration)
        for index in 1:(CLM5BGC.N_POOLS)
            for path in (:transported_carbon_input, :direct_carbon_input)
                data = Array(
                    CLM5BGC.column_matrix(getproperty(p.clm5bgc_soil, path)),
                )
                supplied +=
                    dt * sum(
                        reverse([row[index] for row in eachrow(data)]) .* thicknesses,
                    )
            end
        end
    end
    truncated = integrate(Y.clm5bgc_soil.c_truncation)
    final_stock = pool_stock(Y)

    @test supplied > zero(FT)
    @test respired > zero(FT)
    # Initial stock plus inputs minus respired minus truncated equals the
    # final stock. Nothing leaches: both boundaries are zero-flux and carbon
    # that would leak below bedrock is returned to the deepest transporting
    # layer.
    residual = initial_stock + supplied - respired - truncated - final_stock
    relative = abs(residual) / (initial_stock + supplied)
    @info "CLM5BGC driven mass closure" relative truncated
    @test relative < 1e-12
    # Precision control fires in the deepest layers, where the active pool
    # falls below `ccrit`. What it removes is tracked rather than discarded,
    # which is why the closure above balances at all.
    @test truncated > zero(FT)
    @test truncated < FT(1e-6) * initial_stock
end

@testset "CLM5BGC input paths are not interchangeable" begin
    FT = Float64
    thicknesses = clm_20sl_layer_thicknesses(FT)

    function run(collapse)
        model = driven_input_model(FT; collapse)
        Y, p, _ = ClimaLand.initialize(model)
        for pool in CLM5BGC.POOL_NAMES
            getproperty(Y.clm5bgc_soil, Symbol(:c_, pool)) .= zero(FT)
        end
        Y.clm5bgc_soil.c_truncation .= zero(FT)
        step! = CLM5BGC.make_legacy_step(model)
        dt = FT(1800)
        for n in 1:Int(30 * 86400 ÷ 1800)
            step!(Y, p, (n - 1) * dt, dt)
        end
        return Y
    end

    split = run(false)
    collapsed = run(true)

    # Collapsing the two paths changes results: the direct inputs would enter
    # a transport solve they never entered, gaining exactly one timestep of
    # that operator per step.
    differences = Dict{Symbol, FT}()
    for pool in CLM5BGC.POOL_NAMES
        name = Symbol(:c_, pool)
        a = vec(
            Array(CLM5BGC.column_matrix(getproperty(split.clm5bgc_soil, name))),
        )
        b = vec(
            Array(
                CLM5BGC.column_matrix(
                    getproperty(collapsed.clm5bgc_soil, name),
                ),
            ),
        )
        scale = maximum(abs.(a))
        differences[pool] = scale > 0 ? maximum(abs.(a .- b)) / scale : zero(FT)
    end
    @info "CLM5BGC collapsed-path difference by pool" differences
    @test any(values(differences) .> zero(FT))
    @test differences[:litter_metabolic] > zero(FT)
    @test differences[:litter_cellulose] > zero(FT)
    # Coarse woody debris is the exception, and it is worth naming: it is not
    # transported at all, so routing its input through the transport step is
    # the same arithmetic as applying it afterwards, up to the order in which
    # the two increments are summed. The transported pools differ by parts in
    # ten million; CWD differs only at roundoff.
    @test differences[:cwd] < 1e-12
    @test differences[:litter_metabolic] > 1e5 * differences[:cwd]

    # Total column stock is unchanged -- transport conserves mass -- so the
    # difference is a redistribution with depth rather than a gain or a loss.
    integrate(Y, pool) = sum(
        reverse(
            vec(
                Array(
                    CLM5BGC.column_matrix(
                        getproperty(Y.clm5bgc_soil, Symbol(:c_, pool)),
                    ),
                ),
            ),
        ) .* thicknesses,
    )
    for pool in CLM5BGC.POOL_NAMES
        @test integrate(split, pool) ≈ integrate(collapsed, pool) rtol = 1e-6
    end
end

@testset "CLM5BGC continuous mode applies both paths as rates" begin
    FT = Float64
    model = driven_input_model(FT; temporal_mode = ContinuousRate())
    Y, p, _ = ClimaLand.initialize(model)
    for pool in CLM5BGC.POOL_NAMES
        getproperty(Y.clm5bgc_soil, Symbol(:c_, pool)) .= zero(FT)
    end
    ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))
    dY = similar(Y)
    ClimaLand.make_exp_tendency(model)(dY, Y, p, zero(FT))

    # With empty pools the cascade produces nothing, so the explicit tendency
    # is exactly the sum of the two input paths: in a continuous formulation
    # there is no point in the sequence at which to place them differently.
    transported =
        Array(CLM5BGC.column_matrix(p.clm5bgc_soil.transported_carbon_input))
    direct = Array(CLM5BGC.column_matrix(p.clm5bgc_soil.direct_carbon_input))
    for (index, pool) in enumerate(CLM5BGC.POOL_NAMES)
        rate = vec(
            Array(
                CLM5BGC.column_matrix(
                    getproperty(dY.clm5bgc_soil, Symbol(:c_, pool)),
                ),
            ),
        )
        expected =
            [row[index] for row in eachrow(transported)] .+ [row[index] for row in eachrow(direct)]
        @test rate ≈ expected
    end
    # The paths are still carried separately in the drivers and the cache, so
    # the replicating mode can place them where the reference does.
    @test haskey(p.clm5bgc_soil, :transported_carbon_input)
    @test haskey(p.clm5bgc_soil, :direct_carbon_input)
end
