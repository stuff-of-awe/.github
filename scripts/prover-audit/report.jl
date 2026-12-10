#!/usr/bin/env julia
# SPDX-License-Identifier: MPL-2.0
include("scan.jl")

function report(manifest, source, cache, out, scope)
    scope in ("public","restricted") || error("scope must be public or restricted")
    ispath(out) && error("choose a new output directory")
    stage = mktempdir(dirname(abspath(out)))
    source_hash = bytes2hex(sha256(read(source)))
    files = ["summary","hits","exceptions"]
    headers = ["repository\tsha\tvisibility\tstatus\tfiles\tgroups\texceptions",
               "repository\tsha\ttool\tsignal\tprovenance\tfiles\tescaped_path\tline\tspelling",
               "repository\tsha\tescaped_path\treason"]
    streams = [open(joinpath(stage,f * ".tsv"),"w") for f in files]
    try
        foreach(println,streams,headers)
        for row in sort!(readlines(manifest)[2:end];by=r->split(r,'\t')[2])
            _, repo, visibility, _, _, _, _, sha, _ = split(row,'\t';keepempty=true)
            visibility in ("PUBLIC","PRIVATE","INTERNAL") || error("unknown visibility")
            scope == "public" && visibility != "PUBLIC" && continue
            dir = joinpath(cache,bytes2hex(sha256(row * VERSION * source_hash)))
            if !isdir(dir)
                println(streams[1],join((repo,sha,visibility,"incomplete",0,0,0),'\t'))
                continue
            end
            prefix = repo * "\t" * sha * "\t"
            for (io,file) in zip(streams,files)
                for line in eachline(joinpath(dir,file * ".tsv"))
                    startswith(line,prefix) || error("result does not match its pin")
                    println(io,line)
                end
            end
        end
    finally
        foreach(close,streams)
    end
    mv(stage,out)
end
if abspath(PROGRAM_FILE) == @__FILE__
    report(ARGS...)
end
