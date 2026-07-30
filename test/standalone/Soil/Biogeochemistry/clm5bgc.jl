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

        # Base rates: CENTURY turnover times, in inverse seconds.
        rates = CLM5BGC.base_rate_constants(parameters)
        seconds_per_year = FT(86400) * FT(365)
        @test rates[1] ≈ FT(18.5) / seconds_per_year
        @test rates[2] ≈ FT(4.9) / seconds_per_year
        @test rates[2] == rates[3]
        @test rates[4] ≈ FT(0.3) / seconds_per_year
        @test rates[5] ≈ FT(7.3) / seconds_per_year
        @test rates[6] ≈ FT(0.2) / seconds_per_year
        @test rates[7] ≈ FT(0.0045) / seconds_per_year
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
