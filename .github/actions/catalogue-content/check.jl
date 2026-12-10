# SPDX-License-Identifier: MPL-2.0
# Render with the format's parser so examples, comments and image badges do
# not count as resources. No network requests to catalogue URLs are made.
function has_node(html, selector)
    command = `xmllint --html --recover --nonet --xpath $("boolean(" * selector * ")") -`
    return strip(read(pipeline(command; stdin=IOBuffer(html), stderr=devnull), String)) == "true"
end

function check_catalogue(root, filename, resources)
    filename in ("README.md", "README.adoc") || error("Choose README.md or README.adoc")
    file = joinpath(abspath(root), filename)
    isfile(file) && !islink(file) || error("Expected a regular $filename")
    length(unique(resources)) >= 2 || error("Specify two distinct catalogue resources")
    for resource in resources
        occursin(r"^https://[^\s/'\"<>]+[^\s'\"<>]*$", resource) ||
            error("Expected an absolute HTTPS resource URL without quotes")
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
    end
    return nothing
end

if abspath(PROGRAM_FILE) == @__FILE__
    resources = filter(!isempty, strip.(split(ENV["CATALOGUE_RESOURCES"], '\n')))
    check_catalogue(ENV["GITHUB_WORKSPACE"], ENV["CATALOGUE_FILE"], resources)
    println("Verified $(length(unique(resources))) catalogue resources in ", ENV["CATALOGUE_FILE"])
end
