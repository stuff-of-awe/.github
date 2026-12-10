#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
set -euo pipefail
cd "$(dirname "$0")/.."
data=docs/collections/estate/curation
cache=$(mktemp -d)
trap 'rm -rf -- "$cache"' EXIT
pattern='^https://github\.com/(stuff-of-awe/awesome-[a-z0-9-]+)/blob/([0-9a-f]{40})/(README\.(md|adoc))#L([1-9][0-9]*)$'

check_line() {
    local permalink=$1 needle=$2 repo sha path number file line
    [[ $permalink =~ $pattern ]] || { echo "Invalid evidence URL: $permalink" >&2; return 1; }
    repo=${BASH_REMATCH[1]} sha=${BASH_REMATCH[2]} path=${BASH_REMATCH[3]} number=${BASH_REMATCH[5]}
    file="$cache/${repo##*/}-$sha-$path"
    if [[ ! -e $file ]]; then
        curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location --retry 3 --max-time 45 \
            "https://raw.githubusercontent.com/$repo/$sha/$path" -o "$file"
    fi
    line=$(sed -n "${number}p" "$file")
    [[ -n $line && $line == *"$needle"* ]] || { echo "Missing evidence at $permalink" >&2; return 1; }
}

awk -F '\t' 'FNR == 1 {next} seen[$1]++ {exit 1} END {if (length(seen) != 100) exit 1}' \
    "$data/planned.tsv" "$data/previously-listed.tsv"
while IFS=$'\t' read -r id proposed source family state evidence count survey; do
    [[ $id == variant ]] && continue
    needle=$source
    if [[ $state == 'already covered on main' ]]; then
        case $id in
            FramaC) needle=Frama-C ;;
            LiquidHaskell) needle='Liquid Haskell' ;;
            GNATprove) needle=GNATprove ;;
            *) exit 1 ;;
        esac
    fi
    check_line "$evidence" "$needle"
done < "$data/planned.tsv"
while IFS=$'\t' read -r id state evidence note; do
    [[ $id == variant ]] || check_line "$evidence" ""
done < "$data/previously-listed.tsv"
while IFS=$'\t' read -r slug permalink needle; do
    [[ $slug == collection ]] || check_line "$permalink" "$needle"
done < "$data/supplementary.tsv"
echo 'Validated 100 case-sensitive variant rows and supplementary collection evidence.'
