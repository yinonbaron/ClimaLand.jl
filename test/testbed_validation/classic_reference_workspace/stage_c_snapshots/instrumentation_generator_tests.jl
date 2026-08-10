using Test
import TOML

include("generate_fortran_instrumentation.jl")
using .GenerateStageCFortranInstrumentation

const MINIMAL_STAGE_C_DRIVER = """
module ctemDriver
  use classicParams, only: deltat, tolrance, convertg2kg
contains
  subroutine drive
    ! inputs
    if (PFTCompetition) then
      call competition(args)
    end if
    if (lnduseon) then
      call luc(args)
    end if
    if (timberHarvest) then
      call harvestTile(args)
    end if
    call calcNPP(args)
    call heterotrophicRespiration(args)
    call updatePoolsHetResp(args)
    call updatePoolsTurnover(args)
    call updatePoolsMortality(args)
    call disturbance(args)
    call turbation(args)
    if (any(mossPresent /= 'None')) call updateMossC(args)
    do i = il1,il2
      if (peatlandType(i) /= 'None') then
        if (.not. useStaticPeatDep) then
          peatdep(i) = peatDepth(peatSoilC(i))
        else
          peatdep(i) = soildpth(i)
          peatSoilC(i) = peatStorage(peatdep(i))
        end if
      end if
    end do
    if (any(peatlandType /= 'None')) call peatDayEnd(args)
  end subroutine drive
end module ctemDriver
"""

@testset "Stage C instrumentation emits the approved raw contract" begin
    mktempdir() do directory
        source = joinpath(directory, "ctemDriver.F90")
        write(source, MINIMAL_STAGE_C_DRIVER)
        before = read(source)
        first = joinpath(directory, "first")
        second = joinpath(directory, "second")
        first_receipt = generate_fortran_instrumentation(
            source,
            first;
            source_commit = repeat("a", 40),
        )
        second_receipt = generate_fortran_instrumentation(
            source,
            second;
            source_commit = repeat("a", 40),
        )
        @test read(source) == before
        @test first_receipt["contract_version"] == "stage_c_v1"
        @test first_receipt["field_count"] == 101
        @test first_receipt["patch_sha256"] == second_receipt["patch_sha256"]

        patch_path = joinpath(first, "classic-stage-c-snapshots.patch")
        patch = read(patch_path, String)
        schema = TOML.parsefile(joinpath(@__DIR__, "schema.toml"))
        names = [field["name"] for field in schema["field"]]
        conditional_post_transfer = Set(
            "forcing.post_resp_$(process)_delta_$(pool)" for
            process in ("turnover", "mortality", "disturbance") for
            pool in ("litter", "soil")
        )
        @test length(names) == 101
        @test all(
            name ->
                count("'$name'", patch) ==
                (name in conditional_post_transfer ? 2 : 1),
            names,
        )
        @test !occursin("'static.delzw'", patch)
        @test occursin("'initial.delzw'", patch)
        @test occursin("CLASSIC_STAGE_C_CAPTURE_MODE", patch)
        @test occursin("CLASSIC_STAGE_C_CAPTURE_MAX_EVENTS", patch)
        @test occursin("CLASSIC_STAGE_C_SNAPSHOT_ROOT", patch)
        @test occursin("bsratesc_peat", patch)
        @test occursin("bsratelt_moss", patch)
        @test occursin("bsratesc_moss", patch)
        @test occursin("dctmin", patch)

        added = join(
            filter(
                line -> startswith(line, "+") && !startswith(line, "+++"),
                split(patch, '\n'),
            ),
            '\n',
        )
        @test findfirst("'pre.litrmass'", added) <
              findfirst("call heterotrophicRespiration(args)", added)
        @test findfirst("call updatePoolsHetResp(args)", added) <
              findfirst("'intermediate.after_pool_update_moss_litter'", added)
        @test findfirst("call updateMossC(args)", added) <
              findfirst("'intermediate.after_moss_update_biomass'", added)
        @test findfirst("call peatDayEnd(args)", added) <
              findfirst("'post.peat_depth'", added)

        receipt =
            TOML.parsefile(joinpath(first, "instrumentation_receipt.toml"))
        @test receipt == first_receipt
        @test receipt["status"] == "generated"
        @test receipt["patch_sha256"] ==
              GenerateStageCFortranInstrumentation.sha256sum(patch_path)
        @test_throws ErrorException generate_fortran_instrumentation(
            source,
            first;
            source_commit = repeat("a", 40),
        )
    end
end
