#!/usr/bin/env julia
# SPDX-License-Identifier: MPL-2.0
# Usage: julia variants.jl pinned-prover-kind.rs > variants.tsv
function variants(source)
    decl = match(r"(?ms)^pub enum ProverKind \{(.*?)^\}", source)
    declared = [String(m[1]) for m in eachmatch(r"(?m)^\s*([A-Za-z0-9_]+),", decl[1])]
    pred = match(r"(?ms)pub fn is_hp_ecosystem\(.*?\n    \}",source)
    dispatch = Set(m[1] for m in eachmatch(r"ProverKind::(\w+)",pred.match))
    aliases = Dict(id => String[] for id in declared)
    parser = match(r"(?ms)impl std::str::FromStr for ProverKind \{.*?^\}",source)
    for m in eachmatch(r"((?:\"[^\"\n]+\"\s*\|?\s*)+)=>\s*(?:\{\s*)?Ok\(ProverKind::(\w+)\)",parser.match)
        append!(aliases[m[2]],[q[1] for q in eachmatch(r"\"([^\"]+)\"",m[1])])
    end
    issubset(dispatch,Set(declared)) || error("unexpected dispatch variant")
    println("variant\trole\tparser_spellings\tdeclaration_line")
    for (i,id) in enumerate(declared)
        line = findfirst(l->occursin(Regex("^\\s*" * id * ","),l),split(source,'\n'))
        println(join((id,id in dispatch ? "HP dispatch" : "other variant",join(sort!(unique!(aliases[id])),"|"),line),'\t'))
    end
end
if abspath(PROGRAM_FILE) == @__FILE__
    variants(read(only(ARGS),String))
end
