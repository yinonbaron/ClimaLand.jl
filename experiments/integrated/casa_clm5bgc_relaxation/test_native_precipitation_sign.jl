import ClimaCore
import ClimaLand
import Dates
import JSON
import NCDatasets
using Test

include(joinpath(@__DIR__, "native_site_provider.jl"))

const Provider = CASACLM5BGCNativeSiteProvider
const EXPECTED_POLICY = Dict(
    "schema" => "climaland-casa-clm5bgc-precipitation-sign-v1",
    "conversion_location" => "stage_native_forcing.write_site",
    "conversion_count" => 1,
    "source_variables" => ["RAIN", "SNOW"],
    "source_units" => "mm s-1",
    "source_sign_convention" => "nonnegative_downward",
    "native_variables" =>
        ["liquid_precipitation_m_s", "snow_precipitation_m_s"],
    "native_units" => "m s-1",
    "native_sign_convention" => "negative_downward_into_soil",
    "formula" => "native=-source*1e-3",
    "zero_normalization" => "positive_zero",
)
const PRECIPITATION_ATTRIBUTES = Dict(
    "units" => "m s-1",
    "source_units" => "mm s-1",
    "source_sign_convention" => "nonnegative_downward",
    "native_sign_convention" => "negative_downward_into_soil",
    "conversion_formula" => "native=-source*1e-3",
    "zero_normalization" => "positive_zero",
)

function cycle_manifest(;
    schema = "climaland-casa-clm5bgc-native-forcing-cycle-v2",
    policy = EXPECTED_POLICY,
)
    return Dict(
        "schema" => schema,
        "precipitation_sign_conversion" => Dict(
            "policy" => policy,
            "site" => [
                Dict(
                    "site" => site,
                    "conversion" => Dict(
                        "policy" => policy,
                        "variable" => Dict(
                            name => Dict(
                                "raw_canonical_sha256" => "a"^64,
                                "native_canonical_sha256" => "b"^64,
                                "raw_min" => 0.0,
                                "raw_max" => 1.0,
                                "native_min" => -1e-3,
                                "native_max" => 0.0,
                                "maximum_relation_error" => 0.0,
                            ) for name in ("RAIN", "SNOW")
                        ),
                    ),
                ) for site in Provider.SITES
            ],
        ),
    )
end

function canonical_precipitation(count)
    rain = fill(-2e-6, count)
    snow = fill(-3e-6, count)
    rain[2] = 0.0
    rain[3] = -4e-6
    snow[2] = -1e-6
    snow[3] = 0.0
    return rain, snow
end

function conversion_receipt(rain, snow)
    variables = Dict{String, Any}()
    for (source, native) in ("RAIN" => rain, "SNOW" => snow)
        raw = map(value -> iszero(value) ? 0.0 : -value * 1e3, native)
        variables[source] = Dict(
            "raw_canonical_sha256" => Provider.canonical_sha256(raw),
            "native_canonical_sha256" => Provider.canonical_sha256(native),
            "raw_min" => minimum(raw),
            "raw_max" => maximum(raw),
            "native_min" => minimum(native),
            "native_max" => maximum(native),
            "maximum_relation_error" => 0.0,
        )
    end
    return Dict("policy" => EXPECTED_POLICY, "variable" => variables)
end

function write_site_forcing(
    path;
    schema = "climaland-casa-clm5bgc-native-site-forcing-v2",
    policy = EXPECTED_POLICY,
    attribute_overrides = Dict{String, Dict{String, String}}(),
    precipitation_override = nothing,
)
    count = round(Int, Provider.YEAR_SECONDS / Provider.INTERVAL_SECONDS)
    rain, snow = canonical_precipitation(count)
    if !isnothing(precipitation_override)
        name, index, value = precipitation_override
        target = name == "liquid_precipitation_m_s" ? rain : snow
        target[index] = value
    end
    NCDatasets.NCDataset(path, "c") do dataset
        dataset.attrib["schema"] = schema
        dataset.attrib["site"] = Provider.SITES[1]
        dataset.attrib["calendar"] = "365_day"
        dataset.attrib["interval_seconds"] = Provider.INTERVAL_SECONDS
        dataset.attrib["bedrock_layer"] = 20
        dataset.attrib["latitude_degrees_north"] = 40.5
        dataset.attrib["longitude_degrees_east"] = 275.0
        dataset.attrib["precipitation_sign_policy"] = JSON.json(policy)
        NCDatasets.defDim(dataset, "time", count)
        NCDatasets.defDim(dataset, "layer", 20)
        NCDatasets.defDim(dataset, "pool", 7)
        time = NCDatasets.defVar(dataset, "time_seconds", Int64, ("time",))
        time[:] = collect(1:count) .* 1800
        for (name, source, values) in (
            ("liquid_precipitation_m_s", "RAIN", rain),
            ("snow_precipitation_m_s", "SNOW", snow),
        )
            variable = NCDatasets.defVar(dataset, name, Float64, ("time",))
            variable[:] = values
            attributes = merge(
                PRECIPITATION_ATTRIBUTES,
                Dict("source_variable" => source),
                get(attribute_overrides, name, Dict{String, String}()),
            )
            for (attribute, value) in attributes
                variable.attrib[attribute] = value
            end
        end
        for (name, value) in (
            "air_temperature_K" => 278.0,
            "wind_speed_m_s" => 2.0,
            "specific_humidity" => 0.005,
            "surface_pressure_Pa" => 90000.0,
            "shortwave_down_W_m2" => 200.0,
            "longwave_down_W_m2" => 300.0,
        )
            variable = NCDatasets.defVar(dataset, name, Float64, ("time",))
            variable[:] = fill(value, count)
        end
        for name in ("fpi", "anoxia", "sand_fraction_percent")
            variable =
                NCDatasets.defVar(dataset, name, Float64, ("time", "layer"))
            variable[:, :] = ones(count, 20)
        end
        pools = NCDatasets.defVar(
            dataset,
            "initial_clm_pool_kgC_m3",
            Float64,
            ("pool", "layer"),
        )
        pools[:, :] = ones(7, 20)
        for name in (
            "initial_soil_temperature_K",
            "initial_liquid_water_kg_m2",
            "initial_ice_water_kg_m2",
        )
            variable = NCDatasets.defVar(dataset, name, Float64, ("layer",))
            variable[:] = ones(20)
        end
        dataset.attrib["initial_current_year_maximum_active_layer_depth_m"] =
            1.0
        dataset.attrib["initial_previous_year_maximum_active_layer_depth_m"] =
            1.0
    end
    return rain, snow
end

function driver_cache(forcing)
    parameters = ClimaLand.Parameters.create_toml_dict(Float64)
    input(values) = ClimaLand.TimeVaryingInput(Provider.time_driver(values))
    atmosphere = ClimaLand.PrescribedAtmosphere(
        input(forcing.liquid_precipitation),
        input(forcing.snow_precipitation),
        input(forcing.air_temperature),
        input(forcing.wind_speed),
        input(forcing.specific_humidity),
        input(forcing.surface_pressure),
        Dates.DateTime(2001, 1, 1),
        32.0,
        parameters,
    )
    domain = ClimaLand.Domains.Column(; zlim = (-1.0, 0.0), nelements = 1)
    coordinates = ClimaLand.Domains.coordinates(domain)
    p = (; drivers = ClimaLand.initialize_drivers((atmosphere,), coordinates))
    ClimaLand.make_update_drivers((atmosphere,))(p, 0.0)
    return p.drivers
end

@testset "native precipitation is a v2 downward-negative pass-through" begin
    schema_ready =
        Provider.SITE_SCHEMA == "climaland-casa-clm5bgc-native-site-forcing-v2"
    policy_ready = isdefined(Provider, :PRECIPITATION_SIGN_POLICY)
    manifest_validator_ready = isdefined(Provider, :validate_forcing_manifest)
    @test schema_ready
    @test policy_ready
    @test manifest_validator_ready
    if schema_ready && policy_ready
        @test Provider.PRECIPITATION_SIGN_POLICY == EXPECTED_POLICY
        mktempdir() do directory
            path = joinpath(directory, "v2.nc")
            rain, snow = write_site_forcing(path)
            forcing = Provider.load_site_forcing(path, Provider.SITES[1])
            @test isequal(forcing.liquid_precipitation, rain)
            @test isequal(forcing.snow_precipitation, snow)
            @test Provider.time_driver(forcing.liquid_precipitation)(0.0) ===
                  rain[1]
            @test Provider.time_driver(forcing.snow_precipitation)(1800.0) ===
                  snow[2]
            drivers = driver_cache(forcing)
            @test only(parent(drivers.P_liq)) === rain[1]
            @test only(parent(drivers.P_snow)) === snow[1]
            receipt = conversion_receipt(rain, snow)
            @test Provider.validate_site_precipitation_receipt(
                forcing,
                receipt,
            ) === forcing
            mutated_digest = deepcopy(receipt)
            mutated_digest["variable"]["RAIN"]["native_canonical_sha256"] =
                "0"^64
            @test_throws ErrorException Provider.validate_site_precipitation_receipt(
                forcing,
                mutated_digest,
            )
            mutated_extrema = deepcopy(receipt)
            mutated_extrema["variable"]["SNOW"]["native_min"] = -1.0
            @test_throws ErrorException Provider.validate_site_precipitation_receipt(
                forcing,
                mutated_extrema,
            )
        end
    end
end

@testset "native provider rejects stale or malformed precipitation contracts" begin
    variables = ("liquid_precipitation_m_s", "snow_precipitation_m_s")
    attributes = (
        "units",
        "source_variable",
        "source_units",
        "source_sign_convention",
        "native_sign_convention",
        "conversion_formula",
        "zero_normalization",
    )
    cases = Any[
        (; schema = "climaland-casa-clm5bgc-native-site-forcing-v1"),
        (; policy = merge(EXPECTED_POLICY, Dict("conversion_count" => 2))),
    ]
    for variable in variables, attribute in attributes
        push!(
            cases,
            (;
                attribute_overrides = Dict(
                    variable => Dict(attribute => "mutated-$attribute"),
                )
            ),
        )
    end
    for variable in variables, value in (1e-6, NaN, Inf, -0.0)
        push!(cases, (; precipitation_override = (variable, 2, value)))
    end
    if Provider.SITE_SCHEMA ==
       "climaland-casa-clm5bgc-native-site-forcing-v2" &&
       isdefined(Provider, :PRECIPITATION_SIGN_POLICY)
        mktempdir() do directory
            for (index, keywords) in enumerate(cases)
                path = joinpath(directory, "invalid-$index.nc")
                write_site_forcing(path; keywords...)
                @test_throws ErrorException Provider.load_site_forcing(
                    path,
                    Provider.SITES[1],
                )
            end
        end
    end
end

@testset "native setup requires the v2 cycle precipitation receipt" begin
    validator_ready = isdefined(Provider, :validate_forcing_manifest)
    @test validator_ready
    if validator_ready
        manifest = cycle_manifest()
        @test Provider.validate_forcing_manifest(manifest) === manifest
        stale = cycle_manifest(;
            schema = "climaland-casa-clm5bgc-native-forcing-cycle-v1",
        )
        @test_throws ErrorException Provider.validate_forcing_manifest(stale)
        mutated = cycle_manifest(;
            policy = merge(EXPECTED_POLICY, Dict("conversion_count" => 2)),
        )
        @test_throws ErrorException Provider.validate_forcing_manifest(mutated)
        missing = cycle_manifest()
        pop!(missing["precipitation_sign_conversion"]["site"])
        @test_throws ErrorException Provider.validate_forcing_manifest(missing)
        invalid_raw = cycle_manifest()
        invalid_raw["precipitation_sign_conversion"]["site"][1]["conversion"]["variable"]["RAIN"]["raw_min"] =
            -1.0
        @test_throws ErrorException Provider.validate_forcing_manifest(
            invalid_raw,
        )
        invalid_native = cycle_manifest()
        invalid_native["precipitation_sign_conversion"]["site"][1]["conversion"]["variable"]["SNOW"]["native_min"] =
            -2e-3
        @test_throws ErrorException Provider.validate_forcing_manifest(
            invalid_native,
        )
        nonfinite = cycle_manifest()
        nonfinite["precipitation_sign_conversion"]["site"][1]["conversion"]["variable"]["RAIN"]["raw_max"] =
            Inf
        @test_throws ErrorException Provider.validate_forcing_manifest(
            nonfinite,
        )

        mktempdir() do directory
            for (name, candidate, expected_message) in (
                ("stale", stale, "forcing-cycle schema"),
                ("mutated", mutated, "precipitation sign policy"),
                ("missing", missing, "precipitation sign receipt"),
            )
                path = joinpath(directory, "$name.json")
                open(path, "w") do io
                    JSON.print(io, candidate)
                end
                @test_throws expected_message Provider.native_year_site_setup(
                    Symbol(Provider.SITES[1]),
                    path,
                    Dict{String, Any}(),
                )
            end
            accepted = joinpath(directory, "accepted.json")
            manifest["site_forcing"] = Any[]
            open(accepted, "w") do io
                JSON.print(io, manifest)
            end
            @test_throws "native site forcing" Provider.native_year_site_setup(
                Symbol(Provider.SITES[1]),
                accepted,
                Dict{String, Any}(),
            )
        end
    end
end
