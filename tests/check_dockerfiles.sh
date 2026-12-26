#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
cd "$REPO_ROOT"

TMP_DIR=$(mktemp -d)
cleanup() {
  rm -rf "$TMP_DIR"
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

check_dockerfile() {
  df="$1"
  os_type="$2"
  awk -v os_type="$os_type" '
    function reset_stage() {
      user_create_line = 0
      chmod_opt_line = 0
      chown_data_line = 0
      cleanup_line = 0
      last_user_line = 0
      last_user_val = ""
      entrypoint_line = 0
    }
    function process_inst(line_no, text,    raw, kw, rest) {
      raw = text
      sub(/^[[:space:]]+/, "", raw)
      if (raw == "") return
      kw = raw
      sub(/[[:space:]].*$/, "", kw)
      kw = toupper(kw)
      rest = raw
      sub(/^[^[:space:]]+[[:space:]]*/, "", rest)

      if (kw == "FROM") {
        reset_stage()
      } else if (kw == "RUN") {
        if (os_type == "debian" && rest ~ /groupadd/ && rest ~ /useradd/ && rest ~ /linkja/) {
          user_create_line = line_no
        }
        if (os_type == "alpine" && rest ~ /addgroup/ && rest ~ /adduser/ && rest ~ /linkja/) {
          user_create_line = line_no
        }
        if (rest ~ /chmod[[:space:]]+-R[[:space:]]+a\+rX[[:space:]]+\/opt\/linkja/) {
          chmod_opt_line = line_no
        }
        if (rest ~ /chown[[:space:]]+linkja:linkja[[:space:]]+\/data/) {
          chown_data_line = line_no
        }
        if (rest ~ /apt-get[[:space:]]+--purge[[:space:]]+remove/ || rest ~ /apk[[:space:]]+del/) {
          cleanup_line = line_no
        }
      } else if (kw == "USER") {
        sub(/[[:space:]]+$/, "", rest)
        last_user_line = line_no
        last_user_val = rest
      } else if (kw == "ENTRYPOINT") {
        entrypoint_line = line_no
      }
    }
    BEGIN {
      in_cont = 0
      buf = ""
      buf_line = 0
      reset_stage()
    }
    {
      line = $0
      sub(/\r$/, "", line)
      if (line ~ /^[[:space:]]*#/) next
      if (line ~ /^[[:space:]]*$/) next

      if (!in_cont) {
        buf_line = NR
        buf = line
      } else {
        buf = buf " " line
      }

      if (buf ~ /\\[[:space:]]*$/) {
        sub(/\\[[:space:]]*$/, "", buf)
        in_cont = 1
      } else {
        in_cont = 0
        process_inst(buf_line, buf)
        buf = ""
      }
    }
    END {
      if (in_cont && buf != "") {
        process_inst(buf_line, buf)
      }
      ok = 1
      if (user_create_line == 0) ok = 0
      if (chmod_opt_line == 0) ok = 0
      if (chown_data_line == 0) ok = 0
      if (entrypoint_line == 0) ok = 0
      if (last_user_line == 0 || last_user_val != "linkja") ok = 0
      if (last_user_line <= user_create_line || last_user_line <= chown_data_line || last_user_line <= cleanup_line) ok = 0
      if (entrypoint_line > 0 && last_user_line >= entrypoint_line) ok = 0
      exit (ok ? 0 : 1)
    }
  ' "$df"
}

check_repo_df() {
  name="$1"
  os_type="$2"
  if check_dockerfile "$name/Dockerfile" "$os_type"; then
    pass "Dockerfile security: $name"
  else
    fail "Dockerfile security: $name"
  fi
}

check_repo_df linkja-crypto debian
check_repo_df linkja-hashing debian
check_repo_df linkja-matching alpine
check_repo_df linkja-salt-engine debian

cat <<'EOF' > "$TMP_DIR/valid.Dockerfile"
FROM adoptopenjdk/openjdk11
RUN groupadd -g 10001 linkja \
 && useradd -l -M -u 10001 -g linkja -d /opt/linkja -s /usr/sbin/nologin linkja \
 && chmod -R a+rX /opt/linkja \
 && chown linkja:linkja /data
USER linkja
ENTRYPOINT [ "./app.sh" ]
EOF

if check_dockerfile "$TMP_DIR/valid.Dockerfile" debian; then
  pass "Dockerfile parser accepts valid fixture"
else
  fail "Dockerfile parser rejected valid fixture"
fi

run_neg_df() {
  desc="$1"
  file="$2"
  if check_dockerfile "$file" debian; then
    fail "Dockerfile parser must reject: $desc"
  else
    pass "Dockerfile parser rejects: $desc"
  fi
}

sed 's/^ENTRYPOINT/USER root\nENTRYPOINT/' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg1.Dockerfile"
run_neg_df "USER root before ENTRYPOINT" "$TMP_DIR/neg1.Dockerfile"

{ cat "$TMP_DIR/valid.Dockerfile"; printf 'USER root\n'; } > "$TMP_DIR/neg2.Dockerfile"
run_neg_df "USER root after ENTRYPOINT" "$TMP_DIR/neg2.Dockerfile"

{ cat "$TMP_DIR/valid.Dockerfile"; printf 'USER 0\n'; } > "$TMP_DIR/neg3.Dockerfile"
run_neg_df "USER 0 after ENTRYPOINT" "$TMP_DIR/neg3.Dockerfile"

{ cat "$TMP_DIR/valid.Dockerfile"; printf 'user root\n'; } > "$TMP_DIR/neg4.Dockerfile"
run_neg_df "lowercase user root" "$TMP_DIR/neg4.Dockerfile"

{ cat "$TMP_DIR/valid.Dockerfile"; printf '  \tUSER root\n'; } > "$TMP_DIR/neg5.Dockerfile"
run_neg_df "indented USER root" "$TMP_DIR/neg5.Dockerfile"

{ cat "$TMP_DIR/valid.Dockerfile"; printf '# note \\\nUSER root\n'; } > "$TMP_DIR/neg6.Dockerfile"
run_neg_df "comment backslash before USER root" "$TMP_DIR/neg6.Dockerfile"

{ cat "$TMP_DIR/valid.Dockerfile"; printf 'FROM adoptopenjdk/openjdk11\nENTRYPOINT ["./app.sh"]\n'; } > "$TMP_DIR/neg7.Dockerfile"
run_neg_df "second FROM stage with no USER" "$TMP_DIR/neg7.Dockerfile"

cat <<'EOF' > "$TMP_DIR/neg8.Dockerfile"
FROM adoptopenjdk/openjdk11
# groupadd useradd linkja
# chmod -R a+rX /opt/linkja
# chown linkja:linkja /data
USER linkja
ENTRYPOINT [ "./app.sh" ]
EOF
run_neg_df "comment-only user creation and chown" "$TMP_DIR/neg8.Dockerfile"

sed 's/^USER linkja$/# USER linkja/' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg9.Dockerfile"
run_neg_df "commented USER linkja" "$TMP_DIR/neg9.Dockerfile"

printf 'Dockerfile checks: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
