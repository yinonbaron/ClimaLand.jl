module CASALitterTape

import NCDatasets
import SHA
import TOML
import ClimaLand
import ClimaTimeSteppers as CTS

export BundleEntry,
    LitterTapeData,
    LitterTapeMetadata,
    LitterTapeProvenance,
    ProvenanceFile,
    sha256sum,
    generate_litter_tape,
    validate_litter_tape,
    validate_litter_tape_bundle,
    validate_litter_tape_data,
    write_bundle_manifest,
    write_litter_tape

const SCHEMA_NAME = "climaland-casa-clm5bgc-litter-tape"
const SCHEMA_VERSION = 1
const SOURCE_NAMES = ("leaf", "wood", "fine_root")
const POOL_NAMES = (
    "metabolic_litter",
    "cellulose_litter",
    "lignin_litter",
    "coarse_woody_debris",
    "active_soil",
    "slow_soil",
    "passive_soil",
)
const FOUR_REFERENCE_SITE_ORDER = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)
const FOUR_REFERENCE_SITES = Set(FOUR_REFERENCE_SITE_ORDER)
const SHA256_PATTERN = r"^[0-9a-f]{64}$"
const FORWARD_EULER = CTS.ExplicitAlgorithm(
    CTS.ExplicitTableau(;
        a = zeros(Int, 1, 1),
        b = ones(Int, 1),
        c = zeros(Int, 1),
    ),
)

"A source file and its recorded SHA-256 digest."
struct ProvenanceFile
    source::String
    sha256::String

    function ProvenanceFile(source, sha256)
        normalized = lowercase(String(sha256))
        occursin(SHA256_PATTERN, normalized) || throw(
            ArgumentError("provenance SHA-256 must contain 64 hex digits"),
        )
        isempty(String(source)) &&
            throw(ArgumentError("provenance source must not be empty"))
        return new(String(source), normalized)
    end
end

"Inputs needed to reproduce a CASA litter tape."
struct LitterTapeProvenance
    initial_checkpoint::ProvenanceFile
    forcing::Vector{ProvenanceFile}
    calendar_alignment::String

    function LitterTapeProvenance(
        initial_checkpoint,
        forcing,
        calendar_alignment,
    )
        isempty(forcing) &&
            throw(ArgumentError("at least one forcing source is required"))
        isempty(String(calendar_alignment)) &&
            throw(ArgumentError("calendar alignment must not be empty"))
        return new(
            initial_checkpoint,
            collect(ProvenanceFile, forcing),
            String(calendar_alignment),
        )
    end
end

"Site and policy metadata common to every record in one tape."
Base.@kwdef struct LitterTapeMetadata
    site_id::String
    calendar::String = "365_day"
    interval_seconds::Float64 = 1800.0
    layer_geometry::String
    bedrock_layer::Int
    temporal_semantics::String
    receiver_policy::String
end

"The complete accepted CASA-to-CLM boundary for one site."
struct LitterTapeData{T <: AbstractFloat}
    timestep_end::Vector{T}
    layer_thickness::Vector{T}
    active_layer::Vector{Bool}
    surface_litter_flux::Matrix{T}
    mapped_transported_carbon_input::Array{T, 4}
    transported_carbon_input::Array{T, 3}
    direct_carbon_input::Array{T, 3}
    root_exudation::Vector{T}

    function LitterTapeData(
        timestep_end,
        layer_thickness,
        active_layer,
        surface_litter_flux,
        mapped_transported_carbon_input,
        transported_carbon_input,
        direct_carbon_input,
        root_exudation,
    )
        T = promote_type(
            eltype(timestep_end),
            eltype(layer_thickness),
            eltype(surface_litter_flux),
            eltype(mapped_transported_carbon_input),
            eltype(transported_carbon_input),
            eltype(direct_carbon_input),
            eltype(root_exudation),
        )
        T <: AbstractFloat ||
            throw(ArgumentError("litter tape values must be floating point"))
        return new{T}(
            collect(T, timestep_end),
            collect(T, layer_thickness),
            collect(Bool, active_layer),
            Matrix{T}(surface_litter_flux),
            Array{T, 4}(mapped_transported_carbon_input),
            Array{T, 3}(transported_carbon_input),
            Array{T, 3}(direct_carbon_input),
            collect(T, root_exudation),
        )
    end
end

"One site tape and the digest recorded in the bundle manifest."
struct BundleEntry
    site_id::String
    path::String
    sha256::String

    function BundleEntry(site_id, path, sha256)
        normalized = lowercase(String(sha256))
        occursin(SHA256_PATTERN, normalized) ||
            throw(ArgumentError("bundle SHA-256 must contain 64 hex digits"))
        return new(String(site_id), String(path), normalized)
    end
end

struct ValidationReport
    valid::Bool
    errors::Vector{String}
end

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

function expected_shapes(data::LitterTapeData)
    nlayer = length(data.layer_thickness)
    nrecord = length(data.timestep_end)
    return (;
        surface = (length(SOURCE_NAMES), nrecord),
        mapped = (nlayer, length(POOL_NAMES), length(SOURCE_NAMES), nrecord),
        pools = (nlayer, length(POOL_NAMES), nrecord),
        exudation = nrecord,
    )
end

function column_integral(data::LitterTapeData, source, record)
    total = zero(eltype(data.layer_thickness))
    for layer in eachindex(data.layer_thickness), pool in eachindex(POOL_NAMES)
        total +=
            data.mapped_transported_carbon_input[layer, pool, source, record] *
            data.layer_thickness[layer]
    end
    return total
end

"Validate the scientific boundary before any tape is written."
function validate_litter_tape_data(data::LitterTapeData)
    shapes = expected_shapes(data)
    size(data.surface_litter_flux) == shapes.surface ||
        throw(ArgumentError("surface litter flux dimensions are invalid"))
    size(data.mapped_transported_carbon_input) == shapes.mapped ||
        throw(ArgumentError("mapped transported input dimensions are invalid"))
    size(data.transported_carbon_input) == shapes.pools ||
        throw(ArgumentError("transported input dimensions are invalid"))
    size(data.direct_carbon_input) == shapes.pools ||
        throw(ArgumentError("direct input dimensions are invalid"))
    length(data.root_exudation) == shapes.exudation ||
        throw(ArgumentError("root exudation dimensions are invalid"))
    length(data.active_layer) == length(data.layer_thickness) ||
        throw(ArgumentError("active-layer mask dimensions are invalid"))
    isempty(data.timestep_end) &&
        throw(ArgumentError("litter tape must contain at least one record"))
    all(isfinite, data.timestep_end) ||
        throw(ArgumentError("timestep endpoints must be finite"))
    all(diff(data.timestep_end) .> zero(eltype(data.timestep_end))) ||
        throw(ArgumentError("timestep endpoints must be strictly increasing"))
    all(x -> isfinite(x) && x > zero(x), data.layer_thickness) ||
        throw(ArgumentError("layer thicknesses must be finite and positive"))
    all(isfinite, data.surface_litter_flux) ||
        throw(ArgumentError("surface litter fluxes must be finite"))
    all(x -> x >= zero(x), data.surface_litter_flux) ||
        throw(ArgumentError("surface litter fluxes must be nonnegative"))
    all(isfinite, data.mapped_transported_carbon_input) ||
        throw(ArgumentError("mapped transported inputs must be finite"))
    all(iszero, data.direct_carbon_input) ||
        throw(ArgumentError("direct carbon input must be identically zero"))
    all(iszero, data.root_exudation) ||
        throw(ArgumentError("root exudation must be identically zero"))

    for layer in eachindex(data.active_layer)
        if !data.active_layer[layer] &&
           !all(iszero, data.mapped_transported_carbon_input[layer, :, :, :])
            throw(ArgumentError("mapped input cannot populate excluded layers"))
        end
    end
    for record in axes(data.mapped_transported_carbon_input, 4),
        source in axes(data.mapped_transported_carbon_input, 3)

        expected = data.surface_litter_flux[source, record]
        actual = column_integral(data, source, record)
        machine_epsilon = eps(eltype(data.layer_thickness))
        tolerance =
            128 *
            machine_epsilon *
            max(abs(actual), abs(expected), machine_epsilon)
        isapprox(
            actual,
            expected;
            rtol = 128 * machine_epsilon,
            atol = tolerance,
        ) || throw(
            ArgumentError("mapped input does not conserve surface litter flux"),
        )
    end
    for record in axes(data.transported_carbon_input, 3),
        pool in axes(data.transported_carbon_input, 2),
        layer in axes(data.transported_carbon_input, 1)

        expected =
            sum(data.mapped_transported_carbon_input[layer, pool, :, record])
        actual = data.transported_carbon_input[layer, pool, record]
        actual == expected || throw(
            ArgumentError("transported input is not the sum of mapped routes"),
        )
    end
    return nothing
end

function validate_metadata(metadata::LitterTapeMetadata, data::LitterTapeData)
    isempty(metadata.site_id) &&
        throw(ArgumentError("site ID must not be empty"))
    metadata.calendar == "365_day" ||
        throw(ArgumentError("CASA litter tapes require a 365_day calendar"))
    metadata.interval_seconds > 0 ||
        throw(ArgumentError("interval_seconds must be positive"))
    metadata.bedrock_layer == count(data.active_layer) || throw(
        ArgumentError("bedrock layer must equal the number of active layers"),
    )
    all(data.active_layer[1:(metadata.bedrock_layer)]) || throw(
        ArgumentError("active layers must be contiguous from the surface"),
    )
    all(.!data.active_layer[(metadata.bedrock_layer + 1):end]) ||
        throw(ArgumentError("layers below bedrock must be excluded"))
    first(data.timestep_end) == metadata.interval_seconds || throw(
        ArgumentError("the first record must end after one declared interval"),
    )
    all(diff(data.timestep_end) .== metadata.interval_seconds) || throw(
        ArgumentError("records must form a gap-free fixed-interval chronology"),
    )
    return nothing
end

function point_turnover_snapshot(p)
    fluxes = p.casa_plant.carbon_fluxes[]
    FT = eltype(fluxes)
    return ClimaLand.CASATurnoverSnapshot{FT}(;
        leaf = fluxes[8],
        wood = fluxes[9],
        fine_root = fluxes[10],
        root_exudate = fluxes[20],
    )
end

function source_snapshot(snapshot, source)
    zero_flux = zero(snapshot.leaf)
    FT = typeof(snapshot.leaf)
    return ClimaLand.CASATurnoverSnapshot{FT}(;
        leaf = source == 1 ? snapshot.leaf : zero_flux,
        wood = source == 2 ? snapshot.wood : zero_flux,
        fine_root = source == 3 ? snapshot.fine_root : zero_flux,
        root_exudate = zero_flux,
    )
end

function map_source_resolved!(destination, adapter, snapshot, record)
    surface = (snapshot.leaf, snapshot.wood, snapshot.fine_root)
    for source in eachindex(SOURCE_NAMES)
        ClimaLand.map_casa_litter!(adapter, source_snapshot(snapshot, source))
        destination[:, :, source, record] .=
            permutedims(adapter.volumetric_flux)
    end
    ClimaLand.map_casa_litter!(adapter, snapshot)
    return surface
end

"""
    generate_litter_tape(path, model, adapter; ...)

Advance a single-point public CASA model through its declared 1800-second
fixed-interval lifecycle and record the accepted CLM litter-adapter boundary.
`initialize_state!` sets the independently validated pre-historical state and
`update_forcing!` updates held drivers before each start-state snapshot.
"""
function generate_litter_tape(
    path,
    model,
    adapter;
    metadata::LitterTapeMetadata,
    provenance::LitterTapeProvenance,
    nsteps::Int,
    initialize_state!,
    update_forcing! = _ -> nothing,
)
    nsteps > 0 || throw(ArgumentError("nsteps must be positive"))
    model.configuration isa ClimaLand.Soil.Biogeochemistry.CarbonOnly || throw(
        ArgumentError("CASA litter tapes require the carbon-only plant model"),
    )
    mode = model.temporal_mode
    interval = ClimaLand.Vegetation.CASA.transition_interval(mode)
    interval == metadata.interval_seconds ||
        throw(ArgumentError("model and tape intervals must match"))
    interval == 1800 || throw(
        ArgumentError("CASA-CLM litter tapes require a 1800-second interval"),
    )
    mode isa ClimaLand.Vegetation.CASA.FixedInterval || throw(
        ArgumentError("CASA-CLM litter tapes require fixed-interval CASA"),
    )

    layer_thickness = collect(Float64, adapter.layer_thicknesses)
    nlayer = length(layer_thickness)
    1 <= adapter.bedrock_layer <= nlayer ||
        throw(ArgumentError("adapter bedrock layer is outside its geometry"))
    active_layer = collect((1:nlayer) .<= adapter.bedrock_layer)
    metadata.bedrock_layer == adapter.bedrock_layer ||
        throw(ArgumentError("metadata and adapter bedrock layers must match"))

    Y, p, _ = ClimaLand.initialize(model)
    initialize_state!(Y)
    set_cache! = ClimaLand.make_set_initial_cache(model)
    set_cache!(p, Y, 0.0)
    tendency! = ClimaLand.make_exp_tendency(model)
    problem = CTS.ODEProblem(
        CTS.ClimaODEFunction((T_exp!) = tendency!),
        Y,
        (0.0, nsteps * interval),
        p,
    )
    integrator =
        CTS.init(problem, FORWARD_EULER; dt = interval, save_everystep = false)

    timestep_end = collect(interval:interval:(nsteps * interval))
    surface_litter_flux = zeros(Float64, length(SOURCE_NAMES), nsteps)
    mapped =
        zeros(Float64, nlayer, length(POOL_NAMES), length(SOURCE_NAMES), nsteps)
    root_exudation = zeros(Float64, nsteps)
    for record in 1:nsteps
        update_forcing!(integrator.t)
        set_cache!(integrator.p, integrator.u, integrator.t)
        snapshot = point_turnover_snapshot(integrator.p)
        root_exudation[record] = snapshot.root_exudate
        surface_litter_flux[:, record] .=
            map_source_resolved!(mapped, adapter, snapshot, record)
        CTS.step!(integrator)
    end
    transported = dropdims(sum(mapped; dims = 3); dims = 3)
    direct = zeros(size(transported))
    data = LitterTapeData(
        timestep_end,
        layer_thickness,
        active_layer,
        surface_litter_flux,
        mapped,
        transported,
        direct,
        root_exudation,
    )
    return write_litter_tape(path, data, metadata, provenance)
end

function define_variable(dataset, name, dimensions, units, long_name)
    variable = NCDatasets.defVar(dataset, name, Float64, dimensions)
    variable.attrib["units"] = units
    variable.attrib["long_name"] = long_name
    return variable
end

"Write one deterministic, self-describing CASA litter tape."
function write_litter_tape(
    path,
    data::LitterTapeData,
    metadata::LitterTapeMetadata,
    provenance::LitterTapeProvenance,
)
    validate_litter_tape_data(data)
    validate_metadata(metadata, data)
    mkpath(dirname(path))
    NCDatasets.NCDataset(path, "c"; format = :netcdf4) do dataset
        dataset.attrib["schema"] = SCHEMA_NAME
        dataset.attrib["schema_version"] = Int32(SCHEMA_VERSION)
        dataset.attrib["site_id"] = metadata.site_id
        dataset.attrib["calendar"] = metadata.calendar
        dataset.attrib["interval_seconds"] = metadata.interval_seconds
        dataset.attrib["layer_geometry"] = metadata.layer_geometry
        dataset.attrib["bedrock_layer"] = Int32(metadata.bedrock_layer)
        dataset.attrib["temporal_semantics"] = metadata.temporal_semantics
        dataset.attrib["receiver_policy"] = metadata.receiver_policy
        dataset.attrib["source_names"] = join(SOURCE_NAMES, ",")
        dataset.attrib["pool_names"] = join(POOL_NAMES, ",")
        dataset.attrib["initial_checkpoint_source"] =
            provenance.initial_checkpoint.source
        dataset.attrib["initial_checkpoint_sha256"] =
            provenance.initial_checkpoint.sha256
        dataset.attrib["calendar_alignment"] = provenance.calendar_alignment
        dataset.attrib["forcing_count"] = Int32(length(provenance.forcing))
        for (index, forcing) in enumerate(provenance.forcing)
            dataset.attrib["forcing_$(index)_source"] = forcing.source
            dataset.attrib["forcing_$(index)_sha256"] = forcing.sha256
        end

        NCDatasets.defDim(dataset, "layer", length(data.layer_thickness))
        NCDatasets.defDim(dataset, "pool", length(POOL_NAMES))
        NCDatasets.defDim(dataset, "source", length(SOURCE_NAMES))
        NCDatasets.defDim(dataset, "time", length(data.timestep_end))
        NCDatasets.defDim(dataset, "bounds", 2)

        time = define_variable(
            dataset,
            "time",
            ("time",),
            "seconds since 0001-01-01 00:00:00",
            "end of the fixed-interval transition",
        )
        time.attrib["calendar"] = metadata.calendar
        time.attrib["bounds"] = "time_bounds"
        time[:] = data.timestep_end
        time_bounds = define_variable(
            dataset,
            "time_bounds",
            ("bounds", "time"),
            "seconds since 0001-01-01 00:00:00",
            "fixed-interval averaging bounds",
        )
        time_bounds[:, :] = permutedims(
            hcat(
                data.timestep_end .- metadata.interval_seconds,
                data.timestep_end,
            ),
        )
        define_variable(
            dataset,
            "layer_thickness",
            ("layer",),
            "m",
            "CLM soil layer thickness",
        )[:] = data.layer_thickness
        active = NCDatasets.defVar(dataset, "active_layer", Int8, ("layer",))
        active.attrib["long_name"] = "one above bedrock and zero below bedrock"
        active[:] = Int8.(data.active_layer)
        define_variable(
            dataset,
            "surface_litter_flux",
            ("source", "time"),
            "kg C m-2 s-1",
            "start-state CASA vegetation turnover by source",
        )[
            :,
            :,
        ] = data.surface_litter_flux
        define_variable(
            dataset,
            "mapped_transported_carbon_input",
            ("layer", "pool", "source", "time"),
            "kg C m-3 s-1",
            "source-resolved CLM transported carbon input",
        )[
            :,
            :,
            :,
            :,
        ] = data.mapped_transported_carbon_input
        define_variable(
            dataset,
            "transported_carbon_input",
            ("layer", "pool", "time"),
            "kg C m-3 s-1",
            "total CLM transported carbon input",
        )[
            :,
            :,
            :,
        ] = data.transported_carbon_input
        define_variable(
            dataset,
            "direct_carbon_input",
            ("layer", "pool", "time"),
            "kg C m-3 s-1",
            "CLM direct carbon input, required to be zero",
        )[
            :,
            :,
            :,
        ] = data.direct_carbon_input
        define_variable(
            dataset,
            "root_exudation",
            ("time",),
            "kg C m-2 s-1",
            "CASA root exudation, required to be zero",
        )[:] = data.root_exudation
    end
    return String(path)
end

function collect_tape_data(dataset)
    return LitterTapeData(
        Float64.(NCDatasets.nomissing(dataset["time"].var[:])),
        Float64.(NCDatasets.nomissing(dataset["layer_thickness"].var[:])),
        Bool.(NCDatasets.nomissing(dataset["active_layer"].var[:])),
        Float64.(
            NCDatasets.nomissing(dataset["surface_litter_flux"].var[:, :])
        ),
        Float64.(
            NCDatasets.nomissing(
                dataset["mapped_transported_carbon_input"].var[:, :, :, :],
            )
        ),
        Float64.(
            NCDatasets.nomissing(
                dataset["transported_carbon_input"].var[:, :, :],
            )
        ),
        Float64.(
            NCDatasets.nomissing(dataset["direct_carbon_input"].var[:, :, :])
        ),
        Float64.(NCDatasets.nomissing(dataset["root_exudation"].var[:])),
    )
end

"Validate a tape through its public NetCDF schema."
function validate_litter_tape(path)
    errors = String[]
    try
        NCDatasets.NCDataset(path) do dataset
            dataset.attrib["schema"] == SCHEMA_NAME ||
                push!(errors, "unexpected tape schema")
            Int(dataset.attrib["schema_version"]) == SCHEMA_VERSION ||
                push!(errors, "unexpected tape schema version")
            data = collect_tape_data(dataset)
            validate_litter_tape_data(data)
            metadata = LitterTapeMetadata(;
                site_id = dataset.attrib["site_id"],
                calendar = dataset.attrib["calendar"],
                interval_seconds = Float64(dataset.attrib["interval_seconds"]),
                layer_geometry = dataset.attrib["layer_geometry"],
                bedrock_layer = Int(dataset.attrib["bedrock_layer"]),
                temporal_semantics = dataset.attrib["temporal_semantics"],
                receiver_policy = dataset.attrib["receiver_policy"],
            )
            validate_metadata(metadata, data)
            dataset.attrib["source_names"] == join(SOURCE_NAMES, ",") ||
                push!(errors, "surface source order changed")
            dataset.attrib["pool_names"] == join(POOL_NAMES, ",") ||
                push!(errors, "CLM pool order changed")
            dataset["surface_litter_flux"].attrib["units"] == "kg C m-2 s-1" ||
                push!(errors, "surface litter flux units changed")
            dataset["mapped_transported_carbon_input"].attrib["units"] ==
            "kg C m-3 s-1" || push!(errors, "mapped input units changed")
            dataset["transported_carbon_input"].attrib["units"] ==
            "kg C m-3 s-1" || push!(errors, "transported input units changed")
            dataset["direct_carbon_input"].attrib["units"] == "kg C m-3 s-1" ||
                push!(errors, "direct input units changed")
            dataset["root_exudation"].attrib["units"] == "kg C m-2 s-1" ||
                push!(errors, "root exudation units changed")
            expected_bounds = permutedims(
                hcat(
                    data.timestep_end .- metadata.interval_seconds,
                    data.timestep_end,
                ),
            )
            dataset["time_bounds"].var[:, :] == expected_bounds ||
                push!(errors, "time bounds do not match record endpoints")
            checkpoint_sha =
                lowercase(String(dataset.attrib["initial_checkpoint_sha256"]))
            isempty(String(dataset.attrib["initial_checkpoint_source"])) &&
                push!(errors, "initial checkpoint source is empty")
            occursin(SHA256_PATTERN, checkpoint_sha) ||
                push!(errors, "initial checkpoint SHA-256 is invalid")
            isempty(String(dataset.attrib["calendar_alignment"])) &&
                push!(errors, "calendar alignment is empty")
            forcing_count = Int(dataset.attrib["forcing_count"])
            forcing_count > 0 || push!(errors, "forcing provenance is empty")
            for index in 1:forcing_count
                source = String(dataset.attrib["forcing_$(index)_source"])
                sha =
                    lowercase(String(dataset.attrib["forcing_$(index)_sha256"]))
                isempty(source) && push!(errors, "forcing source is empty")
                occursin(SHA256_PATTERN, sha) ||
                    push!(errors, "forcing SHA-256 is invalid")
            end
        end
    catch error
        push!(errors, sprint(showerror, error))
    end
    return ValidationReport(isempty(errors), errors)
end

function provenance_dict(provenance::LitterTapeProvenance)
    return Dict(
        "initial_checkpoint" => Dict(
            "source" => provenance.initial_checkpoint.source,
            "sha256" => provenance.initial_checkpoint.sha256,
        ),
        "forcing" => [
            Dict("source" => item.source, "sha256" => item.sha256) for
            item in provenance.forcing
        ],
        "calendar_alignment" => provenance.calendar_alignment,
    )
end

site_provenance(provenance::LitterTapeProvenance, _) = provenance

function site_provenance(provenance::AbstractDict, site_id)
    haskey(provenance, site_id) || throw(
        ArgumentError("bundle provenance is missing reference site $site_id"),
    )
    value = provenance[site_id]
    value isa LitterTapeProvenance || throw(
        ArgumentError("bundle provenance for $site_id has an invalid type"),
    )
    return value
end

"Write the deterministic four-site manifest after validating every tape."
function write_bundle_manifest(
    directory,
    entries,
    metadata::LitterTapeMetadata,
    provenance,
    ;
    site_identity = Dict{String, Any}(),
)
    entries = collect(BundleEntry, entries)
    Set(getproperty.(entries, :site_id)) == FOUR_REFERENCE_SITES || throw(
        ArgumentError("bundle must contain each of the four reference sites"),
    )
    length(entries) == length(FOUR_REFERENCE_SITE_ORDER) ||
        throw(ArgumentError("bundle must contain exactly four site tapes"))
    sort!(
        entries;
        by = entry -> findfirst(==(entry.site_id), FOUR_REFERENCE_SITE_ORDER),
    )
    allunique(getproperty.(entries, :path)) ||
        throw(ArgumentError("bundle tape paths must be unique"))
    site_records = Dict{String, Any}[]
    record_count = nothing
    for entry in entries
        entry_provenance = site_provenance(provenance, entry.site_id)
        path = joinpath(directory, entry.path)
        isfile(path) || throw(ArgumentError("bundle tape does not exist"))
        sha256sum(path) == entry.sha256 ||
            throw(ArgumentError("bundle tape checksum does not match"))
        report = validate_litter_tape(path)
        report.valid || throw(ArgumentError(join(report.errors, "; ")))
        tape_metadata = NCDatasets.NCDataset(path) do dataset
            dataset.attrib["site_id"] == entry.site_id || throw(
                ArgumentError("bundle site identity does not match tape"),
            )
            (;
                record_count = dataset.dim["time"],
                layer_count = dataset.dim["layer"],
                bedrock_layer = Int(dataset.attrib["bedrock_layer"]),
                layer_geometry = dataset.attrib["layer_geometry"],
                calendar = dataset.attrib["calendar"],
                interval_seconds = Float64(dataset.attrib["interval_seconds"]),
                temporal_semantics = dataset.attrib["temporal_semantics"],
                receiver_policy = dataset.attrib["receiver_policy"],
                checkpoint_source = dataset.attrib["initial_checkpoint_source"],
                checkpoint_sha256 = dataset.attrib["initial_checkpoint_sha256"],
                calendar_alignment = dataset.attrib["calendar_alignment"],
                forcing = [
                    (
                        source = dataset.attrib["forcing_$(index)_source"],
                        sha256 = dataset.attrib["forcing_$(index)_sha256"],
                    ) for index in 1:Int(dataset.attrib["forcing_count"])
                ],
            )
        end
        tape_metadata.calendar == metadata.calendar ||
            throw(ArgumentError("bundle tape calendar does not match manifest"))
        tape_metadata.interval_seconds == metadata.interval_seconds ||
            throw(ArgumentError("bundle tape interval does not match manifest"))
        tape_metadata.temporal_semantics == metadata.temporal_semantics ||
            throw(
                ArgumentError(
                    "bundle tape temporal semantics do not match manifest",
                ),
            )
        tape_metadata.receiver_policy == metadata.receiver_policy || throw(
            ArgumentError(
                "bundle tape receiver policy does not match manifest",
            ),
        )
        tape_metadata.checkpoint_source ==
        entry_provenance.initial_checkpoint.source || throw(
            ArgumentError(
                "bundle tape checkpoint source does not match manifest",
            ),
        )
        tape_metadata.checkpoint_sha256 ==
        entry_provenance.initial_checkpoint.sha256 || throw(
            ArgumentError(
                "bundle tape checkpoint SHA-256 does not match manifest",
            ),
        )
        tape_metadata.calendar_alignment ==
        entry_provenance.calendar_alignment || throw(
            ArgumentError(
                "bundle tape calendar alignment does not match manifest",
            ),
        )
        expected_forcing = [
            (source = item.source, sha256 = item.sha256) for
            item in entry_provenance.forcing
        ]
        tape_metadata.forcing == expected_forcing || throw(
            ArgumentError(
                "bundle tape forcing provenance does not match manifest",
            ),
        )
        if isnothing(record_count)
            record_count = tape_metadata.record_count
        elseif tape_metadata.record_count != record_count
            throw(ArgumentError("bundle tapes have different record counts"))
        end
        site_record = Dict(
            "id" => entry.site_id,
            "tape" => entry.path,
            "sha256" => entry.sha256,
            "record_count" => tape_metadata.record_count,
            "layer_count" => tape_metadata.layer_count,
            "bedrock_layer" => tape_metadata.bedrock_layer,
            "layer_geometry" => tape_metadata.layer_geometry,
        )
        if provenance isa AbstractDict
            site_record["provenance"] = provenance_dict(entry_provenance)
        end
        if haskey(site_identity, entry.site_id)
            merge!(site_record, site_identity[entry.site_id])
        end
        push!(site_records, site_record)
    end
    manifest = Dict(
        "schema" => SCHEMA_NAME,
        "schema_version" => SCHEMA_VERSION,
        "issue" => 85,
        "calendar" => metadata.calendar,
        "interval_seconds" => metadata.interval_seconds,
        "temporal_semantics" => metadata.temporal_semantics,
        "receiver_policy" => metadata.receiver_policy,
        "record_count" => record_count,
        "source_names" => collect(SOURCE_NAMES),
        "pool_names" => collect(POOL_NAMES),
        "site" => site_records,
    )
    if provenance isa LitterTapeProvenance
        manifest["provenance"] = provenance_dict(provenance)
    else
        manifest["provenance_scope"] = "site"
    end
    path = joinpath(directory, "casa_litter_tape_manifest.toml")
    open(path, "w") do io
        TOML.print(io, manifest; sorted = true)
    end
    return path
end

"Validate a four-site bundle through its manifest and recorded checksums."
function validate_litter_tape_bundle(manifest_path)
    errors = String[]
    try
        manifest = TOML.parsefile(manifest_path)
        manifest["schema"] == SCHEMA_NAME ||
            push!(errors, "unexpected bundle schema")
        manifest["schema_version"] == SCHEMA_VERSION ||
            push!(errors, "unexpected bundle schema version")
        sites = manifest["site"]
        Set(getindex.(sites, "id")) == FOUR_REFERENCE_SITES ||
            push!(errors, "bundle does not contain the four reference sites")
        length(sites) == length(FOUR_REFERENCE_SITE_ORDER) ||
            push!(errors, "bundle does not contain exactly four site tapes")
        getindex.(sites, "id") == collect(FOUR_REFERENCE_SITE_ORDER) ||
            push!(errors, "bundle sites are not in canonical order")
        allunique(getindex.(sites, "tape")) ||
            push!(errors, "bundle tape paths are not unique")
        directory = dirname(manifest_path)
        for site in sites
            path = joinpath(directory, site["tape"])
            isfile(path) || begin
                push!(errors, "bundle tape is missing")
                continue
            end
            sha256sum(path) == site["sha256"] ||
                push!(errors, "bundle tape checksum mismatch")
            report = validate_litter_tape(path)
            append!(errors, report.errors)
            NCDatasets.NCDataset(path) do dataset
                dataset.attrib["site_id"] == site["id"] ||
                    push!(errors, "manifest site identity does not match tape")
                dataset.dim["time"] == site["record_count"] ||
                    push!(errors, "manifest record count does not match tape")
                dataset.dim["layer"] == site["layer_count"] ||
                    push!(errors, "manifest layer count does not match tape")
                Int(dataset.attrib["bedrock_layer"]) == site["bedrock_layer"] ||
                    push!(errors, "manifest bedrock layer does not match tape")
                dataset.attrib["layer_geometry"] == site["layer_geometry"] ||
                    push!(errors, "manifest layer geometry does not match tape")
                dataset.attrib["calendar"] == manifest["calendar"] ||
                    push!(errors, "manifest calendar does not match tape")
                Float64(dataset.attrib["interval_seconds"]) ==
                manifest["interval_seconds"] ||
                    push!(errors, "manifest interval does not match tape")
                dataset.attrib["temporal_semantics"] ==
                manifest["temporal_semantics"] || push!(
                    errors,
                    "manifest temporal semantics do not match tape",
                )
                dataset.attrib["receiver_policy"] ==
                manifest["receiver_policy"] || push!(
                    errors,
                    "manifest receiver policy does not match tape",
                )
                provenance = if haskey(site, "provenance")
                    site["provenance"]
                else
                    manifest["provenance"]
                end
                checkpoint = provenance["initial_checkpoint"]
                dataset.attrib["initial_checkpoint_source"] ==
                checkpoint["source"] || push!(
                    errors,
                    "manifest checkpoint source does not match tape",
                )
                dataset.attrib["initial_checkpoint_sha256"] ==
                checkpoint["sha256"] || push!(
                    errors,
                    "manifest checkpoint SHA-256 does not match tape",
                )
                dataset.attrib["calendar_alignment"] ==
                provenance["calendar_alignment"] || push!(
                    errors,
                    "manifest calendar alignment does not match tape",
                )
                forcing = provenance["forcing"]
                Int(dataset.attrib["forcing_count"]) == length(forcing) ||
                    push!(errors, "manifest forcing count does not match tape")
                for (index, item) in enumerate(forcing)
                    dataset.attrib["forcing_$(index)_source"] ==
                    item["source"] || push!(
                        errors,
                        "manifest forcing source does not match tape",
                    )
                    dataset.attrib["forcing_$(index)_sha256"] ==
                    item["sha256"] || push!(
                        errors,
                        "manifest forcing SHA-256 does not match tape",
                    )
                end
            end
        end
    catch error
        push!(errors, sprint(showerror, error))
    end
    return ValidationReport(isempty(errors), errors)
end

end
