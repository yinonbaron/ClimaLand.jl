module GenerateStageCFortranInstrumentation

import SHA
import TOML

include(
    joinpath(
        @__DIR__,
        "..",
        "stage_b_snapshots",
        "generate_fortran_instrumentation.jl",
    ),
)
const StageB = GenerateStageBFortranInstrumentation

export generate_fortran_instrumentation

sha256sum(path) =
    open(path) do io
        bytes2hex(SHA.sha256(io))
    end

stage_c_block(text) = replace(
    text,
    "CLASSIC_STAGE_B" => "CLASSIC_STAGE_C",
    "Stage B" => "Stage C",
    "stage B" => "stage C",
    "sb_" => "sc_",
)

function insert_after_fragment!(lines, fragment, block)
    matches = findall(line -> occursin(fragment, line), lines)
    length(matches) == 1 || error("expected one $fragment anchor")
    index = StageB.statement_end(lines, only(matches)) + 1
    splice!(lines, index:(index - 1), split(block, '\n'))
end

function append_before_final_end(block, addition)
    index = findlast("    end if", block)
    isnothing(index) && error("instrumentation block lacks final end if")
    start = first(index)
    return block[begin:(start - 1)] * addition * "\n" * block[start:end]
end

const DECLARATIONS = stage_c_block(StageB.DECLARATIONS) * raw"""
    real, allocatable, save :: sc_peat_after_pool(:)
"""

const INITIAL_STAGE_C = raw"""
      if (.not. allocated(sc_peat_after_pool)) allocate(sc_peat_after_pool(il2-il1+1))
      call sc_write_r1(sc_directory, 'initial.moss_biomass', Cmossmas(il1:il2))
      call sc_write_r2(sc_directory, 'initial.moss_litter', litrmsmoss(il1:il2,:))
      call sc_write_r1(sc_directory, 'initial.peat_soil_carbon', peatSoilC(il1:il2))
      call sc_write_r2(sc_directory, 'initial.upland_moss_soil_carbon', upMossSoilC(il1:il2,:))
      call sc_write_r1(sc_directory, 'initial.peat_depth', peatdep(il1:il2))
      call sc_write_r1(sc_directory, 'initial.soil_depth', soildpth(il1:il2))
"""

const BEGIN_PRE_TRANSFERS = append_before_final_end(
    stage_c_block(StageB.BEGIN_PRE_TRANSFERS),
    INITIAL_STAGE_C,
)

const STAGE_C_PARAMETERS_AND_FORCING = raw"""
      call sc_write_r1(sc_directory, 'static.peat_base_soil_rate', bsratesc_peat)
      call sc_write_r1(sc_directory, 'static.moss_litter_rate', bsratelt_moss)
      call sc_write_r1(sc_directory, 'static.moss_soil_rate', bsratesc_moss)
      call sc_write_r1(sc_directory, 'static.moss_humification', humicfacmoss)
      call sc_write_r1(sc_directory, 'static.moss_mortality', rmortmoss)
      call sc_write_r1(sc_directory, 'static.minimum_decomposition_temperature', [dctmin])
      call sc_write_i1(sc_directory, 'static.static_peat_depth', [merge(1,0,useStaticPeatDep)])
      call sc_write_i1(sc_directory, 'static.peatland_type', &
        merge(1,merge(2,0,peatlandType(il1:il2) == 'Fen'),peatlandType(il1:il2) == 'Bog'))
      call sc_write_i1(sc_directory, 'static.moss_type', &
        merge(1,merge(2,0,mossPresent(il1:il2) == 'Feather'),mossPresent(il1:il2) == 'Sphagnum'))
      call sc_write_r1(sc_directory, 'forcing.water_table', wtable(il1:il2))
      call sc_write_r1(sc_directory, 'forcing.moss_npp', nppmosstep(il1:il2))
      call sc_write_i1(sc_directory, 'forcing.leap_year', [merge(1,0,leapnow)])
"""

const BEFORE_HET = append_before_final_end(
    replace(
        stage_c_block(StageB.BEFORE_HET),
        "'static.delzw'" => "'initial.delzw'",
    ),
    STAGE_C_PARAMETERS_AND_FORCING,
)

const AFTER_HET = append_before_final_end(
    stage_c_block(StageB.AFTER_HET),
    raw"""
      call sc_write_r2(sc_directory, 'audit.moss_litter_respiration', litresmoss(il1:il2,:))
      call sc_write_r1(sc_directory, 'audit.peat_soil_respiration', socres_peat(il1:il2))
      call sc_write_r2(sc_directory, 'audit.upland_moss_soil_respiration', socres_moss(il1:il2,:))
      call sc_write_r1(sc_directory, 'audit.oxic_peat_respiration', resoxic(il1:il2))
      call sc_write_r1(sc_directory, 'audit.anoxic_peat_respiration', resanoxic(il1:il2))
""",
)

const AFTER_UPDATE = append_before_final_end(
    stage_c_block(StageB.AFTER_UPDATE),
    raw"""
      call sc_write_r1(sc_directory, 'audit.moss_litterfall', litrfallmoss(il1:il2))
      call sc_write_r2(sc_directory, 'audit.moss_litter_respired_step', ltrestepmoss(il1:il2,:))
      call sc_write_r2(sc_directory, 'audit.moss_humified_step', humstepmoss(il1:il2,:))
      call sc_write_r1(sc_directory, 'audit.total_soil_respired_step', socrestep(il1:il2))
      call sc_write_r2(sc_directory, 'intermediate.after_pool_update_moss_litter', litrmsmoss(il1:il2,:))
      call sc_write_r1(sc_directory, 'intermediate.after_pool_update_peat_soil_carbon', peatSoilC(il1:il2))
      call sc_write_r2(sc_directory, 'intermediate.after_pool_update_upland_moss_soil_carbon', upMossSoilC(il1:il2,:))
      sc_peat_after_pool = peatSoilC(il1:il2)
""",
)

const AFTER_TURBATION = raw"""
      if (sc_active > 0) then
        call sc_write_r3(sc_directory, 'audit.turbation_delta_litter', &
                         litrmass(il1:il2,1:iccp1,:) - sc_litter_before)
        call sc_write_r3(sc_directory, 'audit.turbation_delta_soil', &
                         soilcmas(il1:il2,1:iccp1,:) - sc_soil_before)
      end if
"""

const AFTER_MOSS_UPDATE = raw"""
    if (sc_active > 0) then
      call sc_write_r1(sc_directory, 'intermediate.after_moss_update_biomass', Cmossmas(il1:il2))
    end if
"""

const FINAL_STAGE_C = raw"""
    if (sc_active > 0) then
      call sc_write_r1(sc_directory, 'audit.static_peat_reset_correction', &
                       peatSoilC(il1:il2) - sc_peat_after_pool)
      call sc_write_r1(sc_directory, 'post.peat_depth', peatdep(il1:il2))
      call sc_write_r2(sc_directory, 'post.delzw', delzw(il1:il2,:))
      call sc_write_r1(sc_directory, 'post.soil_depth', soildpth(il1:il2))
      call sc_write_r3(sc_directory, 'post.litrmass', litrmass(il1:il2,1:iccp1,:))
      call sc_write_r3(sc_directory, 'post.soilcmas', soilcmas(il1:il2,1:iccp1,:))
      if (sc_active == 3) call sc_commit_daily_snapshot(sc_event_index, iday, sc_capture_max_events)
      if (sc_active == 1) sc_ordinary_done = .true.
      if (sc_active == 2) sc_frozen_done = .true.
      sc_active = 0
    end if
"""

const HELPERS = stage_c_block(StageB.HELPERS)

function generate_fortran_instrumentation(
    driver_path,
    output_directory;
    source_commit,
)
    ispath(output_directory) &&
        error("output already exists: $output_directory")
    source = read(driver_path, String)
    lines = split(chomp(source), '\n')
    use_index = findfirst(line -> occursin("deltat, tolrance", line), lines)
    isnothing(use_index) && error("classicParams use anchor not found")
    lines[use_index] = replace(
        lines[use_index],
        "deltat, tolrance," => "deltat, tolrance, tfrez, tcrit, tanhq10, bsratelt, bsratesc, bsratelt_g, bsratesc_g, r_depthredu, frozered, cryodiffus, biodiffus, kterm, bsratesc_peat, bsratelt_moss, bsratesc_moss, dctmin,",
    )
    declaration_anchor =
        findfirst(i -> lines[i] == "    ! inputs", eachindex(lines))
    isnothing(declaration_anchor) && error("declaration anchor not found")
    splice!(
        lines,
        declaration_anchor:(declaration_anchor - 1),
        split(DECLARATIONS, '\n'),
    )
    StageB.insert_before_condition!(
        lines,
        "PFTCompetition",
        BEGIN_PRE_TRANSFERS,
    )
    for (routine, prefix) in (
        ("competition", "competition"),
        ("luc", "land_use"),
        ("harvestTile", "harvest"),
    )
        StageB.insert_before_call!(
            lines,
            routine,
            stage_c_block(StageB.BEFORE_PRE_TRANSFER),
        )
        StageB.insert_after_call!(
            lines,
            routine,
            stage_c_block(StageB.after_pre_transfer(prefix)),
        )
    end
    StageB.insert_before_call!(lines, "heterotrophicRespiration", BEFORE_HET)
    StageB.insert_after_call!(lines, "heterotrophicRespiration", AFTER_HET)
    StageB.insert_after_call!(lines, "updatePoolsHetResp", AFTER_UPDATE)
    for (routine, prefix) in (
        ("updatePoolsTurnover", "turnover"),
        ("updatePoolsMortality", "mortality"),
        ("disturbance", "disturbance"),
    )
        StageB.insert_before_call!(
            lines,
            routine,
            stage_c_block(StageB.BEFORE_TRANSFER),
        )
        StageB.insert_after_call!(
            lines,
            routine,
            stage_c_block(StageB.after_transfer(prefix)),
        )
    end
    StageB.insert_before_call!(
        lines,
        "turbation",
        stage_c_block(StageB.BEFORE_TURBATION),
    )
    StageB.insert_after_call!(lines, "turbation", AFTER_TURBATION)
    insert_after_fragment!(lines, "call updateMossC", AFTER_MOSS_UPDATE)
    insert_after_fragment!(lines, "call peatDayEnd", FINAL_STAGE_C)
    module_end = findlast(line -> strip(line) == "end module ctemDriver", lines)
    isnothing(module_end) && error("ctemDriver module end not found")
    splice!(lines, module_end:(module_end - 1), split(HELPERS, '\n'))
    instrumented = join(lines, '\n')

    mkpath(output_directory)
    patch_path = joinpath(output_directory, "classic-stage-c-snapshots.patch")
    write(patch_path, StageB.replacement_patch(source, instrumented))
    receipt = Dict(
        "schema_version" => 1,
        "contract_version" => "stage_c_v1",
        "field_count" => 101,
        "status" => "generated",
        "source_commit" => source_commit,
        "source_sha256" => bytes2hex(SHA.sha256(codeunits(source))),
        "pre_resp_transfer_capture" => "measured_at_process_calls",
        "patch_path" => basename(patch_path),
        "patch_sha256" => sha256sum(patch_path),
    )
    open(joinpath(output_directory, "instrumentation_receipt.toml"), "w") do io
        TOML.print(io, receipt; sorted = true)
    end
    return receipt
end

if abspath(PROGRAM_FILE) == @__FILE__
    length(ARGS) == 3 ||
        error("usage: generate_fortran_instrumentation.jl DRIVER OUTPUT COMMIT")
    generate_fortran_instrumentation(ARGS[1], ARGS[2]; source_commit = ARGS[3])
end

end
