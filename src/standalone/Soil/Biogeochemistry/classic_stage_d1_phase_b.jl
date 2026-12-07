function _copy_stage_d1_phase_b_pool!(destination, source, threshold, sanitize)
    copyto!(destination, source)
    if sanitize
        positive_zero = zero(destination[firstindex(destination)])
        for index in eachindex(destination)
            abs(destination[index]) < threshold &&
                (destination[index] = positive_zero)
        end
    end
    return nothing
end

function _initialize_stage_d1_nitrogen!(
    checkpoint::CLASSICStageD1NitrogenInitializationCheckpoint{FT},
    state::CLASSICStageD1State{FT},
    parameters::CLASSICStageD1Parameters{FT},
    forcing::CLASSICStageD1Forcing{FT},
) where {FT}
    destination_soil = checkpoint.soil_nitrogen
    source_soil = state.soil_nitrogen
    destination_plant = checkpoint.plant_nitrogen
    source_plant = forcing.plant_nitrogen
    threshold = parameters.stage_c.stage_b.zero

    for field in (:organic_litter, :organic_soil, :ammonium, :nitrate)
        _copy_stage_d1_phase_b_pool!(
            getproperty(destination_soil, field),
            getproperty(source_soil, field),
            threshold,
            true,
        )
    end
    for field in propertynames(source_plant)
        _copy_stage_d1_phase_b_pool!(
            getproperty(destination_plant, field),
            getproperty(source_plant, field),
            threshold,
            field in (:green_leaf, :stem, :root),
        )
    end

    moss_present = only(parameters.stage_c.moss_type) != Int32(0)
    for field in (:moss_litter, :upland_moss_soil)
        _copy_stage_d1_phase_b_pool!(
            getproperty(destination_soil, field),
            getproperty(source_soil, field),
            threshold,
            moss_present,
        )
    end
    if moss_present
        moss_biomass = destination_plant.moss_biomass
        positive_zero = zero(moss_biomass[firstindex(moss_biomass)])
        for index in eachindex(moss_biomass)
            abs(moss_biomass[index]) < threshold &&
                (moss_biomass[index] = positive_zero)
        end
    end
    return nothing
end
