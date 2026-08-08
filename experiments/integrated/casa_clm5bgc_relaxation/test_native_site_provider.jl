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
        return (; model, dt_seconds = Float64(86400), close!)
    end
end
