#!/usr/bin/env bash
# Builds monolith_query (the only part of this Unreal Engine plugin that builds outside the editor):
# sanitized fuzz harnesses + standalone reproducers, and the plain tool for mayhem/test.sh.
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS
: "${SRC:=/mayhem}"
cd "$SRC"

T="$SRC/Tools/MonolithQuery"
INC="-I$T/ThirdParty -I$SRC/Tools/MonolithProxy/ThirdParty"
OUT="$SRC/mayhem/out"      # gitignored
mkdir -p "$OUT"

# sqlite3 amalgamation is C: build it once per flavour (sanitized for fuzzing, plain for the test build).
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -fsanitize=fuzzer-no-link -O1 -w -DSQLITE_ENABLE_FTS5 -c "$T/ThirdParty/sqlite3.c" -o "$OUT/sqlite3-san.o"
$CC -O1 -w -DSQLITE_ENABLE_FTS5 -c "$T/ThirdParty/sqlite3.c" -o "$OUT/sqlite3-plain.o"
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$OUT/standalone_main.o"
$CXX $SANITIZER_FLAGS $DEBUG_FLAGS -c "$SRC/mayhem/lsan_off.cc" -o "$OUT/lsan_off.o"

FNL="-fsanitize=fuzzer-no-link"   # SanCov on the library code too, even if SANITIZER_FLAGS is empty
CXXF="-std=c++17 -w -O1 $INC -DSQLITE_ENABLE_FTS5"
# Compile the tool + harness once per mode (the mode is a -D), then link fuzzer and standalone.
for mode in HEADER CURSOR QUERY DB_SOURCE DB_PROJECT DB_RI; do
  case "$mode" in
    DB_*) name=mq_$(echo "${mode#DB_}" | tr 'A-Z' 'a-z')_db ;;
    *)    name=mq_$(echo "$mode" | tr 'A-Z' 'a-z') ;;
  esac
  extra=""
  # base64_decode (monolith_query.cpp:2488) shifts a never-masked signed int left: every cursor longer than
  # 5 characters trips UBSan shift-base, so mq_cursor would crash on nearly every input. Relax only that
  # check, only for this target (see mayhem/mq_cursor/known-findings).
  [ "$mode" = CURSOR ] && extra="-fno-sanitize=shift-base"
  $CXX $SANITIZER_FLAGS $extra $DEBUG_FLAGS $FNL $CXXF -DMQ_MODE_$mode -c "$SRC/mayhem/mq_harness.cpp" -o "$OUT/$name.o"
  $CXX $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE "$OUT/$name.o" "$OUT/sqlite3-san.o" "$OUT/lsan_off.o" \
       -ldl -lpthread -o "$SRC/$name"
  $CXX $SANITIZER_FLAGS $DEBUG_FLAGS "$OUT/$name.o" "$OUT/standalone_main.o" "$OUT/sqlite3-san.o" "$OUT/lsan_off.o" \
       -ldl -lpthread -o "$SRC/$name-standalone"
done

# The functional-test build: the tool exactly as upstream builds it, normal flags.
$CXX -std=c++17 -w -O1 $INC -DSQLITE_ENABLE_FTS5 $COVERAGE_FLAGS "$T/monolith_query.cpp" "$OUT/sqlite3-plain.o" \
     -ldl -lpthread -o "$OUT/monolith_query"
