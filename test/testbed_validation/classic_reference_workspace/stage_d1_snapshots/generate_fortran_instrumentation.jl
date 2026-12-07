module GenerateStageD1FortranInstrumentation

import SHA
import TOML

export added_patch_lines,
    build_instrumented_executable,
    generate_fortran_instrumentation,
    instrument_driver,
    instrument_n_processes,
    source_order

const CONTRACT_VERSION = "stage_d1_v1"
const STAGE_C_FIELD_COUNT = 101
const SUPPLEMENTAL_CAVEAT_SHA256 =
    "220029c239cc616277e5b1afc6d273f7bdc9f38e1c3ef6cb76f66b201095e969"
const SEALED_STAGE_C_BUILD_LOG =
    "/gpfs01/work/yinonmb/classic-v2-reference/replaceable/builds/issue-108-stage-c-instrumented-v1/make.log"
const SEALED_STAGE_C_BUILD_LOG_SHA256 =
    "31690588545c85403edbf8dccc0ac1cc5fd33e0d759d40d478a3fbbe2e19aa15"
const SEALED_CLASSIC_CONTAINER_SHA256 =
    "dcb327e1702e56f2c08f597d402d03d67efd99b5e7264639d9ac33ca89446b3e"
const PINNED_SOURCE_COMMIT = "7dd82c9a48a7c8beb6455a229888c90ba20d8eff"
const PINNED_SCHEMA_SHA256 =
    "1c533173f3270bba0c5f21cb24a1fccd604a37e9fef9d2bce5ea7532b75b8539"
const PINNED_DRIVER_SHA256 =
    "1d48aff0af32ae7ebda77d759ce07d7c8c5ac44d60eba2a7a206b8fd008a34ad"
const PINNED_N_PROCESSES_SHA256 =
    "7e3bcbcabc05a88221c83e30d26dd0755046a56ab4d30a64c402799a6ab49922"
const SEALED_STAGE_C_RECEIPT =
    "/gpfs01/work/yinonmb/classic-v2-reference/replaceable/builds/issue-108-stage-c-instrumented-v1/instrumentation-v1/instrumentation_receipt.toml"
const SEALED_STAGE_C_RECEIPT_SHA256 =
    "46e91fd10cff490287bb5ca4c428edf7727014cf0095c06f16890590eadaa037"

sha256_text(text) = bytes2hex(SHA.sha256(text))

function replace_once(source, old, new, label)
    count(old, source) == 1 ||
        error("expected exactly one $label anchor, found $(count(old, source))")
    return replace(source, old => new; count = 1)
end

function full_replacement_patch(path, before, after)
    before_lines = split(chomp(before), '\n')
    after_lines = split(chomp(after), '\n')
    io = IOBuffer()
    println(io, "--- a/$path")
    println(io, "+++ b/$path")
    println(io, "@@ -1,$(length(before_lines)) +1,$(length(after_lines)) @@")
    foreach(line -> println(io, "-", line), before_lines)
    foreach(line -> println(io, "+", line), after_lines)
    return String(take!(io))
end

function added_patch_lines(patch)
    return join(
        [line[2:end] for line in split(patch, '\n') if startswith(line, "+") && !startswith(line, "+++")],
        "\n",
    )
end

function source_order(source, markers)
    positions = map(markers) do marker
        matches = findall(marker, source)
        length(matches) == 1 || return nothing
        return first(only(matches))
    end
    return all(!isnothing, positions) && issorted(positions)
end

function fortran_expression(field)
    source = field["fortran_name"]
    dimensions = field["dimensions"]
    source_phase = field["source_phase"]
    if field["name"] == "audit.nlitrveg_moss"
        return "sd1_nlitrveg_moss(il1:il2)"
    elseif field["name"] == "static.ctem_pft_kind_code"
        return "sd1_ctem_pft_kind_code"
    elseif field["name"] == "static.class_to_ctem_range"
        return "reindexPFTs"
    elseif source_phase == "classicParams"
        if isempty(dimensions)
            return source
        elseif dimensions[1] == "parameter_class"
            return "$source(1:kk)"
        elseif dimensions[1] == "moss_type"
            return "$source(1:2)"
        end
    elseif length(dimensions) == 1
        if source == "iday"
            return "[(iday, j=il1,il2)]"
        end
        return "$source(il1:il2)"
    elseif dimensions[2] == "pft"
        return "$source(il1:il2,1:icc)"
    elseif dimensions[2] == "pft_and_bare"
        return "$source(il1:il2,1:iccp1)"
    elseif dimensions[2] == "soil_layer"
        return "$source(il1:il2,1:ignd)"
    end
    error("unsupported instrumentation shape for $(field["name"])")
end

function write_call(field)
    rank = length(field["dimensions"])
    kind = field["dtype"] == "int32" ? "i" : "r"
    expression = fortran_expression(field)
    return "    call sd1_write_$(kind)$(rank)(sd1_directory, '$(field["name"])', $expression)"
end

function phase_writes(fields, phases)
    selected = filter(field -> field["source_phase"] in phases, fields)
    return join(write_call.(selected), "\n")
end

function instrument_driver(source)
    result = replace(
        source,
        "CLASSIC_STAGE_C_" => "CLASSIC_STAGE_D1_",
        "Stage C" => "Stage D1",
        "stage C" => "stage D1",
        r"\bsc_" => "sd1_",
    )
    old_close = """      if (sd1_active == 3) call sd1_commit_daily_snapshot(sd1_event_index, iday, sd1_capture_max_events)
      if (sd1_active == 1) sd1_ordinary_done = .true.
      if (sd1_active == 2) sd1_frozen_done = .true.
      sd1_active = 0
"""
    result = replace_once(result, old_close, "", "Stage C early commit")
    old_call_end =
        "                       fNnetlandveg, redcoeff_vcmax, redcoeff_vcmaxMoss, bnf_moss) ! Out"
    new_call_end =
        "                       fNnetlandveg, redcoeff_vcmax, redcoeff_vcmaxMoss, bnf_moss, & ! Out\n" *
        "                       sd1_directory, sd1_active) ! Instrumentation only\n\n" *
        "      if (sd1_active > 0) then\n" *
        "        if (sd1_active == 3) call sd1_commit_daily_snapshot(sd1_event_index, iday, sd1_capture_max_events)\n" *
        "        if (sd1_active == 1) sd1_ordinary_done = .true.\n" *
        "        if (sd1_active == 2) sd1_frozen_done = .true.\n" *
        "        sd1_active = 0\n" *
        "      end if"
    return replace_once(result, old_call_end, new_call_end, "n_processes call")
end

function classic_parameter_import(fields)
    existing = Set((
        "fertstd", "fertend", "initial_c2n", "ntolerance", "k_redcoeff_vcmax",
        "mossInitial_c2n", "c2n_lmax", "c2n_smax", "c2n_rmax", "min_ns2t_l",
        "min_ns2t_s", "min_ns2t_r", "gleafmasmax", "stemmassmax", "rootmassmax",
        "c2n_Mossmax", "ctempfts",
    ))
    names = unique([
        field["fortran_name"] for field in fields if
        field["source_phase"] == "classicParams" && !(field["fortran_name"] in existing)
    ])
    append!(names, ["kk", "classpfts"])
    return "  use classicParams, only : " * join(names, ", ") * "\n"
end

function writer_helpers()
    routines = String[]
    for (kind, declaration) in (("r", "real"), ("i", "integer"))
        precision = kind == "r" ?
                    "    if (storage_size(value) /= 64) error stop 'Stage D1 snapshots require Float64 CLASSIC build'\n" :
                    "    if (storage_size(value) /= 32) error stop 'Stage D1 snapshots require Int32 CLASSIC build'\n"
        push!(routines, """
  subroutine sd1_write_$(kind)0(directory, name, value)
    character(*), intent(in) :: directory, name
    $declaration, intent(in) :: value
    integer :: unit
$precision    open(newunit=unit,file=trim(directory)//'/'//trim(name)//'.bin',access='stream',form='unformatted',status='replace',convert='little_endian')
    write(unit) value
    close(unit)
    open(newunit=unit,file=trim(directory)//'/'//trim(name)//'.shape',status='replace')
    close(unit)
  end subroutine sd1_write_$(kind)0
""")
        for rank in 1:3
            colons = join(fill(":", rank), ",")
            shape = join(["size(value,$i)" for i in 1:rank], ", ")
            format = join(fill("I0", rank), ",1X,")
            push!(routines, """
  subroutine sd1_write_$(kind)$(rank)(directory, name, value)
    character(*), intent(in) :: directory, name
    $declaration, intent(in) :: value($colons)
    integer :: unit
$precision    open(newunit=unit,file=trim(directory)//'/'//trim(name)//'.bin',access='stream',form='unformatted',status='replace',convert='little_endian')
    write(unit) value
    close(unit)
    open(newunit=unit,file=trim(directory)//'/'//trim(name)//'.shape',status='replace')
    write(unit,'($format)') $shape
    close(unit)
  end subroutine sd1_write_$(kind)$(rank)
""")
        end
    end
    return join(routines, "\n")
end

function instrument_n_processes(source, fields)
    old_signature =
        "                       fNnetlandveg, redcoeff_vcmax, redcoeff_vcmaxMoss,bnf_moss) ! Out"
    new_signature =
        "                       fNnetlandveg, redcoeff_vcmax, redcoeff_vcmaxMoss,bnf_moss, & ! Out\n" *
        "                       sd1_directory, sd1_capture_state) ! Instrumentation only"
    result = replace_once(source, old_signature, new_signature, "n_processes signature")

    use_anchor = "\n\n  implicit none\n"
    result = replace_once(
        result,
        use_anchor,
        "\n" * classic_parameter_import(fields) * "\n  implicit none\n",
        "implicit-none import",
    )
    declaration_anchor =
        "  integer,intent(in) :: il1       !< il1=1\n"
    declarations = """  character(*), intent(in) :: sd1_directory
  integer, intent(in) :: sd1_capture_state
  integer :: sd1_ctem_pft_kind_code(icc)
  real :: sd1_nlitrveg_moss(ilg)
  character(8), parameter :: sd1_ctem_pft_codebook(12) = [character(len=8) :: &
    'NdlEvgTr', 'NdlDcdTr', 'BdlEvgTr', 'BdlDCoTr', 'BdlDDrTr', 'CropC3', &
    'CropC4', 'GrassC3', 'GrassC4', 'Sedge', 'BdlEvgSh', 'BdlDCoSh']
  character(5), parameter :: sd1_class_pft_codebook(5) = [character(len=5) :: &
    'NdlTr', 'BdlTr', 'Crops', 'Grass', 'BdlSh']
  integer, parameter :: sd1_reindex_codebook(5,2) = &
    reshape([1, 3, 6, 8, 11, 2, 5, 7, 10, 12], [5, 2])

"""
    result = replace_once(
        result,
        declaration_anchor,
        declarations * declaration_anchor,
        "D1 declarations",
    )

    entry_fields = filter(
        field -> field["source_phase"] in ("n_processes_entry", "classicParams"),
        fields,
    )
    entry = """
  sd1_nlitrveg_moss = 0.0
  if (sd1_capture_state > 0) then
    if (icc /= 12 .or. ican /= 5 .or. kk /= 15) &
      error stop 'Stage D1 instrumentation requires DE-Hai dimensions icc=12, ican=5, kk=15'
    do j = 1,icc
      if (ctempfts(j) /= sd1_ctem_pft_codebook(j)) &
        error stop 'Stage D1 CTEM PFT codebook mismatch'
    end do
    do j = 1,ican
      if (classpfts(j) /= sd1_class_pft_codebook(j)) &
        error stop 'Stage D1 CLASS PFT codebook mismatch'
    end do
    if (any(reindexPFTs /= sd1_reindex_codebook)) &
      error stop 'Stage D1 CLASS-to-CTEM range mismatch'
    sd1_ctem_pft_kind_code = [(j, j=1,icc)]
$(join(write_call.(entry_fields), "\n"))
  end if

"""
    code_anchor = "!***************************************************************************************************************\n"
    result = replace_once(result, code_anchor, entry * code_anchor, "executable entry")

    phase_anchors = (
        ("after_source_B", "  !> **C.** Calculate and save grid averaged initial pool sizes to check conservation of N\n"),
        ("after_source_I", "  !> **J.** Call the plant N uptake subroutine \n"),
        ("after_source_L", "  !> **M.** Call the N humification subroutine\n"),
        ("after_source_N", "  !> **O.** Update vegetation N & calculate net terrestrial N flux\n"),
    )
    for (phase, anchor) in phase_anchors
        writes = phase_writes(fields, (phase,))
        block = "  if (sd1_capture_state > 0) then\n$writes\n  end if\n\n"
        result = replace_once(result, anchor, block * anchor, phase)
    end

    moss_capture = """  if (any(mossPresent /= 'None')) then
    ! A whole-array sd1_nlitrveg_moss = nlitrveg_moss assignment would read absent-moss output.
    do j = il1,il2
      if (mossPresent(j) /= 'None') sd1_nlitrveg_moss(j) = nlitrveg_moss(j)
    end do
  end if

"""
    moss_anchor = "  !> **M.** Call the N humification subroutine\n"
    result = replace_once(result, moss_anchor, moss_capture * moss_anchor, "moss capture")

    final_writes = phase_writes(fields, ("after_source_S",))
    final_block = "  if (sd1_capture_state > 0) then\n$final_writes\n  end if\n\n"
    end_anchor = "  return\nend subroutine n_processes"
    result = replace_once(
        result,
        end_anchor,
        final_block * "  return\n\ncontains\n\n" * writer_helpers() * "\nend subroutine n_processes",
        "n_processes return",
    )
    return result
end

function generate_fortran_instrumentation(
    driver_path,
    n_processes_path,
    schema_path,
    output_directory;
    source_commit,
)
    isdir(output_directory) && error("output directory already exists: $output_directory")
    source_commit == PINNED_SOURCE_COMMIT ||
        error("source commit does not match the pinned Stage D1 authority")
    bytes2hex(SHA.sha256(read(schema_path))) == PINNED_SCHEMA_SHA256 ||
        error("raw schema does not match the pinned Stage D1 authority")
    bytes2hex(SHA.sha256(read(driver_path))) == PINNED_DRIVER_SHA256 ||
        error("ctemDriver source does not match the pinned Stage C authority")
    bytes2hex(SHA.sha256(read(n_processes_path))) == PINNED_N_PROCESSES_SHA256 ||
        error("n_processes source does not match the pinned Stage C authority")
    isfile(SEALED_STAGE_C_RECEIPT) || error("sealed Stage C receipt is missing")
    bytes2hex(SHA.sha256(read(SEALED_STAGE_C_RECEIPT))) ==
        SEALED_STAGE_C_RECEIPT_SHA256 ||
        error("sealed Stage C receipt hash mismatch")
    schema = TOML.parsefile(schema_path)
    fields = schema["field"]
    length(fields) == 332 || error("Stage D1 raw schema must contain exactly 332 fields")
    d1_fields = fields[(STAGE_C_FIELD_COUNT + 1):end]

    driver_before = read(driver_path, String)
    nitrogen_before = read(n_processes_path, String)
    driver_after = instrument_driver(driver_before)
    nitrogen_after = instrument_n_processes(nitrogen_before, d1_fields)
    driver_patch = full_replacement_patch("src/base/ctemDriver.F90", driver_before, driver_after)
    nitrogen_patch = full_replacement_patch("src/base/n_processes.f90", nitrogen_before, nitrogen_after)

    mkdir(output_directory)
    write(joinpath(output_directory, "ctemDriver-stage-d1.patch"), driver_patch)
    write(joinpath(output_directory, "n_processes-stage-d1.patch"), nitrogen_patch)
    receipt = Dict{String,Any}(
        "contract_version" => CONTRACT_VERSION,
        "field_count" => length(fields),
        "source_commit" => source_commit,
        "driver_source_sha256" => sha256_text(driver_before),
        "n_processes_source_sha256" => sha256_text(nitrogen_before),
        "ordered_schema_sha256" => bytes2hex(SHA.sha256(read(schema_path))),
        "driver_patch_sha256" => sha256_text(driver_patch),
        "n_processes_patch_sha256" => sha256_text(nitrogen_patch),
        "supplemental_caveat_sha256" => SUPPLEMENTAL_CAVEAT_SHA256,
        "stage_c_receipt_sha256" => SEALED_STAGE_C_RECEIPT_SHA256,
        "active_gating" => "all n_processes writes require explicit sd1_capture_state > 0",
        "stale_directory_semantics" =>
            "inactive sparse-following and post-max days perform zero writes",
        "commit_semantics" => "exactly once after n_processes; Stage C capture is never committed before D1",
        "scientific_scope" => "spinfast=1 mineral/no-moss acceptance; moss whole-system budget deferred",
    )
    open(joinpath(output_directory, "receipt.toml"), "w") do io
        TOML.print(io, receipt; sorted = true)
    end
    return receipt
end

function build_instrumented_executable(
    source_root,
    schema_path,
    directory;
    source_commit,
)
    destination = joinpath(directory, "CLASSIC-stage-d1")
    cp(source_root, destination; force = false)
    patch_directory = joinpath(directory, "instrumentation")
    generate_fortran_instrumentation(
        joinpath(destination, "src", "base", "ctemDriver.F90"),
        joinpath(destination, "src", "base", "n_processes.f90"),
        schema_path,
        patch_directory;
        source_commit,
    )
    for patch_name in ("ctemDriver-stage-d1.patch", "n_processes-stage-d1.patch")
        run(`patch -d $destination -p1 -i $(joinpath(patch_directory, patch_name))`)
    end
    container = joinpath(
        destination,
        "tools",
        "apptainerContainerRecipe",
        "CLASSIC_container.sif",
    )
    isfile(container) || error("sealed CLASSIC container is required: $container")
    bytes2hex(SHA.sha256(read(container))) == SEALED_CLASSIC_CONTAINER_SHA256 ||
        error("sealed CLASSIC container hash mismatch")
    isfile(SEALED_STAGE_C_BUILD_LOG) ||
        error("sealed Stage C build authority is missing")
    bytes2hex(SHA.sha256(read(SEALED_STAGE_C_BUILD_LOG))) ==
        SEALED_STAGE_C_BUILD_LOG_SHA256 ||
        error("sealed Stage C build authority hash mismatch")
    bind = "$destination:/work_zone/classic_tmp"
    run(
        `apptainer exec --no-mount bind-paths --bind $bind $container make -C /work_zone/classic_tmp mode=serial clean`,
    )
    run(
        `apptainer exec --no-mount bind-paths --bind $bind $container make -C /work_zone/classic_tmp mode=serial`,
    )
    executable = joinpath(destination, "bin", "CLASSIC_serial")
    return (
        status = isfile(executable) ? "pass" : "fail",
        executable = executable,
        toolchain_container_sha256 = SEALED_CLASSIC_CONTAINER_SHA256,
        sealed_build_log_sha256 = SEALED_STAGE_C_BUILD_LOG_SHA256,
        executable_sha256 = bytes2hex(SHA.sha256(read(executable))),
        ordered_schema_sha256 = PINNED_SCHEMA_SHA256,
        source_commit = PINNED_SOURCE_COMMIT,
        driver_source_sha256 = PINNED_DRIVER_SHA256,
        n_processes_source_sha256 = PINNED_N_PROCESSES_SHA256,
        build_mode = "serial",
        active_gating =
            "all n_processes writes require explicit sd1_capture_state > 0",
    )
end

end
