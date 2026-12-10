#!/usr/bin/env julia
# SPDX-License-Identifier: MPL-2.0
using Dates

const OWNERS = ("hyperpolymath", "metadatastician", "catachresis-colloquium", "stuff-of-awe")
const HEADER = "id\trepository\tvisibility\tfork\tarchived\tempty\tbranch\tsha\tcaptured_utc"
const QUERY = raw"""
query($owner:String!, $cursor:String) {
  repositoryOwner(login:$owner) {
    repositories(first:40, after:$cursor, ownerAffiliations:[OWNER], orderBy:{field:NAME,direction:ASC}) {
      totalCount pageInfo { endCursor hasNextPage }
      nodes { id nameWithOwner visibility isFork isArchived isEmpty defaultBranchRef { name target { oid } } }
    }
  }
}
"""
const FORMAT = raw"""
.data.repositoryOwner.repositories |
([.totalCount,.pageInfo.hasNextPage,.pageInfo.endCursor]|@tsv),
(.nodes[]|[.id,.nameWithOwner,.visibility,.isFork,.isArchived,.isEmpty,(.defaultBranchRef.name//""),(.defaultBranchRef.target.oid//"")]|@tsv)
"""

function enumerate_owner(owner, page)
    rows = String[]
    cursor = ""
    seen = Set{String}()
    while true
        lines = page(owner, cursor)
        total, more, next_cursor = split(first(lines), '\t'; keepempty=true)
        append!(rows, lines[2:end])
        if more == "false"
            length(rows) == parse(Int, total) || error("owner count changed during capture")
            return rows
        end
        isempty(next_cursor) && error("missing cursor")
        next_cursor in seen && error("repeated cursor")
        push!(seen, next_cursor)
        cursor = next_cursor
    end
end

function github_page(owner, cursor)
    args = isempty(cursor) ? String[] : ["-f", "cursor=$cursor"]
    retry(readlines; delays=[2,5,15])(`gh api graphql -f query=$QUERY -f owner=$owner $args --jq $FORMAT`)
end

function capture(output)
    ispath(output) && error("choose a new snapshot directory")
    mkpath(dirname(abspath(output)))
    stage = mktempdir(dirname(abspath(output)))
    stamp = Dates.format(now(UTC), dateformat"yyyy-mm-ddTHH:MM:SS") * "Z"
    rows = sort!(reduce(vcat, [enumerate_owner(owner, github_page) for owner in OWNERS]))
    ids = Set{String}()
    for row in rows
        id, repo, visibility, fork, archived, empty_repo, branch, sha = split(row, '\t'; keepempty=true)
        id in ids && error("duplicate repository ID after pagination")
        push!(ids, id)
        (occursin(r"^[0-9a-f]{40}$", sha) || (empty_repo == "true" && isempty(sha))) || error("invalid head")
    end
    for (filename, public_only) in [("all.tsv", false), ("public.tsv", true)]
        open(joinpath(stage, filename), "w") do io
            println(io, HEADER)
            for row in rows
                (!public_only || split(row, '\t')[3] == "PUBLIC") && println(io, row, '\t', stamp)
            end
        end
    end
    mv(stage, output)
    println("Captured ", length(rows), " repositories.")
end

if abspath(PROGRAM_FILE) == @__FILE__
    capture(only(ARGS))
end
