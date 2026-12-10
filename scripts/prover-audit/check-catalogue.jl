#!/usr/bin/env julia
# SPDX-License-Identifier: MPL-2.0
root = normpath(joinpath(@__DIR__,"..","..","docs","collections"))
table = read(joinpath(root,"CATALOGUE.adoc"),String)
data = joinpath(root,"estate")
variants = [split(l,'\t')[1] for l in readlines(joinpath(data,"2026-12-08","variants.tsv"))[2:end]]
public_rows = [(m[1],m[2],m[3]) for m in eachmatch(r"(?m)^\|(\w+) \|https://github.com/(stuff-of-awe/[\w-]+)\[[^\]]+\] \|(Existing|Starter|Family starter)\r?$",table)]
internal = [m[1] for m in eachmatch(r"(?m)^\|(\w+) \|[^\n]+ / Internal\r?$",table)]
listed = vcat(first.(public_rows),internal)
@assert length(variants) == length(unique(listed)) == length(listed)
@assert Set(listed) == Set(variants)
decisions = [split(l,'\t') for l in readlines(joinpath(data,"curation","planned.tsv"))[2:end]]
previous = [split(l,'\t')[1] for l in readlines(joinpath(data,"curation","previously-listed.tsv"))[2:end]]
@assert length(decisions) == 54 && length(previous) == 46
@assert Set(vcat(first.(decisions),previous)) == Set(first.(public_rows))
destinations = Dict(id=>(repo,state) for (id,repo,state) in public_rows)
for row in decisions
    @assert destinations[row[1]] == (row[4],"Family starter")
end
for (state, expected) in [("Existing",10),("Starter",16),("Family starter",74)]
    @assert count(row->row[3]==state,public_rows) == expected
end
println("Reconciled ",length(listed)," case-sensitive variants and ",length(decisions)," November decisions.")
