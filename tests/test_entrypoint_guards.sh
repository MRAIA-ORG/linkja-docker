#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
cd "$REPO_ROOT"

TMP_ROOT=$(mktemp -d)
cleanup() {
  chmod -R u+rwX "$TMP_ROOT" 2>/dev/null || true
  rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

PASS_COUNT=0
FAIL_COUNT=0

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'PASS: %s\n' "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf 'FAIL: %s\n' "$1" >&2
}

STUB_BIN="$TMP_ROOT/bin"
CRYPTO_BIN="$TMP_ROOT/crypto_bin"
CRYPTO_SRC="$TMP_ROOT/crypto_src"
CRYPTO_OUT="$TMP_ROOT/crypto_out"
DATA_OK="$TMP_ROOT/data_ok"
mkdir -p "$STUB_BIN" "$CRYPTO_BIN" "$CRYPTO_SRC" "$CRYPTO_OUT" "$DATA_OK/output"

cat <<'EOF' > "$STUB_BIN/java"
#!/bin/sh
printf 'PID=%s\n' "$$"
for a in "$@"; do
  printf 'ARG=%s\n' "$a"
done
EOF
chmod +x "$STUB_BIN/java"

: > "$DATA_OK/pub.key"
: > "$DATA_OK/priv.key"
: > "$DATA_OK/data.csv"
: > "$DATA_OK/salt.txt"
: > "$DATA_OK/sites.csv"

# 1. exec PID preservation for salt-engine --generateProject and --addSites
check_exec_pid() {
  desc="$1"
  shift
  OUT=$(LINKJA_DATA_DIR="$DATA_OK" PATH="$STUB_BIN:$PATH" sh -c 'printf "EXPECTED=%s\n" "$$"; exec sh "$@"' _ "$@" 2>&1) || OUT=""
  exp=$(printf '%s\n' "$OUT" | sed -n 's/^EXPECTED=//p' | head -n 1)
  got=$(printf '%s\n' "$OUT" | sed -n 's/^PID=//p' | head -n 1)
  if [ -n "$exp" ] && [ "$exp" = "$got" ]; then
    pass "exec PID preserved: $desc"
  else
    fail "exec PID mismatch for $desc (expected $exp, got $got)"
  fi
}

check_exec_pid "salt-engine --generateProject" linkja-salt-engine/linkja-salt-engine.sh --generateProject sites.csv "Proj"
check_exec_pid "salt-engine --addSites" linkja-salt-engine/linkja-salt-engine.sh --addSites sites.csv salt.txt

# 2. salt-engine --addSites wrong arg count exits 2
set +e
LINKJA_DATA_DIR="$DATA_OK" PATH="$STUB_BIN:$PATH" sh linkja-salt-engine/linkja-salt-engine.sh --addSites sites.csv >/dev/null 2>&1
rc=$?
set -e
if [ "$rc" -eq 2 ]; then
  pass "salt-engine --addSites missing arg exits 2"
else
  fail "salt-engine --addSites missing arg exited $rc (expected 2)"
fi

# 3. linkja-crypto.sh temp folder cleanup on normal exit and SIGTERM
printf 'cmake_minimum_required(VERSION 3.10)\n' > "$CRYPTO_SRC/CMakeLists.txt"
chmod 0444 "$CRYPTO_SRC/CMakeLists.txt"
chmod 0555 "$CRYPTO_SRC"

cat <<'EOF' > "$CRYPTO_BIN/cmake"
#!/bin/sh
if [ -n "${STUB_TRACE:-}" ]; then
  printf 'CMAKE_RAN\n' >> "$STUB_TRACE"
  for d in "${TMPDIR:-/tmp}"/linkja-crypto.*; do
    if [ -d "$d" ]; then printf 'TMPDIR_USED\n' >> "$STUB_TRACE"; fi
  done
fi
if [ "${STUB_SEND_TERM:-0}" = "1" ]; then
  kill -TERM "$PPID"
  exit 0
fi
printf 'built\n' > cmake_marker.txt
EOF
cat <<'EOF' > "$CRYPTO_BIN/make"
#!/bin/sh
if [ -n "${STUB_TRACE:-}" ]; then printf 'MAKE_RAN\n' >> "$STUB_TRACE"; fi
if [ "${1:-}" = "clean" ]; then exit 0; fi
mkdir -p target
printf 'SO_BYTES\n' > target/liblinkjacrypto.so
EOF
chmod +x "$CRYPTO_BIN/cmake" "$CRYPTO_BIN/make"

CRYPTO_TMP="$TMP_ROOT/crypto_tmp"
mkdir -p "$CRYPTO_TMP"
EXIT_TRACE="$TMP_ROOT/exit_trace.txt"
: > "$EXIT_TRACE"
if TMPDIR="$CRYPTO_TMP" STUB_TRACE="$EXIT_TRACE" LINKJA_SRC_DIR="$CRYPTO_SRC" LINKJA_DATA_DIR="$CRYPTO_OUT" PATH="$CRYPTO_BIN:$PATH" sh linkja-crypto/linkja-crypto.sh >/dev/null 2>&1 \
   && grep -Fx 'TMPDIR_USED' "$EXIT_TRACE" >/dev/null 2>&1 && [ -z "$(ls -A "$CRYPTO_TMP")" ]; then
  pass "crypto removes temporary build folder on exit"
else
  fail "crypto left temporary build folder behind"
fi
rm -f "$CRYPTO_OUT/liblinkjacrypto.so"

TERM_TRACE="$TMP_ROOT/term_trace.txt"
: > "$TERM_TRACE"
set +e
TMPDIR="$CRYPTO_TMP" STUB_TRACE="$TERM_TRACE" STUB_SEND_TERM=1 LINKJA_SRC_DIR="$CRYPTO_SRC" LINKJA_DATA_DIR="$CRYPTO_OUT" PATH="$CRYPTO_BIN:$PATH" sh linkja-crypto/linkja-crypto.sh >/dev/null 2>&1
rc_term=$?
set -e
if [ "$rc_term" -eq 143 ] && grep -Fx 'TMPDIR_USED' "$TERM_TRACE" >/dev/null 2>&1 \
   && [ -z "$(ls -A "$CRYPTO_TMP")" ] && { ! grep -Fx 'MAKE_RAN' "$TERM_TRACE" >/dev/null 2>&1; }; then
  pass "crypto exits 143 and cleans temp folder on SIGTERM"
else
  fail "crypto SIGTERM check failed (rc=$rc_term)"
fi

# 4. Permission preflight tests (requires non-root UID)
if [ "$(id -u)" -ne 0 ]; then
  RO_DATA="$TMP_ROOT/ro_data"
  mkdir -p "$RO_DATA/output" "$RO_DATA/ro_sub" "$RO_DATA/no_read_dir"
  : > "$RO_DATA/pub.key"
  : > "$RO_DATA/priv.key"
  : > "$RO_DATA/data.csv"
  : > "$RO_DATA/salt.txt"
  : > "$RO_DATA/sites.csv"
  : > "$RO_DATA/ro_sub/sites.csv"
  : > "$RO_DATA/unreadable.file"
  chmod 0000 "$RO_DATA/unreadable.file"
  chmod 0555 "$RO_DATA/output" "$RO_DATA/ro_sub"
  chmod 0333 "$RO_DATA/no_read_dir"

  set +e
  LINKJA_DATA_DIR="$RO_DATA" PATH="$STUB_BIN:$PATH" sh linkja-matching/linkja-matching.sh --decrypt output hashes .enc pub.key >/dev/null 2>&1
  rc_mdir=$?
  LINKJA_DATA_DIR="$RO_DATA" PATH="$STUB_BIN:$PATH" sh linkja-matching/linkja-matching.sh --decrypt no_read_dir hashes .enc pub.key >/dev/null 2>&1
  rc_mrd=$?
  LINKJA_DATA_DIR="$DATA_OK" PATH="$STUB_BIN:$PATH" sh -c 'cp "$1/priv.key" "$1/bad.key"; chmod 0000 "$1/bad.key"; sh linkja-matching/linkja-matching.sh --decrypt output hashes .enc bad.key' _ "$DATA_OK" >/dev/null 2>&1
  rc_mkey=$?
  chmod 0644 "$DATA_OK/bad.key" 2>/dev/null || true
  rm -f "$DATA_OK/bad.key"
  set -e
  if [ "$rc_mdir" -ne 0 ] && [ "$rc_mrd" -ne 0 ] && [ "$rc_mkey" -ne 0 ]; then
    pass "matching fails fast on unwritable dir, unreadable dir, and unreadable key"
  else
    fail "matching permission checks failed (rc_mdir=$rc_mdir, rc_mrd=$rc_mrd, rc_mkey=$rc_mkey)"
  fi

  set +e
  LINKJA_DATA_DIR="$RO_DATA" PATH="$STUB_BIN:$PATH" sh linkja-hashing/linkja-hashing.sh pub.key data.csv salt.txt 01/01/2018 output >/dev/null 2>&1
  rc_hout=$?
  LINKJA_DATA_DIR="$RO_DATA" PATH="$STUB_BIN:$PATH" sh linkja-hashing/linkja-hashing.sh unreadable.file data.csv salt.txt 01/01/2018 . >/dev/null 2>&1
  rc_hin=$?
  set -e
  if [ "$rc_hout" -ne 0 ] && [ "$rc_hin" -ne 0 ]; then
    pass "hashing fails fast on unwritable output and unreadable input"
  else
    fail "hashing permission checks failed (rc_hout=$rc_hout, rc_hin=$rc_hin)"
  fi

  set +e
  LINKJA_DATA_DIR="$RO_DATA" PATH="$STUB_BIN:$PATH" sh linkja-salt-engine/linkja-salt-engine.sh --generateProject ro_sub/sites.csv "Proj" >/dev/null 2>&1
  rc_sgdir=$?
  LINKJA_DATA_DIR="$RO_DATA" PATH="$STUB_BIN:$PATH" sh linkja-salt-engine/linkja-salt-engine.sh --generateProject unreadable.file "Proj" >/dev/null 2>&1
  rc_sgin=$?
  LINKJA_DATA_DIR="$RO_DATA" PATH="$STUB_BIN:$PATH" sh linkja-salt-engine/linkja-salt-engine.sh --addSites ro_sub/sites.csv salt.txt >/dev/null 2>&1
  rc_sadir=$?
  LINKJA_DATA_DIR="$RO_DATA" PATH="$STUB_BIN:$PATH" sh linkja-salt-engine/linkja-salt-engine.sh --addSites sites.csv unreadable.file >/dev/null 2>&1
  rc_sain=$?
  set -e
  if [ "$rc_sgdir" -ne 0 ] && [ "$rc_sgin" -ne 0 ] && [ "$rc_sadir" -ne 0 ] && [ "$rc_sain" -ne 0 ]; then
    pass "salt-engine fails fast on unwritable site dir and unreadable inputs in both modes"
  else
    fail "salt-engine permission checks failed (rc_sgdir=$rc_sgdir, rc_sgin=$rc_sgin, rc_sadir=$rc_sadir, rc_sain=$rc_sain)"
  fi

  RO_LIB_DATA="$TMP_ROOT/ro_lib_data"
  RO_CRYPTO_DIR="$TMP_ROOT/ro_crypto_dir"
  mkdir -p "$RO_LIB_DATA" "$RO_CRYPTO_DIR"
  printf 'old\n' > "$RO_LIB_DATA/liblinkjacrypto.so"
  chmod 0444 "$RO_LIB_DATA/liblinkjacrypto.so"
  chmod 0555 "$RO_CRYPTO_DIR"
  PRE_TRACE="$TMP_ROOT/pre_trace.txt"
  : > "$PRE_TRACE"
  set +e
  STUB_TRACE="$PRE_TRACE" LINKJA_SRC_DIR="$CRYPTO_SRC" LINKJA_DATA_DIR="$RO_CRYPTO_DIR" PATH="$CRYPTO_BIN:$PATH" sh linkja-crypto/linkja-crypto.sh >/dev/null 2>&1
  rc_cdir=$?
  STUB_TRACE="$PRE_TRACE" LINKJA_SRC_DIR="$CRYPTO_SRC" LINKJA_DATA_DIR="$RO_LIB_DATA" PATH="$CRYPTO_BIN:$PATH" sh linkja-crypto/linkja-crypto.sh >/dev/null 2>&1
  rc_clib=$?
  set -e
  if [ "$rc_cdir" -ne 0 ] && [ "$rc_clib" -ne 0 ] && { ! grep -Fx 'CMAKE_RAN' "$PRE_TRACE" >/dev/null 2>&1; }; then
    pass "crypto fails fast before cmake on unwritable /data or existing unwritable .so"
  else
    fail "crypto did not fail fast before cmake (rc_cdir=$rc_cdir, rc_clib=$rc_clib)"
  fi
else
  printf 'NOTE: skipping chmod permission tests because current UID is 0\n'
fi

printf 'Entrypoint guard checks: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
