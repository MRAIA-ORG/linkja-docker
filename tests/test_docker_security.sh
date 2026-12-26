#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
cd "$REPO_ROOT"

TMP_ROOT=$(mktemp -d)
cleanup() {
  chmod -R u+w "$TMP_ROOT" 2>/dev/null || true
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

check_cmd() {
  desc="$1"
  shift
  if "$@"; then
    pass "$desc"
  else
    fail "$desc"
  fi
}

check_set_eu() {
  awk '
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*set[[:space:]]+-eu[[:space:]]*$/ { found = 1 }
    END { exit (found ? 0 : 1) }
  ' "$1"
}

SCRIPTS="linkja-crypto/linkja-crypto.sh linkja-hashing/linkja-hashing.sh linkja-matching/linkja-matching.sh linkja-salt-engine/linkja-salt-engine.sh"
TEST_SCRIPTS="tests/check_dockerfiles.sh tests/test_docker_security.sh"

# 1. Syntax, shellcheck, and active set -eu checks
for s in $SCRIPTS $TEST_SCRIPTS; do
  check_cmd "sh -n $s" sh -n "$s"
done

if command -v shellcheck >/dev/null 2>&1; then
  # shellcheck disable=SC2086
  check_cmd "shellcheck all scripts" shellcheck $SCRIPTS $TEST_SCRIPTS
else
  fail "shellcheck is required but not installed"
fi

for s in $SCRIPTS; do
  check_cmd "active set -eu in $s" check_set_eu "$s"
done

printf '#!/bin/sh\n# set -eu\necho hi\n' > "$TMP_ROOT/no-set-eu.sh"
if check_set_eu "$TMP_ROOT/no-set-eu.sh"; then
  fail "set -eu checker must reject commented set -eu"
else
  pass "set -eu checker rejects commented set -eu"
fi

# 2. Dockerfile security parser and negative self-tests
check_cmd "Dockerfile security suite" sh tests/check_dockerfiles.sh

# 3. Behavioral tests with stub binaries
STUB_BIN="$TMP_ROOT/bin"
mkdir -p "$STUB_BIN"

cat <<'EOF' > "$STUB_BIN/java"
#!/bin/sh
printf 'PID=%s\n' "$$"
for a in "$@"; do
  printf 'ARG=%s\n' "$a"
done
EOF
chmod +x "$STUB_BIN/java"

DATA_OK="$TMP_ROOT/data_ok"
mkdir -p "$DATA_OK/output" "$DATA_OK/sub"
: > "$DATA_OK/pub.key"
: > "$DATA_OK/priv.key"
: > "$DATA_OK/data.csv"
: > "$DATA_OK/salt.txt"
: > "$DATA_OK/sites.csv"
: > "$DATA_OK/sub/sites.csv"

# 3a. linkja-salt-engine.sh
OUT=$(LINKJA_DATA_DIR="$DATA_OK" PATH="$STUB_BIN:$PATH" sh linkja-salt-engine/linkja-salt-engine.sh --generateProject sites.csv "My Project Name" 2>&1) || OUT=""
if printf '%s\n' "$OUT" | grep -Fx "ARG=My Project Name" >/dev/null 2>&1; then
  pass "salt-engine preserves multi-word projectName"
else
  fail "salt-engine split multi-word projectName"
fi

OUT=$(LINKJA_DATA_DIR="$DATA_OK" PATH="$STUB_BIN:$PATH" sh linkja-salt-engine/linkja-salt-engine.sh --addSites sites.csv salt.txt 2>&1) || OUT=""
if printf '%s\n' "$OUT" | grep -Fx "ARG=$DATA_OK/salt.txt" >/dev/null 2>&1; then
  pass "salt-engine --addSites passes expected saltFile"
else
  fail "salt-engine --addSites failed"
fi

OUT=$(PATH="$STUB_BIN:$PATH" sh linkja-salt-engine/linkja-salt-engine.sh 2>&1) || OUT=""
if printf '%s\n' "$OUT" | grep -Fx "ARG=--version" >/dev/null 2>&1; then
  pass "salt-engine zero args runs --version under set -u"
else
  fail "salt-engine zero args failed"
fi

set +e
LINKJA_DATA_DIR="$DATA_OK" PATH="$STUB_BIN:$PATH" sh linkja-salt-engine/linkja-salt-engine.sh --generateProject sites.csv >/dev/null 2>&1
rc=$?
set -e
if [ "$rc" -eq 2 ]; then
  pass "salt-engine missing arg exits 2"
else
  fail "salt-engine missing arg exited $rc (expected 2)"
fi

# 3b. linkja-hashing.sh
OUT=$(LINKJA_DATA_DIR="$DATA_OK" PATH="$STUB_BIN:$PATH" sh linkja-hashing/linkja-hashing.sh pub.key data.csv salt.txt "01/01/2018 *" output 2>&1) || OUT=""
if printf '%s\n' "$OUT" | grep -Fx "ARG=01/01/2018 *" >/dev/null 2>&1; then
  pass "hashing preserves space and glob in privateDate"
else
  fail "hashing split or expanded privateDate"
fi

set +e
LINKJA_DATA_DIR="$DATA_OK" PATH="$STUB_BIN:$PATH" sh linkja-hashing/linkja-hashing.sh pub.key data.csv >/dev/null 2>&1
rc=$?
set -e
if [ "$rc" -eq 2 ]; then
  pass "hashing wrong arg count exits 2"
else
  fail "hashing wrong arg count exited $rc (expected 2)"
fi

# 3c. linkja-matching.sh
OUT=$(LINKJA_DATA_DIR="$DATA_OK" PATH="$STUB_BIN:$PATH" sh linkja-matching/linkja-matching.sh --decrypt output "my prefix" "*" priv.key 2>&1) || OUT=""
if printf '%s\n' "$OUT" | grep -Fx "ARG=my prefix" >/dev/null 2>&1 && printf '%s\n' "$OUT" | grep -Fx "ARG=*" >/dev/null 2>&1; then
  pass "matching preserves space and glob in prefix/suffix"
else
  fail "matching split or expanded prefix/suffix"
fi

OUT=$(PATH="$STUB_BIN:$PATH" sh linkja-matching/linkja-matching.sh 2>&1) || OUT=""
if printf '%s\n' "$OUT" | grep -F "natively on your machine" >/dev/null 2>&1; then
  pass "matching zero args prints native message"
else
  fail "matching zero args failed"
fi

set +e
LINKJA_DATA_DIR="$DATA_OK" PATH="$STUB_BIN:$PATH" sh linkja-matching/linkja-matching.sh --decrypt output >/dev/null 2>&1
rc=$?
set -e
if [ "$rc" -eq 2 ]; then
  pass "matching --decrypt wrong arg count exits 2"
else
  fail "matching --decrypt wrong arg count exited $rc (expected 2)"
fi

# 3d. exec PID preservation checks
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

check_exec_pid "linkja-hashing.sh" linkja-hashing/linkja-hashing.sh pub.key data.csv salt.txt 01/01/2018 output
check_exec_pid "linkja-matching.sh" linkja-matching/linkja-matching.sh --decrypt output hashes .enc priv.key
check_exec_pid "linkja-salt-engine.sh" linkja-salt-engine/linkja-salt-engine.sh --version

# 3e. linkja-crypto.sh tests
CRYPTO_BIN="$TMP_ROOT/crypto_bin"
CRYPTO_SRC="$TMP_ROOT/crypto_src"
CRYPTO_OUT="$TMP_ROOT/crypto_out"
mkdir -p "$CRYPTO_BIN" "$CRYPTO_SRC" "$CRYPTO_OUT"
printf 'cmake_minimum_required(VERSION 3.10)\n' > "$CRYPTO_SRC/CMakeLists.txt"
chmod 0444 "$CRYPTO_SRC/CMakeLists.txt"
chmod 0555 "$CRYPTO_SRC"

cat <<'EOF' > "$CRYPTO_BIN/cmake"
#!/bin/sh
if [ -n "${STUB_TRACE:-}" ]; then printf 'CMAKE_RAN\n' >> "$STUB_TRACE"; fi
if [ "${STUB_CMAKE_FAIL:-0}" = "1" ]; then exit 1; fi
printf 'built\n' > cmake_marker.txt
EOF
cat <<'EOF' > "$CRYPTO_BIN/make"
#!/bin/sh
if [ -n "${STUB_TRACE:-}" ]; then printf 'MAKE_RAN\n' >> "$STUB_TRACE"; fi
if [ "${STUB_MAKE_FAIL:-0}" = "1" ]; then exit 1; fi
if [ "${1:-}" = "clean" ]; then exit 0; fi
mkdir -p target
printf 'SO_BYTES\n' > target/liblinkjacrypto.so
EOF
cat <<'EOF' > "$CRYPTO_BIN/cp"
#!/bin/sh
case "$*" in
  *liblinkjacrypto.so*)
    if [ -n "${STUB_TRACE:-}" ]; then printf 'CP_OUT_RAN\n' >> "$STUB_TRACE"; fi
    ;;
esac
/bin/cp "$@"
EOF
chmod +x "$CRYPTO_BIN/cmake" "$CRYPTO_BIN/make" "$CRYPTO_BIN/cp"

if LINKJA_SRC_DIR="$CRYPTO_SRC" LINKJA_DATA_DIR="$CRYPTO_OUT" PATH="$CRYPTO_BIN:$PATH" sh linkja-crypto/linkja-crypto.sh >/dev/null 2>&1 \
   && [ -f "$CRYPTO_OUT/liblinkjacrypto.so" ] && [ ! -e "$CRYPTO_SRC/cmake_marker.txt" ]; then
  pass "crypto compiles from read-only source into temp dir"
else
  fail "crypto failed read-only source compile test"
fi
rm -f "$CRYPTO_OUT/liblinkjacrypto.so"

TRACE_FILE="$TMP_ROOT/crypto_trace.txt"
: > "$TRACE_FILE"
set +e
STUB_TRACE="$TRACE_FILE" STUB_CMAKE_FAIL=1 LINKJA_SRC_DIR="$CRYPTO_SRC" LINKJA_DATA_DIR="$CRYPTO_OUT" PATH="$CRYPTO_BIN:$PATH" sh linkja-crypto/linkja-crypto.sh >/dev/null 2>&1
rc=$?
set -e
if [ "$rc" -ne 0 ] && { ! grep -Ex 'MAKE_RAN|CP_OUT_RAN' "$TRACE_FILE" >/dev/null 2>&1; }; then
  pass "crypto stops on cmake failure without running make or output cp"
else
  fail "crypto did not stop before make/cp on cmake failure (rc=$rc)"
fi

: > "$TRACE_FILE"
set +e
STUB_TRACE="$TRACE_FILE" STUB_MAKE_FAIL=1 LINKJA_SRC_DIR="$CRYPTO_SRC" LINKJA_DATA_DIR="$CRYPTO_OUT" PATH="$CRYPTO_BIN:$PATH" sh linkja-crypto/linkja-crypto.sh >/dev/null 2>&1
rc=$?
set -e
if [ "$rc" -ne 0 ] && { ! grep -Fx 'CP_OUT_RAN' "$TRACE_FILE" >/dev/null 2>&1; }; then
  pass "crypto stops on make failure without running output cp"
else
  fail "crypto did not stop before cp on make failure (rc=$rc)"
fi

set +e
LINKJA_SRC_DIR="$CRYPTO_SRC" LINKJA_DATA_DIR="$CRYPTO_OUT" PATH="$CRYPTO_BIN:$PATH" sh linkja-crypto/linkja-crypto.sh extra_arg >/dev/null 2>&1
rc=$?
set -e
if [ "$rc" -eq 2 ]; then
  pass "crypto unexpected arg exits 2"
else
  fail "crypto unexpected arg exited $rc (expected 2)"
fi

# 3f. Permission preflight tests (requires non-root UID)
if [ "$(id -u)" -ne 0 ]; then
  RO_DATA="$TMP_ROOT/ro_data"
  mkdir -p "$RO_DATA/output" "$RO_DATA/ro_sub"
  : > "$RO_DATA/pub.key"
  : > "$RO_DATA/priv.key"
  : > "$RO_DATA/data.csv"
  : > "$RO_DATA/salt.txt"
  : > "$RO_DATA/sites.csv"
  : > "$RO_DATA/ro_sub/sites.csv"
  chmod 0000 "$RO_DATA/priv.key"
  chmod 0555 "$RO_DATA/output" "$RO_DATA/ro_sub"

  set +e
  LINKJA_DATA_DIR="$RO_DATA" PATH="$STUB_BIN:$PATH" sh linkja-matching/linkja-matching.sh --decrypt output hashes .enc pub.key >/dev/null 2>&1
  rc_dir=$?
  cp "$DATA_OK/priv.key" "$DATA_OK/unreadable.key"
  chmod 0000 "$DATA_OK/unreadable.key"
  LINKJA_DATA_DIR="$DATA_OK" PATH="$STUB_BIN:$PATH" sh linkja-matching/linkja-matching.sh --decrypt output hashes .enc unreadable.key >/dev/null 2>&1
  rc_key=$?
  chmod 0644 "$DATA_OK/unreadable.key" 2>/dev/null || true
  rm -f "$DATA_OK/unreadable.key"
  set -e
  if [ "$rc_dir" -ne 0 ] && [ "$rc_key" -ne 0 ]; then
    pass "matching fails fast on unwritable dir and unreadable key"
  else
    fail "matching did not fail fast on bad permissions (rc_dir=$rc_dir, rc_key=$rc_key)"
  fi

  set +e
  LINKJA_DATA_DIR="$RO_DATA" PATH="$STUB_BIN:$PATH" sh linkja-hashing/linkja-hashing.sh pub.key data.csv salt.txt 01/01/2018 output >/dev/null 2>&1
  rc_hash=$?
  LINKJA_DATA_DIR="$RO_DATA" PATH="$STUB_BIN:$PATH" sh linkja-salt-engine/linkja-salt-engine.sh --generateProject ro_sub/sites.csv "My Project" >/dev/null 2>&1
  rc_salt=$?
  set -e
  if [ "$rc_hash" -ne 0 ] && [ "$rc_salt" -ne 0 ]; then
    pass "hashing and salt-engine fail fast on unwritable target dir"
  else
    fail "hashing/salt-engine did not fail fast (rc_hash=$rc_hash, rc_salt=$rc_salt)"
  fi

  RO_LIB_DATA="$TMP_ROOT/ro_lib_data"
  mkdir -p "$RO_LIB_DATA"
  printf 'old\n' > "$RO_LIB_DATA/liblinkjacrypto.so"
  chmod 0444 "$RO_LIB_DATA/liblinkjacrypto.so"
  RO_CRYPTO_DIR="$TMP_ROOT/ro_crypto_dir"
  mkdir -p "$RO_CRYPTO_DIR"
  chmod 0555 "$RO_CRYPTO_DIR"
  : > "$TRACE_FILE"
  set +e
  STUB_TRACE="$TRACE_FILE" LINKJA_SRC_DIR="$CRYPTO_SRC" LINKJA_DATA_DIR="$RO_CRYPTO_DIR" PATH="$CRYPTO_BIN:$PATH" sh linkja-crypto/linkja-crypto.sh >/dev/null 2>&1
  rc_cdir=$?
  STUB_TRACE="$TRACE_FILE" LINKJA_SRC_DIR="$CRYPTO_SRC" LINKJA_DATA_DIR="$RO_LIB_DATA" PATH="$CRYPTO_BIN:$PATH" sh linkja-crypto/linkja-crypto.sh >/dev/null 2>&1
  rc_clib=$?
  set -e
  if [ "$rc_cdir" -ne 0 ] && [ "$rc_clib" -ne 0 ] && { ! grep -Fx 'CMAKE_RAN' "$TRACE_FILE" >/dev/null 2>&1; }; then
    pass "crypto fails fast before cmake on unwritable /data or existing unwritable .so"
  else
    fail "crypto did not fail fast before cmake (rc_cdir=$rc_cdir, rc_clib=$rc_clib)"
  fi
else
  printf 'NOTE: skipping chmod permission tests because current UID is 0\n'
fi

# 4. README checks
USER_FLAG="--user \"\$(id -u):\$(id -g)\""
for r in linkja-crypto/README.md linkja-hashing/README.md linkja-matching/README.md linkja-salt-engine/README.md; do
  check_cmd "$r documents Linux --user" grep -F -- "$USER_FLAG" "$r" >/dev/null
  check_cmd "$r warns about root-owned files" grep -i 'owned by' "$r" >/dev/null
done
check_cmd "linkja-crypto/README.md notes image requirement" grep -i 'this change' linkja-crypto/README.md >/dev/null
check_cmd "README.md documents non-root permissions" grep -F -- "$USER_FLAG" README.md >/dev/null

printf '\nSummary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
