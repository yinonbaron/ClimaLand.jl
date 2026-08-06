export CLM5BGCActiveLayerState,
    active_layer_depth,
    update_active_layer_memory!

"""
    CLM5BGCActiveLayerState{FT}(domain, geometry, freezing_temperature)

Checkpointable active-layer memory for native CASA-CLM5BGC runs. The current
and previous no-leap-year maximum thaw depths are prognostic surface fields;
instantaneous thaw depth and transport diffusivity are auxiliary diagnostics.
"""
struct CLM5BGCActiveLayerState{FT, D, G} <: AbstractExpModel{FT}
    domain::D
    geometry::G
    freezing_temperature::FT
    no_leap_year_seconds::FT
    layer_diffusivity_workspace::Vector{FT}
    interface_diffusivity_workspace::Vector{FT}
end

function CLM5BGCActiveLayerState{FT}(
    domain,
    geometry,
    freezing_temperature,
) where {FT}
    return CLM5BGCActiveLayerState{
        FT,
        typeof(domain),
        typeof(geometry),
    }(
        domain,
        geometry,
        FT(freezing_temperature),
        FT(365 * 86400),
        zeros(FT, length(geometry) + 1),
        zeros(FT, length(geometry) + 1),
    )
end

name(::CLM5BGCActiveLayerState) = :clm5bgc_active_layer
prognostic_vars(::CLM5BGCActiveLayerState) = (
    :current_year_maximum_active_layer_depth,
    :previous_year_maximum_active_layer_depth,
)
prognostic_types(::CLM5BGCActiveLayerState{FT}) where {FT} = (FT, FT)
prognostic_domain_names(::CLM5BGCActiveLayerState) = (:surface, :surface)
auxiliary_vars(::CLM5BGCActiveLayerState) =
    (:active_layer_depth, :layer_diffusivity)
auxiliary_types(::CLM5BGCActiveLayerState{FT}) where {FT} = (FT, FT)
auxiliary_domain_names(::CLM5BGCActiveLayerState) =
    (:surface, :subsurface)

"""
    active_layer_depth(temperature, geometry, freezing_temperature)

Return the depth (m, positive downward) of the contiguous thawed layer from
the surface. `temperature` is in CLM top-down layer order. A frozen surface
layer gives zero depth. The first thawed-to-frozen crossing is linearly
interpolated between layer nodes and capped at the bedrock interface.
"""
function active_layer_depth(
    temperature,
    geometry,
    freezing_temperature,
)
    bedrock = geometry.bedrock_layer
    length(temperature) >= bedrock ||
        error("temperature profile does not cover every active soil layer.")
    freezing = oftype(temperature[1], freezing_temperature)
    temperature[1] > freezing || return zero(temperature[1])
    for layer in 2:bedrock
        if temperature[layer] <= freezing
            upper_temperature = temperature[layer - 1]
            lower_temperature = temperature[layer]
            fraction = (upper_temperature - freezing) /
                       (upper_temperature - lower_temperature)
            crossing = geometry.node_depth[layer - 1] + fraction * (
                geometry.node_depth[layer] -
                geometry.node_depth[layer - 1]
            )
            return min(crossing, geometry.interface_depth[bedrock + 1])
        end
    end
    return oftype(temperature[1], geometry.interface_depth[bedrock + 1])
end

function _active_layer_depth_from_bottom_up(
    temperature,
    geometry,
    freezing_temperature,
)
    bedrock = geometry.bedrock_layer
    n = length(geometry)
    surface_temperature = temperature[n, 1]
    freezing = oftype(surface_temperature, freezing_temperature)
    surface_temperature > freezing || return zero(surface_temperature)
    for layer in 2:bedrock
        upper_temperature = temperature[n + 2 - layer, 1]
        lower_temperature = temperature[n + 1 - layer, 1]
        if lower_temperature <= freezing
            fraction = (upper_temperature - freezing) /
                       (upper_temperature - lower_temperature)
            crossing = geometry.node_depth[layer - 1] + fraction * (
                geometry.node_depth[layer] -
                geometry.node_depth[layer - 1]
            )
            return min(crossing, geometry.interface_depth[bedrock + 1])
        end
    end
    return oftype(surface_temperature, geometry.interface_depth[bedrock + 1])
end

function active_layer_depth(
    temperature,
    model::CLM5BGCActiveLayerState{FT},
) where {FT}
    data = _CASACLM5BGCSoil.column_matrix(temperature)
    size(data, 2) == 1 || error(
        "native CLM5BGC active-layer diagnostics currently require one Column.",
    )
    return _active_layer_depth_from_bottom_up(
        data,
        model.geometry,
        model.freezing_temperature,
    )
end

function _write_native_diffusivity!(p, Y, model, active_depth)
    clm_model = model.clm5bgc_soil
    geometry = clm_model.geometry
    state = Y.clm5bgc_active_layer
    current_maximum = only(
        parent(state.current_year_maximum_active_layer_depth),
    )
    previous_maximum =
        only(parent(state.previous_year_maximum_active_layer_depth))
    current_driver = max(active_depth, current_maximum)
    layer_values = _CASACLM5BGCSoil.layer_diffusivity!(
        model.clm5bgc_active_layer.layer_diffusivity_workspace,
        clm_model.parameters,
        geometry,
        current_driver,
        previous_maximum,
    )

    diagnostic = _CASACLM5BGCSoil.column_matrix(
        p.clm5bgc_active_layer.layer_diffusivity,
    )
    n = length(geometry)
    bedrock = geometry.bedrock_layer
    for layer in 1:n
        value = ifelse(
            layer <= bedrock,
            layer_values[layer],
            zero(eltype(layer_values)),
        )
        diagnostic[n + 1 - layer, 1] = value
    end

    faces = _CASACLM5BGCSoil.interface_diffusivity!(
        model.clm5bgc_active_layer.interface_diffusivity_workspace,
        clm_model.parameters,
        geometry,
        layer_values,
    )
    faces[1:(n + 1 - bedrock)] .= zero(eltype(faces))
    face_data = _CASACLM5BGCSoil.column_matrix(
        p.clm5bgc_soil.face_diffusivity,
    )
    for face in eachindex(faces)
        face_data[face, 1] = faces[face]
    end
    return nothing
end

function update_native_active_layer!(p, Y, model)
    active_model = model.clm5bgc_active_layer
    depth = active_layer_depth(p.soil.T, active_model)
    p.clm5bgc_active_layer.active_layer_depth .= depth
    _write_native_diffusivity!(p, Y, model, depth)
    return nothing
end

function _is_no_leap_year_boundary(t, year_seconds)
    seconds = Float64(float(t))
    year = Float64(year_seconds)
    completed_years = round(Int, seconds / year)
    tolerance = 8 * eps(seconds) * max(abs(seconds), year)
    return completed_years > 0 &&
           abs(seconds - completed_years * year) <= tolerance
end

"""
    update_active_layer_memory!(Y, p, t, model)

Accumulate the current no-leap-year maximum active-layer depth. At exact
365-day boundaries, move the completed maximum to the previous-year field and
start the new maximum from the instantaneous depth. The update depends only on
checkpointed state, cache diagnostics, and absolute model time.
"""
function update_active_layer_memory!(
    Y,
    p,
    t,
    model::CLM5BGCActiveLayerState,
)
    state = Y.clm5bgc_active_layer
    depth = p.clm5bgc_active_layer.active_layer_depth
    if _is_no_leap_year_boundary(t, model.no_leap_year_seconds)
        state.previous_year_maximum_active_layer_depth .=
            state.current_year_maximum_active_layer_depth
        state.current_year_maximum_active_layer_depth .= depth
    else
        @. state.current_year_maximum_active_layer_depth = max(
            state.current_year_maximum_active_layer_depth,
            depth,
        )
    end
    return nothing
end

function get_model_callbacks(
    model::CLM5BGCActiveLayerState;
    t0,
    Δt,
)
    function affect!(integrator)
        depth = active_layer_depth(integrator.p.soil.T, model)
        integrator.p.clm5bgc_active_layer.active_layer_depth .= depth
        update_active_layer_memory!(
            integrator.u,
            integrator.p,
            integrator.t,
            model,
        )
        return nothing
    end
    return (IntervalBasedCallback(Δt, t0, Δt, affect!),)
end
