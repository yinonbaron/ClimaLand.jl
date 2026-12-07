using Test

import ClimaComms
ClimaComms.@import_required_backends
import ClimaTimeSteppers as CTS
import NCDatasets
import SHA
import TOML

using ClimaLand

include("casa_clm5bgc_test_utils.jl")

const HYBRID_SITES = (
    :temperate_freezethaw,
    :semiarid_drydown,
    :wet_tropical,
    :boreal_permafrost,
)
const HYBRID_POOL_VARIABLES = map(pool -> Symbol(:c_, pool), CLM5BGC.POOL_NAMES)
const HYBRID_CLM_POOL_NAMES =
    ("LITR1", "LITR2", "LITR3", "CWD", "SOIL1", "SOIL2", "SOIL3")
const HYBRID_POOL_TOLERANCES = Dict(
    :c_litter_metabolic => 1e-11,
    :c_litter_cellulose => 5e-11,
    :c_litter_lignin => 2e-11,
    :c_cwd => 5e-11,
    :c_soil_active => 3e-11,
    :c_soil_slow => 3e-11,
    :c_soil_passive => 5e-13,
)
const HYBRID_RESPIRATION_TOLERANCE = 1e-14
const HYBRID_BUDGET_TOLERANCE = 1e-15
const HYBRID_NONNEGATIVITY_TOLERANCE = maximum(values(HYBRID_POOL_TOLERANCES))
const HYBRID_INTERVAL = 1800.0
const HYBRID_RECORDS = 96
const HYBRID_BUNDLE_ENV = "CLIMALAND_CASA_CLM5BGC_TWO_DAY_BUNDLE"
const HYBRID_PROVIDER_ENV = "CLIMALAND_CASA_CLM5BGC_PLANT_PROVIDER"
const HYBRID_OUTPUT_ENV = "CLIMALAND_CASA_CLM5BGC_HYBRID_OUTPUT"
const DEFAULT_HYBRID_PROVIDER = normpath(
    joinpath(
        @__DIR__,
        "../clm5bgc_reference/casa_forced_case/hybrid_site_provider.jl",
    ),
)
const HYBRID_REPORT_NAME = "casa_clm5bgc_two_day_hybrid_report.toml"
const HYBRID_REPORT_SCHEMA = "climaland-casa-clm5bgc-hybrid-parity-v1"
const HYBRID_CLAIM = "hybrid-model validation of the CASA litter boundary and downstream CLM5BGC component; not coupled-equilibrium validation"

function hybrid_output_directory(environment = ENV)
    configured = get(environment, HYBRID_OUTPUT_ENV, "")
    !isempty(configured) && return configured
    user = get(environment, "USER", "")
    isempty(user) && error(
        "$HYBRID_OUTPUT_ENV is unset and USER is unavailable for the /work fallback",
    )
    return joinpath(
        "/work",
        user,
        "climaland-casa-clm5bgc",
        "issue87_two_day_hybrid",
    )
end

function copy_component_state!(destination, source, component_model)
    for variable in ClimaLand.prognostic_vars(component_model)
        getproperty(destination, variable) .= getproperty(source, variable)
    end
    return destination
end

function advance_euler!(Y, dY, model, dt)
    for component in ClimaLand.land_components(model)
        component_model = getproperty(model, component)
        state = getproperty(Y, component)
        tendency = getproperty(dY, component)
        for variable in ClimaLand.prognostic_vars(component_model)
            state_field = getproperty(state, variable)
            tendency_field = getproperty(tendency, variable)
            @. state_field += dt * tendency_field
        end
    end
    return Y
end

function soil_inventory(state, geometry; include_truncation = false)
    total = zero(eltype(state.c_truncation))
    variables =
        include_truncation ? (HYBRID_POOL_VARIABLES..., :c_truncation) :
        HYBRID_POOL_VARIABLES
    for variable in variables
        values = reverse(vec(Array(parent(getproperty(state, variable)))))
        total += sum(values .* geometry.thickness)
    end
    return total
end

function column_rate(field, geometry)
    values = reverse(vec(Array(parent(field))))
    return sum(values .* geometry.thickness)
end

function seed_hybrid_state!(Y, ::Type{FT}, site_index) where {FT}
    set_coupled_initial_state!(Y, FT)
    scale = FT(1 + site_index / 10)
    Y.casa_plant.c_leaf .*= scale
    Y.casa_plant.c_wood .*= scale
    Y.casa_plant.c_fine_root .*= scale
    for (pool_index, variable) in enumerate(HYBRID_POOL_VARIABLES)
        field = getproperty(Y.clm5bgc_soil, variable)
        values = vec(parent(field))
        for layer in eachindex(values)
            values[layer] = FT(2e-3) * FT(pool_index) * FT(layer + site_index)
        end
    end
    Y.clm5bgc_soil.c_truncation .= zero(FT)
    return Y
end

function run_synthetic_hybrid_site(site, site_index)
    FT = Float64
    model = coupled_model(FT)
    integrated_Y, integrated_p, _ = ClimaLand.initialize(model)
    seed_hybrid_state!(integrated_Y, FT, site_index)
    ClimaLand.make_set_initial_cache(model)(
        integrated_p,
        integrated_Y,
        zero(FT),
    )

    standalone_Y, standalone_p, _ = ClimaLand.initialize(model.clm5bgc_soil)
    copy_component_state!(
        standalone_Y.clm5bgc_soil,
        integrated_Y.clm5bgc_soil,
        model.clm5bgc_soil,
    )
    ClimaLand.make_set_initial_cache(model.clm5bgc_soil)(
        standalone_p,
        standalone_Y,
        zero(FT),
    )

    initial_soil =
        soil_inventory(integrated_Y.clm5bgc_soil, model.clm5bgc_soil.geometry)
    integrated_tendency! = ClimaLand.make_exp_tendency(model)
    standalone_step! = CLM5BGC.make_legacy_step(model.clm5bgc_soil)
    dY = similar(integrated_Y)
    maximum_pool_error =
        Dict(variable => 0.0 for variable in HYBRID_POOL_VARIABLES)
    maximum_respiration_error = 0.0
    maximum_inventory_error = 0.0
    minimum_pool = Inf
    maximum_budget_residual = 0.0
    supplied = 0.0
    respired = 0.0

    for record in 1:HYBRID_RECORDS
        start_time = (record - 1) * HYBRID_INTERVAL
        integrated_tendency!(dY, integrated_Y, integrated_p, start_time)
        standalone_step!(
            standalone_Y,
            standalone_p,
            start_time + HYBRID_INTERVAL,
            HYBRID_INTERVAL,
        )
        advance_euler!(integrated_Y, dY, model, HYBRID_INTERVAL)

        for variable in HYBRID_POOL_VARIABLES
            integrated = vec(
                Array(parent(getproperty(integrated_Y.clm5bgc_soil, variable))),
            )
            standalone = vec(
                Array(parent(getproperty(standalone_Y.clm5bgc_soil, variable))),
            )
            error = maximum(abs.(integrated .- standalone))
            maximum_pool_error[variable] =
                max(maximum_pool_error[variable], error)
            minimum_pool = min(minimum_pool, minimum(integrated))
        end
        respiration_error = maximum(
            abs.(
                Array(
                    parent(integrated_p.clm5bgc_soil.heterotrophic_respiration),
                ) .- Array(
                    parent(standalone_p.clm5bgc_soil.heterotrophic_respiration),
                ),
            ),
        )
        maximum_respiration_error =
            max(maximum_respiration_error, respiration_error)
        integrated_inventory = soil_inventory(
            integrated_Y.clm5bgc_soil,
            model.clm5bgc_soil.geometry,
        )
        standalone_inventory = soil_inventory(
            standalone_Y.clm5bgc_soil,
            model.clm5bgc_soil.geometry,
        )
        maximum_inventory_error = max(
            maximum_inventory_error,
            abs(integrated_inventory - standalone_inventory),
        )
        maximum_budget_residual = max(
            maximum_budget_residual,
            abs(integrated_p.casa_plant_carbon_budget_residual[]),
            abs(integrated_p.clm5bgc_soil_carbon_budget_residual[]),
            abs(integrated_p.coupled_carbon_budget_residual[]),
        )
        supplied += HYBRID_INTERVAL * sum(integrated_p.clm5bgc_surface_input[])
        respired +=
            HYBRID_INTERVAL * column_rate(
                integrated_p.clm5bgc_soil.heterotrophic_respiration,
                model.clm5bgc_soil.geometry,
            )
    end

    final_soil =
        soil_inventory(integrated_Y.clm5bgc_soil, model.clm5bgc_soil.geometry)
    truncation = column_rate(
        integrated_Y.clm5bgc_soil.c_truncation,
        model.clm5bgc_soil.geometry,
    )
    soil_budget = initial_soil + supplied - respired - truncation - final_soil
    return (;
        site,
        model,
        initial_state = nothing,
        final_state = integrated_Y,
        maximum_pool_error,
        maximum_respiration_error,
        maximum_inventory_error,
        minimum_pool,
        maximum_budget_residual,
        soil_budget,
    )
end

function run_integrated_steps(
    model,
    initial,
    start_time,
    records;
    update_forcing! = _ -> nothing,
)
    Y, p, _ = ClimaLand.initialize(model)
    for component in ClimaLand.land_components(model)
        copy_component_state!(
            getproperty(Y, component),
            getproperty(initial, component),
            getproperty(model, component),
        )
    end
    update_forcing!(start_time)
    ClimaLand.make_set_initial_cache(model)(p, Y, start_time)
    tendency! = ClimaLand.make_exp_tendency(model)
    dY = similar(Y)
    for record in 1:records
        time = start_time + (record - 1) * HYBRID_INTERVAL
        update_forcing!(time)
        tendency!(dY, Y, p, time)
        advance_euler!(Y, dY, model, HYBRID_INTERVAL)
    end
    return Y
end

function checkpoint_file(directory)
    return only(
        filter(
            path -> endswith(path, ".hdf5"),
            readdir(directory; join = true),
        ),
    )
end

function canonical_variable(dataset, name, dimensions)
    variable = dataset[name]
    actual = String.(NCDatasets.dimnames(variable))
    Set(actual) == Set(dimensions) && length(actual) == length(dimensions) ||
        error("$name dimensions are $(Tuple(actual)); expected $dimensions")
    permutation =
        map(dimension -> only(findall(==(dimension), actual)), dimensions)
    values = Float64.(NCDatasets.nomissing(Array(variable)))
    return permutedims(values, permutation)
end

function find_casa_manifest(bundle)
    candidates = String[]
    input = joinpath(bundle, "input")
    isdir(input) || error("forced bundle has no input directory")
    for (directory, _, files) in walkdir(input)
        for file in files
            endswith(file, ".toml") &&
                push!(candidates, joinpath(directory, file))
        end
    end
    length(candidates) == 1 || error(
        "forced bundle must contain exactly one CASA TOML manifest under input/",
    )
    return only(candidates)
end

function sha256sum(path)
    return open(path) do io
        bytes2hex(SHA.sha256(io))
    end
end

function validate_real_bundle(bundle)
    manifest = joinpath(bundle, "casa_forced_output_manifest.json")
    isfile(manifest) || error("forced-output manifest is missing: $manifest")
    validator = normpath(
        joinpath(
            @__DIR__,
            "../clm5bgc_reference/casa_forced_case/reduce_output.py",
        ),
    )
    python = get(ENV, "CLIMALAND_CASA_CLM5BGC_PYTHON", "python3")
    run(`$python $validator validate $manifest`)
    return manifest
end

function load_real_site(bundle, site)
    output_path = joinpath(bundle, "clm5bgc_casa_forced_$(site).nc")
    isfile(output_path) ||
        error("forced-output site file is missing: $output_path")
    initial_path = joinpath(bundle, "clm5bgc_initial_$(site).nc")
    isfile(initial_path) ||
        error("initial-state site file is missing: $initial_path")
    casa_manifest_path = find_casa_manifest(bundle)
    casa_manifest = TOML.parsefile(casa_manifest_path)
    tape_record = only(
        filter(record -> record["id"] == String(site), casa_manifest["site"]),
    )
    tape_path =
        normpath(joinpath(dirname(casa_manifest_path), tape_record["tape"]))
    sha256sum(tape_path) == lowercase(tape_record["sha256"]) ||
        error("CASA tape checksum mismatch for $site")

    tape = NCDatasets.NCDataset(tape_path)
    output = NCDatasets.NCDataset(output_path)
    initial = NCDatasets.NCDataset(initial_path)
    try
        thickness = canonical_variable(tape, "layer_thickness", ("layer",))
        transported = canonical_variable(
            tape,
            "transported_carbon_input",
            ("layer", "pool", "time"),
        )
        active_layer =
            Bool.(canonical_variable(tape, "active_layer", ("layer",)))
        initial_pools =
            reverse(
                canonical_variable(initial, "carbon_pool", ("pool", "layer"));
                dims = 2,
            ) ./ 1000
        pools =
            zeros(Float64, CLM5BGC.N_POOLS, length(thickness), HYBRID_RECORDS)
        for (pool, name) in enumerate(HYBRID_CLM_POOL_NAMES)
            values = canonical_variable(
                output,
                name * "C_vr",
                ("time", "levsoi", "column"),
            )
            pools[pool, :, :] .=
                permutedims(reverse(values[:, :, 1]; dims = 2)) ./ 1000
        end
        respiration =
            canonical_variable(output, "HR_vr", ("time", "levsoi", "column"))
        respiration =
            permutedims(reverse(respiration[:, :, 1]; dims = 2)) ./ 1000
        soil_temperature =
            canonical_variable(output, "TSOI", ("time", "levgrnd", "column"))
        soil_temperature = permutedims(
            reverse(soil_temperature[:, 1:length(thickness), 1]; dims = 2),
        )
        soil_matric_potential =
            canonical_variable(output, "SOILPSI", ("time", "levgrnd", "column"))
        soil_matric_potential = permutedims(
            reverse(soil_matric_potential[:, 1:length(thickness), 1]; dims = 2),
        )
        anoxia =
            canonical_variable(output, "O_SCALAR", ("time", "levsoi", "column"))
        anoxia = permutedims(reverse(anoxia[:, :, 1]; dims = 2))
        immobilization_fraction =
            canonical_variable(output, "FPI_vr", ("time", "levdcmp", "column"))
        immobilization_fraction = permutedims(
            reverse(
                immobilization_fraction[:, 1:length(thickness), 1];
                dims = 2,
            ),
        )
        sand_fraction = canonical_variable(
            output,
            "PCT_SAND_vr",
            ("time", "levsoi", "column"),
        )
        sand_fraction = permutedims(reverse(sand_fraction[:, :, 1]; dims = 2))
        clay_fraction = canonical_variable(
            output,
            "PCT_CLAY_vr",
            ("time", "levsoi", "column"),
        )
        clay_fraction = permutedims(reverse(clay_fraction[:, :, 1]; dims = 2))
        diffusivity = canonical_variable(
            output,
            "SOM_DIFFUS_COEF",
            ("time", "levdcmp", "column"),
        )
        diffusivity = permutedims(diffusivity[:, 1:(length(thickness) + 1), 1])
        return (;
            site,
            output_path,
            tape_path,
            initial_path,
            casa_manifest_path,
            casa_site_record = tape_record,
            thickness,
            active_layer,
            initial_pools,
            transported,
            pools,
            respiration,
            soil_temperature,
            soil_matric_potential,
            anoxia,
            immobilization_fraction,
            sand_fraction,
            clay_fraction,
            diffusivity,
        )
    finally
        close(tape)
        close(output)
        close(initial)
    end
end

function real_output_metrics(reference)
    thickness = reference.thickness
    pool_tolerance =
        sum(
            HYBRID_POOL_TOLERANCES[variable] for
            variable in HYBRID_POOL_VARIABLES
        ) * sum(thickness)
    inventory = zeros(Float64, HYBRID_RECORDS)
    minimum_pool = minimum(reference.pools)
    for record in 1:HYBRID_RECORDS
        inventory[record] = sum(
            sum(reverse(reference.pools[pool, :, record]) .* thickness) for
            pool in 1:(CLM5BGC.N_POOLS)
        )
    end
    maximum_budget_residual = 0.0
    for record in 2:HYBRID_RECORDS
        supplied = sum(reference.transported[:, :, record] .* thickness)
        respired = sum(reverse(reference.respiration[:, record]) .* thickness)
        residual =
            inventory[record] - inventory[record - 1] -
            HYBRID_INTERVAL * (supplied - respired)
        maximum_budget_residual = max(maximum_budget_residual, abs(residual))
    end
    return (; inventory, minimum_pool, maximum_budget_residual, pool_tolerance)
end

function pool_vector_field_matrix(field)
    return permutedims(reshape(Array(parent(field)), :, CLM5BGC.N_POOLS))
end

function assert_driver_matches(field, expected)
    actual = vec(Array(parent(field)))
    @test actual ≈ expected rtol = 32eps(Float64) atol = 32eps(Float64)
    return nothing
end

function run_real_integrated_site(
    setup,
    reference;
    record_count = HYBRID_RECORDS,
)
    1 <= record_count <= HYBRID_RECORDS ||
        throw(ArgumentError("real replay record count is out of range"))
    model = setup.model
    model isa ClimaLand.CASAPlantCLM5BGCSoilModel || error(
        "hybrid_site_setup must return a public CASAPlantCLM5BGCSoilModel",
    )
    PlantCASA.transition_interval(model.casa_plant.temporal_mode) ==
    HYBRID_INTERVAL ||
        error("real hybrid provider must use FixedInterval(1800)")
    model.clm5bgc_soil.geometry.thickness == reference.thickness ||
        error("real hybrid model must use the bundled CLM layer geometry")

    integrated_Y, integrated_p, _ = ClimaLand.initialize(model)
    setup.initialize_state!(integrated_Y)
    initial = copy(integrated_Y)
    setup.update_forcing!(0.0)
    ClimaLand.make_set_initial_cache(model)(integrated_p, integrated_Y, 0.0)

    standalone_Y, standalone_p, _ = ClimaLand.initialize(model.clm5bgc_soil)
    copy_component_state!(
        standalone_Y.clm5bgc_soil,
        integrated_Y.clm5bgc_soil,
        model.clm5bgc_soil,
    )
    ClimaLand.make_set_initial_cache(model.clm5bgc_soil)(
        standalone_p,
        standalone_Y,
        0.0,
    )

    integrated_tendency! = ClimaLand.make_exp_tendency(model)
    standalone_step! = CLM5BGC.make_legacy_step(model.clm5bgc_soil)
    dY = similar(integrated_Y)
    maximum_pool_error =
        Dict(variable => 0.0 for variable in HYBRID_POOL_VARIABLES)
    maximum_standalone_error =
        Dict(variable => 0.0 for variable in HYBRID_POOL_VARIABLES)
    maximum_respiration_error = 0.0
    maximum_inventory_error = 0.0
    minimum_pool = Inf
    maximum_budget_residual = 0.0

    for record in 1:record_count
        start_time = (record - 1) * HYBRID_INTERVAL
        setup.update_forcing!(start_time)
        integrated_tendency!(dY, integrated_Y, integrated_p, start_time)

        actual_input = pool_vector_field_matrix(
            integrated_p.clm5bgc_soil.transported_carbon_input,
        )
        expected_input =
            permutedims(reverse(reference.transported[:, :, record]; dims = 1))
        @test actual_input ≈ expected_input rtol = 32eps(Float64) atol = 0
        @test all(
            iszero,
            Array(parent(integrated_p.clm5bgc_soil.direct_carbon_input)),
        )
        assert_driver_matches(
            integrated_p.clm5bgc_soil.soil_temperature,
            reference.soil_temperature[:, record],
        )
        assert_driver_matches(
            integrated_p.clm5bgc_soil.soil_matric_potential,
            reference.soil_matric_potential[:, record],
        )
        assert_driver_matches(
            integrated_p.clm5bgc_soil.anoxia_modifier,
            reference.anoxia[:, record],
        )
        assert_driver_matches(
            integrated_p.clm5bgc_soil.immobilization_fraction,
            reference.immobilization_fraction[:, record],
        )
        assert_driver_matches(
            integrated_p.clm5bgc_soil.sand_fraction,
            reference.sand_fraction[:, record],
        )

        standalone_step!(
            standalone_Y,
            standalone_p,
            start_time + HYBRID_INTERVAL,
            HYBRID_INTERVAL,
        )
        advance_euler!(integrated_Y, dY, model, HYBRID_INTERVAL)

        for (pool, variable) in enumerate(HYBRID_POOL_VARIABLES)
            integrated = vec(
                Array(parent(getproperty(integrated_Y.clm5bgc_soil, variable))),
            )
            standalone = vec(
                Array(parent(getproperty(standalone_Y.clm5bgc_soil, variable))),
            )
            expected = reference.pools[pool, :, record]
            maximum_pool_error[variable] = max(
                maximum_pool_error[variable],
                maximum(abs.(integrated .- expected)),
            )
            maximum_standalone_error[variable] = max(
                maximum_standalone_error[variable],
                maximum(abs.(integrated .- standalone)),
            )
            minimum_pool = min(minimum_pool, minimum(integrated))
        end
        actual_respiration = vec(
            Array(parent(integrated_p.clm5bgc_soil.heterotrophic_respiration)),
        )
        maximum_respiration_error = max(
            maximum_respiration_error,
            maximum(
                abs.(actual_respiration .- reference.respiration[:, record]),
            ),
        )
        actual_inventory = soil_inventory(
            integrated_Y.clm5bgc_soil,
            model.clm5bgc_soil.geometry,
        )
        expected_inventory = sum(
            sum(
                reverse(reference.pools[pool, :, record]) .*
                reference.thickness,
            ) for pool in 1:(CLM5BGC.N_POOLS)
        )
        maximum_inventory_error = max(
            maximum_inventory_error,
            abs(actual_inventory - expected_inventory),
        )
        maximum_budget_residual = max(
            maximum_budget_residual,
            abs(integrated_p.casa_plant_carbon_budget_residual[]),
            abs(integrated_p.clm5bgc_soil_carbon_budget_residual[]),
            abs(integrated_p.coupled_carbon_budget_residual[]),
        )
    end
    return (;
        model,
        initial,
        final = integrated_Y,
        maximum_pool_error,
        maximum_standalone_error,
        maximum_respiration_error,
        maximum_inventory_error,
        minimum_pool,
        maximum_budget_residual,
    )
end

function load_hybrid_provider(path)
    provider = Module(gensym(:CASACLM5BGCHybridProvider))
    loaded = Base.include(provider, path)
    loaded isa Function && return loaded
    isdefined(provider, :hybrid_site_setup) ||
        error("hybrid provider must define hybrid_site_setup(site, reference)")
    return getfield(provider, :hybrid_site_setup)
end

function close_hybrid_setup!(setup)
    hasproperty(setup, :close!) && setup.close!()
    return nothing
end

function hybrid_site_report(result)
    site = String(result.site)
    violations = String[]
    for variable in HYBRID_POOL_VARIABLES
        tolerance = HYBRID_POOL_TOLERANCES[variable]
        result.maximum_pool_error[variable] <= tolerance || push!(
            violations,
            "$site pool $variable absolute error exceeds tolerance",
        )
        result.maximum_standalone_error[variable] <= tolerance || push!(
            violations,
            "$site standalone $variable coupling error exceeds tolerance",
        )
    end
    result.maximum_respiration_error <= HYBRID_RESPIRATION_TOLERANCE ||
        push!(violations, "$site respiration absolute error exceeds tolerance")
    result.maximum_inventory_error <= result.inventory_absolute_tolerance ||
        push!(violations, "$site inventory absolute error exceeds tolerance")
    result.minimum_pool >= -HYBRID_NONNEGATIVITY_TOLERANCE || push!(
        violations,
        "$site minimum pool violates the nonnegativity envelope",
    )
    result.maximum_budget_residual <= HYBRID_BUDGET_TOLERANCE ||
        push!(violations, "$site budget residual exceeds tolerance")
    result.checkpoint_restart_exact === true ||
        push!(violations, "$site checkpoint restart is not exact")
    return Dict(
        "accepted" => isempty(violations),
        "violations" => violations,
        "site" => site,
        "maximum_pool_absolute_error_kgC_m3" => Dict(
            String(variable) => result.maximum_pool_error[variable] for
            variable in HYBRID_POOL_VARIABLES
        ),
        "maximum_standalone_coupling_error_kgC_m3" => Dict(
            String(variable) => result.maximum_standalone_error[variable]
            for variable in HYBRID_POOL_VARIABLES
        ),
        "maximum_respiration_absolute_error_kgC_m3_s" =>
            result.maximum_respiration_error,
        "maximum_inventory_absolute_error_kgC_m2" =>
            result.maximum_inventory_error,
        "inventory_absolute_tolerance_kgC_m2" =>
            result.inventory_absolute_tolerance,
        "minimum_pool_kgC_m3" => result.minimum_pool,
        "maximum_budget_residual_kgC_m2_s" => result.maximum_budget_residual,
        "checkpoint_restart_exact" => result.checkpoint_restart_exact,
    )
end

function write_hybrid_report(output_directory, bundle, results)
    mkpath(output_directory)
    manifest_path = joinpath(bundle, "casa_forced_output_manifest.json")
    site_records = map(hybrid_site_report, results)
    report = Dict(
        "accepted" => all(record -> record["accepted"], site_records),
        "violations" => reduce(vcat, getindex.(site_records, "violations")),
        "schema" => HYBRID_REPORT_SCHEMA,
        "issue" => 87,
        "validation_claim" => HYBRID_CLAIM,
        "source_forced_output_manifest" => basename(manifest_path),
        "source_forced_output_manifest_sha256" => sha256sum(manifest_path),
        "interval_seconds" => HYBRID_INTERVAL,
        "record_count" => HYBRID_RECORDS,
        "site_order" => collect(String.(HYBRID_SITES)),
        "tolerance_source" => "test/standalone/Soil/Biogeochemistry/clm5bgc_parity.jl replicating-mode envelopes",
        "pool_absolute_tolerance_kgC_m3" => Dict(
            String(variable) => tolerance for
            (variable, tolerance) in HYBRID_POOL_TOLERANCES
        ),
        "respiration_absolute_tolerance_kgC_m3_s" =>
            HYBRID_RESPIRATION_TOLERANCE,
        "minimum_pool_lower_bound_kgC_m3" =>
            -HYBRID_NONNEGATIVITY_TOLERANCE,
        "budget_absolute_tolerance_kgC_m2_s" => HYBRID_BUDGET_TOLERANCE,
        "checkpoint_representation" => "ClimaLand HDF5 prognostic FieldVector at record 48; exact state equality after restart",
        "site" => site_records,
    )
    path = joinpath(output_directory, HYBRID_REPORT_NAME)
    open(path, "w") do io
        TOML.print(io, report; sorted = true)
    end
    return path
end

@testset "hybrid report schema" begin
    @test hybrid_output_directory(Dict("USER" => "test-user")) ==
          "/work/test-user/climaland-casa-clm5bgc/issue87_two_day_hybrid"
    @test hybrid_output_directory(
        Dict(
            "USER" => "test-user",
            HYBRID_OUTPUT_ENV => "/external/hybrid-report",
        ),
    ) == "/external/hybrid-report"
    @test_throws ErrorException hybrid_output_directory(Dict{String, String}())

    zero_errors = Dict(variable => 0.0 for variable in HYBRID_POOL_VARIABLES)
    results = [
        (;
            site,
            maximum_pool_error = copy(zero_errors),
            maximum_standalone_error = copy(zero_errors),
            maximum_respiration_error = 0.0,
            maximum_inventory_error = 0.0,
            inventory_absolute_tolerance = 1.0,
            minimum_pool = 0.0,
            maximum_budget_residual = 0.0,
            checkpoint_restart_exact = true,
        ) for site in HYBRID_SITES
    ]
    mktempdir() do directory
        bundle = joinpath(directory, "bundle")
        mkpath(bundle)
        open(joinpath(bundle, "casa_forced_output_manifest.json"), "w") do io
            write(io, "{}\n")
        end
        report_path = write_hybrid_report(directory, bundle, results)
        report = TOML.parsefile(report_path)
        @test basename(report_path) == HYBRID_REPORT_NAME
        @test report["schema"] == HYBRID_REPORT_SCHEMA
        @test report["validation_claim"] == HYBRID_CLAIM
        @test report["record_count"] == HYBRID_RECORDS
        @test report["accepted"]
        @test isempty(report["violations"])
        @test getindex.(report["site"], "site") ==
              collect(String.(HYBRID_SITES))
        @test all(getindex.(report["site"], "accepted"))
        @test all(isempty, getindex.(report["site"], "violations"))
        @test all(getindex.(report["site"], "checkpoint_restart_exact"))
        @test occursin("clm5bgc_parity.jl", report["tolerance_source"])

        failed_pool_errors = copy(zero_errors)
        failed_pool_errors[:c_litter_metabolic] = 1.0
        failed_standalone_errors = copy(zero_errors)
        failed_standalone_errors[:c_litter_metabolic] = 1.0
        failed_results = copy(results)
        failed_results[1] = merge(
            results[1],
            (;
                maximum_pool_error = failed_pool_errors,
                maximum_standalone_error = failed_standalone_errors,
                maximum_respiration_error = 1.0,
                maximum_inventory_error = 2.0,
                minimum_pool = -1.0,
                maximum_budget_residual = 1.0,
                checkpoint_restart_exact = false,
            ),
        )
        failed_report = TOML.parsefile(
            write_hybrid_report(directory, bundle, failed_results),
        )
        @test !failed_report["accepted"]
        @test !failed_report["site"][1]["accepted"]
        @test failed_report["violations"] ==
              failed_report["site"][1]["violations"]
        for fragment in (
            "pool c_litter_metabolic",
            "standalone c_litter_metabolic",
            "respiration",
            "inventory",
            "minimum pool",
            "budget",
            "checkpoint restart",
        )
            @test any(
                violation -> occursin(fragment, violation),
                failed_report["violations"],
            )
        end
    end
    validator = normpath(
        joinpath(
            @__DIR__,
            "../clm5bgc_reference/casa_forced_case/reduce_output.py",
        ),
    )
    @test isfile(validator)
end

@testset "checked-in real hybrid provider seam" begin
    @test isfile(DEFAULT_HYBRID_PROVIDER)
    @test load_hybrid_provider(DEFAULT_HYBRID_PROVIDER) isa Function
    @test occursin(
        "Base.invokelatest(plant_setup.update_daily_forcing!, day)",
        read(DEFAULT_HYBRID_PROVIDER, String),
    )
    @test occursin(
        "Base.invokelatest(tape_provider.build_site, assets.site)",
        read(DEFAULT_HYBRID_PROVIDER, String),
    )
    @test occursin(
        "Domains.obtain_surface_domain(domain)",
        read(DEFAULT_HYBRID_PROVIDER, String),
    )
    closed = Ref(false)
    close_hybrid_setup!((close! = () -> (closed[] = true),))
    @test closed[]

    production_path = normpath(
        joinpath(
            @__DIR__,
            "../clm5bgc_reference/casa_forced_case/production_site_provider.jl",
        ),
    )
    @test occursin(
        "Base.invokelatest(plant_setup.update_daily_forcing!, day)",
        read(production_path, String),
    )
    @test occursin(
        "Base.invokelatest(tape_provider.build_site, assets.site)",
        read(production_path, String),
    )
    @test occursin(
        "Domains.obtain_surface_domain(domain)",
        read(production_path, String),
    )
    container = Module(gensym(:CASACLM5BGCProductionProviderTest))
    Base.include(container, production_path)
    @test isdefined(container, :ten_day_hybrid_site_setup)
    @test isdefined(container, :annual_hybrid_site_setup)
    production = getfield(container, :CASACLM5BGCProductionSiteProvider)
    @test production.record_day(1, 480) == 1
    @test production.record_day(48, 480) == 1
    @test production.record_day(49, 480) == 2
    @test production.BaseProvider.record_index(0.0, 96) == 1
    @test production.BaseProvider.record_index(1800.0, 96) == 1
    @test production.BaseProvider.record_index(2 * 1800.0, 96) == 2
    @test production.BaseProvider.record_index(96 * 1800.0, 96) == 96
    pool_storage = reshape(collect(1.0:140.0), 1, 140)
    @test pool_vector_field_matrix(pool_storage) ==
          permutedims(reshape(collect(1.0:140.0), 20, CLM5BGC.N_POOLS))
    geometry = (node_depth = collect(range(0.01, 0.21; length = 21)),)
    diffusivity = reshape(collect(1.0:(21 * 2)), 21, 2)
    driver = production.node_driver(diffusivity, geometry)
    @test driver(-geometry.node_depth[1], 0.0) == diffusivity[1, 1]
    @test driver(-geometry.node_depth[21], 1800.0) == diffusivity[21, 1]
    @test_throws ArgumentError production.node_driver(
        diffusivity[1:20, :],
        geometry,
    )
    @test_throws ArgumentError production.record_day(481, 480)

    mktempdir() do directory
        roles = production.BaseProvider.REQUIRED_ASSET_ROLES
        forcing = map(roles) do role
            path = joinpath(directory, role * ".dat")
            write(path, role)
            Dict(
                "role" => role,
                "path" => basename(path),
                "sha256" => production.BaseProvider.sha256sum(path),
            )
        end
        coverage = joinpath(directory, "coverage.csv")
        checkpoint = joinpath(directory, "checkpoint.hdf5")
        provider = joinpath(directory, "provider.jl")
        write(coverage, "coverage")
        write(checkpoint, "checkpoint")
        write(provider, "provider")
        reference = (;
            site = :temperate_freezethaw,
            casa_manifest_path = joinpath(directory, "manifest.toml"),
            casa_site_record = Dict(
                "id" => "temperate_freezethaw",
                "cell_id" => 10630,
                "pft" => 12,
                "grid_i" => 111,
                "grid_j" => 70,
                "forcing_assets" => forcing,
                "coverage_grid" => basename(coverage),
                "coverage_grid_sha256" =>
                    production.BaseProvider.sha256sum(coverage),
                "provider" => basename(provider),
                "provider_sha256" =>
                    production.BaseProvider.sha256sum(provider),
                "provenance" => Dict(
                    "initial_checkpoint" => Dict(
                        "source" => basename(checkpoint),
                        "sha256" =>
                            production.BaseProvider.sha256sum(checkpoint),
                    ),
                ),
            ),
        )
        assets = production.BaseProvider.checked_site_assets(reference)
        @test assets.site.coverage_grid.sha256 ==
              production.BaseProvider.sha256sum(coverage)
        @test assets.site.checkpoint.sha256 ==
              production.BaseProvider.sha256sum(checkpoint)
    end
end

@testset "bounded synthetic four-site hybrid coupling equivalence" begin
    @test HYBRID_CLAIM ==
          "hybrid-model validation of the CASA litter boundary and downstream CLM5BGC component; not coupled-equilibrium validation"
    results = map(enumerate(HYBRID_SITES)) do (site_index, site)
        run_synthetic_hybrid_site(site, site_index)
    end
    @test length(results) == 4
    for result in results
        @test result.site in HYBRID_SITES
        for variable in HYBRID_POOL_VARIABLES
            @test result.maximum_pool_error[variable] <=
                  HYBRID_POOL_TOLERANCES[variable]
        end
        @test result.maximum_respiration_error <= HYBRID_RESPIRATION_TOLERANCE
        @test result.maximum_inventory_error <=
              sum(values(HYBRID_POOL_TOLERANCES)) *
              sum(result.model.clm5bgc_soil.geometry.thickness)
        @test result.minimum_pool >= -HYBRID_NONNEGATIVITY_TOLERANCE
        @test result.maximum_budget_residual <= HYBRID_BUDGET_TOLERANCE
        @test abs(result.soil_budget) <= 1e-12
    end
end

@testset "synthetic integrated checkpoint restart" begin
    FT = Float64
    for (site_index, site) in enumerate(HYBRID_SITES)
        model = coupled_model(FT)
        initial, _, _ = ClimaLand.initialize(model)
        seed_hybrid_state!(initial, FT, site_index)
        uninterrupted =
            run_integrated_steps(model, initial, zero(FT), HYBRID_RECORDS)
        first_half = run_integrated_steps(model, initial, zero(FT), 48)
        mktempdir() do directory
            ClimaLand.save_checkpoint(
                first_half,
                FT(48 * HYBRID_INTERVAL),
                directory;
                model,
            )
            restored, restored_time =
                ClimaLand.read_checkpoint(checkpoint_file(directory); model)
            restarted = run_integrated_steps(model, restored, restored_time, 48)
            for component in ClimaLand.land_components(model)
                component_model = getproperty(model, component)
                for variable in ClimaLand.prognostic_vars(component_model)
                    @test Array(
                        parent(
                            getproperty(
                                getproperty(restarted, component),
                                variable,
                            ),
                        ),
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
        @test site in HYBRID_SITES
    end
end

@testset "conditional real two-day hybrid bundle" begin
    bundle = get(ENV, HYBRID_BUNDLE_ENV, "")
    if isempty(bundle)
        @info "real CASA-forced bundle not configured; synthetic public-seam tests ran" environment =
            HYBRID_BUNDLE_ENV
        @test true
    else
        @test isfile(validate_real_bundle(bundle))
        for site in HYBRID_SITES
            reference = load_real_site(bundle, site)
            metrics = real_output_metrics(reference)
            @test length(metrics.inventory) == HYBRID_RECORDS
            @test all(isfinite, metrics.inventory)
            @test all(isfinite, reference.pools)
            @test all(isfinite, reference.transported)
            @test metrics.minimum_pool >=
                  -maximum(values(HYBRID_POOL_TOLERANCES))
            @test metrics.maximum_budget_residual <= metrics.pool_tolerance
            @test all(isfinite, reference.respiration)
        end

        provider = get(ENV, HYBRID_PROVIDER_ENV, DEFAULT_HYBRID_PROVIDER)
        isempty(provider) && (provider = DEFAULT_HYBRID_PROVIDER)
        if isempty(provider)
            @info "real bundle validated through its recorded CASA boundary; a validated CASA checkpoint/driver provider is required for the public integrated rerun" environment =
                HYBRID_PROVIDER_ENV
            @test true
        else
            @test isfile(provider)
            hybrid_site_setup = load_hybrid_provider(provider)
            real_results = Any[]
            for site in HYBRID_SITES
                reference = load_real_site(bundle, site)
                setup = hybrid_site_setup(site, reference)
                try
                    for property in
                        (:model, :initialize_state!, :update_forcing!)
                        hasproperty(setup, property) || error(
                            "hybrid_site_setup result must define `$property`",
                        )
                    end
                    result = run_real_integrated_site(setup, reference)
                    for variable in HYBRID_POOL_VARIABLES
                        @test result.maximum_pool_error[variable] <=
                              HYBRID_POOL_TOLERANCES[variable]
                        @test result.maximum_standalone_error[variable] <=
                              HYBRID_POOL_TOLERANCES[variable]
                    end
                    @test result.maximum_respiration_error <=
                          HYBRID_RESPIRATION_TOLERANCE
                    inventory_absolute_tolerance =
                        sum(values(HYBRID_POOL_TOLERANCES)) *
                        sum(reference.thickness)
                    @test result.maximum_inventory_error <=
                          inventory_absolute_tolerance
                    @test result.minimum_pool >= -HYBRID_NONNEGATIVITY_TOLERANCE
                    @test result.maximum_budget_residual <=
                          HYBRID_BUDGET_TOLERANCE

                    uninterrupted = result.final
                    first_half = run_integrated_steps(
                        result.model,
                        result.initial,
                        0.0,
                        48;
                        update_forcing! = setup.update_forcing!,
                    )
                    checkpoint_restart_exact = mktempdir() do directory
                        ClimaLand.save_checkpoint(
                            first_half,
                            48 * HYBRID_INTERVAL,
                            directory;
                            model = result.model,
                        )
                        restored, restored_time = ClimaLand.read_checkpoint(
                            checkpoint_file(directory);
                            model = result.model,
                        )
                        restarted = run_integrated_steps(
                            result.model,
                            restored,
                            restored_time,
                            48;
                            update_forcing! = setup.update_forcing!,
                        )
                        exact = true
                        for component in ClimaLand.land_components(result.model)
                            component_model =
                                getproperty(result.model, component)
                            for variable in
                                ClimaLand.prognostic_vars(component_model)
                                variable_exact =
                                    Array(
                                        parent(
                                            getproperty(
                                                getproperty(
                                                    restarted,
                                                    component,
                                                ),
                                                variable,
                                            ),
                                        ),
                                    ) == Array(
                                        parent(
                                            getproperty(
                                                getproperty(
                                                    uninterrupted,
                                                    component,
                                                ),
                                                variable,
                                            ),
                                        ),
                                    )
                                @test variable_exact
                                exact &= variable_exact
                            end
                        end
                        exact
                    end
                    push!(
                        real_results,
                        (;
                            site,
                            maximum_pool_error = result.maximum_pool_error,
                            maximum_standalone_error = result.maximum_standalone_error,
                            maximum_respiration_error = result.maximum_respiration_error,
                            maximum_inventory_error = result.maximum_inventory_error,
                            inventory_absolute_tolerance,
                            minimum_pool = result.minimum_pool,
                            maximum_budget_residual = result.maximum_budget_residual,
                            checkpoint_restart_exact,
                        ),
                    )
                finally
                    close_hybrid_setup!(setup)
                end
            end
            output_directory = hybrid_output_directory()
            report_path =
                write_hybrid_report(output_directory, bundle, real_results)
            @test isfile(report_path)
            @info "wrote CASA-CLM5BGC two-day hybrid report" report_path
        end
    end
end
