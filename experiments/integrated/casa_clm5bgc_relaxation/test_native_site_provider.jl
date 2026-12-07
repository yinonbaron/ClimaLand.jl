import ClimaTimeSteppers as CTS
import JSON
using ClimaLand

const Soil = ClimaLand.Soil
const PlantCASA = ClimaLand.Vegetation.CASA
const CLM5BGC = ClimaLand.Soil.Biogeochemistry.CLM5BGC
const NATIVE_YEAR_SITE_CLOSES = Ref(0)

Base.include(
    @__MODULE__,
    joinpath(@__DIR__, "../../../test/integrated/casa_clm5bgc_test_utils.jl"),
)

if (@__MODULE__) !== Main && isdefined(Main, :native_year_site_setup)
    const native_year_site_setup = Main.native_year_site_setup
else
    function native_year_site_setup(site, forcing, _)
        FT = Float64
        carbon = coupled_model(
            FT;
            plant_temporal_mode = PlantCASA.ContinuousRate(),
            soil_temporal_mode = ClimaLand.ContinuousRate(),
            layer_thicknesses = FT[0.2, 0.4, 0.4],
            soil_organic_matter_diffusivity = (z, t) -> FT(1e-9),
        )
        parameters = ClimaLand.Parameters.create_toml_dict(FT)
        atmosphere, radiation =
            ClimaLand.prescribed_analytic_forcing(FT; toml_dict = parameters)
        hydrology = Soil.EnergyHydrology{FT}(
            carbon.clm5bgc_soil.domain,
            (; atmos = atmosphere, radiation),
            parameters;
            column_energy_hydrology_kwargs(FT)...,
        )
        model = ClimaLand.CASAPlantEnergyHydrologyModel{FT}(
            hydrology,
            carbon;
            rooting_depth = FT(0.5),
            fpi_policy = ClimaLand.PrescribedFPI((z, t) -> FT(0.9)),
            anoxia_policy = ClimaLand.PrescribedAnoxia((z, t) -> FT(0.95)),
        )
        close_log = get(JSON.parsefile(forcing), "test_close_log", nothing)
        close! = () -> begin
            NATIVE_YEAR_SITE_CLOSES[] += 1
            if !isnothing(close_log)
                open(close_log, "a") do io
                    println(io, site)
                end
            end
        end
        initialize! =
            Y -> begin
                Y.soil.ϑ_l .= FT(0.22)
                Y.soil.θ_i .= zero(FT)
                heat_capacity = @. Soil.volumetric_heat_capacity(
                    Y.soil.ϑ_l,
                    Y.soil.θ_i,
                    model.soil.parameters.ρc_ds,
                    model.soil.parameters.earth_param_set,
                )
                @. Y.soil.ρe_int = Soil.volumetric_internal_energy(
                    Y.soil.θ_i,
                    heat_capacity,
                    FT(278),
                    model.soil.parameters.earth_param_set,
                )
                Y.casa_plant.c_leaf .= FT(0.09)
                Y.casa_plant.c_wood .= FT(0.37)
                Y.casa_plant.c_fine_root .= FT(0.14)
                Y.casa_plant.c_labile .= FT(0.01)
                for (index, name) in enumerate((
                    :c_litter_metabolic,
                    :c_litter_cellulose,
                    :c_litter_lignin,
                    :c_cwd,
                    :c_soil_active,
                    :c_soil_slow,
                    :c_soil_passive,
                ))
                    getproperty(Y.clm5bgc_soil, name) .= FT(index) * FT(0.01)
                end
                return Y
            end
        initialization_receipt =
            (Y, p) -> Dict(
                "schema" => "climaland-casa-clm5bgc-native-initialization-site-v1",
                "policy" => "exact-clm-phase-mass-native-parameter-relaxation-v1",
                "site" => String(site),
                "source_liquid_water_kg_m2" => 1.0,
                "native_augmented_liquid_water_kg_m2" => 1.0,
                "source_ice_water_kg_m2" => 0.0,
                "native_ice_water_kg_m2" => 0.0,
                "source_temperature_max_abs_error_K" => 0.0,
                "native_internal_energy_J_m2" => 1.0,
            )
        return (;
            model,
            dt_seconds = Float64(86400),
            initialize!,
            initialization_receipt,
            close!,
        )
    end
end


function native_year_cache_comparison_setup(site, predecessor_forcing, forcing)
    return (
        predecessor = native_year_site_setup(
            site,
            forcing,
            Dict{String, Any}(),
        ),
        versioned = native_year_site_setup(site, forcing, Dict{String, Any}()),
    )
end
