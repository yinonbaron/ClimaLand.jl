using Test
import ClimaComms
import ClimaCore
import ClimaCore.MatrixFields
import ClimaLand
import ClimaTimeSteppers as CTS
import NCDatasets
import SHA
import StaticArrays
ClimaComms.@import_required_backends

include("../../../testbed_validation/model_architecture.jl")

const CLM5BGC = ClimaLand.Soil.Biogeochemistry.CLM5BGC
const FIXTURE_DIRECTORY = normpath(
    joinpath(@__DIR__, "../../../clm5bgc_reference/fixtures/carbon_parity"),
)
const FIXTURE_SITES = (
    :temperate_freezethaw,
    :semiarid_drydown,
    :wet_tropical,
    :boreal_permafrost,
)
const POOL_VARIABLES = map(pool -> Symbol(:c_, pool), CLM5BGC.POOL_NAMES)
const CLM_POOL_NAMES =
    ("LITR1", "LITR2", "LITR3", "CWD", "SOIL1", "SOIL2", "SOIL3")
const SITE_SAND = Dict(
    :temperate_freezethaw => [
        45,
        43,
        42,
        40,
        39,
        39,
        42,
        41,
        41,
        40,
        40,
        40,
        35,
        35,
        35,
        35,
        35,
        35,
        35,
        35,
    ],
    :semiarid_drydown => [
        86,
        86,
        86,
        87,
        86,
        86,
        86,
        84,
        84,
        81,
        81,
        81,
        81,
        81,
        81,
        81,
        81,
        81,
        81,
        81,
    ],
    :wet_tropical => [
        44,
        43,
        41,
        39,
        37,
        37,
        35,
        33,
        33,
        32,
        32,
        32,
        28,
        28,
        28,
        28,
        28,
        28,
        28,
        28,
    ],
    :boreal_permafrost => [
        35,
        35,
        35,
        35,
        35,
        35,
        35,
        34,
        34,
        34,
        34,
        34,
        36,
        36,
        36,
        36,
        36,
        36,
        36,
        36,
    ],
)
const SITE_BEDROCK_LAYER = Dict(
    :temperate_freezethaw => 20,
    :semiarid_drydown => 20,
    :wet_tropical => 20,
    :boreal_permafrost => 9,
)
const LEGACY_FIELD_TOLERANCES = Dict(
    :c_litter_metabolic => 1e-11,
    :c_litter_cellulose => 5e-11,
    :c_litter_lignin => 2e-11,
    :c_cwd => 5e-11,
    :c_soil_active => 3e-11,
    :c_soil_slow => 3e-11,
    :c_soil_passive => 5e-13,
    :c_truncation => 3e-11,
)
const CONTINUOUS_FIELD_TOLERANCES = Dict(
    :c_litter_metabolic => 5e-10,
    :c_litter_cellulose => 2e-9,
    :c_litter_lignin => 1e-9,
    :c_cwd => 5e-11,
    :c_soil_active => 1e-7,
    :c_soil_slow => 5e-6,
    :c_soil_passive => 2e-5,
    :c_truncation => 0.0,
)
const MODE_RESPIRATION_TOLERANCES =
    Dict(ClimaLand.LegacyDaily => 1e-14, ClimaLand.ContinuousRate => 1e-14)

function verify_fixture_checksums()
    manifest = joinpath(FIXTURE_DIRECTORY, "SHA256SUMS")
    for line in eachline(manifest)
        isempty(strip(line)) && continue
        expected, filename = split(strip(line); limit = 2)
        path = joinpath(FIXTURE_DIRECTORY, strip(filename))
        isfile(path) || error("carbon parity fixture is missing: $filename")
        actual = bytes2hex(SHA.sha256(read(path)))
        actual == expected || error(
            "carbon parity fixture checksum mismatch for $filename: expected $expected, found $actual",
        )
    end
    return true
end

mutable struct FixtureCursor
    step::Int
end

struct LayerFixtureDriver{FT, M <: AbstractMatrix{FT}, V <: AbstractVector{FT}}
    values::M
    depths::V
    cursor::FixtureCursor
end

function (driver::LayerFixtureDriver)(z, t)
    layer = argmin(abs.(driver.depths .+ z))
    return driver.values[layer, driver.cursor.step]
end

struct PoolFixtureDriver{FT, A <: AbstractArray{FT, 3}, V <: AbstractVector{FT}}
    values::A
    depths::V
    cursor::FixtureCursor
end

function (driver::PoolFixtureDriver{FT})(z, t) where {FT}
    layer = argmin(abs.(driver.depths .+ z))
    return StaticArrays.SVector{CLM5BGC.N_POOLS, FT}(
        ntuple(
            pool -> driver.values[pool, layer, driver.cursor.step],
            Val(CLM5BGC.N_POOLS),
        ),
    )
end

struct LegacyFixtureAdvance{S, H}
    step!::S
    cursor::FixtureCursor
    respiration::H
end

function (advance::LegacyFixtureAdvance)(Y, p, t, dt)
    step = Int(round(t / dt)) + 1
    advance.cursor.step = step
    advance.step!(Y, p, t + dt, dt)
    advance.respiration[:, step] .=
        reverse(vec(Array(parent(p.clm5bgc_soil.heterotrophic_respiration))))
    return nothing
end

struct ContinuousFixtureAdvance{M, H}
    model::M
    cursor::FixtureCursor
    respiration::H
end

function (advance::ContinuousFixtureAdvance)(Y, p, t, dt)
    model = advance.model
    step = Int(round(t / dt)) + 1
    advance.cursor.step = step
    ClimaLand.make_set_initial_cache(model)(p, Y, t)
    advance.respiration[:, step] .=
        reverse(vec(Array(parent(p.clm5bgc_soil.heterotrophic_respiration))))

    algorithm = CTS.IMEXAlgorithm(
        CTS.ARS111(),
        CTS.NewtonsMethod(
            max_iters = 1,
            update_j = CTS.UpdateEvery(CTS.NewNewtonIteration),
        ),
    )
    problem = CTS.ODEProblem(
        CTS.ClimaODEFunction(
            T_exp! = ClimaLand.make_exp_tendency(model),
            T_imp! = CTS.ODEFunction(
                ClimaLand.make_compute_imp_tendency(model);
                jac_prototype = ClimaLand.initialize_jacobian(Y),
                Wfact = ClimaLand.make_compute_jacobian(model),
            ),
            dss! = ClimaLand.dss!,
            cache_imp! = (state, cache, time) -> nothing,
        ),
        Y,
        (t, t + dt),
        p,
    )
    integrator = CTS.init(problem, algorithm; dt)
    CTS.solve!(integrator)
    source = getproperty(integrator.u, ClimaLand.name(model))
    destination = getproperty(Y, ClimaLand.name(model))
    for variable in ClimaLand.prognostic_vars(model)
        getproperty(destination, variable) .= getproperty(source, variable)
    end
    return nothing
end

layer_time(ds, name, layers) =
    Float64.(NCDatasets.nomissing(Array(ds[name][1, 1:layers, :])),)

function load_carbon_fixture(site)
    driver_path =
        joinpath(FIXTURE_DIRECTORY, "clm5bgc_$(site)_carbon_driver.nc")
    initial_path =
        joinpath(FIXTURE_DIRECTORY, "clm5bgc_$(site)_carbon_initial.nc")
    history = NCDatasets.NCDataset(driver_path)
    restart = NCDatasets.NCDataset(initial_path)
    try
        history.attrib["fixture_site"] == String(site) ||
            error("history fixture site does not match $site")
        restart.attrib["fixture_site"] == String(site) ||
            error("restart fixture site does not match $site")
        history.attrib["fixture_source_kind"] == "history" ||
            error("driver fixture does not identify history as its source")
        restart.attrib["fixture_source_kind"] == "restart" ||
            error("initial fixture does not identify a restart as its source")
        nsteps = history.dim["time"]
        dt = 1800.0
        times = collect(0.0:dt:(nsteps * dt))
        thicknesses = Float64[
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
        interfaces = cumsum(thicknesses)
        depths = (vcat(0.0, interfaces[1:(end - 1)]) .+ interfaces) ./ 2
        ghost_depths = vcat(depths, interfaces[end] + thicknesses[end] / 2)

        initial_state = Dict{Symbol, Any}()
        reference = Dict{Symbol, Any}()
        for (variable, clm_name) in zip(POOL_VARIABLES, CLM_POOL_NAMES)
            restart_pool = restart[lowercase(clm_name) * "c_vr"]
            Base.nonmissingtype(eltype(restart_pool)) == Float64 || error(
                "restart pool $clm_name is not stored at full Float64 precision",
            )
            initial =
                reverse(
                    Float64.(
                        NCDatasets.nomissing(Array(restart_pool[1:20, 1])),
                    ),
                ) ./ 1000
            trajectory = layer_time(history, clm_name * "C_vr", 20) ./ 1000
            initial_state[variable] = initial
            reference[variable] = Any[
                initial,
                (reverse(trajectory[:, step]) for step in 1:nsteps)...,
            ]
        end
        initial_state[:c_truncation] = zeros(20)
        reference[:c_truncation] = [zeros(20) for _ in eachindex(times)]

        transported = Array{Float64}(undef, CLM5BGC.N_POOLS, 20, nsteps)
        direct = similar(transported)
        for (pool, clm_name) in enumerate(CLM_POOL_NAMES)
            transported[pool, :, :] .=
                layer_time(history, clm_name * "C_EXT_TRANSP_vr", 20) ./ 1000
            direct[pool, :, :] .=
                layer_time(history, clm_name * "C_EXT_DIRECT_vr", 20) ./ 1000
        end

        return (
            times,
            thicknesses,
            depths,
            ghost_depths,
            initial_state,
            reference,
            soil_temperature = layer_time(history, "TSOI", 20),
            soil_matric_potential = layer_time(history, "SOILPSI", 20),
            anoxia = layer_time(history, "O_SCALAR", 20),
            immobilization_fraction = layer_time(history, "FPI_vr", 20),
            transported,
            direct,
            diffusivity = layer_time(history, "SOM_DIFFUS_COEF", 21),
            temperature_modifier = layer_time(history, "T_SCALAR", 20),
            water_modifier = layer_time(history, "W_SCALAR", 20),
            respiration = layer_time(history, "HR_vr", 20) ./ 1000,
        )
    finally
        close(history)
        close(restart)
    end
end

function make_fixture_model(site, fixture, temporal_mode, cursor)
    nsteps = length(fixture.times) - 1
    sand = repeat(Float64.(SITE_SAND[site]), 1, nsteps)
    drivers = CLM5BGC.PrescribedDrivers(;
        soil_temperature = LayerFixtureDriver(
            fixture.soil_temperature,
            fixture.depths,
            cursor,
        ),
        soil_matric_potential = LayerFixtureDriver(
            fixture.soil_matric_potential,
            fixture.depths,
            cursor,
        ),
        anoxia = LayerFixtureDriver(fixture.anoxia, fixture.depths, cursor),
        immobilization_fraction = LayerFixtureDriver(
            fixture.immobilization_fraction,
            fixture.depths,
            cursor,
        ),
        sand_fraction = LayerFixtureDriver(sand, fixture.depths, cursor),
        transported_carbon_input = PoolFixtureDriver(
            fixture.transported,
            fixture.depths,
            cursor,
        ),
        direct_carbon_input = PoolFixtureDriver(
            fixture.direct,
            fixture.depths,
            cursor,
        ),
        soil_organic_matter_diffusivity = LayerFixtureDriver(
            fixture.diffusivity,
            fixture.ghost_depths,
            cursor,
        ),
    )
    domain =
        CLM5BGC.clm5bgc_column(Float64; layer_thicknesses = fixture.thicknesses)
    return CLM5BGC.CLM5BGCSoilModel{Float64}(;
        domain,
        drivers,
        temporal_mode,
        bedrock_layer = SITE_BEDROCK_LAYER[site],
    )
end

function fixture_tolerances(model, mode)
    criteria =
        mode isa ClimaLand.LegacyDaily ? LEGACY_FIELD_TOLERANCES :
        CONTINUOUS_FIELD_TOLERANCES
    return Dict(
        variable => (atol = criteria[variable], rtol = 0.0) for
        variable in ClimaLand.prognostic_vars(model)
    )
end

function respiration_metrics(actual, expected)
    errors = abs.(actual .- expected)
    relative = map(errors, expected) do error, value
        iszero(value) ? (iszero(error) ? 0.0 : Inf) : error / abs(value)
    end
    return (
        maximum_absolute_error = maximum(errors),
        maximum_relative_error = maximum(relative),
    )
end

@testset "CLM5BGC four-site carbon-only parity" begin
    @test verify_fixture_checksums()
    for site in FIXTURE_SITES
        fixture = load_carbon_fixture(site)
        parameters = CLM5BGC.CLM5BGCSoilModelParameters{Float64}()
        computed_temperature = map(fixture.soil_temperature) do temperature
            CLM5BGC.temperature_modifier(parameters, temperature)
        end
        computed_water = map(fixture.soil_matric_potential) do potential
            CLM5BGC.water_modifier(parameters, potential)
        end
        @test computed_temperature ≈ fixture.temperature_modifier rtol =
            4eps(Float64)
        @test computed_water ≈ fixture.water_modifier rtol = 4eps(Float64)

        for mode in (ClimaLand.LegacyDaily(), ClimaLand.ContinuousRate())
            cursor = FixtureCursor(1)
            model = make_fixture_model(site, fixture, mode, cursor)
            actual_respiration = zeros(20, length(fixture.times) - 1)
            advance! = if mode isa ClimaLand.LegacyDaily
                LegacyFixtureAdvance(
                    CLM5BGC.make_legacy_step(model),
                    cursor,
                    actual_respiration,
                )
            else
                ContinuousFixtureAdvance(model, cursor, actual_respiration)
            end
            drivers = (
                times = fixture.times,
                initial_state = fixture.initial_state,
                advance!,
            )
            metrics = test_driven_trajectory(
                model,
                drivers,
                fixture.reference,
                fixture_tolerances(model, mode),
            )
            respiration =
                respiration_metrics(actual_respiration, fixture.respiration)
            @info "CLM5BGC carbon-only parity" site mode metrics respiration
            @test respiration.maximum_absolute_error <=
                  MODE_RESPIRATION_TOLERANCES[typeof(mode)]
        end
    end
end
