module CASACLM5BGCProductionSiteProvider

import JSON
import NCDatasets
import TOML
import ClimaLand

include(joinpath(@__DIR__, "hybrid_site_provider.jl"))

const BaseProvider = CASACLM5BGCHybridProvider
const CLM5BGC = ClimaLand.Soil.Biogeochemistry.CLM5BGC
const SITES = (
    :temperate_freezethaw,
    :semiarid_drydown,
    :wet_tropical,
    :boreal_permafrost,
)
const RECORDS_PER_DAY = 48
const TWO_DAY_BUNDLE_ENV = "CLIMALAND_CASA_CLM5BGC_TWO_DAY_BUNDLE"
const ANNUAL_BUNDLE_ENV = "CLIMALAND_CASA_CLM5BGC_ANNUAL_BUNDLE"

required_environment(name) = begin
    value = get(ENV, name, "")
    isempty(value) &&
    error("required production provider environment $name is unset")
    abspath(value)
end

function checked_bundle_path(root, relative, digest, label)
    path = normpath(joinpath(root, String(relative)))
    startswith(path, root * "/") ||
        error("$label path escapes the two-day bundle")
    isfile(path) || error("$label is missing: $path")
    BaseProvider.sha256sum(path) == lowercase(String(digest)) ||
        error("$label checksum mismatch")
    return path
end

function canonical_variable(dataset, name, dimensions)
    variable = dataset[name]
    actual = String.(NCDatasets.dimnames(variable))
    Set(actual) == Set(dimensions) && length(actual) == length(dimensions) ||
        error("$name dimensions are $(Tuple(actual)); expected $dimensions")
    permutation =
        map(dimension -> only(findall(==(dimension), actual)), dimensions)
    return permutedims(
        Float64.(NCDatasets.nomissing(Array(variable))),
        permutation,
    )
end

function load_support(site)
    site in SITES || error("unknown production provider site: $site")
    root = required_environment(TWO_DAY_BUNDLE_ENV)
    manifest_path = joinpath(root, "casa_forced_output_manifest.json")
    isfile(manifest_path) || error("two-day forced-output manifest is missing")
    manifest = JSON.parsefile(manifest_path)
    manifest["schema"] == "climaland-casa-forced-cesm-output-v1" ||
        error("unexpected two-day forced-output schema")
    products =
        filter(record -> record["site"] == String(site), manifest["products"])
    product = only(products)
    initial_path = checked_bundle_path(
        root,
        product["initial_state"],
        product["initial_state_sha256"],
        "$site initial state",
    )
    casa_manifest_path = checked_bundle_path(
        root,
        manifest["casa_manifest"],
        manifest["casa_manifest_sha256"],
        "CASA litter manifest",
    )
    casa_manifest = TOML.parsefile(casa_manifest_path)
    casa_site_record = only(
        filter(record -> record["id"] == String(site), casa_manifest["site"]),
    )
    tape_path = checked_bundle_path(
        dirname(casa_manifest_path),
        casa_site_record["tape"],
        casa_site_record["sha256"],
        "$site CASA litter tape",
    )
    initial_pools = NCDatasets.NCDataset(initial_path) do dataset
        dataset.attrib["restart_sha256"] == manifest["restart_sha256"] ||
            error("$site initial state points to a different CLM restart")
        reverse(
            canonical_variable(dataset, "carbon_pool", ("pool", "layer"));
            dims = 2,
        ) ./ 1000
    end
    tape = NCDatasets.NCDataset(tape_path) do dataset
        active_layer =
            Bool.(vec(canonical_variable(dataset, "active_layer", ("layer",))),)
        thickness =
            vec(canonical_variable(dataset, "layer_thickness", ("layer",)))
        (; active_layer, thickness)
    end
    return (;
        initial_pools,
        tape.active_layer,
        tape.thickness,
        casa_site_record,
        casa_manifest_path,
        accepted_restart_sha256 = lowercase(String(manifest["restart_sha256"])),
    )
end

function record_day(record, record_count)
    record isa Integer || throw(ArgumentError("record must be an integer"))
    1 <= record <= record_count ||
        throw(ArgumentError("record is outside the production window"))
    return fld(record - 1, RECORDS_PER_DAY) + 1
end

node_driver(values, geometry) = BaseProvider.node_driver(values, geometry)

function build_integrated_model(reference, plant, coupling)
    bedrock_layer = count(reference.active_layer)
    reference.active_layer ==
    collect(eachindex(reference.active_layer) .<= bedrock_layer) ||
        error("active CASA tape layers must be contiguous from the surface")
    bedrock_layer > 0 || error("CASA tape has no active soil layer")
    domain =
        CLM5BGC.clm5bgc_column(Float64; layer_thicknesses = reference.thickness)
    shared_plant = BaseProvider.plant_on_surface(
        plant,
        ClimaLand.Domains.obtain_surface_domain(domain),
    )
    geometry = CLM5BGC.layer_geometry(reference.thickness; bedrock_layer)
    drivers = CLM5BGC.PrescribedDrivers(;
        soil_temperature = BaseProvider.layer_driver(
            reference.soil_temperature,
            geometry,
        ),
        soil_matric_potential = BaseProvider.layer_driver(
            reference.soil_matric_potential,
            geometry,
        ),
        anoxia = BaseProvider.layer_driver(reference.anoxia, geometry),
        immobilization_fraction = BaseProvider.layer_driver(
            reference.immobilization_fraction,
            geometry,
        ),
        sand_fraction = BaseProvider.layer_driver(
            reference.sand_fraction,
            geometry,
        ),
        soil_organic_matter_diffusivity = node_driver(
            reference.diffusivity,
            geometry,
        ),
    )
    soil = CLM5BGC.CLM5BGCSoilModel{Float64}(;
        domain,
        geometry,
        drivers,
        temporal_mode = ClimaLand.Soil.Biogeochemistry.LegacyDaily(),
        bedrock_layer,
    )
    return ClimaLand.CASAPlantCLM5BGCSoilModel{Float64}(
        shared_plant,
        soil,
        coupling,
    )
end

function production_setup(site, fixture, record_count)
    support = load_support(site)
    reference = merge(
        fixture,
        (;
            support.initial_pools,
            support.active_layer,
            support.thickness,
            support.casa_site_record,
            support.casa_manifest_path,
        ),
    )
    size(reference.transported, 3) == record_count ||
        error("$site transported input does not cover the production window")
    assets = BaseProvider.checked_site_assets(reference)
    tape_provider = BaseProvider.load_tape_provider(assets.provider)
    plant_setup = Base.invokelatest(tape_provider.build_site, assets.site)
    model = build_integrated_model(
        reference,
        plant_setup.model,
        plant_setup.adapter.parameters,
    )
    initialize! =
        Y -> BaseProvider.initialize_state!(
            Y,
            model,
            model.casa_plant,
            assets.checkpoint,
            reference.initial_pools,
        )
    active_day = Ref(0)
    set_record! =
        record -> begin
            day = record_day(record, record_count)
            if day != active_day[]
                Base.invokelatest(plant_setup.update_daily_forcing!, day)
                active_day[] = day
            end
            nothing
        end
    checkpoint = reference.casa_site_record["provenance"]["initial_checkpoint"]
    return (;
        model,
        initialize_state! = initialize!,
        set_record!,
        accepted_restart_sha256 = support.accepted_restart_sha256,
        casa_initial_checkpoint_sha256 = lowercase(
            String(checkpoint["sha256"]),
        ),
        close! = hasproperty(plant_setup, :close!) ? plant_setup.close! :
                 () -> nothing,
    )
end

ten_day_hybrid_site_setup(site, fixture) =
    production_setup(site, fixture, 10 * 48)

function annual_hybrid_site_setup(site, fixture)
    setup = production_setup(site, fixture, 365 * 48)
    annual_root = required_environment(ANNUAL_BUNDLE_ENV)
    manifest = JSON.parsefile(joinpath(annual_root, "annual_manifest.json"))
    return merge(
        setup,
        (
            independent_casa_source = String(
                manifest["independent_casa_source"],
            ),
        ),
    )
end

end


ten_day_hybrid_site_setup =
    CASACLM5BGCProductionSiteProvider.ten_day_hybrid_site_setup
annual_hybrid_site_setup =
    CASACLM5BGCProductionSiteProvider.annual_hybrid_site_setup
