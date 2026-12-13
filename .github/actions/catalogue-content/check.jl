# SPDX-License-Identifier: MPL-2.0
# Render with the format's parser so examples, comments and image badges do
# not count as resources. No network requests to catalogue URLs are made.
function has_node(html, selector)
    command = `xmllint --html --recover --nonet --xpath $( "boolean(" * selector * ")" ) -`
    return strip(read(pipeline(command; stdin=IOBuffer(html), stderr=devnull), String)) == "true"
end

function plain_text(fragment)
    text = replace(fragment, r"<[^>]+>" => " ")
    text = replace(text, "&amp;" => "&", "&lt;" => "<", "&gt;" => ">",
        "&quot;" => "\"", "&#39;" => "'", "&nbsp;" => " ")
    return strip(replace(text, r"\s+" => " "))
end

# When a section is named, every resource entry must appear under that
# heading, before the next heading of the same or higher level. Entries
# before the heading or under a later section do not count.
function in_named_section(html, section, resource)
    in_section = false
    section_level = 0
    token = r"<h([2-4])\b[^>]*>(.*?)</h\1>|<a\b[^>]*href=\"([^\"]*)\"[^>]*>(.*?)</a>"s
    for match in eachmatch(token, html)
        if match.captures[1] !== nothing
            level = parse(Int, match.captures[1])
            heading = plain_text(match.captures[2])
            if heading == section
                in_section = true
                section_level = level
            elseif in_section && level <= section_level
                in_section = false
            end
        elseif in_section && match.captures[3] == resource &&
               !isempty(plain_text(match.captures[4]))
            before = html[1:prevind(html, match.offset)]
            in_item = max(findlast("<li", before) === nothing ? 0 : last(findlast("<li", before)),
                          findlast("<td", before) === nothing ? 0 : last(findlast("<td", before))) >
                      max(findlast("</li>", before) === nothing ? 0 : last(findlast("</li>", before)),
                          findlast("</td>", before) === nothing ? 0 : last(findlast("</td>", before)))
            in_item && return true
        end
    end
    return false
end

function check_catalogue(root, filename, resources; section=nothing)
    filename in ("README.md", "README.adoc") || error("Choose README.md or README.adoc")
    file = joinpath(abspath(root), filename)
    isfile(file) && !islink(file) || error("Expected a regular $filename")
    length(unique(resources)) >= 2 || error("Specify two distinct catalogue resources")
    for resource in resources
        occursin(r"^https://[^\s/'\"<>]+[^\s'\"<>]*$", resource) ||
            error("Expected an absolute HTTPS resource URL without quotes")
    end
    if section !== nothing
        section = strip(section)
        isempty(section) && (section = nothing)
    end

    renderer = filename == "README.md" ? `cmark-gfm --extension table $file` :
        `asciidoctor -S secure --failure-level ERROR -s -o - $file`
    html = read(renderer, String)
    has_node(html, "//*[self::h2 or self::h3 or self::h4][normalize-space()]") ||
        error("No named catalogue section in $filename")
    for resource in resources
        anchor = "//a[@href='$resource' and normalize-space() and not(ancestor::pre or ancestor::code)]"
        has_node(html, anchor * "[ancestor::li or ancestor::td]") ||
            error("Missing labelled catalogue entry in $filename for $resource")
        if section !== nothing && !in_named_section(html, section, resource)
            error("Catalogue entry for $resource is not under section \"$section\" in $filename")
        end
    end
    return nothing
end

if abspath(PROGRAM_FILE) == @__FILE__
    resources = filter(!isempty, strip.(split(ENV["CATALOGUE_RESOURCES"], '\n')))
    section = get(ENV, "CATALOGUE_SECTION", "")
    check_catalogue(ENV["GITHUB_WORKSPACE"], ENV["CATALOGUE_FILE"], resources;
        section=isempty(strip(section)) ? nothing : section)
    println("Verified $(length(unique(resources))) catalogue resources in ", ENV["CATALOGUE_FILE"])
end
