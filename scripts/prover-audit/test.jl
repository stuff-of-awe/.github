# SPDX-License-Identifier: MPL-2.0
using Test
include("census.jl")
include("report.jl")

@test enumerate_owner("fixture", (_,cursor)->isempty(cursor) ? ["2\ttrue\tsecond","one"] : ["2\tfalse\t","two"]) == ["one","two"]
@test_throws ErrorException enumerate_owner("fixture", (_,cursor)->["2\tfalse\t","one"])
@test_throws ErrorException enumerate_owner("fixture", (_,cursor)->["2\ttrue\tx","one"])
fixture = """
pub enum ProverKind {
    Lean,
    Coq,
}
"lean" | "lean4" => Ok(ProverKind::Lean),
"""
aliases = vocabulary(fixture)
@test aliases["lean4"] == Set(["Lean"])
mktempdir() do temp
    git = `git -C $temp`
    run(`$git init -q`)
    write(joinpath(temp,"circuit.v"),"module core; endmodule\n")
    write(joinpath(temp,"proof.v"),"Theorem unit_test : True.\nProof. exact I. Qed.\n")
    write(joinpath(temp,"README.md"),"A reference to lean4\n")
    write(joinpath(temp,"pointer"),"version https://git-lfs.github.com/spec/v1\n")
    run(`$git add .`)
    run(`$git -c user.name=Fixture -c user.email=test@invalid -c commit.gpgsign=false commit -qm fixture`)
    sha = strip(read(`$git rev-parse HEAD`,String))
    a = scan_tree(git,sha,aliases,patterns(aliases))
    @test a == scan_tree(git,sha,aliases,patterns(aliases))
    @test a[1][("Coq/Rocq","file-extension","source-reference")] == (1,"proof.v",1,".v")
    @test a[1][("Lean","identifier","documentation")] == (1,"README.md",1,"lean4")
    @test a[2] == [("pointer","lfs-pointer")]
    @test encode_path("a b#%.lean") == "a%20b%23%25.lean"
    source = joinpath(temp,"kind.rs")
    write(source,fixture)
    manifest = joinpath(temp,"snapshot.tsv")
    row = "sample\towner/renamed\tPUBLIC\tfalse\tfalse\ttrue\t\t\t2026-12-08"
    secret = replace(row,"PUBLIC"=>"PRIVATE","renamed"=>"restricted")
    write(manifest, join((HEADER,row,secret),"\n") * "\n")
    cache = mkpath(joinpath(temp,"cache"))
    for _ in 1:2
        runrepo(row,cache,aliases,patterns(aliases),bytes2hex(sha256(read(source))))
    end
    @test length(readdir(cache)) == 1
    public_dir = joinpath(temp,"public")
    report(manifest,source,cache,public_dir,"public")
    @test length(readlines(joinpath(public_dir,"summary.tsv"))) == 2
    @test !occursin("restricted",read(joinpath(public_dir,"summary.tsv"),String))
    restricted = joinpath(temp,"restricted")
    report(manifest,source,cache,restricted,"restricted")
    @test occursin("incomplete",read(joinpath(restricted,"summary.tsv"),String))
end
