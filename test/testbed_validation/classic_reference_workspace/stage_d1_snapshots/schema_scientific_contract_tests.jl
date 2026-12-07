using Test
import TOML

const D1_RAW = TOML.parsefile(joinpath(@__DIR__, "schema.toml"))
const D1_TRAJECTORY =
    TOML.parsefile(joinpath(@__DIR__, "..", "stage_d1_trajectory_bundle", "schema.toml"))

d1_field(schema, name) = only(filter(field -> field["name"] == name, schema["field"]))

@testset "D1 classification payloads have literal, validated semantics" begin
    ctem = d1_field(D1_RAW, "static.ctem_pft_kind_code")
    @test ctem["dtype"] == "int32"
    @test ctem["dimensions"] == ["pft"]
    @test ctem["shape"] == [12]
    @test ctem["codebook"] == [
        "1=NdlEvgTr",
        "2=NdlDcdTr",
        "3=BdlEvgTr",
        "4=BdlDCoTr",
        "5=BdlDDrTr",
        "6=CropC3",
        "7=CropC4",
        "8=GrassC3",
        "9=GrassC4",
        "10=Sedge",
        "11=BdlEvgSh",
        "12=BdlDCoSh",
    ]

    mapping = d1_field(D1_RAW, "static.class_to_ctem_range")
    @test mapping["dtype"] == "int32"
    @test mapping["dimensions"] == ["class_pft", "range_bound"]
    @test mapping["shape"] == [5, 2]
    @test mapping["range_components"] == ["ctem_start", "ctem_end"]
    @test mapping["class_pft_row_order"] ==
          ["1=NdlTr", "2=BdlTr", "3=Crops", "4=Grass", "5=BdlSh"]
end

@testset "D1 compiled dimensions are bound to sealed DE-Hai configuration" begin
    @test D1_RAW["compiled_dimensions"] == Dict("ican" => 5, "icc" => 12, "kk" => 15)
    @test D1_RAW["oracle_namelist_dimensions"] == Dict("testican" => 5, "testicc" => 12)
end

@testset "D1 parameter dtypes and units are source-exact" begin
    expected = Dict(
        "static.fertstd" => ("int32", "day of year"),
        "static.fertend" => ("int32", "day of year"),
        "static.initial_c2n" => ("float64", "g C g N-1"),
        "static.mossInitial_c2n" => ("float64", "g C g N-1"),
        "static.const_c2n_humus" => ("float64", "g C g N-1"),
        "static.ntolerance" => ("float64", "g N m-2"),
        "static.k_redcoeff_vcmax" => ("float64", "g N g C-1"),
        "static.bnfdpth" => ("float64", "m"),
        "static.nitdenitdpth" => ("float64", "m"),
        "static.r_bnf_f" => ("float64", "g N kg C-1 day-1"),
        "static.nh3atm" => ("float64", "g N m-3"),
        "static.mu_nit" => ("float64", "day-1"),
        "static.mu_denit" => ("float64", "day-1"),
        "static.topt_nit" => ("float64", "degC"),
        "static.topt_denit" => ("float64", "degC"),
        "static.kphalf" => ("float64", "g N m-2"),
        "static.C_cost_bnf_s" => ("float64", "g C g N-1"),
        "static.C_cost_mossBNF" => ("float64", "g C g N-1"),
        "static.c2n_lmax" => ("float64", "g C g N-1"),
        "static.c2n_smax" => ("float64", "g C g N-1"),
        "static.c2n_rmax" => ("float64", "g C g N-1"),
        "static.c2n_lmin" => ("float64", "g C g N-1"),
        "static.c2n_smin" => ("float64", "g C g N-1"),
        "static.c2n_rmin" => ("float64", "g C g N-1"),
        "static.c2n_Mossmax" => ("float64", "g C g N-1"),
        "static.c2n_Mossmin" => ("float64", "g C g N-1"),
        "static.gleafmasmax" => ("float64", "kg C m-2"),
        "static.stemmassmax" => ("float64", "kg C m-2"),
        "static.rootmassmax" => ("float64", "kg C m-2"),
        "static.coeff_a" => ("float64", "g N g C-1 day-1"),
        "static.r_bnf_s" => ("float64", "g N m-2 day-1"),
        "static.r_bnf_moss" => ("float64", "g N m-2 day-1"),
    )
    for (name, (dtype, units)) in expected
        field = d1_field(D1_RAW, name)
        @test field["dtype"] == dtype
        @test field["units"] == units
    end
end

@testset "D1 derived budgets state independent, moss-free closure semantics" begin
    expected_formula = Dict(
        "audit.ammonium_nitrogen_budget_residual" => "abs(post_ammonium - (baseline_ammonium + fertilizer + deposition_nh4 - volatilization - nitrification - nitrification_no - nitrification_n2o + litter_mineralization + humus_mineralization - ammonium_immobilization - ammonium_uptake))",
        "audit.nitrate_nitrogen_budget_residual" => "abs(post_nitrate - (baseline_nitrate + deposition_no3 + nitrification - denitrification - leaching - nitrate_immobilization - nitrate_uptake))",
        "audit.plant_nitrogen_budget_residual" => "abs(post_green_brown_stem_root - (baseline_green_brown_stem_root + ammonium_uptake + nitrate_uptake + natural_bnf + anthropogenic_bnf - leaf_litterfall - stem_litterfall - root_litterfall))",
        "audit.organic_nitrogen_budget_residual" => "abs(post_litter_soil - (baseline_litter_soil + vascular_litterfall + free_living_bnf - litter_mineralization - humus_mineralization + ammonium_immobilization + nitrate_immobilization))",
        "audit.coupled_nitrogen_budget_residual" => "abs(coverage_weighted_post_ammonium_nitrate_green_brown_stem_root_litter_soil - (coverage_weighted_baseline_ammonium_nitrate_green_brown_stem_root_litter_soil + coverage_weighted_total_bnf + coverage_weighted_fertilizer + coverage_weighted_deposition_nh4 + coverage_weighted_deposition_no3 - coverage_weighted_volatilization - coverage_weighted_leaching - coverage_weighted_nitrification_no - coverage_weighted_nitrification_n2o - coverage_weighted_denitrification))",
    )
    for (name, formula) in expected_formula
        field = d1_field(D1_TRAJECTORY, name)
        @test field["formula"] == formula
        @test field["residual_convention"] == "absolute"
        @test field["baseline"] == "after_nitrogen_initialization"
        @test field["evaluation"] == "post_transition"
        @test !isempty(field["budget_scope"])
        @test field["moss_terms"] == "excluded"
        @test !isempty(field["weighting"])
        @test field["sampling"] == "instantaneous"
    end
    coupled = d1_field(D1_TRAJECTORY, "audit.coupled_nitrogen_budget_residual")
    @test coupled["independent_recomputation"] === true
    @test coupled["weighting"] ==
          "12 PFT fcancmx fractions plus bare fraction 1-sum(fcancmx); category 14 excluded"
    @test !occursin("budget_residual", coupled["formula"])

    for name in (
        "audit.c2nveg_litr",
        "audit.c2nveg_humus",
        "audit.c2nveg_l",
        "audit.c2nveg_s",
        "audit.c2nveg_r",
        "audit.c2nveg_wp",
        "audit.nstress",
        "audit.redcoeff_vcmax",
        "audit.nvgbiomas_veg",
    )
        @test d1_field(D1_TRAJECTORY, name)["sampling"] == "instantaneous"
    end
end
