const YEAR_MAKE_PLOTS = lowercase(get(ENV, "CLM5BGC_YEAR_MAKE_PLOTS", "true")) in ("1", "true", "yes", "on")
YEAR_MAKE_PLOTS && @eval using CairoMakie
using Printf

include(
    joinpath(
        @__DIR__,
        "../../standalone/Soil/Biogeochemistry/clm5bgc_parity.jl",
    ),
)

const YEAR_BUNDLE = get(
    ENV,
    "CLM5BGC_YEAR_BUNDLE",
    "/gpfs01/work/yinonmb/CLM5BGCREF_year_reduced",
)
const INITIAL_BUNDLE = get(
    ENV,
    "CLM5BGC_INITIAL_BUNDLE",
    "/work/yinonmb/clm5_soil_reference/bundle_clm5bgc",
)
const YEAR_OUTPUT = get(
    ENV,
    "CLM5BGC_YEAR_OUTPUT",
    joinpath(pwd(), "clm5bgc_year_results"),
)
const YEAR_DAYS = parse(Int, get(ENV, "CLM5BGC_YEAR_DAYS", "365"))
const STEPS_PER_DAY = 48
const SECONDS_PER_STEP = 1800.0
const MONTH_NAMES = (
    "January",
    "February",
    "March",
    "April",
    "May",
    "June",
    "July",
    "August",
    "September",
    "October",
    "November",
    "December",
)
const MONTH_LENGTHS = (31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)
const SITE_LABELS_YEAR = Dict(
    :temperate_freezethaw => "Temperate freeze–thaw",
    :semiarid_drydown => "Semiarid drydown",
    :wet_tropical => "Wet tropical",
    :boreal_permafrost => "Boreal permafrost",
)
const MODE_LABELS_YEAR = Dict(
    ClimaLand.LegacyDaily => "LegacyDaily",
    ClimaLand.ContinuousRate => "ContinuousRate",
)

function selected_sites()
    requested = split(
        get(ENV, "CLM5BGC_YEAR_SITES", join(String.(FIXTURE_SITES), ",")),
        ",",
    )
    sites = Tuple(Symbol(strip(value)) for value in requested if !isempty(strip(value)))
    isempty(sites) && error("CLM5BGC_YEAR_SITES selected no sites")
    all(site -> site in FIXTURE_SITES, sites) ||
        error("CLM5BGC_YEAR_SITES contains an unknown site")
    length(unique(sites)) == length(sites) ||
        error("CLM5BGC_YEAR_SITES contains duplicate sites")
    return sites
end

function selected_modes()
    requested = lowercase.(
        strip.(split(get(ENV, "CLM5BGC_YEAR_MODES", "legacy,continuous"), ",")),
    )
    modes = map(requested) do value
        value == "legacy" && return ClimaLand.LegacyDaily()
        value == "continuous" && return ClimaLand.ContinuousRate()
        error("unknown CLM5BGC_YEAR_MODES value: $value")
    end
    isempty(modes) && error("CLM5BGC_YEAR_MODES selected no modes")
    length(unique(typeof.(modes))) == length(modes) ||
        error("CLM5BGC_YEAR_MODES contains duplicate modes")
    return Tuple(modes)
end

function columns_directory(bundle)
    nested = joinpath(bundle, "columns")
    return isdir(nested) ? nested : bundle
end

function indexed_history_paths(site)
    columns = columns_directory(YEAR_BUNDLE)
    pattern = Regex("^clm5bgcref_$(site)\\.h1\\.(\\d{3})\\.nc\$")
    indexed = Dict{Int, String}()
    for path in readdir(columns; join = true)
        match_result = match(pattern, basename(path))
        isnothing(match_result) && continue
        day = parse(Int, only(match_result.captures))
        haskey(indexed, day) && error("duplicate history day $day for $site")
        indexed[day] = path
    end
    expected = 0:(YEAR_DAYS - 1)
    missing_days = filter(day -> !haskey(indexed, day), expected)
    isempty(missing_days) || error(
        "missing $(length(missing_days)) history files for $site; first missing day is $(first(missing_days))",
    )
    return [indexed[day] for day in expected]
end

natural_history_column_year(ds) =
    only(findall(==(1), ds["cols1d_itype_lunit"][:]))

function natural_restart_column_year(ds)
    values = NCDatasets.nomissing(ds["cols1d_ityplun"][:], -9999)
    return only(findall(==(1), values))
end

function history_layer_time_year(ds, name, layers, column)
    return Float64.(
        NCDatasets.nomissing(Array(ds[name][column, 1:layers, :])),
    )
end

function load_initial_state(site)
    columns = columns_directory(INITIAL_BUNDLE)
    path = joinpath(columns, "clm5bgcref_$(site).restart.nc")
    isfile(path) || error("initial restart not found: $path")
    restart = NCDatasets.NCDataset(path)
    initial_state = Dict{Symbol, Any}()
    try
        column = natural_restart_column_year(restart)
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
    return initial_state
end

function load_year_fixture(site)
    history_paths = indexed_history_paths(site)
    initial_state = load_initial_state(site)
    nsteps = STEPS_PER_DAY * YEAR_DAYS
    soil_temperature = zeros(20, nsteps)
    soil_matric_potential = zeros(20, nsteps)
    anoxia = zeros(20, nsteps)
    immobilization_fraction = zeros(20, nsteps)
    diffusivity = zeros(21, nsteps)
    transported = zeros(CLM5BGC.N_POOLS, 20, nsteps)
    direct = similar(transported)
    reference = zeros(CLM5BGC.N_POOLS, 20, nsteps + 1)
    respiration = zeros(20, nsteps)
    model_steps = Vector{Int}(undef, nsteps)

    for (pool, variable) in enumerate(POOL_VARIABLES)
        reference[pool, :, 1] .= initial_state[variable]
    end

    for (file_index, path) in enumerate(history_paths)
        ds = NCDatasets.NCDataset(path)
        try
            ds.dim["time"] == STEPS_PER_DAY ||
                error("$(basename(path)) does not contain 48 records")
            column = natural_history_column_year(ds)
            destination = (
                ((file_index - 1) * STEPS_PER_DAY + 1):(file_index * STEPS_PER_DAY)
            )
            model_steps[destination] .= Int.(ds["nstep"][:])
            soil_temperature[:, destination] .=
                history_layer_time_year(ds, "TSOI", 20, column)
            soil_matric_potential[:, destination] .=
                history_layer_time_year(ds, "SOILPSI", 20, column)
            anoxia[:, destination] .=
                history_layer_time_year(ds, "O_SCALAR", 20, column)
            immobilization_fraction[:, destination] .=
                history_layer_time_year(ds, "FPI_vr", 20, column)
            diffusivity[:, destination] .=
                history_layer_time_year(ds, "SOM_DIFFUS_COEF", 21, column)
            respiration[:, destination] .=
                history_layer_time_year(ds, "HR_vr", 20, column) ./ 1000

            for (pool, clm_name) in enumerate(CLM_POOL_NAMES)
                transported[pool, :, destination] .=
                    history_layer_time_year(
                        ds,
                        clm_name * "C_EXT_TRANSP_vr",
                        20,
                        column,
                    ) ./ 1000
                direct[pool, :, destination] .=
                    history_layer_time_year(
                        ds,
                        clm_name * "C_EXT_DIRECT_vr",
                        20,
                        column,
                    ) ./ 1000
                trajectory =
                    history_layer_time_year(ds, clm_name * "C_vr", 20, column) ./
                    1000
                for local_step in 1:STEPS_PER_DAY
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
    times = collect(0.0:SECONDS_PER_STEP:(nsteps * SECONDS_PER_STEP))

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

function initialize_year_state(model, fixture)
    Y, p, _ = ClimaLand.initialize(model)
    state = getproperty(Y, ClimaLand.name(model))
    for variable in ClimaLand.prognostic_vars(model)
        vec(parent(getproperty(state, variable))) .= fixture.initial_state[variable]
    end
    ClimaLand.make_set_initial_cache(model)(p, Y, first(fixture.times))
    return Y, p
end

function relative_error_year(error, reference)
    return iszero(reference) ? (iszero(error) ? 0.0 : Inf) :
           error / abs(reference)
end

function column_inventory(pools, thicknesses)
    return sum(pools .* reshape(thicknesses, 1, :); dims = 2)[:, 1]
end

function run_year_site(site, mode, fixture)
    cursor = FixtureCursor(1)
    model = make_fixture_model(site, fixture, mode, cursor)
    Y, p = initialize_year_state(model, fixture)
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
    daily_actual_inventory = zeros(CLM5BGC.N_POOLS, YEAR_DAYS + 1)
    daily_reference_inventory = similar(daily_actual_inventory)
    field_metrics = [
        (
            maximum_absolute_error = 0.0,
            maximum_relative_error = 0.0,
            maximum_error_step = 0,
            final_absolute_error = 0.0,
        ) for _ in 1:CLM5BGC.N_POOLS
    ]
    state = getproperty(Y, ClimaLand.name(model))
    state_thicknesses = reverse(fixture.thicknesses)

    function record_state!(step)
        actual_total = 0.0
        reference_total = 0.0
        actual_pools = zeros(CLM5BGC.N_POOLS, 20)
        reference_pools = similar(actual_pools)
        for (pool, variable) in enumerate(POOL_VARIABLES)
            actual = vec(Array(parent(getproperty(state, variable))))
            expected = vec(fixture.reference[pool, :, step])
            actual_pools[pool, :] .= actual
            reference_pools[pool, :] .= expected
            errors = abs.(actual .- expected)
            maximum_error, _ = findmax(errors)
            pool_errors[pool, step] = maximum_error
            minimum_pool[step] = min(minimum_pool[step], minimum(actual))
            actual_total += sum(actual .* state_thicknesses)
            reference_total += sum(expected .* state_thicknesses)

            previous = field_metrics[pool]
            relative = maximum(
                relative_error_year(error, value) for
                (error, value) in zip(errors, expected)
            )
            field_metrics[pool] = (
                maximum_absolute_error =
                    max(previous.maximum_absolute_error, maximum_error),
                maximum_relative_error =
                    max(previous.maximum_relative_error, relative),
                maximum_error_step =
                    maximum_error > previous.maximum_absolute_error ? step - 1 :
                    previous.maximum_error_step,
                final_absolute_error = maximum_error,
            )
        end
        total_carbon_error[step] = actual_total - reference_total
        if (step - 1) % STEPS_PER_DAY == 0
            day = (step - 1) ÷ STEPS_PER_DAY + 1
            daily_actual_inventory[:, day] .=
                column_inventory(actual_pools, state_thicknesses)
            daily_reference_inventory[:, day] .=
                column_inventory(reference_pools, state_thicknesses)
        end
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
        respiration_error,
        daily_actual_inventory,
        daily_reference_inventory,
        respiration_maximum,
        respiration_step = respiration_index[2],
        respiration_final = maximum(respiration_error[:, end]),
        truncation_maximum = maximum(abs, truncation),
    )
end

function month_ranges(ndays)
    ranges = NamedTuple[]
    first_day = 0
    for (month, length_days) in enumerate(MONTH_LENGTHS)
        first_day >= ndays && break
        last_day = min(first_day + length_days, ndays)
        push!(ranges, (; month, first_day, last_day))
        first_day = last_day
    end
    first_day == ndays || error(
        "CLM5BGC_YEAR_DAYS=$ndays exceeds the supported no-leap calendar year",
    )
    return ranges
end

function calendar_date(day)
    day == 0 && return "0021-01-01"
    remaining = day
    for (month, length_days) in enumerate(MONTH_LENGTHS)
        if remaining <= length_days
            return @sprintf("0021-%02d-%02d", month, remaining)
        end
        remaining -= length_days
    end
    day == 365 && return "0022-01-01"
    error("day $day is outside the no-leap year")
end

function write_year_summary(results)
    path = joinpath(YEAR_OUTPUT, "summary.csv")
    open(path, "w") do io
        println(
            io,
            "site,mode,field,max_abs_kgC_m3,max_rel,step,day,final_abs_kgC_m3,elapsed_seconds",
        )
        for result in results
            mode = MODE_LABELS_YEAR[result.mode]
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
                            @sprintf(
                                "%.8f",
                                metric.maximum_error_step / STEPS_PER_DAY,
                            ),
                            @sprintf("%.17e", metric.final_absolute_error),
                            @sprintf("%.6f", result.elapsed),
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
                        @sprintf("%.8f", result.respiration_step / STEPS_PER_DAY),
                        @sprintf("%.17e", result.respiration_final),
                        @sprintf("%.6f", result.elapsed),
                    ),
                    ",",
                ),
            )
        end
    end
    return path
end

function write_daily_errors(results)
    path = joinpath(YEAR_OUTPUT, "daily_errors.csv")
    open(path, "w") do io
        println(
            io,
            "site,mode,day,date,max_pool_during_day_kgC_m3,end_max_pool_kgC_m3,end_total_carbon_error_kgC_m2,minimum_pool_during_day_kgC_m3,max_hr_error_during_day_kgC_m3_s",
        )
        for result in results
            mode = MODE_LABELS_YEAR[result.mode]
            for day in 1:YEAR_DAYS
                state_range =
                    ((day - 1) * STEPS_PER_DAY + 1):(day * STEPS_PER_DAY + 1)
                flux_range =
                    ((day - 1) * STEPS_PER_DAY + 1):(day * STEPS_PER_DAY)
                final_step = last(state_range)
                println(
                    io,
                    join(
                        (
                            result.site,
                            mode,
                            day,
                            calendar_date(day),
                            @sprintf(
                                "%.17e",
                                maximum(result.pool_errors[:, state_range]),
                            ),
                            @sprintf(
                                "%.17e",
                                maximum(result.pool_errors[:, final_step]),
                            ),
                            @sprintf(
                                "%.17e",
                                result.total_carbon_error[final_step],
                            ),
                            @sprintf(
                                "%.17e",
                                minimum(result.minimum_pool[state_range]),
                            ),
                            @sprintf(
                                "%.17e",
                                maximum(result.respiration_error[:, flux_range]),
                            ),
                        ),
                        ",",
                    ),
                )
            end
        end
    end
    return path
end

function write_monthly_summary(results)
    path = joinpath(YEAR_OUTPUT, "monthly_summary.csv")
    open(path, "w") do io
        println(
            io,
            "site,mode,month,start_day,end_day,max_pool_abs_kgC_m3,end_max_pool_abs_kgC_m3,end_total_carbon_error_kgC_m2,minimum_pool_kgC_m3,max_hr_error_kgC_m3_s",
        )
        for result in results
            mode = MODE_LABELS_YEAR[result.mode]
            for range in month_ranges(YEAR_DAYS)
                state_range =
                    (range.first_day * STEPS_PER_DAY + 1):(range.last_day * STEPS_PER_DAY + 1)
                flux_range =
                    (range.first_day * STEPS_PER_DAY + 1):(range.last_day * STEPS_PER_DAY)
                final_step = last(state_range)
                println(
                    io,
                    join(
                        (
                            result.site,
                            mode,
                            MONTH_NAMES[range.month],
                            range.first_day,
                            range.last_day,
                            @sprintf(
                                "%.17e",
                                maximum(result.pool_errors[:, state_range]),
                            ),
                            @sprintf(
                                "%.17e",
                                maximum(result.pool_errors[:, final_step]),
                            ),
                            @sprintf(
                                "%.17e",
                                result.total_carbon_error[final_step],
                            ),
                            @sprintf(
                                "%.17e",
                                minimum(result.minimum_pool[state_range]),
                            ),
                            @sprintf(
                                "%.17e",
                                maximum(result.respiration_error[:, flux_range]),
                            ),
                        ),
                        ",",
                    ),
                )
            end
        end
    end
    return path
end

function month_ticks()
    ranges = month_ranges(YEAR_DAYS)
    positions = [(range.first_day + range.last_day) / 2 for range in ranges]
    labels = [MONTH_NAMES[range.month][1:3] for range in ranges]
    return positions, labels
end

function plot_seasonal_error_growth(results, sites, modes)
    figure = Figure(size = (600 * length(modes), 310 * length(sites) + 150), fontsize = 16)
    colors = cgrad(:viridis, CLM5BGC.N_POOLS; categorical = true)
    ticks = month_ticks()
    for (row, site) in enumerate(sites)
        for (column, mode_value) in enumerate(modes)
            mode = typeof(mode_value)
            result = only(
                filter(value -> value.site == site && value.mode == mode, results),
            )
            axis = Axis(
                figure[row, column];
                title = row == 1 ? MODE_LABELS_YEAR[mode] : "",
                ylabel = column == 1 ? SITE_LABELS_YEAR[site] : "",
                xlabel = row == length(sites) ? "month" : "",
                xticks = ticks,
                yscale = log10,
                xgridvisible = false,
                ygridcolor = (:gray, 0.2),
            )
            state_steps = 1:STEPS_PER_DAY:size(result.pool_errors, 2)
            days = (state_steps .- 1) ./ STEPS_PER_DAY
            for pool in 1:CLM5BGC.N_POOLS
                lines!(
                    axis,
                    days,
                    max.(result.pool_errors[pool, state_steps], eps(Float64));
                    color = colors[pool],
                    linewidth = 2,
                )
            end
            row < length(sites) && hidexdecorations!(axis; grid = false)
        end
    end
    Legend(
        figure[0, 1:length(modes)],
        [
            LineElement(color = colors[index], linewidth = 3) for
            index in 1:CLM5BGC.N_POOLS
        ],
        collect(String.(POOL_VARIABLES));
        orientation = :horizontal,
        tellwidth = false,
        framevisible = false,
        nbanks = 2,
    )
    Label(
        figure[-1, 1:length(modes)],
        "Annual CLM5BGC Julia–Fortran maximum layerwise pool error (kg C m⁻³)";
        fontsize = 24,
        font = :bold,
    )
    path = joinpath(YEAR_OUTPUT, "seasonal_error_growth.png")
    save(path, figure)
    return path
end

function plot_seasonal_total_carbon(results, sites, modes)
    figure = Figure(size = (1500, 310 * length(sites) + 120), fontsize = 16)
    mode_colors = Dict(
        ClimaLand.LegacyDaily => :dodgerblue,
        ClimaLand.ContinuousRate => :darkorange,
    )
    ticks = month_ticks()
    for (row, site) in enumerate(sites)
        site_results = filter(value -> value.site == site, results)
        reference = first(site_results).daily_reference_inventory
        axis = Axis(
            figure[row, 1];
            ylabel = SITE_LABELS_YEAR[site] * "\nkg C m⁻²",
            xlabel = row == length(sites) ? "month" : "",
            xticks = ticks,
            xgridvisible = false,
            ygridcolor = (:gray, 0.2),
        )
        days = 0:YEAR_DAYS
        lines!(
            axis,
            days,
            vec(sum(reference; dims = 1));
            color = :black,
            linewidth = 3,
            label = "Fortran reference",
        )
        for mode_value in modes
            mode = typeof(mode_value)
            result = only(filter(value -> value.mode == mode, site_results))
            lines!(
                axis,
                days,
                vec(sum(result.daily_actual_inventory; dims = 1));
                color = mode_colors[mode],
                linewidth = 2,
                linestyle = :dash,
                label = "Julia " * MODE_LABELS_YEAR[mode],
            )
        end
        row < length(sites) && hidexdecorations!(axis; grid = false)
        row == 1 && axislegend(axis; position = :rt, orientation = :horizontal)
    end
    Label(
        figure[0, 1],
        "Seasonal total soil carbon inventory: Fortran and Julia";
        fontsize = 24,
        font = :bold,
    )
    path = joinpath(YEAR_OUTPUT, "seasonal_total_carbon.png")
    save(path, figure)
    return path
end

1 <= YEAR_DAYS <= 365 || error("CLM5BGC_YEAR_DAYS must be between 1 and 365")
isdir(YEAR_BUNDLE) || error("annual bundle not found: $YEAR_BUNDLE")
isdir(INITIAL_BUNDLE) || error("initial bundle not found: $INITIAL_BUNDLE")
mkpath(YEAR_OUTPUT)
sites = selected_sites()
modes = selected_modes()
results = Any[]
for site in sites
    println("loading site=$site days=$YEAR_DAYS")
    fixture = load_year_fixture(site)
    for mode in modes
        println("running site=$site mode=$(typeof(mode)) steps=$(YEAR_DAYS * STEPS_PER_DAY)")
        result = run_year_site(site, mode, fixture)
        push!(results, result)
        println(
            "completed site=$site mode=$(typeof(mode)) elapsed=$(round(result.elapsed; digits = 3))s max_pool_error=$(maximum(result.pool_errors))",
        )
    end
    fixture = nothing
    GC.gc()
end

summary_path = write_year_summary(results)
daily_path = write_daily_errors(results)
monthly_path = write_monthly_summary(results)
error_figure_path = YEAR_MAKE_PLOTS ? plot_seasonal_error_growth(results, sites, modes) : "disabled"
carbon_figure_path = YEAR_MAKE_PLOTS ? plot_seasonal_total_carbon(results, sites, modes) : "disabled"
println("summary=$summary_path")
println("daily=$daily_path")
println("monthly=$monthly_path")
println("error_figure=$error_figure_path")
println("carbon_figure=$carbon_figure_path")
