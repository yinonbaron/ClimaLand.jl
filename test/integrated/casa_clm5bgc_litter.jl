using Test
import ClimaLand
import StaticArrays
using ClimaLand: LegacyDaily
using ClimaLand.Soil.Biogeochemistry

const CLM5BGC = Biogeochemistry.CLM5BGC

function litter_adapter(
    ::Type{FT},
    thicknesses;
    bedrock_layer = length(thicknesses),
) where {FT}
    geometry = CLM5BGC.layer_geometry(
        FT.(thicknesses);
        bedrock_layer,
    )
    parameters = ClimaLand.CLM5BGCLitterCouplingParameters{FT}(;
        leaf_metabolic_fraction = FT(0.5),
        root_metabolic_fraction = FT(0.25),
        leaf_lignin_fraction = FT(0.2),
        root_lignin_fraction = FT(0.3),
        leaf_efolding_depth = FT(0.1),
        rooting_depth = FT(0.5),
    )
    return ClimaLand.CASACLM5BGCLitterAdapter(parameters, geometry)
end

@testset "CASA litter mapping and normalization" begin
    for FT in (Float32, Float64)
        for (thicknesses, bedrock_layer) in (
            (FT[0.1, 0.2, 0.3, 0.4], 3),
            (FT[0.05, 0.15, 0.25, 0.35, 0.45], 5),
        )
            adapter = litter_adapter(FT, thicknesses; bedrock_layer)
            snapshot = ClimaLand.CASATurnoverSnapshot{FT}(;
                leaf = FT(0.6),
                wood = FT(0.2),
                fine_root = FT(0.4),
                root_exudate = zero(FT),
            )

            ClimaLand.map_casa_litter!(adapter, snapshot)

            expected_surface = StaticArrays.SVector{7, FT}(
                FT(0.4),
                FT(0.45),
                FT(0.15),
                FT(0.2),
                zero(FT),
                zero(FT),
                zero(FT),
            )
            @test adapter.surface_flux ≈ expected_surface rtol = 8eps(FT)
            @test adapter.root_exudate == zero(FT)
            @test adapter.bedrock_layer == bedrock_layer
            @test adapter.layer_thicknesses == thicknesses

            integrated = adapter.volumetric_flux * thicknesses
            @test integrated ≈ expected_surface rtol = 16eps(FT)
            @test all(iszero, adapter.volumetric_flux[5:7, :])
            if bedrock_layer < length(thicknesses)
                @test all(
                    iszero,
                    adapter.volumetric_flux[:, (bedrock_layer + 1):end],
                )
            end
            @test !ismutabletype(typeof(adapter))

            # CWD and leaf litter share the aboveground profile, while the
            # root profile places relatively more input at depth.
            active = 1:bedrock_layer
            @test adapter.volumetric_flux[CLM5BGC.I_CWD, active] ≈
                  adapter.leaf_profile[active] .* snapshot.wood
            root_litr1 =
                snapshot.fine_root * adapter.parameters.root_metabolic_fraction
            @test adapter.root_profile[bedrock_layer] * root_litr1 >
                  adapter.leaf_profile[bedrock_layer] *
                  snapshot.leaf *
                  adapter.parameters.leaf_metabolic_fraction

            for layer in active
                z = -adapter.geometry.node_depth[layer]
                @test adapter(z, zero(FT)) ≈
                      adapter.volumetric_flux[:, layer]
            end
            if bedrock_layer < length(thicknesses)
                z = -adapter.geometry.node_depth[bedrock_layer + 1]
                @test all(iszero, adapter(z, zero(FT)))
            end
        end
    end
end

@testset "CASA litter mapping rejects unsupported inputs" begin
    FT = Float64
    @test_throws "leaf_lignin_fraction" ClimaLand.CLM5BGCLitterCouplingParameters{
        FT,
    }(
        ;
        leaf_metabolic_fraction = FT(0.5),
        root_metabolic_fraction = FT(0.25),
        leaf_lignin_fraction = FT(1.1),
        root_lignin_fraction = FT(0.3),
        leaf_efolding_depth = FT(0.1),
        rooting_depth = FT(0.5),
    )
    @test_throws "root_lignin_fraction" ClimaLand.CLM5BGCLitterCouplingParameters{
        FT,
    }(
        ;
        leaf_metabolic_fraction = FT(0.5),
        root_metabolic_fraction = FT(0.25),
        leaf_lignin_fraction = FT(0.2),
        root_lignin_fraction = FT(-0.1),
        leaf_efolding_depth = FT(0.1),
        rooting_depth = FT(0.5),
    )
    @test_throws "leaf_efolding_depth" ClimaLand.CLM5BGCLitterCouplingParameters{
        FT,
    }(
        ;
        leaf_metabolic_fraction = FT(0.5),
        root_metabolic_fraction = FT(0.25),
        leaf_lignin_fraction = FT(0.2),
        root_lignin_fraction = FT(0.3),
        leaf_efolding_depth = zero(FT),
        rooting_depth = FT(0.5),
    )
    @test_throws "rooting_depth" ClimaLand.CLM5BGCLitterCouplingParameters{FT}(;
        leaf_metabolic_fraction = FT(0.5),
        root_metabolic_fraction = FT(0.25),
        leaf_lignin_fraction = FT(0.2),
        root_lignin_fraction = FT(0.3),
        leaf_efolding_depth = FT(0.1),
        rooting_depth = FT(-1),
    )

    adapter = litter_adapter(FT, FT[0.1, 0.2, 0.3])
    @test_throws "root exudation" ClimaLand.map_casa_litter!(
        adapter,
        ClimaLand.CASATurnoverSnapshot{FT}(;
            leaf = FT(0.1),
            wood = FT(0.1),
            fine_root = FT(0.1),
            root_exudate = FT(1e-8),
        ),
    )
    @test_throws "nonnegative" ClimaLand.map_casa_litter!(
        adapter,
        ClimaLand.CASATurnoverSnapshot{FT}(;
            leaf = FT(-0.1),
            wood = FT(0.1),
            fine_root = FT(0.1),
        ),
    )
end

@testset "CASA litter snapshot drives one CLM column step" begin
    FT = Float64
    thicknesses = FT[0.1, 0.2, 0.3, 0.4]
    bedrock_layer = 3
    adapter = litter_adapter(FT, thicknesses; bedrock_layer)
    snapshot = ClimaLand.CASATurnoverSnapshot{FT}(;
        leaf = FT(6e-8),
        wood = FT(2e-8),
        fine_root = FT(4e-8),
    )
    ClimaLand.map_casa_litter!(adapter, snapshot)

    domain = CLM5BGC.clm5bgc_column(FT; layer_thicknesses = thicknesses)
    drivers = CLM5BGC.PrescribedDrivers(;
        soil_temperature = (z, t) -> FT(280),
        soil_matric_potential = (z, t) -> FT(-15),
        transported_carbon_input = adapter,
    )
    model = CLM5BGC.CLM5BGCSoilModel{FT}(;
        domain,
        drivers,
        temporal_mode = LegacyDaily(),
        bedrock_layer,
    )
    Y, p, _ = ClimaLand.initialize(model)
    Y .= zero(FT)
    ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))

    dt = FT(1800)
    CLM5BGC.make_legacy_step(model)(Y, p, zero(FT), dt)

    for (index, pool) in enumerate(CLM5BGC.POOL_NAMES)
        field = getproperty(Y.clm5bgc_soil, Symbol(:c_, pool))
        column = reverse(vec(Array(CLM5BGC.column_matrix(field))))
        @test sum(column .* thicknesses) ≈
              dt * adapter.surface_flux[index] rtol = 32eps(FT) atol = eps(FT)
        @test all(iszero, column[(bedrock_layer + 1):end])
    end
    @test all(iszero, Array(parent(p.clm5bgc_soil.direct_carbon_input)))
end

@testset "CLM initial below-bedrock mass is remapped once" begin
    FT = Float64
    thicknesses = FT[0.1, 0.2, 0.3, 0.4]
    bedrock_layer = 2
    domain = CLM5BGC.clm5bgc_column(FT; layer_thicknesses = thicknesses)
    drivers = CLM5BGC.PrescribedDrivers(;
        soil_temperature = (z, t) -> FT(280),
        soil_matric_potential = (z, t) -> FT(-15),
    )
    model = CLM5BGC.CLM5BGCSoilModel{FT}(;
        domain,
        drivers,
        temporal_mode = LegacyDaily(),
        bedrock_layer,
    )
    Y, p, _ = ClimaLand.initialize(model)
    Y .= zero(FT)
    for pool in CLM5BGC.POOL_NAMES
        field = getproperty(Y.clm5bgc_soil, Symbol(:c_, pool))
        column = CLM5BGC.column_matrix(field)
        column[:, 1] .= reverse(FT[1, 2, 3, 4])
    end
    expected_inventory = sum(FT[1, 2, 3, 4] .* thicknesses)

    ClimaLand.make_set_initial_cache(model)(p, Y, zero(FT))

    for pool in CLM5BGC.POOL_NAMES
        field = getproperty(Y.clm5bgc_soil, Symbol(:c_, pool))
        column = reverse(vec(Array(CLM5BGC.column_matrix(field))))
        @test sum(column .* thicknesses) ≈ expected_inventory rtol = 8eps(FT)
        @test all(iszero, column[(bedrock_layer + 1):end])
    end
end
