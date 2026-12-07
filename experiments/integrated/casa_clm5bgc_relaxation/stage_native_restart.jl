#!/usr/bin/env julia

import JSON
import SHA
import ClimaLand

const SITES = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)
const RESTART_SCHEMA = "climaland-casa-clm5bgc-native-restart-bundle-v1"
const VERSIONED_RESTART_SCHEMA = "climaland-casa-clm5bgc-native-restart-bundle-v2"
const INITIALIZATION_RECEIPT_SCHEMA = "climaland-casa-clm5bgc-native-initialization-receipt-v1"
const INITIALIZATION_SITE_SCHEMA = "climaland-casa-clm5bgc-native-initialization-site-v1"
const INITIALIZATION_POLICY = "exact-clm-phase-mass-native-parameter-relaxation-v1"
const APPROVED_CACHE_DIFFERENCE_PATHS = Set((
    "p.drivers.P_liq",
    "p.drivers.P_snow",
    "p.soil.infiltration",
    "p.soil.R_s",
    "p.soil.top_bc.water",
    "p.soil.top_bc.heat",
    "p.soil.top_bc_wvec",
))

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

function write_json(path, value)
    temporary = path * ".tmp"
    open(temporary, "w") do io
        JSON.print(io, value, 2)
        println(io)
    end
    mv(temporary, path; force = true)
    return path
end

function read_first_line(path)
    isfile(path) || return nothing
    return open(path) do io
        readline(io)
    end
end

function memory_snapshot()
    status =
        isfile("/proc/self/status") ? read("/proc/self/status", String) : ""
    rss = match(r"(?m)^VmRSS:\s+(\d+) kB$", status)
    hwm = match(r"(?m)^VmHWM:\s+(\d+) kB$", status)
    cgroup = read_first_line("/proc/self/cgroup")
    relative = isnothing(cgroup) ? nothing : split(cgroup, ":"; limit = 3)[end]
    cgroup_root =
        isnothing(relative) ? nothing :
        normpath(joinpath("/sys/fs/cgroup", lstrip(relative, '/')))
    events_path =
        isnothing(cgroup_root) ? nothing :
        joinpath(cgroup_root, "memory.events")
    events = Dict{String, Int}()
    if !isnothing(events_path) && isfile(events_path)
        for line in readlines(events_path)
            name, value = split(line)
            events[name] = parse(Int, value)
        end
    end
    return Dict(
        "process_rss_kib" => isnothing(rss) ? nothing : parse(Int, rss[1]),
        "process_peak_rss_kib" => isnothing(hwm) ? nothing : parse(Int, hwm[1]),
        "process_memory_units" => "KiB",
        "cgroup_path" => cgroup_root,
        "cgroup_memory_current_bytes" =>
            isnothing(cgroup_root) ? nothing :
            read_first_line(joinpath(cgroup_root, "memory.current")),
        "cgroup_memory_max_bytes" =>
            isnothing(cgroup_root) ? nothing :
            read_first_line(joinpath(cgroup_root, "memory.max")),
        "cgroup_memory_units" => "bytes",
        "cgroup_memory_events" => events,
    )
end

function append_progress(
    path,
    metadata,
    phase;
    site = nothing,
    status = "completed",
    error = nothing,
)
    isnothing(path) && return nothing
    sequence = get(metadata, "sequence", 0) + 1
    metadata["sequence"] = sequence
    metadata["last_phase"] = phase
    metadata["last_site"] = site
    run = Dict(
        key => value for (key, value) in metadata if
        !(key in ("sequence", "last_phase", "last_site"))
    )
    record = Dict(
        "sequence" => sequence,
        "phase" => phase,
        "status" => status,
        "site" => site,
        "process_id" => getpid(),
        "unix_time_seconds" => time(),
        "memory" => memory_snapshot(),
        "run" => run,
        "error" => error,
    )
    open(path, "a") do io
        JSON.print(io, record)
        println(io)
        flush(io)
    end
    return record
end

function record_phase!(path, metadata, after_phase!, phase; site = nothing)
    record = append_progress(path, metadata, phase; site)
    after_phase!(phase, site)
    return record
end


function validate_progress_path(progress_log, output)
    isnothing(progress_log) && return nothing
    progress = normpath(progress_log)
    for directory in (normpath(output), normpath(output * ".tmp"))
        (progress == directory || startswith(progress, directory * "/")) &&
            error("native restart progress log must be outside staged output")
    end
    return progress
end

function begin_atomic_output(output)
    staging = output * ".tmp"
    (ispath(output) || ispath(staging)) &&
        error("refusing to reuse native restart output")
    mkpath(staging)
    return staging
end

function publish_atomic_output(staging, output)
    isdir(staging) || error("native restart staging directory is missing")
    ispath(output) && error("native restart output appeared during staging")
    mv(staging, output)
    isdir(output) || error("native restart output publication failed")
    return output
end

function checked_provider(manifest_path)
    manifest = JSON.parsefile(manifest_path)
    base = dirname(abspath(manifest_path))
    record = manifest["site_provider"]
    path = String(record["path"])
    provider = isabspath(path) ? normpath(path) : normpath(joinpath(base, path))
    isfile(provider) || error("native site provider is missing: $provider")
    expected = lowercase(String(record["sha256"]))
    sha256sum(provider) == expected ||
        error("native site provider checksum mismatch")
    return provider, expected
end

function load_provider(path)
    container = Module(gensym(:CASACLM5BGCNativeRestartProvider))
    Base.include(container, path)
    Base.invokelatest(isdefined, container, :native_year_site_setup) ||
        error("native provider omits native_year_site_setup")
    provider = Base.invokelatest(getfield, container, :native_year_site_setup)
    Base.invokelatest(
        isdefined,
        container,
        :native_year_cache_comparison_setup,
    ) || error("native provider omits native_year_cache_comparison_setup")
    cache_provider = Base.invokelatest(
        getfield,
        container,
        :native_year_cache_comparison_setup,
    )
    return (
        site = (arguments...) -> Base.invokelatest(provider, arguments...),
        cache = (arguments...) ->
            Base.invokelatest(cache_provider, arguments...),
    )
end

function parse_arguments(arguments)
    length(arguments) in (4, 6, 8, 10) || error(
        "usage: stage_native_restart.jl --forcing-manifest PATH [--predecessor-bundle PATH --predecessor-provider-source PATH] [--progress-log PATH] --output DIRECTORY",
    )
    values = Dict(
        arguments[index] => arguments[index + 1] for
        index in 1:2:length(arguments)
    )
    required = Set(("--forcing-manifest", "--output"))
    optional = Set((
        "--predecessor-bundle",
        "--predecessor-provider-source",
        "--progress-log",
    ))
    required ⊆ Set(keys(values)) &&
        Set(keys(values)) ⊆ union(required, optional) ||
        error("unexpected arguments")
    predecessor = get(values, "--predecessor-bundle", nothing)
    predecessor_provider = get(values, "--predecessor-provider-source", nothing)
    isnothing(predecessor) == isnothing(predecessor_provider) || error(
        "predecessor bundle and provider archive must be supplied together",
    )
    return (
        abspath(values["--forcing-manifest"]),
        abspath(values["--output"]),
        isnothing(predecessor) ? nothing : abspath(predecessor),
        isnothing(predecessor_provider) ? nothing :
        abspath(predecessor_provider),
        haskey(values, "--progress-log") ? abspath(values["--progress-log"]) :
        nothing,
    )
end

function validated_predecessor(path)
    predecessor = JSON.parsefile(path)
    predecessor["schema"] == RESTART_SCHEMA ||
        error("predecessor restart bundle schema changed")
    predecessor["site_order"] == collect(SITES) ||
        error("predecessor restart site order changed")
    receipt = predecessor["initialization_receipt"]
    receipt["schema"] == INITIALIZATION_RECEIPT_SCHEMA ||
        error("predecessor initialization receipt schema changed")
    receipt["policy"] == INITIALIZATION_POLICY ||
        error("predecessor initialization policy changed")
    for (records, label) in (
        (predecessor["site_restart"], "restart"),
        (receipt["site"], "initialization receipt"),
    )
        length(records) == length(SITES) ||
            error("predecessor $label site coverage changed")
        sites = [record["site"] for record in records]
        length(unique(sites)) == length(SITES) ||
            error("predecessor $label contains duplicate sites")
        Set(sites) == Set(SITES) ||
            error("predecessor $label site coverage changed")
    end
    base = dirname(path)
    for record in predecessor["site_restart"]
        checkpoint = normpath(joinpath(base, record["path"]))
        isfile(checkpoint) || error("predecessor site restart is missing")
        sha256sum(checkpoint) == record["sha256"] ||
            error("predecessor site restart checksum mismatch")
    end
    forcing = predecessor["forcing_manifest"]
    forcing_path = abspath(String(forcing["path"]))
    isfile(forcing_path) || error("predecessor forcing manifest is missing")
    sha256sum(forcing_path) == forcing["sha256"] ||
        error("predecessor forcing manifest checksum mismatch")
    return predecessor
end

function recovered_predecessor_provider(
    predecessor,
    source_path,
    staging_output,
    output,
)
    legacy = predecessor["site_provider"]
    expected = lowercase(String(legacy["sha256"]))
    isfile(source_path) || error("recovered predecessor provider is missing")
    sha256sum(source_path) == expected ||
        error("recovered predecessor provider checksum mismatch")
    evidence = joinpath(staging_output, "evidence")
    mkpath(evidence)
    archive_path = joinpath(evidence, "predecessor_native_site_provider.jl")
    temporary = archive_path * ".tmp"
    (ispath(archive_path) || ispath(temporary)) &&
        error("refusing to reuse recovered predecessor provider archive")
    cp(source_path, temporary)
    sha256sum(temporary) == expected ||
        error("temporary predecessor provider archive checksum mismatch")
    mv(temporary, archive_path)
    sha256sum(archive_path) == expected ||
        error("predecessor provider archive checksum mismatch")
    return Dict(
        "schema" => "climaland-casa-clm5bgc-recovered-predecessor-source-v1",
        "recovery_method" => "exact_inverse_of_preserved_post_receipt_source_patches",
        "expected_legacy_receipt" => legacy,
        "recovered_source" => Dict("path" => source_path, "sha256" => expected),
        "archive" => Dict(
            "path" => joinpath(
                output,
                "evidence",
                "predecessor_native_site_provider.jl",
            ),
            "sha256" => expected,
        ),
        "legacy_manifest_unmodified" => true,
    )
end

function append_state_bytes!(io, field::ClimaLand.ClimaCore.Fields.Field, path)
    write(io, path)
    values = Array(parent(field))
    write(io, string(size(values)))
    for value in Float64.(values)
        write(io, htol(reinterpret(UInt64, value)))
    end
    return nothing
end

function append_state_bytes!(
    io,
    state::ClimaLand.ClimaCore.Fields.FieldVector,
    path,
)
    for property in propertynames(state)
        append_state_bytes!(io, getproperty(state, property), "$path.$property")
    end
    return nothing
end

function state_canonical_sha256(state)
    io = IOBuffer()
    append_state_bytes!(io, state, "Y")
    return bytes2hex(SHA.sha256(take!(io)))
end

function canonical_values_sha256(values)
    io = IOBuffer()
    for value in Float64.(values)
        write(io, htol(reinterpret(UInt64, value)))
    end
    return bytes2hex(SHA.sha256(take!(io)))
end

function cache_leaf_records(cache)
    records = Dict{String, Any}()
    function visit(value, path)
        if value isa ClimaLand.ClimaCore.Fields.Field
            if eltype(value) <: NamedTuple
                for property in propertynames(value)
                    visit(getproperty(value, property), "$path.$property")
                end
            else
                values = vec(Float64.(Array(parent(value))))
                records[path] = Dict(
                    "values" => values,
                    "sha256" => canonical_values_sha256(values),
                )
            end
        elseif value isa ClimaLand.ClimaCore.Fields.FieldVector ||
               value isa NamedTuple
            for property in propertynames(value)
                visit(getproperty(value, property), "$path.$property")
            end
        end
        return nothing
    end
    visit(cache, "p")
    return records
end

function cache_records_sha256(records)
    io = IOBuffer()
    for path in sort(collect(keys(records)))
        write(io, path)
        write(io, String(records[path]["sha256"]))
    end
    return bytes2hex(SHA.sha256(take!(io)))
end

function cache_record_values(records, path)
    haskey(records, path) ||
        error("cache boundary formula field is missing: $path")
    return Float64.(records[path]["values"])
end

function cache_boundary_formula_receipt(
    predecessor,
    versioned,
    predecessor_liquid_internal_energy,
    versioned_liquid_internal_energy,
)
    paths = (
        P_liq = "p.drivers.P_liq",
        P_snow = "p.drivers.P_snow",
        infiltration = "p.soil.infiltration",
        runoff = "p.soil.R_s",
        water = "p.soil.top_bc.water",
        heat = "p.soil.top_bc.heat",
        vapor = "p.soil.turbulent_fluxes.vapor_flux_liq",
        radiation = "p.soil.R_n",
        latent = "p.soil.turbulent_fluxes.lhf",
        sensible = "p.soil.turbulent_fluxes.shf",
    )
    old = (;
        (
            name => cache_record_values(predecessor, path) for
            (name, path) in pairs(paths)
        )...
    )
    new = (;
        (
            name => cache_record_values(versioned, path) for
            (name, path) in pairs(paths)
        )...
    )
    old_energy = Float64.(predecessor_liquid_internal_energy)
    new_energy = Float64.(versioned_liquid_internal_energy)
    count = length(old.P_liq)
    all(length(values) == count for values in values(old)) ||
        error("predecessor cache boundary formula field coverage changed")
    all(length(values) == count for values in values(new)) ||
        error("versioned cache boundary formula field coverage changed")
    length(old_energy) == count && length(new_energy) == count ||
        error("cache boundary liquid energy coverage changed")

    all(isfinite, vcat(values(old)..., old_energy)) ||
        error("predecessor cache boundary formula inputs are nonfinite")
    all(isfinite, vcat(values(new)..., new_energy)) ||
        error("versioned cache boundary formula inputs are nonfinite")
    isequal(old.vapor, new.vapor) &&
        isequal(old.radiation, new.radiation) &&
        isequal(old.latent, new.latent) &&
        isequal(old.sensible, new.sensible) &&
        isequal(old_energy, new_energy) ||
        error("precipitation sign conversion changed a common boundary term")

    native_precipitation(source) =
        map(value -> iszero(value) ? 0.0 : -value, source)
    isequal(new.P_liq, native_precipitation(old.P_liq)) ||
        error("native liquid precipitation violates the sign conversion")
    isequal(new.P_snow, native_precipitation(old.P_snow)) ||
        error("native snow precipitation violates the sign conversion")

    validate_state(label, state, energy) = begin
        isequal(state.runoff, abs.(state.P_liq .- state.infiltration)) ||
        error("$label surface runoff violates its boundary formula")
        isequal(state.water, state.infiltration .+ state.vapor) ||
        error("$label top boundary water violates its boundary formula")
        expected_heat =
            state.radiation .+ state.latent .+ state.sensible .+
            state.infiltration .* energy
        isequal(state.heat, expected_heat) ||
        error("$label top boundary heat violates its boundary formula")
    end
    validate_state("predecessor", old, old_energy)
    validate_state("versioned", new, new_energy)

    changed = sort([
        path for path in keys(predecessor) if
        predecessor[path]["sha256"] != versioned[path]["sha256"]
    ])
    certifiable = Set((
        paths.P_liq,
        paths.P_snow,
        paths.infiltration,
        paths.runoff,
        paths.water,
        paths.heat,
    ))
    Set(changed) ⊆ certifiable ||
        error("cache changed outside the certified boundary formulas")

    state_receipt(state, energy) = Dict(
        "P_liq_m_s" => state.P_liq,
        "P_snow_m_s" => state.P_snow,
        "infiltration_m_s" => state.infiltration,
        "surface_runoff_m_s" => state.runoff,
        "vapor_flux_liq_m_s" => state.vapor,
        "net_radiation_W_m2" => state.radiation,
        "latent_heat_flux_W_m2" => state.latent,
        "sensible_heat_flux_W_m2" => state.sensible,
        "liquid_internal_energy_J_m3" => energy,
        "top_boundary_water_m_s" => state.water,
        "top_boundary_heat_W_m2" => state.heat,
    )
    delta = Dict(
        String(name) => getproperty(new, name) .- getproperty(old, name) for
        name in keys(old)
    )
    delta["liquid_internal_energy"] = new_energy .- old_energy
    return Dict(
        "accepted" => true,
        "formula" => Dict(
            "native_precipitation" => "source_zero ? +0.0 : -source",
            "surface_runoff" => "R_s = abs(P_liq - infiltration)",
            "top_boundary_water" => "water = infiltration + vapor_flux_liq",
            "top_boundary_heat" => "heat = R_n + lhf + shf + infiltration * liquid_internal_energy",
        ),
        "certified_changed_leaf_paths" => changed,
        "predecessor" => state_receipt(old, old_energy),
        "versioned" => state_receipt(new, new_energy),
        "delta" => delta,
        "predecessor_liquid_internal_energy_J_m3" => old_energy,
        "versioned_liquid_internal_energy_J_m3" => new_energy,
    )
end

function compare_cache_leaf_records(old_records, new_records)
    Set(keys(old_records)) == Set(keys(new_records)) ||
        error("versioned cache leaf coverage changed")
    equal = sort([
        path for path in keys(old_records) if
        old_records[path]["sha256"] == new_records[path]["sha256"]
    ])
    different = sort([
        path for path in keys(old_records) if
        old_records[path]["sha256"] != new_records[path]["sha256"]
    ])
    unapproved =
        sort(collect(setdiff(Set(different), APPROVED_CACHE_DIFFERENCE_PATHS)))
    isempty(unapproved) || error(
        "versioned forcing changed an unapproved cache field: " *
        JSON.json(
            Dict(
                "unapproved_difference_paths" => unapproved,
                "unapproved_difference" => [
                    Dict(
                        "path" => path,
                        "predecessor" => old_records[path],
                        "versioned" => new_records[path],
                    ) for path in unapproved
                ],
            ),
        ),
    )
    return Dict(
        "predecessor_cache_sha256" => cache_records_sha256(old_records),
        "versioned_cache_sha256" => cache_records_sha256(new_records),
        "equal_leaf_paths" => equal,
        "equal_leaf" => [
            Dict("path" => path, "sha256" => old_records[path]["sha256"])
            for path in equal
        ],
        "different_leaf_paths" => different,
        "approved_difference_paths" =>
            sort(collect(APPROVED_CACHE_DIFFERENCE_PATHS)),
        "difference" => [
            Dict(
                "path" => path,
                "predecessor" => old_records[path],
                "versioned" => new_records[path],
            ) for path in different
        ],
    )
end

function compare_rebuilt_caches!(
    cache_provider,
    site,
    predecessor_forcing,
    forcing_manifest,
)
    comparison = cache_provider(site, predecessor_forcing, forcing_manifest)
    old = comparison.predecessor
    new = comparison.versioned
    try
        old_Y, old_p, _ = ClimaLand.initialize(old.model)
        new_Y, new_p, _ = ClimaLand.initialize(new.model)
        Base.invokelatest(old.initialize!, old_Y)
        Base.invokelatest(new.initialize!, new_Y)
        old_Y == new_Y || error("cache comparison initial state changed")
        Base.invokelatest(
            ClimaLand.make_set_initial_cache(old.model),
            old_p,
            old_Y,
            0.0,
        )
        Base.invokelatest(
            ClimaLand.make_set_initial_cache(new.model),
            new_p,
            new_Y,
            0.0,
        )
        old_records = cache_leaf_records(old_p)
        new_records = cache_leaf_records(new_p)
        result = compare_cache_leaf_records(old_records, new_records)
        liquid_internal_energy(setup, p) = begin
            earth = setup.model.soil.parameters.earth_param_set
            temperature = vec(Array(parent(p.drivers.T)))
            return [
                Float64(
                    ClimaLand.Soil.volumetric_internal_energy_liq(T, earth),
                ) for T in temperature
            ]
        end
        boundary_formula_receipt =
            isempty(result["different_leaf_paths"]) ?
            Dict(
                "accepted" => true,
                "certified_changed_leaf_paths" => String[],
                "status" => "not_applicable_bitwise_equal_cache",
            ) :
            cache_boundary_formula_receipt(
                old_records,
                new_records,
                liquid_internal_energy(old, old_p),
                liquid_internal_energy(new, new_p),
            )
        merge!(
            result,
            Dict(
                "site" => site,
                "time_seconds" => 0,
                "prognostic_state_bitwise_equal" => true,
                "boundary_formula_receipt" => boundary_formula_receipt,
            ),
        )
        return result
    finally
        hasproperty(old, :close!) && Base.invokelatest(old.close!)
        hasproperty(new, :close!) && Base.invokelatest(new.close!)
    end
end

function checkpoint_path(directory)
    matches =
        filter(path -> endswith(path, ".hdf5"), readdir(directory; join = true))
    length(matches) == 1 || error("native checkpoint output is incomplete")
    return only(matches)
end

function stage_site!(provider, site, forcing_manifest, output)
    setup = provider(site, forcing_manifest, Dict{String, Any}())
    hasproperty(setup, :model) || error("native setup omits model")
    hasproperty(setup, :initialize!) || error("native setup omits initialize!")
    hasproperty(setup, :initialization_receipt) ||
        error("native setup omits initialization receipt")
    close! = hasproperty(setup, :close!) ? setup.close! : () -> nothing
    try
        model = setup.model
        model isa ClimaLand.CASAPlantEnergyHydrologyCLM5BGCSoilModel ||
            error("native setup returns the wrong model family")
        Y, p, _ = ClimaLand.initialize(model)
        setup.initialize!(Y)
        ClimaLand.make_set_initial_cache(model)(p, Y, 0.0)
        directory = joinpath(output, site)
        mkpath(directory)
        ClimaLand.save_checkpoint(Y, 0.0, directory; model)
        checkpoint = checkpoint_path(directory)
        restarted, time = ClimaLand.read_checkpoint(checkpoint; model)
        time == 0.0 || error("initial native restart time changed")
        restarted == Y ||
            error("initial native restart round trip changed state")
        receipt = Base.invokelatest(setup.initialization_receipt, Y, p)
        receipt["schema"] == INITIALIZATION_SITE_SCHEMA ||
            error("native initialization site receipt schema changed")
        receipt["policy"] == INITIALIZATION_POLICY ||
            error("native initialization policy changed")
        receipt["site"] == site ||
            error("native initialization receipt site changed")
        return (
            restart = Dict{String, Any}(
                "site" => site,
                "path" => relpath(checkpoint, output),
                "sha256" => sha256sum(checkpoint),
                "state_canonical_sha256" => state_canonical_sha256(Y),
            ),
            receipt,
        )
    finally
        close!()
    end
end

function main(arguments = ARGS; after_phase! = (_phase, _site) -> nothing)
    forcing_manifest,
    output,
    predecessor_path,
    predecessor_provider_path,
    progress_log = parse_arguments(arguments)
    predecessor =
        isnothing(predecessor_path) ? nothing :
        validated_predecessor(predecessor_path)
    if !isnothing(progress_log)
        validate_progress_path(progress_log, output)
        (ispath(progress_log) || ispath(progress_log * ".tmp")) &&
            error("refusing to reuse native restart progress log")
    end
    metadata = Dict(
        "command" => vcat(
            Base.julia_cmd().exec,
            [abspath(@__FILE__)],
            String.(arguments),
        ),
        "julia_version" => string(VERSION),
        "julia_project" => Base.active_project(),
        "julia_project_sha256" =>
            isnothing(Base.active_project()) ? nothing :
            sha256sum(Base.active_project()),
        "input_sha256" => Dict(
            "forcing_manifest" => sha256sum(forcing_manifest),
            "predecessor_bundle" =>
                isnothing(predecessor_path) ? nothing :
                sha256sum(predecessor_path),
            "predecessor_provider_source" =>
                isnothing(predecessor_provider_path) ? nothing :
                sha256sum(predecessor_provider_path),
        ),
    )
    try
        record_phase!(
            progress_log,
            metadata,
            after_phase!,
            "preflight_accepted",
        )
        staging_output = begin_atomic_output(output)
        record_phase!(
            progress_log,
            metadata,
            after_phase!,
            "staging_directory_created",
        )
        provider_path, provider_sha = checked_provider(forcing_manifest)
        provider = load_provider(provider_path)
        record_phase!(progress_log, metadata, after_phase!, "provider_loaded")
        staged = Any[]
        for site in SITES
            record = Base.invokelatest(
                stage_site!,
                provider.site,
                site,
                forcing_manifest,
                staging_output,
            )
            push!(staged, record)
            record_phase!(
                progress_log,
                metadata,
                after_phase!,
                "site_staged";
                site,
            )
        end
        restarts = [record.restart for record in staged]
        receipts = [record.receipt for record in staged]
        bundle = Dict(
            "schema" =>
                isnothing(predecessor_path) ? RESTART_SCHEMA :
                VERSIONED_RESTART_SCHEMA,
            "site_order" => collect(SITES),
            "time_seconds" => 0,
            "contains_active_layer_memory" => true,
            "forcing_manifest" => Dict(
                "path" => forcing_manifest,
                "sha256" => sha256sum(forcing_manifest),
            ),
            "site_provider" =>
                Dict("path" => provider_path, "sha256" => provider_sha),
            "initialization_receipt" => Dict(
                "schema" => INITIALIZATION_RECEIPT_SCHEMA,
                "policy" => INITIALIZATION_POLICY,
                "forcing_manifest_sha256" => sha256sum(forcing_manifest),
                "liquid_mapping" => "H2OSOI_LIQ / (liquid density * layer thickness) -> soil.ϑ_l",
                "ice_mapping" => "H2OSOI_ICE / (ice density * layer thickness) -> soil.θ_i",
                "energy_mapping" => "source temperature with runtime physical liquid phase partition",
                "pressure_mapping" => "not preserved; pressure relaxes under pinned native soil parameters",
                "site" => receipts,
            ),
            "site_restart" => restarts,
        )
        if !isnothing(predecessor_path)
            recovered_provider = recovered_predecessor_provider(
                predecessor,
                predecessor_provider_path,
                staging_output,
                output,
            )
            record_phase!(
                progress_log,
                metadata,
                after_phase!,
                "predecessor_provider_archived",
            )
            old_base = dirname(predecessor_path)
            old_records = Dict(
                record["site"] => record for
                record in predecessor["site_restart"]
            )
            old_receipts = Dict(
                record["site"] => record for
                record in predecessor["initialization_receipt"]["site"]
            )
            for (record, staged_record) in zip(restarts, staged)
                site = record["site"]
                old_path =
                    normpath(joinpath(old_base, old_records[site]["path"]))
                setup =
                    provider.site(site, forcing_manifest, Dict{String, Any}())
                try
                    old_state, old_time =
                        ClimaLand.read_checkpoint(old_path; model = setup.model)
                    new_path = joinpath(staging_output, record["path"])
                    new_state, new_time =
                        ClimaLand.read_checkpoint(new_path; model = setup.model)
                    old_time == new_time == 0.0 ||
                        error("versioned restart time changed")
                    old_state == new_state ||
                        error("versioned restart prognostic state changed")
                    old_digest = state_canonical_sha256(old_state)
                    new_digest = state_canonical_sha256(new_state)
                    old_digest ==
                    new_digest ==
                    record["state_canonical_sha256"] ||
                        error("versioned restart state digest changed")
                    record["predecessor"] = Dict(
                        "path" => abspath(old_path),
                        "sha256" => sha256sum(old_path),
                    )
                    record["bitwise_initial_state_equal"] = true
                    old_receipts[site] == staged_record.receipt ||
                        error("versioned initialization receipt changed")
                    record["initialization_receipt_equal"] = true
                    record_phase!(
                        progress_log,
                        metadata,
                        after_phase!,
                        "state_equality_verified";
                        site,
                    )
                finally
                    hasproperty(setup, :close!) &&
                        Base.invokelatest(setup.close!)
                end
            end
            manifest = JSON.parsefile(forcing_manifest)
            bundle["predecessor_restart_bundle"] = Dict(
                "path" => predecessor_path,
                "sha256" => sha256sum(predecessor_path),
            )
            bundle["precipitation_sign_conversion"] =
                manifest["precipitation_sign_conversion"]
            predecessor_forcing = predecessor["forcing_manifest"]
            predecessor_forcing_path =
                abspath(String(predecessor_forcing["path"]))
            bundle["predecessor_forcing_manifest"] = Dict(
                "path" => predecessor_forcing_path,
                "sha256" => predecessor_forcing["sha256"],
            )
            bundle["predecessor_site_provider_receipt"] =
                predecessor["site_provider"]
            bundle["recovered_exact_predecessor_source"] = recovered_provider
            bundle["initialization_receipt_predecessor_equal"] = true
            bundle["rebuilt_cache_comparison"] = [
                begin
                    comparison = compare_rebuilt_caches!(
                        provider.cache,
                        site,
                        predecessor_forcing_path,
                        forcing_manifest,
                    )
                    GC.gc(true)
                    record_phase!(
                        progress_log,
                        metadata,
                        after_phase!,
                        "cache_compared";
                        site,
                    )
                    comparison
                end for site in SITES
            ]
            bundle["cache_policy"] = Dict(
                "checkpoint_contents" => "prognostic_state_only",
                "cache_restore" => "rebuilt_from_prognostic_state_and_v2_forcing",
                "forcing_independent_cache_fields" => "must_remain_bitwise_equal",
                "approved_cache_difference" => "precipitation_driver_and_atmospheric_top_boundary_sign_only",
                "predecessor_model_source_sha256" =>
                    recovered_provider["archive"]["sha256"],
                "comparison_implementation_sha256" => provider_sha,
            )
        end
        staged_path = write_json(
            joinpath(staging_output, "native_restart_bundle.json"),
            bundle,
        )
        JSON.parsefile(staged_path) == bundle ||
            error("native restart bundle round trip changed")
        record_phase!(progress_log, metadata, after_phase!, "bundle_validated")
        publish_atomic_output(staging_output, output)
        record_phase!(progress_log, metadata, after_phase!, "output_published")
        path = joinpath(output, "native_restart_bundle.json")
        println(path)
        println(sha256sum(path))
        return 0
    catch exception
        append_progress(
            progress_log,
            metadata,
            "failure";
            status = "failed",
            error = Dict(
                "type" => string(typeof(exception)),
                "message" => sprint(showerror, exception),
                "after_phase" => get(metadata, "last_phase", nothing),
                "after_site" => get(metadata, "last_site", nothing),
            ),
        )
        rethrow()
    end
end

abspath(PROGRAM_FILE) == abspath(@__FILE__) && exit(main())
