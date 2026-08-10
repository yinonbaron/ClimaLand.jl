using Test
import Tar

include("stage_c_archive_consumer.jl")
using .ClassicStageCArchiveConsumer: validate_stage_c_archive_headers

@testset "Stage C archive headers are exact and safe" begin
    mktempdir() do directory
        root = joinpath(directory, "root")
        mkpath.(joinpath.(Ref(root), ("evidence", "payloads/fixed")))
        for name in
            ("manifest.toml", "capture_receipt.toml", "field_activity.toml")
            write(joinpath(root, name), name)
        end
        write(joinpath(root, "evidence", "replay_receipt.toml"), "replay")
        write(joinpath(root, "payloads", "fixed", "state.bin"), UInt8[0x01])
        archive = joinpath(directory, "valid.tar")
        Tar.create(root, archive)
        @test !isempty(validate_stage_c_archive_headers(archive))

        write(joinpath(root, "unexpected.txt"), "unexpected")
        unexpected = joinpath(directory, "unexpected.tar")
        Tar.create(root, unexpected)
        @test_throws ArgumentError validate_stage_c_archive_headers(unexpected)

        rm(joinpath(root, "unexpected.txt"))
        symlink("manifest.toml", joinpath(root, "linked"))
        linked = joinpath(directory, "linked.tar")
        Tar.create(root, linked)
        @test_throws ArgumentError validate_stage_c_archive_headers(linked)
    end
end
