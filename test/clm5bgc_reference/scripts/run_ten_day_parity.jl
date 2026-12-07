using CairoMakie
using Printf

include(
    joinpath(
        @__DIR__,
        "../../standalone/Soil/Biogeochemistry/clm5bgc_parity.jl",
    ),
)

const TEN_DAY_BUNDLE = get(
    ENV,
    "CLM5BGC_BUNDLE",
    "/work/yinonmb/clm5_soil_reference/bundle_clm5bgc",
)
const TEN_DAY_OUTPUT = get(
    ENV,
    "CLM5BGC_TEN_DAY_OUTPUT",
    joinpath(pwd(), "clm5bgc_ten_day_results"),
)
const SITE_LABELS_LONG = Dict(
    :temperate_freezethaw => "Temperate freeze–thaw",
    :semiarid_drydown => "Semiarid drydown",
    :wet_tropical => "Wet tropical",
    :boreal_permafrost => "Boreal permafrost",
)
const MODE_LABELS_LONG = Dict(
    ClimaLand.LegacyDaily => "LegacyDaily",
    ClimaLand.ContinuousRate => "ContinuousRate",
)

natural_history_column(ds) = only(findall(==(1), ds["cols1d_itype_lunit"][:]))

function natural_restart_column(ds)
    values = NCDatasets.nomissing(ds["cols1d_ityplun"][:], -9999)
    return only(findall(==(1), values))
end

function history_layer_time(ds, name, layers, column)
    return Float64.(
        NCDatasets.nomissing(Array(ds[name][column, 1:layers, :])),
    )
end

function load_ten_day_fixture(site)
    columns = joinpath(TEN_DAY_BUNDLE, "columns")
    history_paths = sort(
        filter(
            path -> occursin("clm5bgcref_$(site).h1.", basename(path)),
            readdir(columns; join = true),
        ),
    )
    length(history_paths) == 10 ||
        error("expected ten daily history files for $site")

    restart_path = joinpath(columns, "clm5bgcref_$(site).restart.nc")
    restart = NCDatasets.NCDataset(restart_path)
    initial_state = Dict{Symbol, Any}()
    try
        column = natural_restart_column(restart)
        for (variable, clm_name) in zip(POOL_VARIABLES, CLM_POOL_NAMES)
            pool = restart[lowercase(clm_name) * "c_vr"]
            Base.nonmissingtype(eltype(pool)) == Float64 ||
                error("restart pool $clm_name is not Float64")
            initial_state[variable] =
                reverse(
                    Float64.(
                        NCDatasets.nomissing(Array(pool[1:20, column])),
                    ),
                ) ./ 1000
        end
    finally
        close(restart)
    end
    initial_state[:c_truncation] = zeros(20)

    records_per_file = 48
    nsteps = records_per_file * length(history_paths)
    soil_temperature = zeros(20, nsteps)
    soil_matric_potential = zeros(20, nsteps)
    anoxia = zeros(20, nsteps)
    immobilization_fraction = zeros(20, nsteps)
    diffusivity = zeros(21, nsteps)
    transported = zeros(CLM5BGC.N_POOLS, 20, nsteps)
    direct = similar(transported)
    reference = zeros(CLM5BGC.N_POOLS, 20, nsteps + 1)
    respiration = zeros(20, nsteps)
    model_steps = Int[]

    for (pool, variable) in enumerate(POOL_VARIABLES)
        reference[pool, :, 1] .= initial_state[variable]
    end

    for (file_index, path) in enumerate(history_paths)
        ds = NCDatasets.NCDataset(path)
        try
            ds.dim["time"] == records_per_file ||
                error("$(basename(path)) does not contain 48 records")
            column = natural_history_column(ds)
            destination = (
                ((file_index - 1) * records_per_file + 1):(file_index * records_per_file)
            )
            append!(model_steps, Int.(ds["nstep"][:]))

            soil_temperature[:, destination] .=
                history_layer_time(ds, "TSOI", 20, column)
            soil_matric_potential[:, destination] .=
                history_layer_time(ds, "SOILPSI", 20, column)
            anoxia[:, destination] .=
                history_layer_time(ds, "O_SCALAR", 20, column)
            immobilization_fraction[:, destination] .=
                history_layer_time(ds, "FPI_vr", 20, column)
            diffusivity[:, destination] .=
                history_layer_time(ds, "SOM_DIFFUS_COEF", 21, column)
            respiration[:, destination] .=
                history_layer_time(ds, "HR_vr", 20, column) ./ 1000

            for (pool, clm_name) in enumerate(CLM_POOL_NAMES)
                transported[pool, :, destination] .=
                    history_layer_time(
                        ds,
                        clm_name * "C_EXT_TRANSP_vr",
                        20,
                        column,
                    ) ./ 1000
                direct[pool, :, destination] .=
                    history_layer_time(
                        ds,
                        clm_name * "C_EXT_DIRECT_vr",
                        20,
                        column,
                    ) ./ 1000
                trajectory =
                    history_layer_time(ds, clm_name * "C_vr", 20, column) ./
                    1000
                for local_step in 1:records_per_file
                    global_step = first(destination) + local_step - 1
                    reference[pool, :, global_step + 1] .=
                        reverse(trajectory[:, local_step])
                end
            end
        finally
            close(ds)
        end
    end

    all(diff(model_steps) .== 1) || error("history nstep is not contiguous")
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
    times = collect(0.0:1800.0:(nsteps * 1800.0))

    return (;
        times,
        thicknesses,
        depths,
        ghost_depths,
        initial_state,
        reference,
        soil_temperature,
        soil_matric_potential,
        anoxia,
        immobilization_fraction,
        transported,
        direct,
        diffusivity,
        respiration,
    )
end

function initialize_ten_day_state(model, fixture)
    Y, p, _ = ClimaLand.initialize(model)
    state = getproperty(Y, ClimaLand.name(model))
    for variable in ClimaLand.prognostic_vars(model)
        vec(parent(getproperty(state, variable))) .= fixture.initial_state[variable]
    end
    ClimaLand.make_set_initial_cache(model)(p, Y, first(fixture.times))
    return Y, p
end

function relative_error(error, reference)
    return iszero(reference) ? (iszero(error) ? 0.0 : Inf) :
           error / abs(reference)
end

function run_ten_day_site(site, mode, fixture)
    cursor = FixtureCursor(1)
    model = make_fixture_model(site, fixture, mode, cursor)
    Y, p = initialize_ten_day_state(model, fixture)
    nsteps = length(fixture.times) - 1
    actual_respiration = zeros(20, nsteps)
    advance! =
        mode isa ClimaLand.LegacyDaily ?
        LegacyFixtureAdvance(
            CLM5BGC.make_legacy_step(model),
            cursor,
            actual_respiration,
        ) : ContinuousFixtureAdvance(model, cursor, actual_respiration)

    pool_errors = zeros(CLM5BGC.N_POOLS, nsteps + 1)
    total_carbon_error = zeros(nsteps + 1)
    minimum_pool = fill(Inf, nsteps + 1)
    field_metrics = [
        (
            maximum_absolute_error = 0.0,
            maximum_relative_error = 0.0,
            maximum_error_step = 0,
            final_absolute_error = 0.0,
        ) for _ in 1:CLM5BGC.N_POOLS
    ]
    state = getproperty(Y, ClimaLand.name(model))

    function record_state!(step)
        actual_total = 0.0
        reference_total = 0.0
        for (pool, variable) in enumerate(POOL_VARIABLES)
            actual = vec(Array(parent(getproperty(state, variable))))
            expected = vec(fixture.reference[pool, :, step])
            errors = abs.(actual .- expected)
            maximum_error, _ = findmax(errors)
            pool_errors[pool, step] = maximum_error
            minimum_pool[step] = min(minimum_pool[step], minimum(actual))
            actual_total += sum(actual .* fixture.thicknesses)
            reference_total += sum(expected .* fixture.thicknesses)

            previous = field_metrics[pool]
            relative = maximum(
                relative_error(error, value) for
                (error, value) in zip(errors, expected)
            )
            field_metrics[pool] = (
                maximum_absolute_error = max(
                    previous.maximum_absolute_error,
                    maximum_error,
                ),
                maximum_relative_error = max(
                    previous.maximum_relative_error,
                    relative,
                ),
                maximum_error_step =
                    maximum_error > previous.maximum_absolute_error ? step - 1 :
                    previous.maximum_error_step,
                final_absolute_error = maximum_error,
            )
        end
        total_carbon_error[step] = actual_total - reference_total
        return nothing
    end

    record_state!(1)
    elapsed = @elapsed for step in 1:nsteps
        dt = fixture.times[step + 1] - fixture.times[step]
        advance!(Y, p, fixture.times[step], dt)
        record_state!(step + 1)
    end

    respiration_error = abs.(actual_respiration .- fixture.respiration)
    respiration_maximum, respiration_index = findmax(respiration_error)
    truncation = vec(Array(parent(state.c_truncation)))
    return (;
        site,
        mode = typeof(mode),
        elapsed,
        field_metrics,
        pool_errors,
        total_carbon_error,
        minimum_pool,
        respiration_maximum,
        respiration_step = respiration_index[2],
        respiration_final = maximum(respiration_error[:, end]),
        truncation_maximum = maximum(abs, truncation),
    )
end

function write_summary(results)
    path = joinpath(TEN_DAY_OUTPUT, "summary.csv")
    open(path, "w") do io
        println(
            io,
            "site,mode,field,max_abs_kgC_m3,max_rel,step,day,final_abs_kgC_m3",
        )
        for result in results
            mode = MODE_LABELS_LONG[result.mode]
            for (pool, field) in enumerate(POOL_VARIABLES)
                metric = result.field_metrics[pool]
                println(
                    io,
                    join(
                        (
                            result.site,
                            mode,
                            field,
                            @sprintf("%.17e", metric.maximum_absolute_error),
                            @sprintf("%.17e", metric.maximum_relative_error),
                            metric.maximum_error_step,
                            @sprintf("%.8f", metric.maximum_error_step / 48),
                            @sprintf("%.17e", metric.final_absolute_error),
                        ),
                        ",",
                    ),
                )
            end
            println(
                io,
                join(
                    (
                        result.site,
                        mode,
                        "heterotrophic_respiration",
                        @sprintf("%.17e", result.respiration_maximum),
                        "",
                        result.respiration_step,
                        @sprintf("%.8f", result.respiration_step / 48),
                        @sprintf("%.17e", result.respiration_final),
                    ),
                    ",",
                ),
            )
        end
    end
    return path
end

function write_daily_errors(results)
    path = joinpath(TEN_DAY_OUTPUT, "daily_errors.csv")
    open(path, "w") do io
        println(
            io,
            "site,mode,day,max_pool_abs_kgC_m3,total_carbon_error_kgC_m2,minimum_pool_kgC_m3",
        )
        for result in results
            mode = MODE_LABELS_LONG[result.mode]
            for step in 1:48:(size(result.pool_errors, 2) - 1)
                println(
                    io,
                    join(
                        (
                            result.site,
                            mode,
                            @sprintf("%.8f", (step - 1) / 48),
                            @sprintf("%.17e", maximum(result.pool_errors[:, step])),
                            @sprintf("%.17e", result.total_carbon_error[step]),
                            @sprintf("%.17e", result.minimum_pool[step]),
                        ),
                        ",",
                    ),
                )
            end
            step = size(result.pool_errors, 2)
            println(
                io,
                join(
                    (
                        result.site,
                        mode,
                        "10.00000000",
                        @sprintf("%.17e", maximum(result.pool_errors[:, step])),
                        @sprintf("%.17e", result.total_carbon_error[step]),
                        @sprintf("%.17e", result.minimum_pool[step]),
                    ),
                    ",",
                ),
            )
        end
    end
    return path
end

function plot_error_growth(results)
    figure = Figure(size = (1800, 1450), fontsize = 18)
    colors = cgrad(:viridis, CLM5BGC.N_POOLS; categorical = true)
    for (row, site) in enumerate(FIXTURE_SITES)
        for (column, mode) in enumerate((ClimaLand.LegacyDaily, ClimaLand.ContinuousRate))
            result = only(
                filter(value -> value.site == site && value.mode == mode, results),
            )
            axis = Axis(
                figure[row, column];
                title = row == 1 ? MODE_LABELS_LONG[mode] : "",
                ylabel = column == 1 ? SITE_LABELS_LONG[site] : "",
                xlabel = row == length(FIXTURE_SITES) ? "time (days)" : "",
                yscale = log10,
                xgridvisible = false,
                ygridcolor = (:gray, 0.2),
            )
            days = collect(0:(size(result.pool_errors, 2) - 1)) ./ 48
            for pool in 1:CLM5BGC.N_POOLS
                lines!(
                    axis,
                    days,
                    max.(result.pool_errors[pool, :], eps(Float64));
                    color = colors[pool],
                    linewidth = 2,
                    label = POOL_VARIABLES[pool],
                )
            end
            row < length(FIXTURE_SITES) && hidexdecorations!(axis; grid = false)
            column == 2 && hideydecorations!(axis; grid = false)
        end
    end
    Legend(
        figure[0, 1:2],
        [LineElement(color = colors[index], linewidth = 3) for index in 1:CLM5BGC.N_POOLS],
        collect(String.(POOL_VARIABLES)),
        orientation = :horizontal,
        tellwidth = false,
        framevisible = false,
        nbanks = 2,
    )
    Label(
        figure[-1, 1:2],
        "Ten-day CLM5BGC Julia–Fortran maximum layerwise pool error (kg C m⁻³)",
        fontsize = 27,
        font = :bold,
    )
    path = joinpath(TEN_DAY_OUTPUT, "error_growth.png")
    save(path, figure)
    return path
end

isdir(TEN_DAY_BUNDLE) || error("bundle not found: $TEN_DAY_BUNDLE")
mkpath(TEN_DAY_OUTPUT)
fixtures = Dict(site => load_ten_day_fixture(site) for site in FIXTURE_SITES)
results = Any[]
for mode in (ClimaLand.LegacyDaily(), ClimaLand.ContinuousRate())
    for site in FIXTURE_SITES
        println("running site=$site mode=$(typeof(mode))")
        result = run_ten_day_site(site, mode, fixtures[site])
        push!(results, result)
        println(
            "completed site=$site mode=$(typeof(mode)) elapsed=$(round(result.elapsed; digits = 3))s max_pool_error=$(maximum(result.pool_errors))",
        )
    end
end

summary_path = write_summary(results)
daily_path = write_daily_errors(results)
figure_path = plot_error_growth(results)
println("summary=$summary_path")
println("daily=$daily_path")
println("figure=$figure_path")
