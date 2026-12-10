# SPDX-License-Identifier: MPL-2.0
function vocabulary(source)
    enum = only(match(r"(?ms)^pub enum ProverKind \{(.*?)^\}", source).captures)
    variants = [m[1] for m in eachmatch(r"(?m)^\s*([A-Za-z0-9_]+),", enum)]
    length(unique(variants)) == length(variants) || error("duplicate enum variant")
    aliases = Dict{String,Set{String}}()
    add(term, tool) = push!(get!(aliases, lowercase(term), Set{String}()), tool)
    for v in variants
        add(v, v)
    end
    for m in eachmatch(r"((?:\"[^\"\n]+\"\s*\|?\s*)+)=>\s*(?:\{\s*)?Ok\(ProverKind::(\w+)\)", source)
        m[2] in variants || error("unknown alias destination")
        for s in eachmatch(r"\"([^\"]+)\"", m[1])
            add(s[1], m[2])
        end
    end
    for term in split("Creusot Pearlite Verus Kani Aeneas OpenJML SMTCoq MetaRocq Lean4Lean nanoda Candle CakeML Carcara GRaT VeriPB CakePB cake_lpr ATS-extsolve Agda2 Yices Boolector Bitwuzla cvc4 DRAT-trim")
        add(term, term)
    end
    for (term, tool) in [("coqc","Coq"),("rocqchk","Rocq"),("gnatprove","GNATprove"),("frama-c","FramaC"),("liquid-types","LiquidHaskell"),("hol_light","HOLLight"),("isabelle build","Isabelle")]
        add(term, tool)
    end
    aliases
end
