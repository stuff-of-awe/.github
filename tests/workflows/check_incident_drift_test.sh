#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# Behavioural tests for scripts/check-incident-drift.sh against a fake `gh`
# serving JSON fixtures. The fake 404s anything it has no fixture for, so an
# unexpected call fails rather than passing vacuously.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
S="$ROOT/scripts/check-incident-drift.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
ok()  { echo "PASS: $1"; pass=$((pass+1)); }
bad() { echo "FAIL: $1"; fail=$((fail+1)); }
cat >"$W/gh" <<'FAKEGH'
#!/usr/bin/env bash
path=""; for a in "$@"; do case "$a" in api|--paginate|-H|X-GitHub-Api-Version*) ;; *) path="$a";; esac; done
f="$FIX/$(printf '%s' "$path" | tr '/?&=' '____').json"
[ -f "$f" ] && cat "$f" || exit 1
FAKEGH
chmod +x "$W/gh"
INC="Incident containment: review and checks"
SOLO="Solo-maintainer assurance pilot"
solo_json() { # APPROVALS THREAD_RESOLUTION SIGNATURES(0|1) CHECKS_JSON
  local sig=''; [ "$3" = 1 ] && sig='{"type":"required_signatures"},'
  printf '{"id":3,"name":"%s","enforcement":"active","bypass_actors":[],"rules":[{"type":"deletion"},{"type":"non_fast_forward"},%s{"type":"pull_request","parameters":{"required_approving_review_count":%s,"required_review_thread_resolution":%s}},{"type":"required_status_checks","parameters":{"required_status_checks":%s}}]}' "$SOLO" "$sig" "$1" "$2" "$4"
}
CHECKS3='[{"context":"Canon lockstep"},{"context":"Squabble CI chains & required-context gate"},{"context":"Proven 3-outcome test & bench suite"}]'
# mk_solo APPROVALS THREAD SIG CHECKS -> .github with incident disabled, solo as given
mk_solo() {
  local F="$W/fix"; mkdir -p "$F"
  echo '{"name":".github","allow_auto_merge":true}' >"$F/repos_stuff-of-awe_.github.json"
  echo '[{"id":1},{"id":3}]' >"$F/repos_stuff-of-awe_.github_rulesets_includes_parents_true_per_page_100.json"
  echo "{\"id\":1,\"name\":\"$INC\",\"enforcement\":\"disabled\",\"bypass_actors\":[]}" >"$F/repos_stuff-of-awe_.github_rulesets_1_includes_parents_true.json"
  solo_json "$1" "$2" "$3" "$4" >"$F/repos_stuff-of-awe_.github_rulesets_3_includes_parents_true.json"
}
# mk REPO AUTO_MERGE(true|false|null) BYPASS_JSON  -> a healthy repo unless parameters say otherwise
mk() {
  local r="$1" am="$2" by="$3" F="$W/fix"; mkdir -p "$F"
  echo "{\"name\":\"$r\",\"allow_auto_merge\":$am}" >"$F/repos_stuff-of-awe_$r.json"
  echo '[{"id":1},{"id":2}]' >"$F/repos_stuff-of-awe_${r}_rulesets_includes_parents_true_per_page_100.json"
  echo "{\"id\":1,\"name\":\"$INC\",\"enforcement\":\"active\",\"bypass_actors\":$by}" >"$F/repos_stuff-of-awe_${r}_rulesets_1_includes_parents_true.json"
  echo '{"id":2,"name":"Branch-Floor","enforcement":"active","bypass_actors":[]}' >"$F/repos_stuff-of-awe_${r}_rulesets_2_includes_parents_true.json"
}
run() { FIX="$W/fix" GH="$W/gh" REPORT_FILE="$W/rep" SCOPE_REPOS="$1" bash "$S" >/dev/null 2>&1; echo $?; }
reset() { rm -rf "$W/fix" "$W/rep"; }

reset; mk a false '[]'; mk b false '[]'
[ "$(run 'a b')" = 0 ] && ok "clean repos pass" || bad "clean"
reset; mk a false '[]'; mk b true '[]'
[ "$(run 'a b')" = 0 ] && grep -q 'NOTE     a  allow_auto_merge=false' "$W/rep" && ! grep -q 'b  allow_auto_merge' "$W/rep" && ok "auto-merge is noted when off, never drift" || bad "auto-merge"
reset; mk a true '[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"}]'
[ "$(run a)" = 1 ] && ok "bypass is still drift with auto-merge on" || bad "bypass with auto-merge"
reset; mk a false '[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"}]'
[ "$(run a)" = 1 ] && grep -q 'RepositoryRole:5:always' "$W/rep" && ok "bypass actor is drift" || bad "bypass"
reset; mk a null '[]'
[ "$(run a)" = 1 ] && grep -q UNVERIFIABLE "$W/rep" && ok "unreadable allow_auto_merge fails loudly (never green)" || bad "unverifiable am"
reset; mk a false '[]'; echo "{\"id\":1,\"name\":\"$INC\",\"enforcement\":\"active\"}" >"$W/fix/repos_stuff-of-awe_a_rulesets_1_includes_parents_true.json"
[ "$(run a)" = 1 ] && grep -q 'returned no bypass_actors' "$W/rep" && ok "missing bypass_actors field fails loudly" || bad "unverifiable bypass"
reset; mk a false '[]'; sed -i 's/"active"/"disabled"/' "$W/fix/repos_stuff-of-awe_a_rulesets_1_includes_parents_true.json"
[ "$(run a)" = 1 ] && grep -q 'no active ruleset' "$W/rep" && ok "disabled/missing incident ruleset is drift" || bad "incident missing"
reset; [ "$(run nosuch)" = 1 ] && ok "unreadable repository fails" || bad "unreadable repo"
reset; mk_solo 0 true 1 "$CHECKS3"
[ "$(run .github)" = 0 ] && ok "solo successor exact settings pass with incident disabled" || bad "solo exact"
reset; mk_solo 1 true 1 "$CHECKS3"
[ "$(run .github)" = 1 ] && grep -q 'does not match the ruled successor settings' "$W/rep" && ok "solo approvals other than 0 is drift" || bad "solo approvals"
reset; mk_solo 0 false 1 "$CHECKS3"
[ "$(run .github)" = 1 ] && ok "solo without thread resolution is drift" || bad "solo thread"
reset; mk_solo 0 true 0 "$CHECKS3"
[ "$(run .github)" = 1 ] && ok "solo without required signatures is drift" || bad "solo signatures"
reset; mk_solo 0 true 1 '[{"context":"Canon lockstep"}]'
[ "$(run .github)" = 1 ] && ok "solo with wrong required checks is drift" || bad "solo checks"
reset; mk a false '[]'; sed -i 's/"active"/"disabled"/' "$W/fix/repos_stuff-of-awe_a_rulesets_1_includes_parents_true.json"
[ "$(run a)" = 1 ] && ok "non-solo repo still requires active incident ruleset" || bad "non-solo incident"
# The same display name outside the pilot is irrelevant to policy selection.
reset; mk a false '[]'; mk_solo 0 true 1 "$CHECKS3"
list_a="$W/fix/repos_stuff-of-awe_a_rulesets_includes_parents_true_per_page_100.json"
other="$W/fix/repos_stuff-of-awe_a_rulesets_3_includes_parents_true.json"
echo '[{"id":1},{"id":2},{"id":3}]' >"$list_a"
solo_json 1 false 0 '[]' >"$other"
[ "$(run 'a .github')" = 0 ] && ok "unrelated active pilot does not change incident policy" || bad "nonmember false drift"
[ "$(SOLO_REPOS='aa .github' run a)" = 0 ] && ok "membership compares full names" || bad "partial membership"
[ "$(SOLO_REPOS='a .github' run a)" = 1 ] && ok "explicit member must satisfy pilot" || bad "pilot opted in"
sed -i 's/"bypass_actors":\[\]/"bypass_actors":[{"actor_type":"RepositoryRole","actor_id":5,"bypass_mode":"always"}]/' "$other"
[ "$(run a)" = 1 ] && grep -q 'RepositoryRole:5:always' "$W/rep" && ok "global bypass rule covers unrelated pilot" || bad "bypass outside pilot"
solo_json 0 true 1 "$CHECKS3" >"$other"
sed -i 's/"active"/"disabled"/' "$W/fix/repos_stuff-of-awe_a_rulesets_1_includes_parents_true.json"
[ "$(run a)" = 1 ] && ok "even a valid pilot cannot replace a nonmember incident" || bad "incident supplanted"
# discovery + count assertion
reset; mk a false '[]'; mk b false '[]'
echo '[{"name":"a","archived":false},{"name":"b","archived":false},{"name":"old","archived":true}]' >"$W/fix/orgs_stuff-of-awe_repos_type_all_per_page_100.json"
r=$(FIX="$W/fix" GH="$W/gh" REPORT_FILE="$W/rep" EXPECTED_COUNT=2 bash "$S" >/dev/null 2>&1; echo $?)
[ "$r" = 0 ] && ok "discovery skips archived, count matches" || bad "discovery rc=$r"
r=$(FIX="$W/fix" GH="$W/gh" REPORT_FILE="$W/rep" EXPECTED_COUNT=36 bash "$S" >/dev/null 2>&1; echo $?)
[ "$r" = 1 ] && grep -q 'expected 36' "$W/rep" && ok "wrong repository count fails" || bad "count rc=$r"
# the script must never write
grep -nE 'api[^|]*(-X|--method)[[:space:]]+(POST|PUT|PATCH|DELETE)|-f |-F ' "$S" >/dev/null && bad "script contains a write call" || ok "script contains no write call"
echo "passed=$pass failed=$fail"; [ "$fail" -eq 0 ]
