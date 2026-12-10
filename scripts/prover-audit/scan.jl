#!/usr/bin/env julia
# SPDX-License-Identifier: MPL-2.0
using SHA
include("vocabulary.jl")

const EXTENSIONS = Dict(".lean"=>"Lean", ".agda"=>"Agda", ".lagda"=>"Agda", ".thy"=>"Isabelle", ".dfy"=>"Dafny", ".mlw"=>"Why3", ".fst"=>"FStar", ".fsti"=>"FStar", ".pvs"=>"PVS", ".ec"=>"EasyCrypt", ".spthy"=>"Tamarin", ".dk"=>"Dedukti", ".lp"=>"Lambdapi", ".smt2"=>"SMT-LIB", ".tla"=>"TLA+", ".idr"=>"Idris", ".lrat"=>"LRAT", ".alethe"=>"Alethe")
const AMBIGUOUS = Set(split("e key lean storm lash princess mercury alloy spin abc csi prob tlc elk vampire viper stainless minlog faial scip sip ec lp mm k yices2"))
const CONTEXT = r"(?i)prover|solver|theorem|model.check|proof|verif|ProverKind|satisfiab"
const MAX_TEXT = 4 * 1024^2
const VERSION = bytes2hex(sha256(vcat((read(joinpath(@__DIR__, f)) for f in ("scan.jl","vocabulary.jl"))...)))
encode_path(path) = join((b in codeunits("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/") ? string(Char(b)) : "%" * uppercase(string(b; base=16, pad=2)) for b in codeunits(path)))

function role(path)
    p = lowercase(path)
    occursin(r"(^|/)(vendor|third.party|node_modules|generated|templates?|skeletons?|mocks?|fixtures?)(/|\.)", p) && return "fixture-template-or-import"
    startswith(p, ".github/workflows/") && return "workflow-source"
    occursin(r"(?i)(^|/)(justfile|makefile|cargo\.(toml|lock)|.*\.lock|lakefile\..*|package\.json|build\..*|mise\.toml)$|\.(sh|ps1)$", p) && return "build-or-script"
    occursin(r"\.(md|adoc|rst|txt)$", p) && return "documentation"
    "source-reference"
end

function patterns(aliases)
    terms = sort!(collect(keys(aliases)); by=t -> (-length(t), t))
    filter!(t -> length(t) > 1, terms)
    Regex("(?i)(?<![A-Za-z0-9_])(?:" * join(("\\Q" * t * "\\E" for t in terms), "|") * ")(?![A-Za-z0-9_])")
end

function scan_tree(git, sha, aliases, pattern)
    records = split(read(`$git ls-tree -rz $sha`, String), '\0'; keepempty=false)
    objects = Dict{String,Vector{String}}()
    gaps = Tuple{String,String}[]
    for record in records
        info, path = split(record, '\t'; limit=2)
        mode, kind, oid = split(info)
        if kind != "blob" || mode == "120000"
            push!(gaps, (encode_path(path), kind == "commit" ? "submodule" : "symlink"))
        else
            push!(get!(objects, oid, String[]), path)
        end
    end
    # Pick one deterministic representative per tool, evidence type and provenance.
    hits = Dict{Tuple{String,String,String},Tuple{Int,String,Int,String}}()
    function record!(tool, type, provenance, path, line, term)
        key = (tool, type, provenance)
        count, oldpath, oldline, oldterm = get(hits, key, (0,"",0,""))
        best = count == 0 || (path,line,term) < (oldpath,oldline,oldterm)
        hits[key] = best ? (count+1,path,line,term) : (count+1,oldpath,oldline,oldterm)
    end
    mktemp() do request, io
        ids = sort!(collect(keys(objects)))
        foreach(id -> println(io, id), ids)
        close(io)
        open(pipeline(`$git cat-file --batch`; stdin=request)) do blobs
            for id in ids
                head = split(readline(blobs))
                length(head) == 3 && head[1] == id && head[2] == "blob" || error("unreadable blob")
                size = parse(Int,head[3])
                if size > MAX_TEXT
                    foreach(path -> push!(gaps, (encode_path(path),"large-blob")), objects[id])
                    remaining = size
                    while remaining > 0
                        chunk = read(blobs,min(remaining,65536))
                        isempty(chunk) && error("short blob")
                        remaining -= length(chunk)
                    end
                else
                    data = read(blobs,size)
                    length(data) == size || error("short blob")
                    text = String(data)
                    if startswith(text,"version https://git-lfs.github.com/spec/v1")
                        foreach(path -> push!(gaps,(encode_path(path),"lfs-pointer")),objects[id])
                    elseif !occursin('\0',text) && isvalid(text)
                        matches = Dict{String,Tuple{Int,String}}()
                        if occursin(pattern,text)
                            for (n,line) in enumerate(eachsplit(text,'\n')), m in eachmatch(pattern,line)
                                term = lowercase(m.match)
                                term in AMBIGUOUS && !occursin(CONTEXT,line) && continue
                                for tool in aliases[term]
                                    get!(matches,tool,(n,String(m.match)))
                                end
                            end
                        end
                        for path in objects[id]
                            ext = lowercase(splitext(path)[2])
                            proof = get(EXTENSIONS,ext,"")
                            if ext == ".v" && occursin(r"(?m)^\s*(From\s+\w+\s+Require|Require (Import|Export)|Proof\.|Qed\.|Theorem |Lemma )",text)
                                proof = "Coq/Rocq"
                            end
                            provenance = role(path)
                            urlpath = encode_path(path)
                            isempty(proof) || record!(proof,"file-extension",provenance,urlpath,1,ext)
                            for (tool,(line,term)) in matches
                                record!(tool,"identifier",provenance,urlpath,line,term)
                            end
                        end
                    end
                end
                read(blobs,UInt8) == 0x0a || error("invalid blob delimiter")
            end
        end
    end
    hits, sort!(gaps), length(records)
end

function runrepo(row,out,aliases,pattern,source_hash)
    id, repo, visibility, fork, archived, empty_repo, branch, sha, captured = split(row,'\t';keepempty=true)
    occursin(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$",repo) || error("invalid repository")
    empty_repo == "true" || occursin(r"^[a-f0-9]{40}$",sha) || error("invalid commit")
    result = joinpath(out, bytes2hex(sha256(row * VERSION * source_hash)))
    isdir(result) && return
    stage = mktempdir(out)
    hits, gaps, files = if isempty(sha)
        (Dict(), [], 0)
    else
        mktempdir(get(ENV,"AUDIT_TMPDIR",tempdir())) do dir
            git = `git -C $dir -c core.hooksPath=/dev/null`
            run(`$git init -q --bare`)
            run(`$git fetch -q --no-tags --depth=1 https://github.com/$repo.git $sha`)
            scan_tree(git,sha,aliases,pattern)
        end
    end
    open(joinpath(stage,"hits.tsv"),"w") do io
        for ((tool,type,provenance),(count,path,line,term)) in sort!(collect(hits);by=first)
            println(io,join((repo,sha,tool,type,provenance,count,path,line,term),'\t'))
        end
    end
    open(joinpath(stage,"exceptions.tsv"),"w") do io
        for (path,why) in gaps
            println(io,join((repo,sha,path,why),'\t'))
        end
    end
    status = isempty(sha) ? "empty" : isempty(hits) ? "no-candidates" : "candidates"
    write(joinpath(stage,"summary.tsv"),join((repo,sha,visibility,status,files,length(hits),length(gaps)),'\t') * "\n")
    mv(stage,result)
end

function main(manifest, source, out, jobs="2")
    mkpath(out)
    bytes = read(source)
    hash = bytes2hex(sha256(bytes))
    aliases = vocabulary(String(bytes))
    pattern = patterns(aliases)
    rows = readlines(manifest)[2:end]
    workers = Base.Semaphore(parse(Int,jobs))
    errors = Threads.Atomic{Int}(0)
    @sync for row in rows
        Threads.@spawn Base.acquire(workers) do
            try
                runrepo(row,out,aliases,pattern,hash)
            catch err
                Threads.atomic_add!(errors,1)
                println(stderr,"Incomplete: ",split(row,'\t')[2]," (",typeof(err),")")
                get(ENV,"AUDIT_DEBUG","") == "1" && showerror(stderr,err,catch_backtrace())
            end
        end
    end
    errors[] == 0 || error("$(errors[]) incomplete repository scans; rerun to resume")
end
if abspath(PROGRAM_FILE) == @__FILE__
    main(ARGS...)
end
