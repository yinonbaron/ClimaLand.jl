"""
    CLASSICStageD1BalanceError

Report the first source-ordered Phase S nitrogen-balance failure.

# Fields
- `code`: Preserve the negative source failure code for the failed pool family
  [-].
- `index`: Identify the one-based PFT or PFT-and-bare category that failed [-].

See also [`_check_stage_d1_phase_s_source_balance!`](@ref),
[`_apply_stage_d1_phase_s!`](@ref).
"""
struct CLASSICStageD1BalanceError <: Exception
    code::Int32
    index::Int32
end

function Base.showerror(io::IO, error::CLASSICStageD1BalanceError)
    print(io, "Stage D1 nitrogen balance failure ", error.code, " at ", error.index)
end

function _stage_d1_phase_s_fail(code, index)
    throw(CLASSICStageD1BalanceError(Int32(code), Int32(index)))
end

function _stage_d1_phase_s_check(diff, tolerance, code, index)
    isfinite(diff) ||
        throw(ArgumentError("Phase S balance difference must be finite"))
    diff > tolerance && _stage_d1_phase_s_fail(code, index)
    return nothing
end

function _stage_d1_phase_s_weighted_pft(values, cover)
    result = zero(eltype(values))
    for pft in 1:N_PFTS
        result += values[1, pft] * cover[1, pft]
    end
    return result
end

"""
    _check_stage_d1_phase_s_source_balance!(grid_soil, grid_balance, uptake,
        post_allocation, fertilizer, phase_o, baseline, audit, forcing,
        parameters)

Check the source `balnit` nitrogen balances in their exact first-failure order.
This validator runs only for `spinfast == 1` from
[`_apply_stage_d1_phase_s!`](@ref). It compares the post-Phase-O pools against
the Phase-B initialization checkpoint, daily flux audits, and ready Phase
E/J/K3/P caches. Pool stocks use [g N m⁻²] and one-day process fluxes use
[g N m⁻² day⁻¹]. Annual deposition is split equally between ammonium and
nitrate and divided by 365 or 366 days.

The check intentionally preserves source asymmetries: ammonium and nitrate
apply nested absolute values before subtracting PFT uptake; non-grass brown
leaf differences are zero; stem and root use one-sided signed comparisons;
and bare litter excludes plant litterfall. A difference equal to the tolerance
passes. No argument is mutated.

# Arguments
- `grid_soil`: Ready Phase P2a bare fraction and grid soil pools [g N m⁻²].
- `grid_balance`: Ready Phase P2b grid plant pools [g N m⁻²] and nitrogen
  process fluxes [g N m⁻² day⁻¹].
- `uptake`: Ready Phase J corrected ammonium and nitrate uptake
  [g N m⁻² day⁻¹].
- `post_allocation`: Ready Phase K3 leaf, stem, and root net changes
  [g N m⁻² day⁻¹].
- `fertilizer`: Ready Phase E tile-weighted fertilizer application
  [g N m⁻² day⁻¹].
- `phase_o`: Read-only post-Phase-O soil and plant pools [g N m⁻²].
- `baseline`: Read-only Phase-B initialization checkpoint [g N m⁻²].
- `audit`: Read-only D1 process-flux audits [g N m⁻² day⁻¹].
- `forcing`: Read-only cover, deposition, and calendar forcing.
- `parameters`: Read-only spinup, tolerance, moss, and PFT-class parameters.

# Returns
Return `nothing` when every balance passes. Throw
[`CLASSICStageD1BalanceError`](@ref) at the first tolerance failure.

# See also
[`_apply_stage_d1_phase_s!`](@ref),
[`_prepare_stage_d1_phase_s_budgets!`](@ref).
"""
function _check_stage_d1_phase_s_source_balance!(
    grid_soil::CLASSICStageD1PhasePGridSoilCache{FT},
    grid_balance::CLASSICStageD1PhasePBalanceCache{FT},
    uptake::CLASSICStageD1PlantExchangeCache{FT},
    post_allocation::CLASSICStageD1PostAllocationCache{FT},
    fertilizer::CLASSICStageD1FertilizerBalanceCache{FT},
    phase_o::CLASSICStageD1PhaseOCache{FT},
    baseline::CLASSICStageD1NitrogenInitializationCheckpoint{FT},
    audit::CLASSICStageD1Audit{FT},
    forcing::CLASSICStageD1Forcing{FT},
    parameters::CLASSICStageD1Parameters{FT},
) where {FT}
    tolerance = parameters.scalar.nitrogen_tolerance
    pft_audit = audit.pft_and_bare
    plant_audit = audit.plant
    soil = phase_o.soil
    plant = phase_o.plant
    baseline_soil = baseline.soil_nitrogen
    baseline_plant = baseline.plant_nitrogen
    days = forcing.stage_c.leap_year == Int32(1) ? FT(366) : FT(365)
    deposition = FT(0.5) * only(forcing.environment.deposition_nitrogen) / days

    for category in 1:N_CATEGORIES
        diff = abs(
            soil.ammonium[1, category] -
            (
                baseline_soil.ammonium[1, category] +
                pft_audit.applied_fertilizer[1, category] +
                deposition -
                pft_audit.volatilization[1, category] -
                pft_audit.nitrification[1, category] -
                pft_audit.nitrification_no[1, category] -
                pft_audit.nitrification_n2o[1, category] +
                pft_audit.litter_mineralization[1, category] +
                pft_audit.humus_mineralization[1, category] -
                pft_audit.ammonium_immobilization[1, category]
            ),
        )
        diff = abs(diff + zero(FT))
        if category <= N_PFTS
            diff = abs(diff - uptake.total_ammonium_uptake[1, category])
        end
        _stage_d1_phase_s_check(diff, tolerance, -1, category)
    end

    for category in 1:N_CATEGORIES
        diff = abs(
            soil.nitrate[1, category] -
            (
                baseline_soil.nitrate[1, category] +
                deposition +
                pft_audit.nitrification[1, category] -
                pft_audit.denitrification[1, category] -
                pft_audit.leaching[1, category] -
                pft_audit.nitrate_immobilization[1, category]
            ),
        )
        if category <= N_PFTS
            diff = abs(diff - uptake.total_nitrate_uptake[1, category])
        end
        _stage_d1_phase_s_check(diff, tolerance, -2, category)
    end

    kinds = parameters.classification.pft_kind_code
    for pft in 1:N_PFTS
        if kinds[pft] in (Int32(8), Int32(9), Int32(10))
            diff =
                plant.green_leaf[1, pft] -
                (
                    baseline_plant.green_leaf[1, pft] +
                    post_allocation.leaf_net_change[1, pft] -
                    plant_audit.grass_green_to_brown_leaf_nitrogen[1, pft]
                )
        else
            diff =
                plant.green_leaf[1, pft] -
                (
                    baseline_plant.green_leaf[1, pft] +
                    post_allocation.leaf_net_change[1, pft] -
                    plant_audit.leaf_nitrogen_litterfall[1, pft]
                )
        end
        _stage_d1_phase_s_check(abs(diff), tolerance, -5, pft)
    end

    for pft in 1:N_PFTS
        diff = zero(FT)
        if kinds[pft] in (Int32(8), Int32(9), Int32(10))
            diff = abs(
                plant.brown_leaf[1, pft] -
                (
                    baseline_plant.brown_leaf[1, pft] +
                    plant_audit.grass_green_to_brown_leaf_nitrogen[1, pft] -
                    plant_audit.leaf_nitrogen_litterfall[1, pft]
                ),
            )
        end
        _stage_d1_phase_s_check(diff, tolerance, -6, pft)
    end

    for pft in 1:N_PFTS
        diff =
            plant.stem[1, pft] -
            (
                baseline_plant.stem[1, pft] +
                post_allocation.stem_net_change[1, pft] -
                plant_audit.stem_nitrogen_litterfall[1, pft]
            )
        _stage_d1_phase_s_check(diff, tolerance, -9, pft)
    end
    for pft in 1:N_PFTS
        diff =
            plant.root[1, pft] -
            (
                baseline_plant.root[1, pft] +
                post_allocation.root_net_change[1, pft] -
                plant_audit.root_nitrogen_litterfall[1, pft]
            )
        _stage_d1_phase_s_check(diff, tolerance, -12, pft)
    end

    for category in 1:N_CATEGORIES
        expected = baseline_soil.organic_litter[1, category]
        if category <= N_PFTS
            expected =
                expected +
                plant_audit.leaf_nitrogen_litterfall[1, category] +
                plant_audit.stem_nitrogen_litterfall[1, category] +
                plant_audit.root_nitrogen_litterfall[1, category]
        end
        expected =
            expected -
            pft_audit.humification[1, category] -
            pft_audit.litter_mineralization[1, category]
        _stage_d1_phase_s_check(
            abs(soil.organic_litter[1, category] - expected),
            tolerance,
            -13,
            category,
        )
    end
    for category in 1:N_CATEGORIES
        expected =
            baseline_soil.organic_soil[1, category] +
            pft_audit.free_living_bnf[1, category] +
            pft_audit.humification[1, category] -
            pft_audit.humus_mineralization[1, category] +
            pft_audit.ammonium_immobilization[1, category] +
            pft_audit.nitrate_immobilization[1, category]
        _stage_d1_phase_s_check(
            abs(soil.organic_soil[1, category] - expected),
            tolerance,
            -14,
            category,
        )
    end

    cover = forcing.stage_c.stage_b.fcancmx
    baseline_grid_ammonium = _stage_d1_phase_s_weighted_pft(
        baseline_soil.ammonium,
        cover,
    ) + baseline_soil.ammonium[1, N_CATEGORIES] * grid_soil.bare_fraction[1]
    diff = abs(
        grid_soil.ammonium[1] -
        (
            baseline_grid_ammonium +
            fertilizer.applied_fertilizer_grid[1] +
            deposition -
            grid_balance.volatilization[1] -
            grid_balance.nitrification[1] -
            grid_balance.nitrification_no[1] -
            grid_balance.nitrification_n2o[1] -
            grid_balance.ammonium_uptake[1] +
            grid_balance.litter_mineralization[1] +
            grid_balance.humus_mineralization[1] -
            grid_balance.ammonium_immobilization[1]
        ),
    )
    _stage_d1_phase_s_check(diff, tolerance, -15, 1)

    baseline_grid_nitrate = _stage_d1_phase_s_weighted_pft(
        baseline_soil.nitrate,
        cover,
    ) + baseline_soil.nitrate[1, N_CATEGORIES] * grid_soil.bare_fraction[1]
    diff = abs(
        grid_soil.nitrate[1] -
        (
            baseline_grid_nitrate +
            deposition +
            grid_balance.nitrification[1] -
            grid_balance.denitrification[1] -
            grid_balance.leaching[1] -
            grid_balance.nitrate_uptake[1] -
            grid_balance.nitrate_immobilization[1]
        ),
    )
    _stage_d1_phase_s_check(diff, tolerance, -16, 1)

    baseline_green =
        _stage_d1_phase_s_weighted_pft(baseline_plant.green_leaf, cover)
    baseline_brown =
        _stage_d1_phase_s_weighted_pft(baseline_plant.brown_leaf, cover)
    diff = abs(
        grid_balance.green_leaf[1] + grid_balance.brown_leaf[1] -
        (
            baseline_green +
            baseline_brown +
            grid_balance.leaf_net_change[1] -
            grid_balance.leaf_litterfall[1] -
            grid_balance.green_to_brown_leaf[1] +
            grid_balance.green_to_brown_leaf[1]
        ),
    )
    _stage_d1_phase_s_check(diff, tolerance, -17, 1)

    baseline_stem = _stage_d1_phase_s_weighted_pft(baseline_plant.stem, cover)
    diff = abs(
        grid_balance.stem[1] -
        (
            baseline_stem +
            grid_balance.stem_net_change[1] -
            grid_balance.stem_litterfall[1]
        ),
    )
    _stage_d1_phase_s_check(diff, tolerance, -18, 1)

    baseline_root = _stage_d1_phase_s_weighted_pft(baseline_plant.root, cover)
    diff = abs(
        grid_balance.root[1] -
        (
            baseline_root +
            grid_balance.root_net_change[1] -
            grid_balance.root_litterfall[1]
        ),
    )
    _stage_d1_phase_s_check(diff, tolerance, -19, 1)

    baseline_grid_litter = _stage_d1_phase_s_weighted_pft(
        baseline_soil.organic_litter,
        cover,
    ) + baseline_soil.organic_litter[1, N_CATEGORIES] * grid_soil.bare_fraction[1]
    diff = abs(
        grid_soil.organic_litter[1] -
        (
            baseline_grid_litter +
            grid_balance.leaf_litterfall[1] +
            grid_balance.stem_litterfall[1] +
            grid_balance.root_litterfall[1] -
            grid_balance.humification[1] -
            grid_balance.litter_mineralization[1]
        ),
    )
    _stage_d1_phase_s_check(diff, tolerance, -20, 1)

    baseline_grid_soil = _stage_d1_phase_s_weighted_pft(
        baseline_soil.organic_soil,
        cover,
    ) + baseline_soil.organic_soil[1, N_CATEGORIES] * grid_soil.bare_fraction[1]
    diff = abs(
        grid_soil.organic_soil[1] -
        (
            baseline_grid_soil +
            grid_balance.free_living_bnf[1] +
            grid_balance.humification[1] -
            grid_balance.humus_mineralization[1] +
            grid_balance.ammonium_immobilization[1] +
            grid_balance.nitrate_immobilization[1]
        ),
    )
    _stage_d1_phase_s_check(diff, tolerance, -21, 1)
    return nothing
end

function _commit_stage_d1_phase_s_budgets!(cache, audit)
    for category in 1:N_CATEGORIES
        ammonium = cache.candidates[category]
        nitrate = cache.candidates[N_CATEGORIES + category]
        organic = cache.candidates[2 * N_CATEGORIES + N_PFTS + category]
        cache.ammonium_residual[1, category] = ammonium
        cache.nitrate_residual[1, category] = nitrate
        cache.organic_residual[1, category] = organic
        audit.budgets.ammonium_nitrogen_residual[1, category] = ammonium
        audit.budgets.nitrate_nitrogen_residual[1, category] = nitrate
        audit.budgets.organic_nitrogen_residual[1, category] = organic
    end
    for pft in 1:N_PFTS
        residual = cache.candidates[2 * N_CATEGORIES + pft]
        cache.plant_residual[1, pft] = residual
        audit.budgets.plant_nitrogen_residual[1, pft] = residual
    end
    cache.coupled_residual[1] = cache.candidates[52]
    audit.budgets.coupled_nitrogen_residual[1] = cache.candidates[52]
    return nothing
end

"""
    _apply_stage_d1_phase_s!(cache, grid_soil, grid_balance, uptake,
        post_allocation, fertilizer, phase_o, baseline, audit, forcing,
        parameters)

Finalize no-moss Phase S source checks and frozen nitrogen-budget residuals.
First compute the five frozen trajectory residual groups into a 52-scalar
candidate scratch. When `spinfast == 1`, validate the source `balnit` balances
in source order using the ready Phase E/J/K3/P products; other positive spinup
values deliberately skip that validator and do not consume its tolerance or
readiness inputs. Finally publish the candidates atomically and set readiness
last.

The frozen residuals are absolute ammonium, nitrate, plant, organic, and
tile-coupled balances [g N m⁻²]. They remain distinct from the source checks:
the source mineral checks use nested absolute values around uptake, and its
stem and root checks are one-sided signed comparisons. The coupled residual
uses the trajectory generator's exact PFT-category expression and reduction
order.

On entry, invalidate `cache.balance_ready`. On success, mutate the five cache
outputs and the matching `audit.budgets` destinations only; set
`cache.balance_ready = true` last. Shape, alias, readiness, finite-value, and
source-balance failures leave every residual output and audit destination
bitwise unchanged. All other arguments and audit fields are read-only.

# Arguments
- `cache`: Private 52-value candidate scratch, five residual outputs, and
  readiness marker [g N m⁻²].
- `grid_soil`: Phase P2a bare fraction and grid soil pools [g N m⁻²].
- `grid_balance`: Phase P2b grid plant pools [g N m⁻²] and process fluxes
  [g N m⁻² day⁻¹].
- `uptake`: Phase J corrected mineral-nitrogen uptake [g N m⁻² day⁻¹].
- `post_allocation`: Phase K3 corrected plant net changes [g N m⁻² day⁻¹].
- `fertilizer`: Phase E tile-weighted fertilizer application
  [g N m⁻² day⁻¹].
- `phase_o`: Ready post-Phase-O soil and plant pools [g N m⁻²].
- `baseline`: Phase-B initialization checkpoint [g N m⁻²].
- `audit`: D1 audit; only the five `budgets` fields mutate on success.
- `forcing`: Read-only cover, deposition, and calendar forcing.
- `parameters`: Read-only spinup, tolerance, moss, and PFT-class parameters.

# Returns
Return the ready `CLASSICStageD1PhaseSCache` containing all five residual
groups [g N m⁻²].

# See also
[`_check_stage_d1_phase_s_source_balance!`](@ref),
[`_prepare_stage_d1_phase_s_budgets!`](@ref),
[`_stage_d1_phase_s_cache`](@ref).
"""
function _apply_stage_d1_phase_s!(
    cache::CLASSICStageD1PhaseSCache{FT},
    grid_soil::CLASSICStageD1PhasePGridSoilCache{FT},
    grid_balance::CLASSICStageD1PhasePBalanceCache{FT},
    uptake::CLASSICStageD1PlantExchangeCache{FT},
    post_allocation::CLASSICStageD1PostAllocationCache{FT},
    fertilizer::CLASSICStageD1FertilizerBalanceCache{FT},
    phase_o::CLASSICStageD1PhaseOCache{FT},
    baseline::CLASSICStageD1NitrogenInitializationCheckpoint{FT},
    audit::CLASSICStageD1Audit{FT},
    forcing::CLASSICStageD1Forcing{FT},
    parameters::CLASSICStageD1Parameters{FT},
) where {FT}
    cache.balance_ready = false
    size(cache.ammonium_residual) == (1, N_CATEGORIES) ||
        throw(ArgumentError("Phase S ammonium residual has invalid shape"))
    size(cache.nitrate_residual) == (1, N_CATEGORIES) ||
        throw(ArgumentError("Phase S nitrate residual has invalid shape"))
    size(cache.plant_residual) == (1, N_PFTS) ||
        throw(ArgumentError("Phase S plant residual has invalid shape"))
    size(cache.organic_residual) == (1, N_CATEGORIES) ||
        throw(ArgumentError("Phase S organic residual has invalid shape"))
    length(cache.coupled_residual) == 1 ||
        throw(ArgumentError("Phase S coupled residual has invalid shape"))
    phase_o.finalization_ready ||
        throw(ArgumentError("Phase S requires completed Phase O finalization"))
    _stage_d1_phase_s_alias_guard(
        cache,
        grid_soil,
        grid_balance,
        uptake,
        post_allocation,
        fertilizer,
        phase_o,
        baseline,
        audit,
        forcing,
        parameters,
    )
    only(parameters.stage_c.moss_type) == Int32(0) ||
        throw(ArgumentError("Phase S currently supports no moss only"))

    _prepare_stage_d1_phase_s_budgets!(
        cache,
        phase_o,
        baseline,
        audit,
        forcing,
        parameters,
    )

    if parameters.stage_c.stage_b.spinfast == Int32(1)
        tolerance = parameters.scalar.nitrogen_tolerance
        isfinite(tolerance) && tolerance >= zero(FT) ||
            throw(ArgumentError("Phase S tolerance must be finite and nonnegative"))
        grid_soil.grid_soil_ready ||
            throw(ArgumentError("Phase S requires completed Phase P2a"))
        grid_balance.balance_ready ||
            throw(ArgumentError("Phase S requires completed Phase P2b"))
        uptake.uptake_ready ||
            throw(ArgumentError("Phase S requires completed Phase J"))
        post_allocation.allocation_applied_ready ||
            throw(ArgumentError("Phase S requires completed Phase K3"))
        fertilizer.fertilizer_grid_ready ||
            throw(ArgumentError("Phase S requires completed Phase E balance"))
        bare_fraction = one(FT)
        for pft in 1:N_PFTS
            bare_fraction -= forcing.stage_c.stage_b.fcancmx[1, pft]
        end
        bare_fraction === grid_soil.bare_fraction[1] ||
            throw(ArgumentError("Phase S Phase P2a cache is stale"))
        _, fertilizer_grid =
            _stage_d1_phase_e_fertilizer_fluxes(parameters, forcing)
        fertilizer_grid === fertilizer.applied_fertilizer_grid[1] ||
            throw(
                ArgumentError(
                    "Phase S Phase E fertilizer balance cache is stale",
                ),
            )
        _validate_stage_d1_phase_s_source_inputs(
            grid_soil,
            grid_balance,
            uptake,
            post_allocation,
            fertilizer,
            audit,
            forcing,
            parameters,
        )
        _check_stage_d1_phase_s_source_balance!(
            grid_soil,
            grid_balance,
            uptake,
            post_allocation,
            fertilizer,
            phase_o,
            baseline,
            audit,
            forcing,
            parameters,
        )
    end

    _commit_stage_d1_phase_s_budgets!(cache, audit)
    cache.balance_ready = true
    return cache
end
