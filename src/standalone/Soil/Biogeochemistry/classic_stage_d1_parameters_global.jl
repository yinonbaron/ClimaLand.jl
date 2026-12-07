"""
    CLASSICStageD1ScalarParameters{FT}

Store the 29 global scalar D1 parameters from `classicParams`. Field order
maps to `fertstd`, `fertend`, `initial_c2n`, `ntolerance`,
`k_redcoeff_vcmax`, `mossInitial_c2n`, `bnfdpth`, `r_bnf_f`, `nh3atm`,
`nvol_coeff`, `mu_nit`, `topt_nit`, `nitdenitdpth`, `mu_no_nit`,
`mu_n2o_nit`, `mu_denit`, `topt_denit`, `mu_no_denit`, `mu_n2o_denit`,
`denitswthrsh`, `nleach_coeff`, `coeff_p_nh4`, `coeff_p_no3`, `b_nh4`,
`b_no3`, `kphalf`, `C_cost_bnf_s`, `C_cost_mossBNF`, and
`const_c2n_humus`, respectively.

# Fields
- `fertilizer_start_day`:
  Represent the fertilizer start day value from Fortran `fertstd`. Schema dimensions
  `[]`, shape `[]`, and units `day of year`.
- `fertilizer_end_day`:
  Represent the fertilizer end day value from Fortran `fertend`. Schema dimensions `[]`,
  shape `[]`, and units `day of year`.
- `initial_carbon_to_nitrogen_ratio`:
  Represent the initial carbon to nitrogen ratio value from Fortran `initial_c2n`.
  Schema dimensions `[]`, shape `[]`, and units `g C g N-1`.
- `nitrogen_tolerance`:
  Represent the nitrogen tolerance value from Fortran `ntolerance`. Schema dimensions
  `[]`, shape `[]`, and units `g N m-2`.
- `vcmax_reduction_coefficient`:
  Represent the vcmax reduction coefficient value from Fortran `k_redcoeff_vcmax`.
  Schema dimensions `[]`, shape `[]`, and units `g N g C-1`.
- `moss_initial_carbon_to_nitrogen_ratio`:
  Represent the moss initial carbon to nitrogen ratio value from Fortran
  `mossInitial_c2n`. Schema dimensions `[]`, shape `[]`, and units `g C g N-1`.
- `free_living_bnf_depth`:
  Represent the free living bnf depth value from Fortran `bnfdpth`. Schema dimensions
  `[]`, shape `[]`, and units `m`.
- `free_living_bnf_rate`:
  Represent the free living bnf rate value from Fortran `r_bnf_f`. Schema dimensions
  `[]`, shape `[]`, and units `g N kg C-1 day-1`.
- `atmospheric_ammonia`:
  Represent the atmospheric ammonia value from Fortran `nh3atm`. Schema dimensions `[]`,
  shape `[]`, and units `g N m-3`.
- `volatilization_coefficient`:
  Represent the volatilization coefficient value from Fortran `nvol_coeff`. Schema
  dimensions `[]`, shape `[]`, and units `1`.
- `maximum_nitrification_rate`:
  Represent the maximum nitrification rate value from Fortran `mu_nit`. Schema
  dimensions `[]`, shape `[]`, and units `day-1`.
- `optimal_nitrification_temperature`:
  Represent the optimal nitrification temperature value from Fortran `topt_nit`. Schema
  dimensions `[]`, shape `[]`, and units `degC`.
- `nitrification_denitrification_depth`:
  Represent the nitrification denitrification depth value from Fortran `nitdenitdpth`.
  Schema dimensions `[]`, shape `[]`, and units `m`.
- `nitrification_no_rate`:
  Represent the nitrification no rate value from Fortran `mu_no_nit`. Schema dimensions
  `[]`, shape `[]`, and units `1`.
- `nitrification_n2o_rate`:
  Represent the nitrification n2o rate value from Fortran `mu_n2o_nit`. Schema
  dimensions `[]`, shape `[]`, and units `1`.
- `maximum_denitrification_rate`:
  Represent the maximum denitrification rate value from Fortran `mu_denit`. Schema
  dimensions `[]`, shape `[]`, and units `day-1`.
- `optimal_denitrification_temperature`:
  Represent the optimal denitrification temperature value from Fortran `topt_denit`.
  Schema dimensions `[]`, shape `[]`, and units `degC`.
- `denitrification_no_rate`:
  Represent the denitrification no rate value from Fortran `mu_no_denit`. Schema
  dimensions `[]`, shape `[]`, and units `1`.
- `denitrification_n2o_rate`:
  Represent the denitrification n2o rate value from Fortran `mu_n2o_denit`. Schema
  dimensions `[]`, shape `[]`, and units `1`.
- `denitrification_soil_water_threshold`:
  Represent the denitrification soil water threshold value from Fortran `denitswthrsh`.
  Schema dimensions `[]`, shape `[]`, and units `1`.
- `leaching_coefficient`:
  Represent the leaching coefficient value from Fortran `nleach_coeff`. Schema
  dimensions `[]`, shape `[]`, and units `1`.
- `ammonium_partition_coefficient`:
  Represent the ammonium partition coefficient value from Fortran `coeff_p_nh4`. Schema
  dimensions `[]`, shape `[]`, and units `1`.
- `nitrate_partition_coefficient`:
  Represent the nitrate partition coefficient value from Fortran `coeff_p_no3`. Schema
  dimensions `[]`, shape `[]`, and units `1`.
- `ammonium_uptake_shape`:
  Represent the ammonium uptake shape value from Fortran `b_nh4`. Schema dimensions
  `[]`, shape `[]`, and units `1`.
- `nitrate_uptake_shape`:
  Represent the nitrate uptake shape value from Fortran `b_no3`. Schema dimensions `[]`,
  shape `[]`, and units `1`.
- `plant_half_saturation_nitrogen`:
  Represent the plant half saturation nitrogen value from Fortran `kphalf`. Schema
  dimensions `[]`, shape `[]`, and units `g N m-2`.
- `symbiotic_bnf_carbon_cost`:
  Represent the symbiotic bnf carbon cost value from Fortran `C_cost_bnf_s`. Schema
  dimensions `[]`, shape `[]`, and units `g C g N-1`.
- `moss_bnf_carbon_cost`:
  Represent the moss bnf carbon cost value from Fortran `C_cost_mossBNF`. Schema
  dimensions `[]`, shape `[]`, and units `g C g N-1`.
- `humus_carbon_to_nitrogen_ratio`:
  Represent the humus carbon to nitrogen ratio value from Fortran `const_c2n_humus`.
  Schema dimensions `[]`, shape `[]`, and units `g C g N-1`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1ScalarParameters)
```
"""
struct CLASSICStageD1ScalarParameters{FT <: AbstractFloat}
    fertilizer_start_day::Int32
    fertilizer_end_day::Int32
    initial_carbon_to_nitrogen_ratio::FT
    nitrogen_tolerance::FT
    vcmax_reduction_coefficient::FT
    moss_initial_carbon_to_nitrogen_ratio::FT
    free_living_bnf_depth::FT
    free_living_bnf_rate::FT
    atmospheric_ammonia::FT
    volatilization_coefficient::FT
    maximum_nitrification_rate::FT
    optimal_nitrification_temperature::FT
    nitrification_denitrification_depth::FT
    nitrification_no_rate::FT
    nitrification_n2o_rate::FT
    maximum_denitrification_rate::FT
    optimal_denitrification_temperature::FT
    denitrification_no_rate::FT
    denitrification_n2o_rate::FT
    denitrification_soil_water_threshold::FT
    leaching_coefficient::FT
    ammonium_partition_coefficient::FT
    nitrate_partition_coefficient::FT
    ammonium_uptake_shape::FT
    nitrate_uptake_shape::FT
    plant_half_saturation_nitrogen::FT
    symbiotic_bnf_carbon_cost::FT
    moss_bnf_carbon_cost::FT
    humus_carbon_to_nitrogen_ratio::FT
end

"""
    CLASSICStageD1PFTParameters{FT}

Store the 20 global D1 parameter vectors on the 15 source parameter classes.
Field order maps to `c2n_lmax`, `c2n_smax`, `c2n_rmax`, `c2n_lmin`,
`c2n_smin`, `c2n_rmin`, `min_ns2t_l`, `min_ns2t_s`, `min_ns2t_r`,
`gleafmasmax`, `stemmassmax`, `rootmassmax`, `coeff_a`, `nresorp_coeff`,
`Fmax_leaf_N`, `Fmax_stem_N`, `Fmax_root_N`, `r_bnf_s`, `max_frac_bnf`, and
`b_bnf`, respectively.

# Fields
- `maximum_leaf_carbon_to_nitrogen_ratio`:
  Represent the maximum leaf carbon to nitrogen ratio value from Fortran `c2n_lmax`.
  Schema dimensions `[parameter_class]`, shape `[15]`, and units `g C g N-1`.
- `maximum_stem_carbon_to_nitrogen_ratio`:
  Represent the maximum stem carbon to nitrogen ratio value from Fortran `c2n_smax`.
  Schema dimensions `[parameter_class]`, shape `[15]`, and units `g C g N-1`.
- `maximum_root_carbon_to_nitrogen_ratio`:
  Represent the maximum root carbon to nitrogen ratio value from Fortran `c2n_rmax`.
  Schema dimensions `[parameter_class]`, shape `[15]`, and units `g C g N-1`.
- `minimum_leaf_carbon_to_nitrogen_ratio`:
  Represent the minimum leaf carbon to nitrogen ratio value from Fortran `c2n_lmin`.
  Schema dimensions `[parameter_class]`, shape `[15]`, and units `g C g N-1`.
- `minimum_stem_carbon_to_nitrogen_ratio`:
  Represent the minimum stem carbon to nitrogen ratio value from Fortran `c2n_smin`.
  Schema dimensions `[parameter_class]`, shape `[15]`, and units `g C g N-1`.
- `minimum_root_carbon_to_nitrogen_ratio`:
  Represent the minimum root carbon to nitrogen ratio value from Fortran `c2n_rmin`.
  Schema dimensions `[parameter_class]`, shape `[15]`, and units `g C g N-1`.
- `minimum_leaf_nonstructural_fraction`:
  Represent the minimum leaf nonstructural fraction value from Fortran `min_ns2t_l`.
  Schema dimensions `[parameter_class]`, shape `[15]`, and units `1`.
- `minimum_stem_nonstructural_fraction`:
  Represent the minimum stem nonstructural fraction value from Fortran `min_ns2t_s`.
  Schema dimensions `[parameter_class]`, shape `[15]`, and units `1`.
- `minimum_root_nonstructural_fraction`:
  Represent the minimum root nonstructural fraction value from Fortran `min_ns2t_r`.
  Schema dimensions `[parameter_class]`, shape `[15]`, and units `1`.
- `maximum_green_leaf_carbon`:
  Represent the maximum green leaf carbon value from Fortran `gleafmasmax`. Schema
  dimensions `[parameter_class]`, shape `[15]`, and units `kg C m-2`.
- `maximum_stem_carbon`:
  Represent the maximum stem carbon value from Fortran `stemmassmax`. Schema dimensions
  `[parameter_class]`, shape `[15]`, and units `kg C m-2`.
- `maximum_root_carbon`:
  Represent the maximum root carbon value from Fortran `rootmassmax`. Schema dimensions
  `[parameter_class]`, shape `[15]`, and units `kg C m-2`.
- `nitrogen_demand_coefficient`:
  Represent the nitrogen demand coefficient value from Fortran `coeff_a`. Schema
  dimensions `[parameter_class]`, shape `[15]`, and units `g N g C-1 day-1`.
- `nitrogen_resorption_coefficient`:
  Represent the nitrogen resorption coefficient value from Fortran `nresorp_coeff`.
  Schema dimensions `[parameter_class]`, shape `[15]`, and units `1`.
- `maximum_leaf_nitrogen_fraction`:
  Represent the maximum leaf nitrogen fraction value from Fortran `Fmax_leaf_N`. Schema
  dimensions `[parameter_class]`, shape `[15]`, and units `1`.
- `maximum_stem_nitrogen_fraction`:
  Represent the maximum stem nitrogen fraction value from Fortran `Fmax_stem_N`. Schema
  dimensions `[parameter_class]`, shape `[15]`, and units `1`.
- `maximum_root_nitrogen_fraction`:
  Represent the maximum root nitrogen fraction value from Fortran `Fmax_root_N`. Schema
  dimensions `[parameter_class]`, shape `[15]`, and units `1`.
- `symbiotic_bnf_rate`:
  Represent the symbiotic bnf rate value from Fortran `r_bnf_s`. Schema dimensions
  `[parameter_class]`, shape `[15]`, and units `g N m-2 day-1`.
- `maximum_bnf_fraction`:
  Represent the maximum bnf fraction value from Fortran `max_frac_bnf`. Schema
  dimensions `[parameter_class]`, shape `[15]`, and units `1`.
- `bnf_response_shape`:
  Represent the bnf response shape value from Fortran `b_bnf`. Schema dimensions
  `[parameter_class]`, shape `[15]`, and units `1`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1PFTParameters)
```
"""
struct CLASSICStageD1PFTParameters{FT <: AbstractFloat}
    maximum_leaf_carbon_to_nitrogen_ratio::Vector{FT}
    maximum_stem_carbon_to_nitrogen_ratio::Vector{FT}
    maximum_root_carbon_to_nitrogen_ratio::Vector{FT}
    minimum_leaf_carbon_to_nitrogen_ratio::Vector{FT}
    minimum_stem_carbon_to_nitrogen_ratio::Vector{FT}
    minimum_root_carbon_to_nitrogen_ratio::Vector{FT}
    minimum_leaf_nonstructural_fraction::Vector{FT}
    minimum_stem_nonstructural_fraction::Vector{FT}
    minimum_root_nonstructural_fraction::Vector{FT}
    maximum_green_leaf_carbon::Vector{FT}
    maximum_stem_carbon::Vector{FT}
    maximum_root_carbon::Vector{FT}
    nitrogen_demand_coefficient::Vector{FT}
    nitrogen_resorption_coefficient::Vector{FT}
    maximum_leaf_nitrogen_fraction::Vector{FT}
    maximum_stem_nitrogen_fraction::Vector{FT}
    maximum_root_nitrogen_fraction::Vector{FT}
    symbiotic_bnf_rate::Vector{FT}
    maximum_bnf_fraction::Vector{FT}
    bnf_response_shape::Vector{FT}
    function CLASSICStageD1PFTParameters(
        maximum_leaf_carbon_to_nitrogen_ratio::Vector{FT},
        maximum_stem_carbon_to_nitrogen_ratio::Vector{FT},
        maximum_root_carbon_to_nitrogen_ratio::Vector{FT},
        minimum_leaf_carbon_to_nitrogen_ratio::Vector{FT},
        minimum_stem_carbon_to_nitrogen_ratio::Vector{FT},
        minimum_root_carbon_to_nitrogen_ratio::Vector{FT},
        minimum_leaf_nonstructural_fraction::Vector{FT},
        minimum_stem_nonstructural_fraction::Vector{FT},
        minimum_root_nonstructural_fraction::Vector{FT},
        maximum_green_leaf_carbon::Vector{FT},
        maximum_stem_carbon::Vector{FT},
        maximum_root_carbon::Vector{FT},
        nitrogen_demand_coefficient::Vector{FT},
        nitrogen_resorption_coefficient::Vector{FT},
        maximum_leaf_nitrogen_fraction::Vector{FT},
        maximum_stem_nitrogen_fraction::Vector{FT},
        maximum_root_nitrogen_fraction::Vector{FT},
        symbiotic_bnf_rate::Vector{FT},
        maximum_bnf_fraction::Vector{FT},
        bnf_response_shape::Vector{FT},
    ) where {FT <: AbstractFloat}
        values = (
            maximum_leaf_carbon_to_nitrogen_ratio,
            maximum_stem_carbon_to_nitrogen_ratio,
            maximum_root_carbon_to_nitrogen_ratio,
            minimum_leaf_carbon_to_nitrogen_ratio,
            minimum_stem_carbon_to_nitrogen_ratio,
            minimum_root_carbon_to_nitrogen_ratio,
            minimum_leaf_nonstructural_fraction,
            minimum_stem_nonstructural_fraction,
            minimum_root_nonstructural_fraction,
            maximum_green_leaf_carbon,
            maximum_stem_carbon,
            maximum_root_carbon,
            nitrogen_demand_coefficient,
            nitrogen_resorption_coefficient,
            maximum_leaf_nitrogen_fraction,
            maximum_stem_nitrogen_fraction,
            maximum_root_nitrogen_fraction,
            symbiotic_bnf_rate,
            maximum_bnf_fraction,
            bnf_response_shape,
        )
        labels = fieldnames(CLASSICStageD1PFTParameters{FT})
        for (field, label) in zip(values, labels)
            _check_stage_c_shape(field, String(label), (N_PARAMETER_PFTS,))
        end
        return new{FT}(values...)
    end
end

"""
    CLASSICStageD1MossParameters{FT}

Store the two-entry global moss vectors `c2n_Mossmax`, `c2n_Mossmin`, and
`r_bnf_moss` from `classicParams`.

# Fields
- `maximum_carbon_to_nitrogen_ratio`:
  Represent the maximum carbon to nitrogen ratio value from Fortran `c2n_Mossmax`.
  Schema dimensions `[moss_type]`, shape `[2]`, and units `g C g N-1`.
- `minimum_carbon_to_nitrogen_ratio`:
  Represent the minimum carbon to nitrogen ratio value from Fortran `c2n_Mossmin`.
  Schema dimensions `[moss_type]`, shape `[2]`, and units `g C g N-1`.
- `bnf_rate`:
  Represent the bnf rate value from Fortran `r_bnf_moss`. Schema dimensions
  `[moss_type]`, shape `[2]`, and units `g N m-2 day-1`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1MossParameters)
```
"""
struct CLASSICStageD1MossParameters{FT <: AbstractFloat}
    maximum_carbon_to_nitrogen_ratio::Vector{FT}
    minimum_carbon_to_nitrogen_ratio::Vector{FT}
    bnf_rate::Vector{FT}
    function CLASSICStageD1MossParameters(
        maximum_carbon_to_nitrogen_ratio::Vector{FT},
        minimum_carbon_to_nitrogen_ratio::Vector{FT},
        bnf_rate::Vector{FT},
    ) where {FT <: AbstractFloat}
        values = (
            maximum_carbon_to_nitrogen_ratio,
            minimum_carbon_to_nitrogen_ratio,
            bnf_rate,
        )
        labels = fieldnames(CLASSICStageD1MossParameters{FT})
        for (field, label) in zip(values, labels)
            _check_stage_c_shape(field, String(label), (2,))
        end
        return new{FT}(values...)
    end
end

"""
    CLASSICStageD1PFTClassification

Store the literal global PFT classifications from `ctempfts` and
`reindexPFTs`. The validated values bind the 12 CTEM PFT codes to the five
CLASS groups used by the D1 oracle.

# Fields
- `pft_kind_code`:
  Represent the pft kind code value from Fortran `ctempfts`. Schema dimensions `[pft]`,
  shape `[12]`, and units `CLASSIC PFT code`.
- `class_to_ctem_range`:
  Represent the class to ctem range value from Fortran `reindexPFTs`. Schema dimensions
  `[class_pft,range_bound]`, shape `[5,2]`, and units `CTEM PFT index`.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1PFTClassification)
```
"""
struct CLASSICStageD1PFTClassification
    pft_kind_code::Vector{Int32}
    class_to_ctem_range::Matrix{Int32}
    function CLASSICStageD1PFTClassification(
        pft_kind_code::Vector{Int32},
        class_to_ctem_range::Matrix{Int32},
    )
        _check_stage_c_shape(pft_kind_code, "pft_kind_code", (N_PFTS,))
        _check_stage_c_shape(class_to_ctem_range, "class_to_ctem_range", (5, 2))
        pft_kind_code == Int32[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12] ||
            throw(ArgumentError("pft_kind_code differs from the D1 codebook"))
        class_to_ctem_range == Int32[1 2; 3 5; 6 7; 8 10; 11 12] || throw(
            ArgumentError(
                "class_to_ctem_range differs from the D1 reindex mapping",
            ),
        )
        return new(pft_kind_code, class_to_ctem_range)
    end
end

"""
    CLASSICStageD1Parameters{FT}

Compose the frozen Stage C parameters with the four global, source-traceable
D1 parameter groups.

# Fields
- `stage_c`:
  Bundle the stage c component as `CLASSICStageCParameters`; nested fields retain their
  documented source mappings, shapes, and units.
- `scalar`:
  Bundle the scalar component as `CLASSICStageD1ScalarParameters`; nested fields retain
  their documented source mappings, shapes, and units.
- `pft`:
  Bundle the pft component as `CLASSICStageD1PFTParameters`; nested fields retain their
  documented source mappings, shapes, and units.
- `moss`:
  Bundle the moss component as `CLASSICStageD1MossParameters`; nested fields retain
  their documented source mappings, shapes, and units.
- `classification`:
  Bundle the classification component as `CLASSICStageD1PFTClassification`; nested
  fields retain their documented source mappings, shapes, and units.

# Examples
```julia
using ClimaLand
const CLASSIC = ClimaLand.Soil.Biogeochemistry.CLASSIC
fieldnames(CLASSIC.CLASSICStageD1Parameters)
```
"""
struct CLASSICStageD1Parameters{FT <: AbstractFloat}
    stage_c::CLASSICStageCParameters{FT}
    scalar::CLASSICStageD1ScalarParameters{FT}
    pft::CLASSICStageD1PFTParameters{FT}
    moss::CLASSICStageD1MossParameters{FT}
    classification::CLASSICStageD1PFTClassification
end
