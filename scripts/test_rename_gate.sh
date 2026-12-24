#!/usr/bin/env bash
# Black-box tests for scripts/rename_gate.sh, derived from its contract.
# Pattern literals are assembled from pieces so this file itself never matches the gate.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GATE="$HERE/rename_gate.sh"
M="Mac"
A="apk"
Q='"'
ORG="org.mac""$A"
ALT1="$ORG"
ALT2="${Q}${M}.${A}${Q}"
ALT3="${M}.${A}/"
ALT4="${M}.${A}.app"
ALT5="${M}.${A} Location"
URL="github.com/kksimp/${M}.${A}"
ATTR_LOWER="based on ${M}.${A}"
ATTR_MIXED="Based On ${M}.${A}"

PASSED=0
FAILED=0
TMPS=()
cleanup() { for d in "${TMPS[@]}"; do rm -rf "$d"; done; }
trap cleanup EXIT

newroot() {
  local d
  d="$(mktemp -d)"
  TMPS+=("$d")
  echo "$d"
}
put() { # root relpath content
  mkdir -p "$(dirname "$1/$2")"
  printf '%s\n' "$3" >"$1/$2"
}
OUT=""
RC=0
run() {
  OUT="$(bash "$GATE" "$@" 2>&1)"
  RC=$?
}
report() { # name ok
  if [ "$2" = 1 ]; then
    echo "PASS $1"
    PASSED=$((PASSED + 1))
  else
    echo "FAIL $1 (rc=$RC out=$OUT)"
    FAILED=$((FAILED + 1))
  fi
}
expect_clean() { # name root
  run "$2"
  local ok=0
  [ "$RC" -eq 0 ] && [[ "$OUT" == *"rename gate: clean"* ]] && ok=1
  report "$1" $ok
}
expect_viol() { # name root file...
  local name="$1" root="$2"
  shift 2
  run "$root"
  local ok=0
  [ "$RC" -eq 1 ] && ok=1
  for f in "$@"; do [[ "$OUT" == *"$f"* ]] || ok=0; done
  report "$name" $ok
}

# 1 clean real repo
run
ok=0
[ "$RC" -eq 0 ] && [[ "$OUT" == *"rename gate: clean"* ]] && ok=1
report "real_repo_clean" $ok

# 2 each alternative
i=0
for alt in "$ALT1" "$ALT2" "$ALT3" "$ALT4" "$ALT5"; do
  i=$((i + 1))
  r="$(newroot)"
  put "$r" "v$i.txt" "x $alt y"
  expect_viol "alternative_$i" "$r" "v$i.txt"
done

# 3 whole-file exemptions and same-name-in-subdir
for f in CHANGES-FORK.md docs/x18-spike-15.8.txt docs/x18-spike-verdict.md LICENSE THIRD_PARTY_NOTICES.txt CLA.md TRADEMARKS.md scripts/rename_gate.sh; do
  r="$(newroot)"
  put "$r" "$f" "line $ALT1"
  expect_clean "exempt_$f" "$r"
  r="$(newroot)"
  put "$r" "sub/$f" "line $ALT1"
  expect_viol "not_exempt_subdir_$f" "$r" "sub/$f"
done

# 4 URL only
r="$(newroot)"
put "$r" a.md "see https://$URL for source"
expect_clean "url_only_allowed" "$r"
r="$(newroot)"
put "$r" a.md "see (https://$URL) for source"
expect_clean "url_in_parens_allowed" "$r"

# 5 URL plus violation same line
r="$(newroot)"
put "$r" a.md "https://$URL and $ALT1"
expect_viol "url_plus_violation" "$r" a.md

# 6 attribution mixed case
r="$(newroot)"
put "$r" a.md "This is $ATTR_MIXED."
expect_clean "attribution_mixed_case" "$r"
r="$(newroot)"
put "$r" a.md "This is $ATTR_LOWER."
expect_clean "attribution_lower_case" "$r"

# 7 attribution plus violation
r="$(newroot)"
put "$r" a.md "$ATTR_MIXED and $ALT1"
expect_viol "attribution_plus_violation" "$r" a.md

# 8 hidden file
r="$(newroot)"
put "$r" .hidden "$ALT1"
expect_viol "hidden_file_violation" "$r" .hidden

# 9 .git ignored
r="$(newroot)"
put "$r" .git/config "$ALT1"
expect_clean "dot_git_ignored" "$r"

# 10 nested dir
r="$(newroot)"
put "$r" a/b/c/deep.txt "$ALT1"
expect_viol "nested_violation" "$r" a/b/c/deep.txt

# 11 two args
r="$(newroot)"
run "$r" "$r"
ok=0
[ "$RC" -eq 2 ] && ok=1
report "usage_two_args" $ok

# 12 not a directory
r="$(newroot)"
put "$r" f.txt "hi"
run "$r/f.txt"
ok=0
[ "$RC" -eq 2 ] && ok=1
report "root_is_file" $ok
run "$r/does-not-exist"
ok=0
[ "$RC" -eq 2 ] && ok=1
report "root_missing" $ok

# 13 empty root
r="$(newroot)"
expect_clean "empty_root_clean" "$r"

# 14 multiple files all reported
r="$(newroot)"
put "$r" one.txt "$ALT1"
put "$r" d/two.txt "$ALT3"
put "$r" .three "$ALT5"
expect_viol "multi_violations_all_reported" "$r" one.txt d/two.txt .three

echo "$PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
