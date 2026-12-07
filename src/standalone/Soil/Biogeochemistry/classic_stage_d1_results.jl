"""
    CLASSICStageD1PFTAndBareAudit{FT}

Store the 25 D1 audit arrays on the 13 active vascular-plus-bare categories.
Field order maps to `bnf_tot`, `bnf_free`, `nitrifveg`, `denitveg`,
`no_nitveg`, `no_denitveg`, `no_nitdenitveg`, `n2o_nitveg`,
`n2o_denitveg`, `n2o_nitdenitveg`, `n2_denitveg`, `nvolveg`, `nleachveg`,
`appl_fert`, `ndep_nh4`, `ndep_no3`, `c2nveg_litr`, `c2nveg_humus`,
`nhumtrsveg`, `nmineralveg_litr`, `nmineralveg_humus`,
`nimmobilveg_nh4`, `nimmobilveg_no3`, `netnmineralveg`, and
`fNnetlandveg`, respectively.

# Fields
- `total_bnf`:
  Represent the total bnf value from Fortran `bnf_tot`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `free_living_bnf`:
  Represent the free living bnf value from Fortran `bnf_free`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `nitrification`:
  Represent the nitrification value from Fortran `nitrifveg`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `denitrification`:
  Represent the denitrification value from Fortran `denitveg`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `nitrification_no`:
  Represent the nitrification no value from Fortran `no_nitveg`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `denitrification_no`:
  Represent the denitrification no value from Fortran `no_denitveg`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `total_no`:
  Represent the total no value from Fortran `no_nitdenitveg`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `nitrification_n2o`:
  Represent the nitrification n2o value from Fortran `n2o_nitveg`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `denitrification_n2o`:
  Represent the denitrification n2o value from Fortran `n2o_denitveg`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `total_n2o`:
  Represent the total n2o value from Fortran `n2o_nitdenitveg`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `denitrification_n2`:
  Represent the denitrification n2 value from Fortran `n2_denitveg`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `volatilization`:
  Represent the volatilization value from Fortran `nvolveg`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `leaching`:
  Represent the leaching value from Fortran `nleachveg`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `applied_fertilizer`:
  Represent the applied fertilizer value from Fortran `appl_fert`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `ammonium_deposition`:
  Represent the ammonium deposition value from Fortran `ndep_nh4`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `nitrate_deposition`:
  Represent the nitrate deposition value from Fortran `ndep_no3`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `litter_carbon_to_nitrogen_ratio`:
  Represent the litter carbon to nitrogen ratio value from Fortran `c2nveg_litr`. Schema
  dimensions `[tile,pft_and_bare]`, shape `[1,13]`, and units `g C g N-1`.
- `humus_carbon_to_nitrogen_ratio`:
  Represent the humus carbon to nitrogen ratio value from Fortran `c2nveg_humus`. Schema
  dimensions `[tile,pft_and_bare]`, shape `[1,13]`, and units `g C g N-1`.
- `humification`:
  Represent the humification value from Fortran `nhumtrsveg`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `litter_mineralization`:
  Represent the litter mineralization value from Fortran `nmineralveg_litr`. Schema
  dimensions `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `humus_mineralization`:
  Represent the humus mineralization value from Fortran `nmineralveg_humus`. Schema
  dimensions `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `ammonium_immobilization`:
  Represent the ammonium immobilization value from Fortran `nimmobilveg_nh4`. Schema
  dimensions `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `nitrate_immobilization`:
  Represent the nitrate immobilization value from Fortran `nimmobilveg_no3`. Schema
  dimensions `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `net_mineralization`:
  Represent the net mineralization value from Fortran `netnmineralveg`. Schema
  dimensions `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.
- `land_nitrogen_limitation_factor`:
  Represent the land nitrogen limitation factor value from Fortran `fNnetlandveg`.
  Schema dimensions `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2 day-1`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1PFTAndBareAudit)
```
"""
struct CLASSICStageD1PFTAndBareAudit{FT <: AbstractFloat}
    total_bnf::Matrix{FT}
    free_living_bnf::Matrix{FT}
    nitrification::Matrix{FT}
    denitrification::Matrix{FT}
    nitrification_no::Matrix{FT}
    denitrification_no::Matrix{FT}
    total_no::Matrix{FT}
    nitrification_n2o::Matrix{FT}
    denitrification_n2o::Matrix{FT}
    total_n2o::Matrix{FT}
    denitrification_n2::Matrix{FT}
    volatilization::Matrix{FT}
    leaching::Matrix{FT}
    applied_fertilizer::Matrix{FT}
    ammonium_deposition::Matrix{FT}
    nitrate_deposition::Matrix{FT}
    litter_carbon_to_nitrogen_ratio::Matrix{FT}
    humus_carbon_to_nitrogen_ratio::Matrix{FT}
    humification::Matrix{FT}
    litter_mineralization::Matrix{FT}
    humus_mineralization::Matrix{FT}
    ammonium_immobilization::Matrix{FT}
    nitrate_immobilization::Matrix{FT}
    net_mineralization::Matrix{FT}
    land_nitrogen_limitation_factor::Matrix{FT}
    function CLASSICStageD1PFTAndBareAudit(
        total_bnf::Matrix{FT},
        free_living_bnf::Matrix{FT},
        nitrification::Matrix{FT},
        denitrification::Matrix{FT},
        nitrification_no::Matrix{FT},
        denitrification_no::Matrix{FT},
        total_no::Matrix{FT},
        nitrification_n2o::Matrix{FT},
        denitrification_n2o::Matrix{FT},
        total_n2o::Matrix{FT},
        denitrification_n2::Matrix{FT},
        volatilization::Matrix{FT},
        leaching::Matrix{FT},
        applied_fertilizer::Matrix{FT},
        ammonium_deposition::Matrix{FT},
        nitrate_deposition::Matrix{FT},
        litter_carbon_to_nitrogen_ratio::Matrix{FT},
        humus_carbon_to_nitrogen_ratio::Matrix{FT},
        humification::Matrix{FT},
        litter_mineralization::Matrix{FT},
        humus_mineralization::Matrix{FT},
        ammonium_immobilization::Matrix{FT},
        nitrate_immobilization::Matrix{FT},
        net_mineralization::Matrix{FT},
        land_nitrogen_limitation_factor::Matrix{FT},
    ) where {FT <: AbstractFloat}
        values = (
            total_bnf,
            free_living_bnf,
            nitrification,
            denitrification,
            nitrification_no,
            denitrification_no,
            total_no,
            nitrification_n2o,
            denitrification_n2o,
            total_n2o,
            denitrification_n2,
            volatilization,
            leaching,
            applied_fertilizer,
            ammonium_deposition,
            nitrate_deposition,
            litter_carbon_to_nitrogen_ratio,
            humus_carbon_to_nitrogen_ratio,
            humification,
            litter_mineralization,
            humus_mineralization,
            ammonium_immobilization,
            nitrate_immobilization,
            net_mineralization,
            land_nitrogen_limitation_factor,
        )
        labels = fieldnames(CLASSICStageD1PFTAndBareAudit{FT})
        for (field, label) in zip(values, labels)
            _check_stage_c_shape(field, String(label), (1, N_CATEGORIES))
        end
        return new{FT}(values...)
    end
end

"""
    CLASSICStageD1PlantAudit{FT}

Store the 30 plant-interaction audit arrays on the 12 CTEM PFT categories.
Field order maps exactly to the frozen schema sequence from `bnf_nat` through
`redcoeff_vcmax`.

# Fields
- `natural_bnf`:
  Represent the natural bnf value from Fortran `bnf_nat`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `anthropogenic_bnf`:
  Represent the anthropogenic bnf value from Fortran `bnf_ant`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `nitrogen_stress`:
  Represent the nitrogen stress value from Fortran `nstress`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `1`.
- `weighted_potential_npp_nitrogen_demand`:
  Represent the weighted potential npp nitrogen demand value from Fortran
  `ndemandveg_wp_npp`. Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `g N
  m-2 day-1`.
- `potential_ammonium_uptake`:
  Represent the potential ammonium uptake value from Fortran `nuptakeveg_p_nh4`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `potential_nitrate_uptake`:
  Represent the potential nitrate uptake value from Fortran `nuptakeveg_p_no3`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `actual_ammonium_uptake`:
  Represent the actual ammonium uptake value from Fortran `nuptakeveg_a_actl_nh4`.
  Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `actual_nitrate_uptake`:
  Represent the actual nitrate uptake value from Fortran `nuptakeveg_a_actl_no3`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `total_nitrogen_uptake`:
  Represent the total nitrogen uptake value from Fortran `nuptakeveg`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `leaf_nitrogen_allocation`:
  Represent the leaf nitrogen allocation value from Fortran `nallocveg_l`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `stem_nitrogen_allocation`:
  Represent the stem nitrogen allocation value from Fortran `nallocveg_s`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `root_nitrogen_allocation`:
  Represent the root nitrogen allocation value from Fortran `nallocveg_r`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `stem_nitrogen_resorption`:
  Represent the stem nitrogen resorption value from Fortran `nresorpedveg_s`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `root_nitrogen_resorption`:
  Represent the root nitrogen resorption value from Fortran `nresorpedveg_r`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `stem_to_leaf_nitrogen_reallocation`:
  Represent the stem to leaf nitrogen reallocation value from Fortran
  `nre_allocveg_s2l`. Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2
  day-1`.
- `root_to_leaf_nitrogen_reallocation`:
  Represent the root to leaf nitrogen reallocation value from Fortran
  `nre_allocveg_r2l`. Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2
  day-1`.
- `leaf_nonstructural_to_structural_nitrogen`:
  Represent the leaf nonstructural to structural nitrogen value from Fortran
  `nleafns2sveg`. Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2
  day-1`.
- `stem_nonstructural_to_structural_nitrogen`:
  Represent the stem nonstructural to structural nitrogen value from Fortran
  `nstemns2sveg`. Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2
  day-1`.
- `root_nonstructural_to_structural_nitrogen`:
  Represent the root nonstructural to structural nitrogen value from Fortran
  `nrootns2sveg`. Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2
  day-1`.
- `leaf_nitrogen_litterfall`:
  Represent the leaf nitrogen litterfall value from Fortran `nlitrveg_l`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `stem_nitrogen_litterfall`:
  Represent the stem nitrogen litterfall value from Fortran `nlitrveg_s`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `root_nitrogen_litterfall`:
  Represent the root nitrogen litterfall value from Fortran `nlitrveg_r`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `total_nitrogen_litterfall`:
  Represent the total nitrogen litterfall value from Fortran `nlitrveg`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2 day-1`.
- `grass_green_to_brown_leaf_nitrogen`:
  Represent the grass green to brown leaf nitrogen value from Fortran
  `gl2bl_grass_nflux`. Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `g N
  m-2 day-1`.
- `leaf_carbon_to_nitrogen_ratio`:
  Represent the leaf carbon to nitrogen ratio value from Fortran `c2nveg_l`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g C g N-1`.
- `stem_carbon_to_nitrogen_ratio`:
  Represent the stem carbon to nitrogen ratio value from Fortran `c2nveg_s`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g C g N-1`.
- `root_carbon_to_nitrogen_ratio`:
  Represent the root carbon to nitrogen ratio value from Fortran `c2nveg_r`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g C g N-1`.
- `whole_plant_carbon_to_nitrogen_ratio`:
  Represent the whole plant carbon to nitrogen ratio value from Fortran `c2nveg_wp`.
  Schema dimensions `[tile,pft]`, shape `[1,12]`, and units `g C g N-1`.
- `vegetation_nitrogen_biomass`:
  Represent the vegetation nitrogen biomass value from Fortran `nvgbiomas_veg`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `g N m-2`.
- `vcmax_reduction_coefficient`:
  Represent the vcmax reduction coefficient value from Fortran `redcoeff_vcmax`. Schema
  dimensions `[tile,pft]`, shape `[1,12]`, and units `1`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1PlantAudit)
```
"""
struct CLASSICStageD1PlantAudit{FT <: AbstractFloat}
    natural_bnf::Matrix{FT}
    anthropogenic_bnf::Matrix{FT}
    nitrogen_stress::Matrix{FT}
    weighted_potential_npp_nitrogen_demand::Matrix{FT}
    potential_ammonium_uptake::Matrix{FT}
    potential_nitrate_uptake::Matrix{FT}
    actual_ammonium_uptake::Matrix{FT}
    actual_nitrate_uptake::Matrix{FT}
    total_nitrogen_uptake::Matrix{FT}
    leaf_nitrogen_allocation::Matrix{FT}
    stem_nitrogen_allocation::Matrix{FT}
    root_nitrogen_allocation::Matrix{FT}
    stem_nitrogen_resorption::Matrix{FT}
    root_nitrogen_resorption::Matrix{FT}
    stem_to_leaf_nitrogen_reallocation::Matrix{FT}
    root_to_leaf_nitrogen_reallocation::Matrix{FT}
    leaf_nonstructural_to_structural_nitrogen::Matrix{FT}
    stem_nonstructural_to_structural_nitrogen::Matrix{FT}
    root_nonstructural_to_structural_nitrogen::Matrix{FT}
    leaf_nitrogen_litterfall::Matrix{FT}
    stem_nitrogen_litterfall::Matrix{FT}
    root_nitrogen_litterfall::Matrix{FT}
    total_nitrogen_litterfall::Matrix{FT}
    grass_green_to_brown_leaf_nitrogen::Matrix{FT}
    leaf_carbon_to_nitrogen_ratio::Matrix{FT}
    stem_carbon_to_nitrogen_ratio::Matrix{FT}
    root_carbon_to_nitrogen_ratio::Matrix{FT}
    whole_plant_carbon_to_nitrogen_ratio::Matrix{FT}
    vegetation_nitrogen_biomass::Matrix{FT}
    vcmax_reduction_coefficient::Matrix{FT}
    function CLASSICStageD1PlantAudit(
        natural_bnf::Matrix{FT},
        anthropogenic_bnf::Matrix{FT},
        nitrogen_stress::Matrix{FT},
        weighted_potential_npp_nitrogen_demand::Matrix{FT},
        potential_ammonium_uptake::Matrix{FT},
        potential_nitrate_uptake::Matrix{FT},
        actual_ammonium_uptake::Matrix{FT},
        actual_nitrate_uptake::Matrix{FT},
        total_nitrogen_uptake::Matrix{FT},
        leaf_nitrogen_allocation::Matrix{FT},
        stem_nitrogen_allocation::Matrix{FT},
        root_nitrogen_allocation::Matrix{FT},
        stem_nitrogen_resorption::Matrix{FT},
        root_nitrogen_resorption::Matrix{FT},
        stem_to_leaf_nitrogen_reallocation::Matrix{FT},
        root_to_leaf_nitrogen_reallocation::Matrix{FT},
        leaf_nonstructural_to_structural_nitrogen::Matrix{FT},
        stem_nonstructural_to_structural_nitrogen::Matrix{FT},
        root_nonstructural_to_structural_nitrogen::Matrix{FT},
        leaf_nitrogen_litterfall::Matrix{FT},
        stem_nitrogen_litterfall::Matrix{FT},
        root_nitrogen_litterfall::Matrix{FT},
        total_nitrogen_litterfall::Matrix{FT},
        grass_green_to_brown_leaf_nitrogen::Matrix{FT},
        leaf_carbon_to_nitrogen_ratio::Matrix{FT},
        stem_carbon_to_nitrogen_ratio::Matrix{FT},
        root_carbon_to_nitrogen_ratio::Matrix{FT},
        whole_plant_carbon_to_nitrogen_ratio::Matrix{FT},
        vegetation_nitrogen_biomass::Matrix{FT},
        vcmax_reduction_coefficient::Matrix{FT},
    ) where {FT <: AbstractFloat}
        values = (
            natural_bnf,
            anthropogenic_bnf,
            nitrogen_stress,
            weighted_potential_npp_nitrogen_demand,
            potential_ammonium_uptake,
            potential_nitrate_uptake,
            actual_ammonium_uptake,
            actual_nitrate_uptake,
            total_nitrogen_uptake,
            leaf_nitrogen_allocation,
            stem_nitrogen_allocation,
            root_nitrogen_allocation,
            stem_nitrogen_resorption,
            root_nitrogen_resorption,
            stem_to_leaf_nitrogen_reallocation,
            root_to_leaf_nitrogen_reallocation,
            leaf_nonstructural_to_structural_nitrogen,
            stem_nonstructural_to_structural_nitrogen,
            root_nonstructural_to_structural_nitrogen,
            leaf_nitrogen_litterfall,
            stem_nitrogen_litterfall,
            root_nitrogen_litterfall,
            total_nitrogen_litterfall,
            grass_green_to_brown_leaf_nitrogen,
            leaf_carbon_to_nitrogen_ratio,
            stem_carbon_to_nitrogen_ratio,
            root_carbon_to_nitrogen_ratio,
            whole_plant_carbon_to_nitrogen_ratio,
            vegetation_nitrogen_biomass,
            vcmax_reduction_coefficient,
        )
        labels = fieldnames(CLASSICStageD1PlantAudit{FT})
        for (field, label) in zip(values, labels)
            _check_stage_c_shape(field, String(label), (1, N_PFTS))
        end
        return new{FT}(values...)
    end
end

"""
    CLASSICStageD1MossAudit{FT}

Store the nine tile-level moss audits. Fields map to `bnf_moss`,
`redcoeff_vcmaxMoss`, `nhumtrsmoss`, `c2nMoss_litr`, `c2nMoss_humus`,
`c2nMoss_live`, `nmineralmoss_litr`, `nmineralmoss_humus`, and
`nlitrveg_moss`, respectively. `bnf_moss` is a recomputed output, not state.

# Fields
- `bnf`:
  Represent the bnf value from Fortran `bnf_moss`. Schema dimensions `[tile]`, shape
  `[1]`, and units `g N m-2 day-1`.
- `vcmax_reduction_coefficient`:
  Represent the vcmax reduction coefficient value from Fortran `redcoeff_vcmaxMoss`.
  Schema dimensions `[tile]`, shape `[1]`, and units `1`.
- `humification`:
  Represent the humification value from Fortran `nhumtrsmoss`. Schema dimensions
  `[tile]`, shape `[1]`, and units `g N m-2 day-1`.
- `litter_carbon_to_nitrogen_ratio`:
  Represent the litter carbon to nitrogen ratio value from Fortran `c2nMoss_litr`.
  Schema dimensions `[tile]`, shape `[1]`, and units `g C g N-1`.
- `humus_carbon_to_nitrogen_ratio`:
  Represent the humus carbon to nitrogen ratio value from Fortran `c2nMoss_humus`.
  Schema dimensions `[tile]`, shape `[1]`, and units `g C g N-1`.
- `live_carbon_to_nitrogen_ratio`:
  Represent the live carbon to nitrogen ratio value from Fortran `c2nMoss_live`. Schema
  dimensions `[tile]`, shape `[1]`, and units `g C g N-1`.
- `litter_mineralization`:
  Represent the litter mineralization value from Fortran `nmineralmoss_litr`. Schema
  dimensions `[tile]`, shape `[1]`, and units `g N m-2 day-1`.
- `humus_mineralization`:
  Represent the humus mineralization value from Fortran `nmineralmoss_humus`. Schema
  dimensions `[tile]`, shape `[1]`, and units `g N m-2 day-1`.
- `nitrogen_litterfall`:
  Represent the nitrogen litterfall value from Fortran `nlitrveg_moss`. Schema
  dimensions `[tile]`, shape `[1]`, and units `g N m-2 day-1`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1MossAudit)
```
"""
struct CLASSICStageD1MossAudit{FT <: AbstractFloat}
    bnf::Vector{FT}
    vcmax_reduction_coefficient::Vector{FT}
    humification::Vector{FT}
    litter_carbon_to_nitrogen_ratio::Vector{FT}
    humus_carbon_to_nitrogen_ratio::Vector{FT}
    live_carbon_to_nitrogen_ratio::Vector{FT}
    litter_mineralization::Vector{FT}
    humus_mineralization::Vector{FT}
    nitrogen_litterfall::Vector{FT}
    function CLASSICStageD1MossAudit(
        bnf::Vector{FT},
        vcmax_reduction_coefficient::Vector{FT},
        humification::Vector{FT},
        litter_carbon_to_nitrogen_ratio::Vector{FT},
        humus_carbon_to_nitrogen_ratio::Vector{FT},
        live_carbon_to_nitrogen_ratio::Vector{FT},
        litter_mineralization::Vector{FT},
        humus_mineralization::Vector{FT},
        nitrogen_litterfall::Vector{FT},
    ) where {FT <: AbstractFloat}
        values = (
            bnf,
            vcmax_reduction_coefficient,
            humification,
            litter_carbon_to_nitrogen_ratio,
            humus_carbon_to_nitrogen_ratio,
            live_carbon_to_nitrogen_ratio,
            litter_mineralization,
            humus_mineralization,
            nitrogen_litterfall,
        )
        labels = fieldnames(CLASSICStageD1MossAudit{FT})
        for (field, label) in zip(values, labels)
            _check_stage_c_shape(field, String(label), (1,))
        end
        return new{FT}(values...)
    end
end

"""
    CLASSICStageD1BudgetAudit{FT}

Store independently recomputed absolute D1 budget residuals. Moss terms are
excluded from these initial mineral/no-moss acceptance budgets.

# Fields
- `ammonium_nitrogen_residual`:
  Represent the ammonium nitrogen residual value from Fortran `derived`. Schema
  dimensions `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2`.
- `nitrate_nitrogen_residual`:
  Represent the nitrate nitrogen residual value from Fortran `derived`. Schema
  dimensions `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2`.
- `plant_nitrogen_residual`:
  Represent the plant nitrogen residual value from Fortran `derived`. Schema dimensions
  `[tile,pft]`, shape `[1,12]`, and units `g N m-2`.
- `organic_nitrogen_residual`:
  Represent the organic nitrogen residual value from Fortran `derived`. Schema
  dimensions `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2`.
- `coupled_nitrogen_residual`:
  Represent the coupled nitrogen residual value from Fortran `derived`. Schema
  dimensions `[tile]`, shape `[1]`, and units `g N m-2`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1BudgetAudit)
```
"""
struct CLASSICStageD1BudgetAudit{FT <: AbstractFloat}
    ammonium_nitrogen_residual::Matrix{FT}
    nitrate_nitrogen_residual::Matrix{FT}
    plant_nitrogen_residual::Matrix{FT}
    organic_nitrogen_residual::Matrix{FT}
    coupled_nitrogen_residual::Vector{FT}
    function CLASSICStageD1BudgetAudit(
        ammonium_nitrogen_residual::Matrix{FT},
        nitrate_nitrogen_residual::Matrix{FT},
        plant_nitrogen_residual::Matrix{FT},
        organic_nitrogen_residual::Matrix{FT},
        coupled_nitrogen_residual::Vector{FT},
    ) where {FT <: AbstractFloat}
        _check_stage_c_shape(
            ammonium_nitrogen_residual,
            "ammonium_nitrogen_residual",
            (1, N_CATEGORIES),
        )
        _check_stage_c_shape(
            nitrate_nitrogen_residual,
            "nitrate_nitrogen_residual",
            (1, N_CATEGORIES),
        )
        _check_stage_c_shape(
            plant_nitrogen_residual,
            "plant_nitrogen_residual",
            (1, N_PFTS),
        )
        _check_stage_c_shape(
            organic_nitrogen_residual,
            "organic_nitrogen_residual",
            (1, N_CATEGORIES),
        )
        _check_stage_c_shape(
            coupled_nitrogen_residual,
            "coupled_nitrogen_residual",
            (1,),
        )
        return new{FT}(
            ammonium_nitrogen_residual,
            nitrate_nitrogen_residual,
            plant_nitrogen_residual,
            organic_nitrogen_residual,
            coupled_nitrogen_residual,
        )
    end
end

"""
    CLASSICStageD1PlantResult{FT}

Return the plant-owned nitrogen snapshot after one D1 transition.

# Fields
- `nitrogen`:
  Bundle the nitrogen component as `CLASSICPlantNitrogenState`; nested fields retain
  their documented source mappings, shapes, and units.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1PlantResult)
```
"""
struct CLASSICStageD1PlantResult{FT <: AbstractFloat}
    nitrogen::CLASSICPlantNitrogenState{FT}
end

"""
    CLASSICStageD1NitrogenInitializationCheckpoint{FT}

Store soil and plant nitrogen after source phase B.

# Fields
- `soil_nitrogen`:
  Bundle the soil nitrogen component as `CLASSICSoilNitrogenState`; nested fields retain
  their documented source mappings, shapes, and units.
- `plant_nitrogen`:
  Bundle the plant nitrogen component as `CLASSICPlantNitrogenState`; nested fields
  retain their documented source mappings, shapes, and units.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1NitrogenInitializationCheckpoint)
```
"""
struct CLASSICStageD1NitrogenInitializationCheckpoint{FT <: AbstractFloat}
    soil_nitrogen::CLASSICSoilNitrogenState{FT}
    plant_nitrogen::CLASSICPlantNitrogenState{FT}
end

"""
    CLASSICStageD1EnvironmentalCheckpoint{FT}

Store the three soil pools changed by environmental processes through source
phase I: `soilnmas`, `nh4_mass`, and `no3_mass`.

# Fields
- `organic_soil`:
  Represent the organic soil value from Fortran `soilnmas`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2`.
- `ammonium`:
  Represent the ammonium value from Fortran `nh4_mass`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2`.
- `nitrate`:
  Represent the nitrate value from Fortran `no3_mass`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1EnvironmentalCheckpoint)
```
"""
struct CLASSICStageD1EnvironmentalCheckpoint{FT <: AbstractFloat}
    organic_soil::Matrix{FT}
    ammonium::Matrix{FT}
    nitrate::Matrix{FT}
    function CLASSICStageD1EnvironmentalCheckpoint(
        organic_soil::Matrix{FT},
        ammonium::Matrix{FT},
        nitrate::Matrix{FT},
    ) where {FT <: AbstractFloat}
        values = (organic_soil, ammonium, nitrate)
        labels = fieldnames(CLASSICStageD1EnvironmentalCheckpoint{FT})
        for (field, label) in zip(values, labels)
            _check_stage_c_shape(field, String(label), (1, N_CATEGORIES))
        end
        return new{FT}(values...)
    end
end

"""
    CLASSICStageD1PlantExchangeCheckpoint{FT}

Store plant nitrogen and the four soil/moss pools changed through source
phase L.

# Fields
- `plant_nitrogen`:
  Bundle the plant nitrogen component as `CLASSICPlantNitrogenState`; nested fields
  retain their documented source mappings, shapes, and units.
- `ammonium`:
  Represent the ammonium value from Fortran `nh4_mass`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2`.
- `nitrate`:
  Represent the nitrate value from Fortran `no3_mass`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2`.
- `organic_litter`:
  Represent the organic litter value from Fortran `nlitrmass`. Schema dimensions
  `[tile,pft_and_bare]`, shape `[1,13]`, and units `g N m-2`.
- `moss_litter`:
  Represent the moss litter value from Fortran `litrmsmossN`. Schema dimensions
  `[tile]`, shape `[1]`, and units `g N m-2`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1PlantExchangeCheckpoint)
```
"""
struct CLASSICStageD1PlantExchangeCheckpoint{FT <: AbstractFloat}
    plant_nitrogen::CLASSICPlantNitrogenState{FT}
    ammonium::Matrix{FT}
    nitrate::Matrix{FT}
    organic_litter::Matrix{FT}
    moss_litter::Vector{FT}
    function CLASSICStageD1PlantExchangeCheckpoint(
        plant_nitrogen::CLASSICPlantNitrogenState{FT},
        ammonium::Matrix{FT},
        nitrate::Matrix{FT},
        organic_litter::Matrix{FT},
        moss_litter::Vector{FT},
    ) where {FT <: AbstractFloat}
        for (field, label) in (
            (ammonium, "ammonium"),
            (nitrate, "nitrate"),
            (organic_litter, "organic_litter"),
        )
            _check_stage_c_shape(field, label, (1, N_CATEGORIES))
        end
        _check_stage_c_shape(moss_litter, "moss_litter", (1,))
        return new{FT}(
            plant_nitrogen,
            ammonium,
            nitrate,
            organic_litter,
            moss_litter,
        )
    end
end

"""
    CLASSICStageD1OrganicTransformationCheckpoint{FT}

Store all soil-owned nitrogen after source phase N.

# Fields
- `soil_nitrogen`:
  Bundle the soil nitrogen component as `CLASSICSoilNitrogenState`; nested fields retain
  their documented source mappings, shapes, and units.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1OrganicTransformationCheckpoint)
```
"""
struct CLASSICStageD1OrganicTransformationCheckpoint{FT <: AbstractFloat}
    soil_nitrogen::CLASSICSoilNitrogenState{FT}
end

"""
    CLASSICStageD1Audit{FT}

Compose frozen Stage C evidence with all 64 D1 source audits and five
independent absolute budget residuals.

# Fields
- `stage_c`:
  Bundle the stage c component as `CLASSICStageCAudit`; nested fields retain their
  documented source mappings, shapes, and units.
- `pft_and_bare`:
  Bundle the pft and bare component as `CLASSICStageD1PFTAndBareAudit`; nested fields
  retain their documented source mappings, shapes, and units.
- `plant`:
  Bundle the plant component as `CLASSICStageD1PlantAudit`; nested fields retain their
  documented source mappings, shapes, and units.
- `moss`:
  Bundle the moss component as `CLASSICStageD1MossAudit`; nested fields retain their
  documented source mappings, shapes, and units.
- `budgets`:
  Bundle the budgets component as `CLASSICStageD1BudgetAudit`; nested fields retain
  their documented source mappings, shapes, and units.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1Audit)
```
"""
struct CLASSICStageD1Audit{FT <: AbstractFloat}
    stage_c::CLASSICStageCAudit{FT}
    pft_and_bare::CLASSICStageD1PFTAndBareAudit{FT}
    plant::CLASSICStageD1PlantAudit{FT}
    moss::CLASSICStageD1MossAudit{FT}
    budgets::CLASSICStageD1BudgetAudit{FT}
end

"""
    CLASSICStageD1Phases{FT}

Compose frozen Stage C checkpoints with the D1 checkpoints after source
phases B, I, L, and N, in that order.

# Fields
- `stage_c`:
  Bundle the stage c component as `CLASSICStageCPhases`; nested fields retain their
  documented source mappings, shapes, and units.
- `after_nitrogen_initialization`:
  Bundle the after nitrogen initialization component as
  `CLASSICStageD1NitrogenInitializationCheckpoint`; nested fields retain their
  documented source mappings, shapes, and units.
- `after_environmental_processes`:
  Bundle the after environmental processes component as
  `CLASSICStageD1EnvironmentalCheckpoint`; nested fields retain their documented source
  mappings, shapes, and units.
- `after_plant_exchange`:
  Bundle the after plant exchange component as `CLASSICStageD1PlantExchangeCheckpoint`;
  nested fields retain their documented source mappings, shapes, and units.
- `after_organic_transformations`:
  Bundle the after organic transformations component as
  `CLASSICStageD1OrganicTransformationCheckpoint`; nested fields retain their documented
  source mappings, shapes, and units.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1Phases)
```
"""
struct CLASSICStageD1Phases{FT <: AbstractFloat}
    stage_c::CLASSICStageCPhases{FT}
    after_nitrogen_initialization::CLASSICStageD1NitrogenInitializationCheckpoint{
        FT,
    }
    after_environmental_processes::CLASSICStageD1EnvironmentalCheckpoint{FT}
    after_plant_exchange::CLASSICStageD1PlantExchangeCheckpoint{FT}
    after_organic_transformations::CLASSICStageD1OrganicTransformationCheckpoint{
        FT,
    }
end

"""
    CLASSICStageD1Transition{FT}

Return recurrent soil state, plant-owned results, audit evidence, and
source-ordered checkpoints from one D1 transition.

# Fields
- `state`:
  Bundle the state component as `CLASSICStageD1State`; nested fields retain their
  documented source mappings, shapes, and units.
- `plant_result`:
  Bundle the plant result component as `CLASSICStageD1PlantResult`; nested fields retain
  their documented source mappings, shapes, and units.
- `audit`:
  Bundle the audit component as `CLASSICStageD1Audit`; nested fields retain their
  documented source mappings, shapes, and units.
- `phases`:
  Bundle the phases component as `CLASSICStageD1Phases`; nested fields retain their
  documented source mappings, shapes, and units.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1Transition)
```
"""
struct CLASSICStageD1Transition{FT <: AbstractFloat}
    state::CLASSICStageD1State{FT}
    plant_result::CLASSICStageD1PlantResult{FT}
    audit::CLASSICStageD1Audit{FT}
    phases::CLASSICStageD1Phases{FT}
end
