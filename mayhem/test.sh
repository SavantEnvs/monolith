#!/usr/bin/env bash
# Functional oracle: run the plain (non-sanitized) monolith_query that build.sh produced against the
# seeded databases and assert known answers (asserted values, not exit codes).
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${SRC:=/mayhem}"
cd "$SRC"
BIN="$SRC/mayhem/out/monolith_query"
[ -x "$BIN" ] || { echo "missing $BIN (build.sh should have built it)" >&2; exit 2; }

emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": { "tests": $tests, "passed": $passed, "failed": $failed, "pending": $pending, "skipped": $skipped, "other": $other }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cp mayhem/seed/EngineSource.db mayhem/seed/ProjectIndex.db "$W/"
mkdir -p "$W/Source/Mod/Public"; cp mayhem/fixtures/bad_order.h "$W/Source/Mod/Public/Foo.h"
S="--source_db=$W/EngineSource.db"; P="--project_db=$W/ProjectIndex.db"

pass=0; fail=0
check() { # name, expected-substring, command...
  local name="$1" want="$2"; shift 2
  local got; got=$("$@" 2>&1)
  if [[ "$got" == *"$want"* ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $name: wanted [$want] in: $got" >&2; fi
}
check search_source   "[class] AActor (Engine/Source/Runtime/Engine/Classes/GameFramework/Actor.h:3)" "$BIN" source search_source AActor "$S"
check hierarchy       "<- UObject"                   "$BIN" source get_class_hierarchy AActor "$S"
check project_search  '"asset_name": "BP_Hero"'      "$BIN" project search Hero "$P"
check project_class   '"asset_class": "Blueprint"'   "$BIN" project search Hero "$P"
check uprops_name     '"property_name": "Health"'    "$BIN" cppreflect list_uproperties AMyActor "$S"
check uprops_type     '"property_type": "Float"'     "$BIN" cppreflect list_uproperties AMyActor "$S"
check bad_cursor      'INVALID_CURSOR'               "$BIN" cppreflect list_uproperties AMyActor "$S" --cursor=abc
check did_you_mean    'Did you mean: get_uclass'     "$BIN" cppreflect get_uclas "$S"
check lint_gen_h      "L3 (generated_h_not_last)"    "$BIN" source lint_header "$W/Source/Mod/Public/Foo.h" "$S"
check read_file       '3 | #include "Foo.generated.h"' "$BIN" source read_file "$W/Source/Mod/Public/Foo.h" 1 3 "$S"
emit_ctrf monolith-query-known-answers "$pass" "$fail"
