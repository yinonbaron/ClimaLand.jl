module CASACLM5BGCTenDayRunner

import JSON
import NCDatasets
import SHA
import TOML

using ClimaLand

const SITES = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)
const POOLS = (
    :c_litter_metabolic,
    :c_litter_cellulose,
    :c_litter_lignin,
    :c_cwd,
    :c_soil_active,
    :c_soil_slow,
    :c_soil_passive,
)
const CLM_POOLS = ("LITR1", "LITR2", "LITR3", "CWD", "SOIL1", "SOIL2", "SOIL3")
const DRIVER_FIELDS = (
    "TSOI",
    "SOILPSI",
    "O_SCALAR",
    "FPI_vr",
    "PCT_SAND_vr",
    "PCT_CLAY_vr",
    "SOM_DIFFUS_COEF",
    "HR_vr",
)
const POOL_TOLERANCES = Dict(
    "c_litter_metabolic" => 1e-11,
    "c_litter_cellulose" => 5e-11,
    "c_litter_lignin" => 2e-11,
    "c_cwd" => 5e-11,
    "c_soil_active" => 3e-11,
    "c_soil_slow" => 3e-11,
    "c_soil_passive" => 5e-13,
)
const INTERVAL = 1800.0
const DAYS = 10
const RECORDS_PER_DAY = 48
const RECORDS = DAYS * RECORDS_PER_DAY
const CHECKPOINT_RECORD = RECORDS ÷ 2
const DRIVER_SCHEMA = "climaland-casa-clm5bgc-ten-day-driver-v1"
const RESULT_SCHEMA = "climaland-casa-clm5bgc-ten-day-result-v1"
const SITE_RESULT_SCHEMA = "climaland-casa-clm5bgc-ten-day-site-result-v1"
const TWO_DAY_SCHEMA = "climaland-casa-clm5bgc-hybrid-parity-v1"
const RESULT_MANIFEST = "ten_day_result_manifest.json"
const DRIVER_MANIFEST = "ten_day_driver_manifest.json"
const TWO_DAY_REPORT = "casa_clm5bgc_two_day_hybrid_report.toml"
const TOLERANCE_SOURCE = "test/standalone/Soil/Biogeochemistry/clm5bgc_parity.jl replicating-mode envelopes"

export main, parse_cli, run_ten_day_bundle, sha256sum

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

load_json(path) = JSON.parsefile(path)

function write_json(path, value)
    mkpath(dirname(abspath(path)))
    temporary = path * ".tmp"
    open(temporary, "w") do io
        JSON.print(io, value, 2)
        println(io)
    end
    mv(temporary, path; force = true)
    return path
end

function parse_cli(arguments)
    values = Dict{String, String}()
    index = 1
    while index <= length(arguments)
        argument = arguments[index]
        argument in
        ("--gate-root", "--provider", "--two-day-report", "--python") ||
            error("unknown argument: $argument")
        index == length(arguments) && error("$argument requires a value")
        values[argument] = arguments[index + 1]
        index += 2
    end
    for required in ("--gate-root", "--provider", "--two-day-report")
        haskey(values, required) ||
            error("required argument is absent: $required")
    end
    return (;
        gate_root = abspath(values["--gate-root"]),
        provider = abspath(values["--provider"]),
        two_day_report = abspath(values["--two-day-report"]),
        python = get(
            values,
            "--python",
            get(ENV, "CLIMALAND_CASA_CLM5BGC_PYTHON", "python3"),
        ),
    )
end

function require_sha(value, label)
    digest = lowercase(String(value))
    occursin(r"^[0-9a-f]{64}$", digest) || error("invalid $label SHA-256")
    return digest
end

function checked_inputs(gate_root, provider, two_day_report)
    manifest_path = joinpath(gate_root, DRIVER_MANIFEST)
    isfile(manifest_path) || error("ten-day driver manifest is missing")
    manifest = load_json(manifest_path)
    manifest["schema"] == DRIVER_SCHEMA ||
        error("unexpected ten-day driver schema")
    manifest["interval_seconds"] == Int(INTERVAL) ||
        error("ten-day interval changed")
    manifest["record_count"] == RECORDS || error("ten-day record count changed")
    Tuple(String.(manifest["site_order"])) == SITES ||
        error("ten-day site order changed")
    require_sha(manifest["restart_sha256"], "accepted restart")
    isfile(provider) || error("ten-day provider is missing: $provider")
    isfile(two_day_report) ||
        error("two-day report is missing: $two_day_report")
    report = TOML.parsefile(two_day_report)
    report["schema"] == TWO_DAY_SCHEMA ||
        error("unexpected two-day report schema")
    get(report, "accepted", false) === true ||
        error("two-day report was not accepted")
    isempty(get(report, "violations", ["acceptance violations absent"])) ||
        error("two-day report contains acceptance violations")
    sites = get(report, "site", Any[])
    getindex.(sites, "site") == collect(SITES) ||
        error("two-day report sites are absent or not in canonical order")
    for site in sites
        get(site, "accepted", false) === true ||
            error("two-day report site $(site["site"]) was not accepted")
        isempty(get(site, "violations", ["acceptance violations absent"])) ||
            error(
                "two-day report site $(site["site"]) contains acceptance violations",
            )
    end
    report["record_count"] == 96 || error("two-day report record count changed")
    report["tolerance_source"] == TOLERANCE_SOURCE ||
        error("two-day tolerance source changed")
    return manifest_path, manifest
end

function canonical_variable(dataset, name, dimensions)
    variable = dataset[name]
    actual = String.(NCDatasets.dimnames(variable))
    Set(actual) == Set(dimensions) && length(actual) == length(dimensions) ||
        error("$name dimensions are $(Tuple(actual)); expected $dimensions")
    permutation =
        map(dimension -> only(findall(==(dimension), actual)), dimensions)
    return permutedims(
        Float64.(NCDatasets.nomissing(Array(variable))),
        permutation,
    )
end

function load_site_fixture(gate_root, manifest, site)
    entries = filter(record -> record["site"] == site, manifest["files"])
    length(entries) == DAYS ||
        error("$site driver does not contain ten daily files")
    pools = zeros(Float64, length(POOLS), 20, RECORDS)
    respiration = zeros(Float64, 20, RECORDS)
    transported = zeros(Float64, 20, length(POOLS), RECORDS)
    soil_temperature = zeros(Float64, 20, RECORDS)
    soil_matric_potential = zeros(Float64, 20, RECORDS)
    anoxia = zeros(Float64, 20, RECORDS)
    immobilization_fraction = zeros(Float64, 20, RECORDS)
    sand_fraction = zeros(Float64, 20, RECORDS)
    diffusivity = zeros(Float64, 21, RECORDS)
    for (day, entry) in enumerate(entries)
        entry["day"] == day || error("$site driver days are not contiguous")
        path = normpath(joinpath(gate_root, entry["path"]))
        sha256sum(path) == require_sha(entry["sha256"], "$site day $day") ||
            error("$site day $day driver checksum mismatch")
        destination = ((day - 1) * RECORDS_PER_DAY + 1):(day * RECORDS_PER_DAY)
        NCDatasets.NCDataset(path) do dataset
            for (pool, name) in enumerate(CLM_POOLS)
                state = canonical_variable(
                    dataset,
                    name * "C_vr",
                    ("time", "levsoi", "column"),
                )
                pools[pool, :, destination] .=
                    permutedims(reverse(state[:, :, 1]; dims = 2)) ./ 1000
                input = canonical_variable(
                    dataset,
                    name * "C_EXT_TRANSP_vr",
                    ("time", "levsoi", "column"),
                )
                transported[:, pool, destination] .=
                    permutedims(reverse(input[:, :, 1]; dims = 2)) ./ 1000
                direct = canonical_variable(
                    dataset,
                    name * "C_EXT_DIRECT_vr",
                    ("time", "levsoi", "column"),
                )
                all(iszero, direct) ||
                    error("$site day $day direct carbon input is nonzero")
            end
            respiration[:, destination] .=
                permutedims(
                    reverse(
                        canonical_variable(
                            dataset,
                            "HR_vr",
                            ("time", "levsoi", "column"),
                        )[
                            :,
                            :,
                            1,
                        ];
                        dims = 2,
                    ),
                ) ./ 1000
            soil_temperature[:, destination] .= permutedims(
                reverse(
                    canonical_variable(
                        dataset,
                        "TSOI",
                        ("time", "levgrnd", "column"),
                    )[
                        :,
                        1:20,
                        1,
                    ];
                    dims = 2,
                ),
            )
            soil_matric_potential[:, destination] .= permutedims(
                reverse(
                    canonical_variable(
                        dataset,
                        "SOILPSI",
                        ("time", "levgrnd", "column"),
                    )[
                        :,
                        1:20,
                        1,
                    ];
                    dims = 2,
                ),
            )
            anoxia[:, destination] .= permutedims(
                reverse(
                    canonical_variable(
                        dataset,
                        "O_SCALAR",
                        ("time", "levsoi", "column"),
                    )[
                        :,
                        :,
                        1,
                    ];
                    dims = 2,
                ),
            )
            immobilization_fraction[:, destination] .= permutedims(
                reverse(
                    canonical_variable(
                        dataset,
                        "FPI_vr",
                        ("time", "levdcmp", "column"),
                    )[
                        :,
                        1:20,
                        1,
                    ];
                    dims = 2,
                ),
            )
            sand_fraction[:, destination] .= permutedims(
                reverse(
                    canonical_variable(
                        dataset,
                        "PCT_SAND_vr",
                        ("time", "levsoi", "column"),
                    )[
                        :,
                        :,
                        1,
                    ];
                    dims = 2,
                ),
            )
            diffusivity[:, destination] .= permutedims(
                canonical_variable(
                    dataset,
                    "SOM_DIFFUS_COEF",
                    ("time", "levdcmp", "column"),
                )[
                    :,
                    1:21,
                    1,
                ],
            )
        end
    end
    return (;
        site = Symbol(site),
        pools,
        respiration,
        transported,
        soil_temperature,
        soil_matric_potential,
        anoxia,
        immobilization_fraction,
        sand_fraction,
        diffusivity,
    )
end

invoke_provider_callback(callback, arguments...) =
    Base.invokelatest(callback, arguments...)

function load_provider(path)
    container = Module(gensym(:CASACLM5BGCTenDayProvider))
    Base.include(container, path)
    setup = if isdefined(container, :ten_day_hybrid_site_setup)
        getfield(container, :ten_day_hybrid_site_setup)
    else
        isdefined(container, :hybrid_site_setup) ||
            error("provider must define hybrid_site_setup(site, reference)")
        getfield(container, :hybrid_site_setup)
    end
    return (site, reference) -> invoke_provider_callback(setup, site, reference)
end

function close_provider_setup!(setup)
    hasproperty(setup, :close!) || return nothing
    invoke_provider_callback(setup.close!)
    return nothing
end

function advance_euler!(Y, dY, model)
    for component in ClimaLand.land_components(model)
        component_model = getproperty(model, component)
        state = getproperty(Y, component)
        tendency = getproperty(dY, component)
        for variable in ClimaLand.prognostic_vars(component_model)
            state_field = getproperty(state, variable)
            tendency_field = getproperty(tendency, variable)
            @. state_field += INTERVAL * tendency_field
        end
    end
    return Y
end

function state_pool(model, Y, variable)
    return vec(Array(parent(getproperty(Y.clm5bgc_soil, variable))))
end

function soil_inventory(model, Y)
    thickness = model.clm5bgc_soil.geometry.thickness
    return sum(
        sum(reverse(state_pool(model, Y, variable)) .* thickness) for
        variable in POOLS
    )
end

function column_rate(model, field)
    values = reverse(vec(Array(parent(field))))
    return sum(values .* model.clm5bgc_soil.geometry.thickness)
end

function maximum_state_error(model, left, right)
    maximum_error = 0.0
    for component in ClimaLand.land_components(model)
        component_model = getproperty(model, component)
        for variable in ClimaLand.prognostic_vars(component_model)
            left_values = Array(
                parent(getproperty(getproperty(left, component), variable)),
            )
            right_values = Array(
                parent(getproperty(getproperty(right, component), variable)),
            )
            maximum_error =
                max(maximum_error, maximum(abs.(left_values .- right_values)))
        end
    end
    return maximum_error
end

function assert_driver(field, expected, label)
    actual = vec(Array(parent(field)))
    isapprox(actual, expected; rtol = 64eps(Float64), atol = 64eps(Float64)) ||
        error("ten-day integrated $label differs from the validated driver")
end

function state_equal(model, left, right)
    for component in ClimaLand.land_components(model)
        component_model = getproperty(model, component)
        for variable in ClimaLand.prognostic_vars(component_model)
            Array(
                parent(getproperty(getproperty(left, component), variable)),
            ) == Array(
                parent(getproperty(getproperty(right, component), variable)),
            ) || return false
        end
    end
    return true
end

function checkpoint_path(directory)
    return only(
        filter(
            path -> endswith(path, ".hdf5"),
            readdir(directory; join = true),
        ),
    )
end

function run_remainder(model, restored, restored_time, setup)
    Y = restored
    _, p, _ = ClimaLand.initialize(model)
    ClimaLand.make_set_initial_cache(model)(p, Y, restored_time)
    tendency! = ClimaLand.make_exp_tendency(model)
    dY = similar(Y)
    for record in (CHECKPOINT_RECORD + 1):RECORDS
        invoke_provider_callback(setup.set_record!, record)
        tendency!(dY, Y, p, (record - 1) * INTERVAL)
        advance_euler!(Y, dY, model)
    end
    return Y
end

function run_site(setup, fixture, restart_sha)
    for property in
        (:model, :initialize_state!, :set_record!, :accepted_restart_sha256)
        hasproperty(setup, property) ||
            error("hybrid_site_setup is missing `$property`")
    end
    lowercase(String(setup.accepted_restart_sha256)) == restart_sha ||
        error("provider does not initialize from the accepted CLM restart")
    model = setup.model
    model isa ClimaLand.CASAPlantCLM5BGCSoilModel ||
        error("provider must return a public CASAPlantCLM5BGCSoilModel")
    ClimaLand.Vegetation.CASA.transition_interval(
        model.casa_plant.temporal_mode,
    ) == INTERVAL ||
        error("ten-day hybrid model must use CASA FixedInterval(1800)")
    thickness = collect(model.clm5bgc_soil.geometry.thickness)
    length(thickness) == 20 ||
        error("ten-day hybrid model must use 20 CLM layers")

    Y, p, _ = ClimaLand.initialize(model)
    invoke_provider_callback(setup.initialize_state!, Y)
    invoke_provider_callback(setup.set_record!, 1)
    ClimaLand.make_set_initial_cache(model)(p, Y, 0.0)
    tendency! = ClimaLand.make_exp_tendency(model)
    dY = similar(Y)
    records = Any[]
    handoffs = Any[]
    initial_soil_inventory = soil_inventory(model, Y)
    supplied = 0.0
    respired = 0.0
    cumulative_numerical_transport_adjustment = 0.0
    checkpoint = nothing

    for record in 1:RECORDS
        invoke_provider_callback(setup.set_record!, record)
        tendency!(dY, Y, p, (record - 1) * INTERVAL)
        actual_input = reshape(
            Array(parent(p.clm5bgc_soil.transported_carbon_input)),
            :,
            length(POOLS),
        )
        expected_input = fixture.transported[:, :, record]
        isapprox(
            actual_input,
            expected_input;
            rtol = 64eps(Float64),
            atol = 0,
        ) || error(
            "$(fixture.site) transported boundary differs at record $record",
        )
        all(iszero, Array(parent(p.clm5bgc_soil.direct_carbon_input))) ||
            error("$(fixture.site) direct input is nonzero at record $record")
        assert_driver(
            p.clm5bgc_soil.soil_temperature,
            fixture.soil_temperature[:, record],
            "soil temperature",
        )
        assert_driver(
            p.clm5bgc_soil.soil_matric_potential,
            fixture.soil_matric_potential[:, record],
            "soil matric potential",
        )
        assert_driver(
            p.clm5bgc_soil.anoxia_modifier,
            fixture.anoxia[:, record],
            "anoxia modifier",
        )
        assert_driver(
            p.clm5bgc_soil.immobilization_fraction,
            fixture.immobilization_fraction[:, record],
            "immobilization fraction",
        )
        assert_driver(
            p.clm5bgc_soil.sand_fraction,
            fixture.sand_fraction[:, record],
            "sand fraction",
        )
        actual_diffusivity =
            ClimaLand.Soil.Biogeochemistry.CLM5BGC.driven_layer_diffusivity(
                model.clm5bgc_soil,
                (record - 1) * INTERVAL,
            )
        isapprox(
            actual_diffusivity,
            fixture.diffusivity[:, record];
            rtol = 64eps(Float64),
            atol = 64eps(Float64),
        ) || error(
            "ten-day integrated diffusivity differs from the validated driver",
        )
        actual_respiration =
            vec(Array(parent(p.clm5bgc_soil.heterotrophic_respiration)))
        respiration_error =
            maximum(abs.(actual_respiration .- fixture.respiration[:, record]))
        supplied += INTERVAL * sum(p.clm5bgc_surface_input[])
        respired +=
            INTERVAL *
            column_rate(model, p.clm5bgc_soil.heterotrophic_respiration)
        cumulative_numerical_transport_adjustment +=
            INTERVAL * p.clm5bgc_soil_carbon_budget_residual[]
        advance_euler!(Y, dY, model)
        errors = Dict(
            String(variable) => maximum(
                abs.(
                    state_pool(model, Y, variable) .-
                    fixture.pools[pool, :, record]
                ),
            ) for (pool, variable) in enumerate(POOLS)
        )
        actual_inventory = soil_inventory(model, Y)
        reference_inventory = sum(
            sum(reverse(fixture.pools[pool, :, record]) .* thickness) for
            pool in eachindex(POOLS)
        )
        push!(
            records,
            Dict(
                "step" => record,
                "day" => (record - 1) ÷ RECORDS_PER_DAY + 1,
                "timestep_in_day" => (record - 1) % RECORDS_PER_DAY + 1,
                "time_seconds" => record * Int(INTERVAL),
                "pool_absolute_error_kgC_m3" => errors,
                "respiration_absolute_error_kgC_m3_s" => respiration_error,
                "inventory_absolute_error_kgC_m2" =>
                    abs(actual_inventory - reference_inventory),
                "minimum_pool_kgC_m3" => minimum(
                    minimum(state_pool(model, Y, variable)) for
                    variable in POOLS
                ),
                "budget_residual_kgC_m2_s" => maximum(
                    abs.((
                        p.casa_plant_carbon_budget_residual[],
                        p.clm5bgc_soil_carbon_budget_residual[],
                        p.coupled_carbon_budget_residual[],
                    )),
                ),
            ),
        )
        if record % RECORDS_PER_DAY == 0
            day = record ÷ RECORDS_PER_DAY
            push!(
                handoffs,
                Dict(
                    "day" => day,
                    "fortran_step" => record,
                    "julia_step" => record,
                    "time_seconds" => record * Int(INTERVAL),
                ),
            )
        end
        if record == CHECKPOINT_RECORD
            checkpoint = mktempdir() do directory
                ClimaLand.save_checkpoint(Y, record * INTERVAL, directory; model)
                path = checkpoint_path(directory)
                restored, restored_time =
                    ClimaLand.read_checkpoint(path; model)
                (restored, restored_time)
            end
        end
    end
    restored_final = run_remainder(model, checkpoint[1], checkpoint[2], setup)
    restart_error = maximum_state_error(model, Y, restored_final)
    exact = state_equal(model, Y, restored_final)
    final_soil_inventory = soil_inventory(model, Y)
    truncation = column_rate(model, Y.clm5bgc_soil.c_truncation)
    soil_budget =
        initial_soil_inventory + supplied - respired - truncation -
        final_soil_inventory
    reconciled_soil_budget =
        soil_budget + cumulative_numerical_transport_adjustment
    return Dict(
        "schema" => SITE_RESULT_SCHEMA,
        "site" => String(fixture.site),
        "interval_seconds" => Int(INTERVAL),
        "record_count" => RECORDS,
        "layer_thickness_m" => thickness,
        "records" => records,
        "daily_handoffs" => handoffs,
        "checkpoint_restart" => Dict(
            "record" => CHECKPOINT_RECORD,
            "time_seconds" => CHECKPOINT_RECORD * Int(INTERVAL),
            "replayed_record_count" => RECORDS - CHECKPOINT_RECORD,
            "representation" => "standard ClimaLand HDF5 FieldVector; transient, not bundled",
            "exact" => exact,
            "maximum_state_error" => restart_error,
        ),
        "soil_budget_absolute_error_kgC_m2" => abs(soil_budget),
        "soil_budget_raw_residual_kgC_m2" => soil_budget,
        "cumulative_numerical_transport_adjustment_kgC_m2" =>
            cumulative_numerical_transport_adjustment,
        "soil_budget_reconciled_absolute_error_kgC_m2" =>
            abs(reconciled_soil_budget),
    )
end

function run_ten_day_bundle(gate_root, provider_path, two_day_report, python)
    manifest_path, manifest =
        checked_inputs(gate_root, provider_path, two_day_report)
    provider = load_provider(provider_path)
    restart_sha = require_sha(manifest["restart_sha256"], "accepted restart")
    results_directory = joinpath(gate_root, "results")
    mkpath(results_directory)
    entries = Any[]
    for site in SITES
        fixture = load_site_fixture(gate_root, manifest, site)
        setup = provider(Symbol(site), fixture)
        result = try
            invoke_provider_callback(run_site, setup, fixture, restart_sha)
        finally
            close_provider_setup!(setup)
        end
        path = joinpath(results_directory, "$site.json")
        write_json(path, result)
        push!(
            entries,
            Dict(
                "site" => site,
                "path" => relpath(path, gate_root),
                "sha256" => sha256sum(path),
            ),
        )
    end
    report_destination = joinpath(gate_root, TWO_DAY_REPORT)
    abspath(two_day_report) == abspath(report_destination) ||
        cp(two_day_report, report_destination; force = true)
    result_manifest = Dict(
        "schema" => RESULT_SCHEMA,
        "issue" => 88,
        "interval_seconds" => Int(INTERVAL),
        "day_count" => DAYS,
        "record_count" => RECORDS,
        "records_per_day" => RECORDS_PER_DAY,
        "site_order" => collect(SITES),
        "driver_manifest" => DRIVER_MANIFEST,
        "driver_manifest_sha256" => sha256sum(manifest_path),
        "source_two_day_report" => TWO_DAY_REPORT,
        "source_two_day_report_sha256" => sha256sum(report_destination),
        "tolerance_source" => TOLERANCE_SOURCE,
        "pool_absolute_tolerance_kgC_m3" => POOL_TOLERANCES,
        "respiration_absolute_tolerance_kgC_m3_s" => 1e-14,
        "site_results" => entries,
    )
    write_json(joinpath(gate_root, RESULT_MANIFEST), result_manifest)
    gate = joinpath(@__DIR__, "ten_day_gate.py")
    run(`$python $gate evaluate $gate_root`)
    return joinpath(gate_root, "casa_clm5bgc_ten_day_acceptance_report.json")
end

function main(arguments = ARGS)
    options = parse_cli(arguments)
    println(
        run_ten_day_bundle(
            options.gate_root,
            options.provider,
            options.two_day_report,
            options.python,
        ),
    )
end

end

if abspath(PROGRAM_FILE) == abspath(@__FILE__)
    CASACLM5BGCTenDayRunner.main()
end
