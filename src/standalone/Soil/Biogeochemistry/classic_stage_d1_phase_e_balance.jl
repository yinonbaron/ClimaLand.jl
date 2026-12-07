mutable struct CLASSICStageD1FertilizerBalanceCache{FT <: AbstractFloat}
    applied_fertilizer_grid::Vector{FT}
    fertilizer_grid_ready::Bool
end

function _stage_d1_fertilizer_balance_cache(
    ::Type{FT},
) where {FT <: AbstractFloat}
    return CLASSICStageD1FertilizerBalanceCache(zeros(FT, 1), false)
end

function _stage_d1_phase_e_fertilizer_fluxes(
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    scalar = parameters.scalar
    environment = forcing.environment
    latitude = only(environment.latitude_radians)
    annual_fertilizer = only(environment.fertilizer_nitrogen)
    start_day = scalar.fertilizer_start_day
    end_day = scalar.fertilizer_end_day
    day = environment.day_of_year
    last_day = forcing.stage_c.leap_year == Int32(1) ? FT(366) : FT(365)
    fertilizer_span = abs(Int64(end_day) - Int64(start_day))
    latitude_boundary = FT(pi) / FT(6)
    cover = forcing.stage_c.stage_b.fcancmx
    _require_finite_stage_d1_fertilizer_deposition(
        cover,
        "fertilizer canopy fractions",
    )

    fertilizer = ntuple(Val(N_CATEGORIES)) do category
        flux = zero(FT)
        if category <= N_PFTS
            kind = parameters.classification.pft_kind_code[category]
            if kind == Int32(6) || kind == Int32(7)
                if latitude > latitude_boundary && day >= start_day && day < end_day
                    fertilizer_span > 0 || throw(
                        ArgumentError("fertilizer day span must be nonzero"),
                    )
                    flux = annual_fertilizer / FT(fertilizer_span)
                elseif latitude < -latitude_boundary &&
                       (day >= end_day || day < start_day)
                    fertilizer_span > 0 || throw(
                        ArgumentError("fertilizer day span must be nonzero"),
                    )
                    flux = annual_fertilizer / FT(fertilizer_span)
                elseif abs(latitude) <= latitude_boundary
                    flux = annual_fertilizer / last_day
                end
            end
        end
        isfinite(flux) || throw(ArgumentError("fertilizer flux is invalid"))
        flux
    end
    grid = zero(FT)
    for pft in 1:N_PFTS
        grid = grid + fertilizer[pft] * cover[1, pft]
    end
    isfinite(grid) ||
        throw(ArgumentError("fertilizer grid candidate must be finite"))
    return fertilizer, grid
end

function _stage_d1_phase_e_nonowned_matrix_alias_guard(
    destinations,
    group,
    owned_fields,
)
    for field in propertynames(group)
        if field ∉ owned_fields
            value = getproperty(group, field)
            for destination in destinations
                destination === value && throw(
                    ArgumentError(
                        "Phase E destinations must not alias nonowned arrays",
                    ),
                )
            end
        end
    end
    return nothing
end

function _stage_d1_phase_e_destination_alias_guard(
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
) where {FT}
    soil = state.soil_nitrogen
    pft = audit.pft_and_bare
    destinations = (
        soil.ammonium,
        soil.nitrate,
        pft.applied_fertilizer,
        pft.ammonium_deposition,
        pft.nitrate_deposition,
    )
    for left in eachindex(destinations)
        for right in (left + 1):length(destinations)
            destinations[left] === destinations[right] && throw(
                ArgumentError("Phase E destinations must not alias"),
            )
        end
    end
    _stage_d1_phase_e_nonowned_matrix_alias_guard(
        destinations,
        soil,
        (:ammonium, :nitrate),
    )
    _stage_d1_phase_e_nonowned_matrix_alias_guard(
        destinations,
        pft,
        (:applied_fertilizer, :ammonium_deposition, :nitrate_deposition),
    )
    _stage_d1_phase_e_nonowned_matrix_alias_guard(destinations, audit.plant, ())
    _stage_d1_phase_e_nonowned_matrix_alias_guard(destinations, audit.budgets, ())
    _stage_d1_phase_e_nonowned_matrix_alias_guard(
        destinations,
        audit.stage_c.shared,
        (),
    )
    return nothing
end

function _stage_d1_phase_e_balance_alias_guard(
    output::Vector{FT},
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    soil = state.soil_nitrogen
    stage_c_state = state.stage_c
    peat_moss = stage_c_state.peat_moss
    geometry = stage_c_state.geometry
    (
        output === soil.moss_litter ||
        output === soil.upland_moss_soil ||
        output === peat_moss.moss_biomass ||
        output === peat_moss.peat_soil_carbon ||
        output === geometry.peat_depth ||
        output === geometry.soil_depth
    ) && throw(
        ArgumentError("Phase E fertilizer-grid cache must not alias state"),
    )
    moss = audit.moss
    (
        output === moss.bnf ||
        output === moss.vcmax_reduction_coefficient ||
        output === moss.humification ||
        output === moss.litter_carbon_to_nitrogen_ratio ||
        output === moss.humus_carbon_to_nitrogen_ratio ||
        output === moss.live_carbon_to_nitrogen_ratio ||
        output === moss.litter_mineralization ||
        output === moss.humus_mineralization ||
        output === moss.nitrogen_litterfall ||
        output === audit.budgets.coupled_nitrogen_residual
    ) && throw(
        ArgumentError("Phase E fertilizer-grid cache must not alias audits"),
    )
    shared = audit.stage_c.shared
    stage_c_audit = audit.stage_c
    (
        output === shared.litres ||
        output === shared.socres ||
        output === shared.hetrores ||
        output === shared.soilresp ||
        output === shared.humiftrs ||
        output === stage_c_audit.peat_soil_respiration ||
        output === stage_c_audit.oxic_peat_respiration ||
        output === stage_c_audit.anoxic_peat_respiration ||
        output === stage_c_audit.moss_litterfall ||
        output === stage_c_audit.total_soil_respired_step
    ) && throw(
        ArgumentError("Phase E fertilizer-grid cache must not alias audits"),
    )
    environment = forcing.environment
    plant_nitrogen = forcing.plant_nitrogen
    stage_c = forcing.stage_c
    stage_b = stage_c.stage_b
    (
        output === environment.latitude_radians ||
        output === environment.baseflow ||
        output === environment.aerodynamic_conductance ||
        output === environment.friction_velocity ||
        output === environment.soil_ph ||
        output === environment.fertilizer_nitrogen ||
        output === environment.deposition_nitrogen ||
        output === environment.atmospheric_co2 ||
        output === plant_nitrogen.moss_biomass ||
        output === stage_c.water_table ||
        output === stage_c.moss_npp ||
        output === stage_b.fg ||
        output === stage_b.rmr ||
        output === stage_b.max_annual_active_layer
    ) && throw(
        ArgumentError("Phase E fertilizer-grid cache must not alias forcing"),
    )
    return nothing
end

function _stage_d1_phase_e_balance_parameter_alias_guard(
    output::Vector{FT},
    parameters::CLASSICStageD1Parameters{FT},
) where {FT}
    pft = parameters.pft
    moss = parameters.moss
    stage_c = parameters.stage_c
    stage_b = stage_c.stage_b
    (
        output === pft.maximum_leaf_carbon_to_nitrogen_ratio ||
        output === pft.maximum_stem_carbon_to_nitrogen_ratio ||
        output === pft.maximum_root_carbon_to_nitrogen_ratio ||
        output === pft.minimum_leaf_carbon_to_nitrogen_ratio ||
        output === pft.minimum_stem_carbon_to_nitrogen_ratio ||
        output === pft.minimum_root_carbon_to_nitrogen_ratio ||
        output === pft.minimum_leaf_nonstructural_fraction ||
        output === pft.minimum_stem_nonstructural_fraction ||
        output === pft.minimum_root_nonstructural_fraction ||
        output === pft.maximum_green_leaf_carbon ||
        output === pft.maximum_stem_carbon ||
        output === pft.maximum_root_carbon ||
        output === pft.nitrogen_demand_coefficient ||
        output === pft.nitrogen_resorption_coefficient ||
        output === pft.maximum_leaf_nitrogen_fraction ||
        output === pft.maximum_stem_nitrogen_fraction ||
        output === pft.maximum_root_nitrogen_fraction ||
        output === pft.symbiotic_bnf_rate ||
        output === pft.maximum_bnf_fraction ||
        output === pft.bnf_response_shape ||
        output === moss.maximum_carbon_to_nitrogen_ratio ||
        output === moss.minimum_carbon_to_nitrogen_ratio ||
        output === moss.bnf_rate ||
        output === stage_c.peat_base_soil_rate ||
        output === stage_c.moss_litter_rate ||
        output === stage_c.moss_soil_rate ||
        output === stage_c.moss_humification ||
        output === stage_c.moss_mortality ||
        output === stage_b.zbot ||
        output === stage_b.bsratelt ||
        output === stage_b.bsratesc ||
        output === stage_b.humicfac ||
        output === stage_b.tanhq10
    ) && throw(
        ArgumentError(
            "Phase E fertilizer-grid cache must not alias parameters",
        ),
    )
    return nothing
end

"""
    _apply_stage_d1_fertilizer_and_deposition!(cache, state, audit,
                                                parameters, forcing)

Apply source Phase E and publish its canopy-weighted applied-fertilizer total
for the later Phase S balance. The total accumulates PFTs 1:12 in source order;
bare ground contributes no fertilizer. Failed calls leave state, audits, and the
cache output unchanged while invalidating readiness.

# Arguments
- `cache`: Private one-scalar fertilizer-grid output and readiness marker.
- `state`: D1 soil state updated by Phase E on success.
- `audit`: D1 audit whose fertilizer and deposition components update on success.
- `parameters`: Read-only Phase E schedule and classification parameters.
- `forcing`: Read-only daily drivers and canopy fractions.

# Returns
The ready private fertilizer-grid cache.

# See also
[`_apply_stage_d1_fertilizer_and_deposition!`](@ref),
[`_aggregate_stage_d1_phase_p_balance!`](@ref)
"""
function _apply_stage_d1_fertilizer_and_deposition!(
    cache::CLASSICStageD1FertilizerBalanceCache{FT},
    state::CLASSICStageD1State{FT},
    audit::CLASSICStageD1Audit{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    cache.fertilizer_grid_ready = false
    length(cache.applied_fertilizer_grid) == 1 ||
        throw(ArgumentError("Phase E applied_fertilizer_grid must have length one"))
    _stage_d1_phase_e_destination_alias_guard(state, audit)
    _stage_d1_phase_e_balance_alias_guard(
        cache.applied_fertilizer_grid,
        state,
        audit,
        forcing,
    )
    _stage_d1_phase_e_balance_parameter_alias_guard(
        cache.applied_fertilizer_grid,
        parameters,
    )
    fertilizer_grid = _apply_stage_d1_fertilizer_and_deposition!(
        state,
        audit,
        parameters,
        forcing,
    )
    cache.applied_fertilizer_grid[1] = fertilizer_grid
    cache.fertilizer_grid_ready = true
    return cache
end
