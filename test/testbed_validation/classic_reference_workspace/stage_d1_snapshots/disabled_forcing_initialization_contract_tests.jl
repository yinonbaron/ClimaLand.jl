using Test
import SHA

const CORRECTED_D1_SOURCE_ROOTS = (
    "/gpfs01/work/yinonmb/classic-v2-reference/replaceable/extracted/issue-111-stage-d1-pristine-v2/CLASSIC",
    "/gpfs01/work/yinonmb/classic-v2-reference/replaceable/extracted/issue-111-stage-d1-instrumented-v2/CLASSIC",
)
const D1_INITIALIZATION_PATCH_SHA256 =
    "1c6dbda9d0140836c9396a4647ff9d99aec4d88517aceff415b22e6fac7878ca"
const D1_CORRECTED_STATE_SOURCE_SHA256 =
    "50eec9c21efb7734be4202d3da08374b028f4a7460e51842f3a6e6bafd00a6bb"
const CLASSIC_CONTAINER = "/gpfs01/work/yinonmb/classic-v2-reference/replaceable/extracted/issue-98-all-sites-pristine-20260809/CLASSIC/tools/apptainerContainerRecipe/CLASSIC_container.sif"

function correction_source_order(source, markers)
    positions = map(markers) do marker
        matches = findall(marker, source)
        length(matches) == 1 || return nothing
        return first(only(matches))
    end
    return all(!isnothing, positions) && issorted(positions)
end

function precedes_all(source, first_marker, later_markers)
    first_matches = findall(first_marker, source)
    length(first_matches) == 1 || return false
    first_position = first(only(first_matches))
    return all(later_markers) do marker
        matches = findall(marker, source)
        !isempty(matches) && all(first_position < first(match) for match in matches)
    end
end

function matched_source(pattern, source, label)
    result = match(pattern, source)
    isnothing(result) && error("missing $label source boundary")
    return result.match
end

function sha256_file(path)
    return bytes2hex(open(SHA.sha256, path))
end

function verify_positive_zero_literal()
    mktempdir() do directory
        source = joinpath(directory, "positive_zero.f90")
        executable = joinpath(directory, "positive_zero")
        write(
            source,
            """program positive_zero
  implicit none
  real :: nfertil(1), ndeposit(1)
  integer(kind=8) :: fertilizer_bits, deposition_bits
  nfertil = 0.0
  ndeposit = 0.0
  fertilizer_bits = transfer(nfertil(1), fertilizer_bits)
  deposition_bits = transfer(ndeposit(1), deposition_bits)
  if (fertilizer_bits /= 0_8) error stop 'nfertil is not positive zero'
  if (deposition_bits /= 0_8) error stop 'ndeposit is not positive zero'
end program positive_zero
""",
        )
        bind = "$directory:/work_zone/test"
        run(
            `apptainer exec --no-mount bind-paths --bind $bind $CLASSIC_CONTAINER gfortran -fdefault-real-8 /work_zone/test/positive_zero.f90 -o /work_zone/test/positive_zero`,
        )
        run(`$executable`)
    end
    return true
end

source_roots = isempty(ARGS) ? CORRECTED_D1_SOURCE_ROOTS : Tuple(ARGS)
patch_path = joinpath(@__DIR__, "d1_disabled_forcing_initialization.patch")

@testset "D1 disabled-forcing correction is exactly two positive-zero assignments" begin
    @test sha256_file(patch_path) == D1_INITIALIZATION_PATCH_SHA256
    @test read(patch_path, String) == """--- a/src/base/ctemStateVars.f90
+++ b/src/base/ctemStateVars.f90
@@ -916,6 +916,8 @@
 
     vrot%fNleach = 0.0
     vrot%fNvol = 0.0
+    vrot%nfertil = 0.0
+    vrot%ndeposit = 0.0
     vrot%co2conc = 0.0
     vrot%npp = 0.0
     vrot%nep = 0.0
"""
    @test verify_positive_zero_literal()
end

@testset "disabled nitrogen forcing is initialized before conditional input loading" begin
    for source_root in source_roots
        state_path = joinpath(source_root, "src", "base", "ctemStateVars.f90")
        state_source = read(state_path, String)
        main_source = read(joinpath(source_root, "src", "driver", "main.f90"), String)
        initializer = matched_source(
            r"subroutine initRowVarsBioGeoChem\b.*?end subroutine initRowVarsBioGeoChem"s,
            state_source,
            "initRowVarsBioGeoChem",
        )

        @test sha256_file(state_path) == D1_CORRECTED_STATE_SOURCE_SHA256
        @test count("vrot%nfertil = 0.0", initializer) == 1
        @test count("vrot%ndeposit = 0.0", initializer) == 1
        @test correction_source_order(
            initializer,
            (
                "vrot%fNvol = 0.0",
                "vrot%nfertil = 0.0",
                "vrot%ndeposit = 0.0",
                "vrot%co2conc = 0.0",
            ),
        )
        @test precedes_all(
            main_source,
            "call initRowVarsBioGeoChem(vrot, nlat, nmos, ignd)",
            ("call getInput(vrot, tracer, 'FER'", "call getInput(vrot, tracer, 'DEP'"),
        )
    end
end

@testset "enabled and transient nitrogen forcing remain overwritable" begin
    for source_root in source_roots
        input_source = read(
            joinpath(source_root, "src", "driver", "modelStateDrivers.f90"),
            String,
        )
        fertilizer_case = matched_source(
            r"case \('FER'\).*?case \('DEP'\)"s,
            input_source,
            "FER getInput",
        )
        deposition_case = matched_source(
            r"case \('DEP'\).*?case \('TimberHarvest'\)"s,
            input_source,
            "DEP getInput",
        )

        @test occursin("if (fertilizeron .and. transientFER)", fertilizer_case)
        @test occursin("else if (fertilizeron .and. .not. transientFER)", fertilizer_case)
        @test occursin("nfertilrow(i,:) = ncGet1DVar", fertilizer_case)
        @test occursin("if (depositionon .and. transientDEP)", deposition_case)
        @test occursin("else if (depositionon .and. .not. transientDEP)", deposition_case)
        @test occursin("ndepositrow(i,:) = ncGet1DVar", deposition_case)
        @test occursin("nfertilrow(i,:) = FERFromFile(arrindex)", input_source)
        @test occursin("ndepositrow(i,:) = DEPFromFile(arrindex)", input_source)
    end
end
