export CASATurnoverSnapshot,
    CLM5BGCLitterCouplingParameters,
    CASACLM5BGCLitterAdapter,
    map_casa_litter!

const _CLM5BGCLitterSoil = Soil.Biogeochemistry.CLM5BGC

"""
    CASATurnoverSnapshot{FT}(; leaf, wood, fine_root, root_exudate = 0)

One start-of-step CASA vegetation-turnover snapshot. All fields are surface
litter fluxes in kg C m^-2 s^-1. Root exudation remains explicit in the
coupling boundary, but the CASA-CLM5BGC carbon-only adapter accepts only zero
because soluble rhizodeposition is not dead-root litter.
"""
struct CASATurnoverSnapshot{FT <: AbstractFloat}
    leaf::FT
    wood::FT
    fine_root::FT
    root_exudate::FT
end

function CASATurnoverSnapshot{FT}(;
    leaf,
    wood,
    fine_root,
    root_exudate = zero(FT),
) where {FT <: AbstractFloat}
    return CASATurnoverSnapshot{FT}(
        FT(leaf),
        FT(wood),
        FT(fine_root),
        FT(root_exudate),
    )
end

"""
    CLM5BGCLitterCouplingParameters{FT}

Parameters mapping CASA surface litter fluxes into CLM5BGC volumetric pool
inputs. Metabolic fractions are fractions of total leaf or fine-root turnover.
Lignin fractions split the remaining structural material between lignin and
cellulose. Depths are in meters.

`leaf_efolding_depth` defines CLM's exponential aboveground litter routing
profile. `rooting_depth` defines the default CASA/ClimaLand exponential root
distribution. Both profiles are normalized over active soil above bedrock.
"""
struct CLM5BGCLitterCouplingParameters{FT <: AbstractFloat}
    leaf_metabolic_fraction::FT
    root_metabolic_fraction::FT
    leaf_lignin_fraction::FT
    root_lignin_fraction::FT
    leaf_efolding_depth::FT
    rooting_depth::FT
end

function CLM5BGCLitterCouplingParameters{FT}(;
    leaf_metabolic_fraction,
    root_metabolic_fraction,
    leaf_lignin_fraction,
    root_lignin_fraction,
    leaf_efolding_depth,
    rooting_depth,
) where {FT <: AbstractFloat}
    leaf_metabolic = FT(leaf_metabolic_fraction)
    root_metabolic = FT(root_metabolic_fraction)
    leaf_lignin = FT(leaf_lignin_fraction)
    root_lignin = FT(root_lignin_fraction)
    leaf_depth = FT(leaf_efolding_depth)
    root_depth = FT(rooting_depth)

    zero(FT) <= leaf_metabolic <= one(FT) ||
        error("leaf_metabolic_fraction must lie in [0, 1].")
    zero(FT) <= root_metabolic <= one(FT) ||
        error("root_metabolic_fraction must lie in [0, 1].")
    zero(FT) <= leaf_lignin <= one(FT) ||
        error("leaf_lignin_fraction must lie in [0, 1].")
    zero(FT) <= root_lignin <= one(FT) ||
        error("root_lignin_fraction must lie in [0, 1].")
    leaf_depth > zero(FT) || error("leaf_efolding_depth must be positive.")
    root_depth > zero(FT) || error("rooting_depth must be positive.")

    return CLM5BGCLitterCouplingParameters{FT}(
        leaf_metabolic,
        root_metabolic,
        leaf_lignin,
        root_lignin,
        leaf_depth,
        root_depth,
    )
end

Base.broadcastable(parameters::CLM5BGCLitterCouplingParameters) =
    tuple(parameters)

"""
    CASACLM5BGCLitterAdapter(parameters, geometry)

Reusable one-column CASA-to-CLM5BGC litter mapper. Call
[`map_casa_litter!`](@ref) with a [`CASATurnoverSnapshot`](@ref), then pass the
adapter itself as `PrescribedDrivers.transported_carbon_input`.

`surface_flux` is in kg C m^-2 s^-1 in `CLM5BGC.POOL_NAMES` order.
`volumetric_flux` is a pool-by-layer matrix in CLM's top-down order and units
kg C m^-3 s^-1. Its depth integral equals `surface_flux`; all entries below
`bedrock_layer` are zero. The adapter is immutable and mapping mutates only its
preallocated arrays. This adapter is the host-side, one-column coupling
boundary used by fixed-interval runs and driver-tape construction; its
Vector-backed callable is not a GPU field driver.
"""
struct CASACLM5BGCLitterAdapter{FT <: AbstractFloat, P, G}
    parameters::P
    geometry::G
    leaf_profile::Vector{FT}
    root_profile::Vector{FT}
    surface_flux::Vector{FT}
    volumetric_flux::Matrix{FT}
    root_exudate::FT
    layer_thicknesses::Vector{FT}
    bedrock_layer::Int
end

function normalized_litter_profile(raw_profile, thicknesses, bedrock_layer)
    FT = eltype(thicknesses)
    profile = zeros(FT, length(thicknesses))
    normalization = zero(FT)
    for layer in 1:bedrock_layer
        value = FT(raw_profile(layer))
        isfinite(value) && value >= zero(FT) ||
            error("litter routing profiles must be finite and nonnegative.")
        profile[layer] = value
        normalization += value * thicknesses[layer]
    end
    normalization > zero(FT) ||
        error("litter routing profiles must have positive mass above bedrock.")
    for layer in 1:bedrock_layer
        profile[layer] /= normalization
    end
    residual = one(FT)
    for layer in 1:bedrock_layer
        residual -= profile[layer] * thicknesses[layer]
    end
    profile[bedrock_layer] += residual / thicknesses[bedrock_layer]
    return profile
end

function CASACLM5BGCLitterAdapter(
    parameters::CLM5BGCLitterCouplingParameters{FT},
    geometry::_CLM5BGCLitterSoil.LayerGeometry{FT},
) where {FT}
    thicknesses = copy(geometry.thickness)
    bedrock_layer = geometry.bedrock_layer
    leaf_profile = normalized_litter_profile(
        layer -> exp(
            -geometry.node_depth[layer] / parameters.leaf_efolding_depth,
        ),
        thicknesses,
        bedrock_layer,
    )
    root_profile = normalized_litter_profile(
        layer -> Canopy.root_distribution(
            -geometry.node_depth[layer],
            parameters.rooting_depth,
        ),
        thicknesses,
        bedrock_layer,
    )
    return CASACLM5BGCLitterAdapter{
        FT,
        typeof(parameters),
        typeof(geometry),
    }(
        parameters,
        geometry,
        leaf_profile,
        root_profile,
        zeros(FT, _CLM5BGCLitterSoil.N_POOLS),
        zeros(FT, _CLM5BGCLitterSoil.N_POOLS, length(geometry.thickness)),
        zero(FT),
        thicknesses,
        bedrock_layer,
    )
end

"""
    map_casa_litter!(adapter, snapshot)

Map one CASA surface-turnover snapshot into CLM5BGC's transported volumetric
inputs. Leaf litter and wood use the normalized CLM-compatible surface
profile, fine-root litter uses the normalized CASA/ClimaLand root profile,
wood enters CWD, and no direct input is produced.
"""
function map_casa_litter!(
    adapter::CASACLM5BGCLitterAdapter{FT},
    snapshot::CASATurnoverSnapshot{FT},
) where {FT}
    all(
        flux -> isfinite(flux) && flux >= zero(FT),
        (snapshot.leaf, snapshot.wood, snapshot.fine_root),
    ) || error(
        "CASA turnover surface litter fluxes must be finite and nonnegative.",
    )
    iszero(snapshot.root_exudate) || error(
        "nonzero root exudation is unsupported by the CASA-CLM5BGC litter adapter.",
    )

    parameters = adapter.parameters
    leaf_metabolic = snapshot.leaf * parameters.leaf_metabolic_fraction
    leaf_structural = snapshot.leaf - leaf_metabolic
    leaf_lignin = leaf_structural * parameters.leaf_lignin_fraction
    leaf_cellulose = leaf_structural - leaf_lignin
    root_metabolic = snapshot.fine_root * parameters.root_metabolic_fraction
    root_structural = snapshot.fine_root - root_metabolic
    root_lignin = root_structural * parameters.root_lignin_fraction
    root_cellulose = root_structural - root_lignin

    surface_flux = adapter.surface_flux
    surface_flux .= zero(FT)
    surface_flux[_CLM5BGCLitterSoil.I_LITTER_METABOLIC] =
        leaf_metabolic + root_metabolic
    surface_flux[_CLM5BGCLitterSoil.I_LITTER_CELLULOSE] =
        leaf_cellulose + root_cellulose
    surface_flux[_CLM5BGCLitterSoil.I_LITTER_LIGNIN] =
        leaf_lignin + root_lignin
    surface_flux[_CLM5BGCLitterSoil.I_CWD] = snapshot.wood

    volumetric_flux = adapter.volumetric_flux
    volumetric_flux .= zero(FT)
    for layer in 1:adapter.bedrock_layer
        leaf_weight = adapter.leaf_profile[layer]
        root_weight = adapter.root_profile[layer]
        volumetric_flux[_CLM5BGCLitterSoil.I_LITTER_METABOLIC, layer] =
            leaf_metabolic * leaf_weight + root_metabolic * root_weight
        volumetric_flux[_CLM5BGCLitterSoil.I_LITTER_CELLULOSE, layer] =
            leaf_cellulose * leaf_weight + root_cellulose * root_weight
        volumetric_flux[_CLM5BGCLitterSoil.I_LITTER_LIGNIN, layer] =
            leaf_lignin * leaf_weight + root_lignin * root_weight
        volumetric_flux[_CLM5BGCLitterSoil.I_CWD, layer] =
            snapshot.wood * leaf_weight
    end
    return adapter
end

@inline function (adapter::CASACLM5BGCLitterAdapter{FT})(z, t) where {FT}
    depth = -FT(z)
    active_bottom = adapter.geometry.interface_depth[adapter.bedrock_layer + 1]
    if depth < zero(FT) || depth > active_bottom
        return StaticArrays.SVector{_CLM5BGCLitterSoil.N_POOLS, FT}(
            ntuple(_ -> zero(FT), Val(_CLM5BGCLitterSoil.N_POOLS)),
        )
    end
    layer = min(
        searchsortedlast(adapter.geometry.interface_depth, depth),
        adapter.bedrock_layer,
    )
    return StaticArrays.SVector{_CLM5BGCLitterSoil.N_POOLS, FT}(
        ntuple(
            pool -> @inbounds(adapter.volumetric_flux[pool, layer]),
            Val(_CLM5BGCLitterSoil.N_POOLS),
        ),
    )
end
