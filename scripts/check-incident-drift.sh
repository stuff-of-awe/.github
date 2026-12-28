#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# check-incident-drift.sh — assert the incident-containment settings still hold
# on every repository in scope (stuff-of-awe/.github#17):
#   1. no ruleset (repository-level or inherited) carries any bypass actor
#   2. the incident ruleset exists and is active, except repositories in
#      SOLO_REPOS where the owner ruled 28 December 2026 that the
#      solo-maintainer assurance pilot is the successor containment: that
#      ruleset must instead be active with required signatures, pull-request
#      thread resolution, 0 required approving reviews, exactly the three
#      required checks named below, deletion and non-fast-forward rules,
#      and (by rule 1) no bypass actor. Every other repository keeps the
#      incident assertion unchanged; the successor ruling weakens nothing
#      outside SOLO_REPOS.
# allow_auto_merge is read and noted, not asserted. The owner made auto-merge
# the default on 25 December 2026, so the rulesets are what holds a merge back.
# REPORT ONLY. It issues GET requests and never writes a setting.
#
# Fail-loud contract: a value it cannot read is a failure (UNVERIFIABLE), never a
# pass. A token without administration:read returns no allow_auto_merge and no
# bypass_actors, and a silent green there would be the worst outcome.
#
# Scope: every non-archived repository of $ORG, discovered at run time, and the
# count must equal EXPECTED_COUNT (36 per #17), so a repository added, removed or
# hidden from the token is itself a loud finding. SCOPE_REPOS="a b c" overrides
# discovery (dry runs, tests); the count assertion is then skipped.
#
# ENV  ORG (stuff-of-awe)  EXPECTED_COUNT (36)  SCOPE_REPOS  GH (gh)
#      INCIDENT_RULESET (Incident containment: review and checks)  REPORT_FILE
#      SOLO_RULESET (Solo-maintainer assurance pilot)  SOLO_REPOS (.github)
# EXIT 0 all clear · 1 drift or unverifiable · 2 usage/IO
set -uo pipefail
set -f
ORG="${ORG:-stuff-of-awe}"
EXPECTED_COUNT="${EXPECTED_COUNT:-36}"
GH="${GH:-gh}"
INCIDENT_RULESET="${INCIDENT_RULESET:-Incident containment: review and checks}"
SOLO_RULESET="${SOLO_RULESET:-Solo-maintainer assurance pilot}"
SOLO_REPOS="${SOLO_REPOS:-.github}"
REPORT_FILE="${REPORT_FILE:-/dev/stdout}"
command -v jq >/dev/null || { echo "jq required" >&2; exit 2; }

findings=0
say() { printf '%s\n' "$*" >>"$REPORT_FILE"; }
note() { say "NOTE     $*"; }
finding() { findings=$((findings+1)); say "FINDING  $*"; }

api() { "$GH" api -H 'X-GitHub-Api-Version: 2022-11-28' "$@" 2>/dev/null; }

if [ -n "${SCOPE_REPOS:-}" ]; then
  repos="$(printf '%s\n' $SCOPE_REPOS)"; discovered=0
else
  repos="$(api --paginate "orgs/$ORG/repos?type=all&per_page=100" | jq -rs 'add // [] | .[] | select(.archived|not) | .name' | sort)" \
    || { echo "cannot list $ORG repositories" >&2; exit 2; }
  discovered=1
fi
n="$(printf '%s\n' "$repos" | grep -c .)"
say "scope: $ORG, $n repositor$([ "$n" = 1 ] && echo y || echo ies)"
if [ "$discovered" = 1 ] && [ "$n" != "$EXPECTED_COUNT" ]; then
  finding "scope  expected $EXPECTED_COUNT repositories in $ORG, found $n (repository added/removed/archived, or the token cannot see all of them)"
fi

for r in $repos; do
  rj="$(api "repos/$ORG/$r")" || { finding "$r  UNVERIFIABLE cannot read repository (no access?)"; continue; }
  am="$(jq -r '.allow_auto_merge | if . == null then "unknown" else tostring end' <<<"$rj")"
  case "$am" in
    true)  ;;
    false) note "$r  allow_auto_merge=false (the owner's default is on)";;
    *)     finding "$r  UNVERIFIABLE allow_auto_merge not returned (token needs administration:read)";;
  esac

  list="$(api --paginate "repos/$ORG/$r/rulesets?includes_parents=true&per_page=100" | jq -s 'add // []')" \
    || { finding "$r  UNVERIFIABLE cannot list rulesets"; continue; }
  have_incident=0; have_solo=0; solo=0
  for member in $SOLO_REPOS; do
    [ "$member" = "$r" ] && solo=1
  done
  for id in $(jq -r '.[].id' <<<"$list"); do
    d="$(api "repos/$ORG/$r/rulesets/$id?includes_parents=true")" || { finding "$r  UNVERIFIABLE cannot read ruleset $id"; continue; }
    name="$(jq -r .name <<<"$d")"; enf="$(jq -r .enforcement <<<"$d")"
    if [ "$(jq 'has("bypass_actors") and (.bypass_actors != null)' <<<"$d")" != true ]; then
      finding "$r  UNVERIFIABLE ruleset '$name' ($id) returned no bypass_actors (token needs administration:read)"; continue
    fi
    k="$(jq '.bypass_actors | length' <<<"$d")"
    if [ "$k" != 0 ]; then
      finding "$r  DRIFT ruleset '$name' ($id, $enf) has $k bypass actor(s): $(jq -c '[.bypass_actors[]|"\(.actor_type):\(.actor_id):\(.bypass_mode)"]' <<<"$d")"
    fi
    [ "$name" = "$INCIDENT_RULESET" ] && [ "$enf" = active ] && have_incident=1
    if [ "$solo" = 1 ] && [ "$name" = "$SOLO_RULESET" ] && [ "$enf" = active ]; then
      if [ "$(jq -r '
        ([.rules[] | select(.type=="required_signatures")] | length == 1)
        and ([.rules[] | select(.type=="deletion")] | length == 1)
        and ([.rules[] | select(.type=="non_fast_forward")] | length == 1)
        and ([.rules[] | select(.type=="pull_request") | .parameters
              | select(.required_approving_review_count == 0
                       and .required_review_thread_resolution == true)] | length == 1)
        and ([.rules[] | select(.type=="required_status_checks") | .parameters.required_status_checks[].context]
             | sort == ["Canon lockstep",
                        "Proven 3-outcome test & bench suite",
                        "Squabble CI chains & required-context gate"])
      ' <<<"$d")" = true ]; then
        have_solo=1
      else
        finding "$r  DRIFT solo-maintainer ruleset '$name' ($id) does not match the ruled successor settings (signatures, thread resolution, 0 approvals, exactly 3 required checks, deletion, non-fast-forward)"
      fi
    fi
  done
  if [ "$solo" = 1 ]; then
    [ "$have_solo" = 1 ] || finding "$r  DRIFT no active solo-maintainer successor ruleset named '$SOLO_RULESET' matching the ruled settings"
  else
    [ "$have_incident" = 1 ] || finding "$r  DRIFT no active ruleset named '$INCIDENT_RULESET'"
  fi
done

if [ "$findings" -eq 0 ]; then say "OK  no drift in $n repositories"; exit 0; fi
say "FAILED  $findings finding(s) across $n repositories (nothing was changed)"
exit 1
