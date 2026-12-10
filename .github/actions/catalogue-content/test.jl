# SPDX-License-Identifier: MPL-2.0
using Test
include("check.jl")

@testset "Catalogue content" begin
    mktempdir() do root
        a, b = "https://example.org/manual", "https://example.org/source"
        resources = [a, b]
        check(name) = check_catalogue(root, name, resources)
        for (name, title, first, second, hidden) in [
            ("README.md", "## References", "- [Manual]($a)", "- [Source]($b)",
                ["```md\n- [Source]($b)\n```", "<!-- - [Source]($b) -->", "- [![badge](img.png)]($b)"]),
            ("README.adoc", "== References", "* $a[Manual]", "* $b[Source]",
                ["----\n* $b[Source]\n----", "// * $b[Source]", "* image:img.png[link=$b]"])]
            file = joinpath(root, name)
            document = title * "\n\n" * first * "\n"
            write(file, document * second)
            @test isnothing(check(name))
            @test_throws ErrorException check_catalogue(root, name, [a, a])
            @test_throws ErrorException check_catalogue(root, "../" * name, resources)
            write(file, first * "\n" * second)
            @test_throws ErrorException check(name)
            for example in hidden
                write(file, document * "\n" * example)
                @test_throws ErrorException check(name)
            end
            rm(file)
            @test_throws ErrorException check(name)
            target = joinpath(root, "target")
            write(target, document * second)
            symlink(target, file)
            @test_throws ErrorException check(name)
            rm(file)
        end
        write(joinpath(root, "README.md"), "## References\n\n| Guide | Source |\n|---|---|\n| [Manual]($a) | [Source]($b) |")
        @test isnothing(check("README.md"))
    end
end
