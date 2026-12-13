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
            @test isnothing(check_catalogue(root, name, resources; section="References"))
            @test_throws ErrorException check_catalogue(root, name, resources; section="Elsewhere")
            # Entries before the named heading do not count.
            write(file, first * "\n" * second * "\n\n" * title * "\n")
            @test_throws ErrorException check_catalogue(root, name, resources; section="References")
            # Entries under a later section do not count.
            later = name == "README.md" ? "\n\n## Later\n\n" : "\n\n== Later\n\n"
            write(file, title * later * first * "\n" * second)
            @test_throws ErrorException check_catalogue(root, name, resources; section="References")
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
        @test isnothing(check_catalogue(root, "README.md", resources; section="References"))
    end
end
