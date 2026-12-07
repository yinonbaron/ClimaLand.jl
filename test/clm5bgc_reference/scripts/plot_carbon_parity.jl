using CairoMakie
import ClimaLand
using Printf

include(joinpath(pwd(), "test/standalone/Soil/Biogeochemistry/clm5bgc_parity.jl"))

const POOL_LABELS = (
    "Metabolic litter",
    "Cellulose litter",
    "Lignin litter",
    "Coarse woody debris",
    "Active soil",
    "Slow soil",
    "Passive soil",
)
const SITE_LABELS = Dict(
    :temperate_freezethaw => "Temperate freeze–thaw",
    :semiarid_drydown => "Semiarid drydown",
    :wet_tropical => "Wet tropical",
    :boreal_permafrost => "Boreal permafrost",
)

function initialize_fixture_state(model, fixture)
    Y, p, _ = ClimaLand.initialize(model)
    state = getproperty(Y, ClimaLand.name(model))
    for variable in ClimaLand.prognostic_vars(model)
        vec(parent(getproperty(state, variable))) .= fixture.initial_state[variable]
    end
    ClimaLand.make_set_initial_cache(model)(p, Y, first(fixture.times))
    return Y, p
end

column_integral(values_bottom_up, thicknesses) =
    sum(reverse(values_bottom_up) .* thicknesses)
column_integral_top_down(values, thicknesses) = sum(values .* thicknesses)

function run_site(site)
    fixture = load_carbon_fixture(site)
    cursor = FixtureCursor(1)
    model = make_fixture_model(site, fixture, ClimaLand.LegacyDaily(), cursor)
    Y, p = initialize_fixture_state(model, fixture)
    step! = CLM5BGC.make_legacy_step(model)
    nsteps = length(fixture.times) - 1
    julia_pools = zeros(CLM5BGC.N_POOLS, nsteps + 1)
    for (pool, variable) in enumerate(POOL_VARIABLES)
        values = vec(Array(parent(getproperty(Y.clm5bgc_soil, variable))))
        julia_pools[pool, 1] = column_integral(values, fixture.thicknesses)
    end
    julia_hr = zeros(nsteps)
    for step in 1:nsteps
        dt = fixture.times[step + 1] - fixture.times[step]
        cursor.step = step
        step!(Y, p, fixture.times[step] + dt, dt)
        for (pool, variable) in enumerate(POOL_VARIABLES)
            values = vec(Array(parent(getproperty(Y.clm5bgc_soil, variable))))
            julia_pools[pool, step + 1] =
                column_integral(values, fixture.thicknesses)
        end
        hr = reverse(vec(Array(parent(p.clm5bgc_soil.heterotrophic_respiration))))
        julia_hr[step] = column_integral_top_down(hr, fixture.thicknesses)
    end

    fortran_pools = zeros(CLM5BGC.N_POOLS, nsteps + 1)
    for (pool, variable) in enumerate(POOL_VARIABLES)
        for step in 1:(nsteps + 1)
            fortran_pools[pool, step] = column_integral(
                fixture.reference[variable][step],
                fixture.thicknesses,
            )
        end
    end
    fortran_hr = [
        column_integral_top_down(fixture.respiration[:, step], fixture.thicknesses)
        for step in 1:nsteps
    ]
    return (; fixture, fortran_pools, julia_pools, fortran_hr, julia_hr)
end

results = Dict(site => run_site(site) for site in FIXTURE_SITES)
figure = Figure(size = (3600, 1900), fontsize = 18)
reference_color = RGBf(0.05, 0.28, 0.55)
julia_color = RGBf(0.88, 0.34, 0.08)

Legend(
    figure[0, 1:8],
    [
        LineElement(color = reference_color, linewidth = 4, marker = :circle),
        LineElement(
            color = julia_color,
            linewidth = 3,
            linestyle = :dash,
            marker = :xcross,
        ),
    ],
    ["Fortran CLM5BGC reference", "Julia Legacy implementation"],
    orientation = :horizontal,
    tellwidth = false,
    framevisible = false,
)
Label(
    figure[-1, 1:8],
    "CLM5BGC carbon-only trajectory: Fortran reference vs Julia implementation",
    fontsize = 32,
    font = :bold,
    tellwidth = false,
)

for (row, site) in enumerate(FIXTURE_SITES)
    result = results[site]
    pool_time = result.fixture.times ./ 3600
    hr_time = result.fixture.times[2:end] ./ 3600
    Label(
        figure[row, 0],
        SITE_LABELS[site],
        rotation = π / 2,
        fontsize = 23,
        font = :bold,
        tellheight = false,
    )
    for column in 1:8
        is_hr = column == 8
        title =
            row == 1 ?
            (is_hr ? "Heterotrophic respiration" : POOL_LABELS[column]) : ""
        ylabel = column == 1 ? "kg C m⁻²" : is_hr ? "μg C m⁻² s⁻¹" : ""
        axis = Axis(
            figure[row, column];
            title,
            xlabel = row == length(FIXTURE_SITES) ? "time (hours)" : "",
            ylabel,
            titlesize = 19,
            xgridvisible = false,
            ygridvisible = true,
            ygridcolor = (:gray, 0.18),
        )
        if is_hr
            scale = 1e9
            reference = result.fortran_hr .* scale
            julia = result.julia_hr .* scale
            time = hr_time
        else
            reference = vec(result.fortran_pools[column, :])
            julia = vec(result.julia_pools[column, :])
            time = pool_time
        end
        lines!(axis, time, reference; color = reference_color, linewidth = 4)
        scatter!(
            axis,
            time,
            reference;
            color = reference_color,
            marker = :circle,
            markersize = 10,
        )
        lines!(
            axis,
            time,
            julia;
            color = julia_color,
            linewidth = 3,
            linestyle = :dash,
        )
        scatter!(
            axis,
            time,
            julia;
            color = julia_color,
            marker = :xcross,
            markersize = 13,
        )
        combined = vcat(reference, julia)
        observed_minimum, observed_maximum = extrema(combined)
        observed_span = observed_maximum - observed_minimum
        magnitude = maximum(abs, combined)
        minimum_span = max(1e-6 * magnitude, 1e-12)
        display_span = max(observed_span, minimum_span)
        midpoint = (observed_minimum + observed_maximum) / 2
        ylims!(
            axis,
            midpoint - 0.6 * display_span,
            midpoint + 0.6 * display_span,
        )
        maximum_error = maximum(abs.(julia .- reference))
        text!(
            axis,
            0.04,
            0.95;
            text = "max |Δ| = $(@sprintf("%.3e", maximum_error))",
            space = :relative,
            align = (:left, :top),
            fontsize = 12,
            color = :gray30,
        )
        row < length(FIXTURE_SITES) && hidexdecorations!(axis; grid = false)
    end
end

colgap!(figure.layout, 12)
rowgap!(figure.layout, 16)
output = get(
    ENV,
    "CLM5BGC_PLOT",
    joinpath(pwd(), "clm5bgc_fortran_julia_timeseries.png"),
)
save(output, figure; px_per_unit = 1)
println(output)
