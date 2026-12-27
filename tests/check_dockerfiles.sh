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
      uid_arg = gid_arg = last_user_val = ""
      group_ok = user_ok = chmod_ok = chown_ok = bad_cmd = 0
      last_run_line = last_user_line = entrypoint_line = 0
    }
    # Only these exact commands may set users, owners or permissions. Any other mention fails.
    function check_run_cmd(cmd,    c) {
      c = cmd
      gsub(/[[:space:]]+/, " ", c)
      sub(/^ /, "", c)
      sub(/ $/, "", c)
      if (c == group_cmd) group_ok = 1
      else if (c == user_cmd) user_ok = 1
      else if (c == "chmod -R a+rX /opt/linkja") chmod_ok = 1
      else if (c == "chown linkja:linkja /data") chown_ok = 1
      else if (c ~ /^\["chmod", "0755", "\/opt\/linkja\/[a-z-]+\.sh"\]$/) return
      else if (c ~ /(^|[^[:alnum:]_])(chown|chgrp|chmod|setfacl|usermod|groupmod|useradd|adduser|groupadd|addgroup)([^[:alnum:]_]|$)/) bad_cmd = 1
      else if (c ~ /\/etc\/(passwd|group)/ || c ~ /<</) bad_cmd = 1
    }
    function process_inst(line_no, text,    raw, kw, rest, n, i, cmds) {
      raw = text
      sub(/^[[:space:]]+/, "", raw)
      if (raw == "") return
      kw = raw
      sub(/[[:space:]].*$/, "", kw)
      kw = toupper(kw)
      rest = raw
      sub(/^[^[:space:]]+[[:space:]]*/, "", rest)
      sub(/[[:space:]]+$/, "", rest)

      if (kw == "FROM") {
        reset_stage()
      } else if (kw == "ARG" && rest ~ /^LINKJA_UID=/) {
        uid_arg = substr(rest, 12)
      } else if (kw == "ARG" && rest ~ /^LINKJA_GID=/) {
        gid_arg = substr(rest, 12)
      } else if (kw == "ARG" || kw == "ENV") {
        if (rest ~ /LINKJA_[UG]ID/) bad_cmd = 1
      } else if (kw == "RUN") {
        last_run_line = line_no
        n = split(rest, cmds, /[;&|]+/)
        for (i = 1; i <= n; i++) check_run_cmd(cmds[i])
      } else if (kw == "COPY" || kw == "ADD") {
        if (rest ~ /--(chown|chmod)=/) bad_cmd = 1
      } else if (kw == "USER") {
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
      group_cmd = "groupadd -g \"${LINKJA_GID}\" linkja"
      user_cmd = "useradd -l -M -u \"${LINKJA_UID}\" -g linkja -d /opt/linkja -s /usr/sbin/nologin linkja"
      if (os_type == "alpine") {
        group_cmd = "addgroup -g \"${LINKJA_GID}\" linkja"
        user_cmd = "adduser -D -H -u \"${LINKJA_UID}\" -G linkja -h /opt/linkja -s /sbin/nologin linkja"
      }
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
      if (uid_arg != "10001") ok = 0
      if (gid_arg != "10001") ok = 0
      if (!group_ok) ok = 0
      if (!user_ok) ok = 0
      if (!chmod_ok) ok = 0
      if (!chown_ok) ok = 0
      if (bad_cmd) ok = 0
      if (last_user_val != "linkja") ok = 0
      if (last_user_line <= last_run_line) ok = 0
      if (last_user_line >= entrypoint_line) ok = 0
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
ARG LINKJA_UID=10001
ARG LINKJA_GID=10001
RUN apt-get --purge remove -y git
RUN groupadd -g "${LINKJA_GID}" linkja \
 && useradd -l -M -u "${LINKJA_UID}" -g linkja -d /opt/linkja -s /usr/sbin/nologin linkja \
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
ARG LINKJA_UID=10001
ARG LINKJA_GID=10001
# groupadd -g "${LINKJA_GID}" linkja
# useradd -l -M -u "${LINKJA_UID}" -g linkja -d /opt/linkja -s /usr/sbin/nologin linkja
# chmod -R a+rX /opt/linkja
# chown linkja:linkja /data
USER linkja
ENTRYPOINT [ "./app.sh" ]
EOF
run_neg_df "comment-only user creation and chown" "$TMP_DIR/neg8.Dockerfile"

sed 's/^USER linkja$/# USER linkja/' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg9.Dockerfile"
run_neg_df "commented USER linkja" "$TMP_DIR/neg9.Dockerfile"

sed 's|chown linkja:linkja /data|chown linkja:linkja /data /opt/linkja|' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg10.Dockerfile"
run_neg_df "Run A: chown adds /opt/linkja" "$TMP_DIR/neg10.Dockerfile"

sed 's|^USER linkja$|RUN chown -R linkja:linkja /opt/linkja\nUSER linkja|' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg11.Dockerfile"
run_neg_df "separate chown on /opt/linkja" "$TMP_DIR/neg11.Dockerfile"

sed -e 's|LINKJA_UID=10001|LINKJA_UID=0|' -e 's|useradd -l|useradd -o -l|' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg12.Dockerfile"
run_neg_df "Run B: UID 0 with useradd -o" "$TMP_DIR/neg12.Dockerfile"

sed 's|LINKJA_UID=10001|LINKJA_UID=1000|' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg13.Dockerfile"
run_neg_df "Run C: UID 1000 instead of 10001" "$TMP_DIR/neg13.Dockerfile"

sed 's|LINKJA_GID=10001|LINKJA_GID=0|' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg14.Dockerfile"
run_neg_df "GID 0 instead of 10001" "$TMP_DIR/neg14.Dockerfile"

sed 's|-u "[^"]*"|-u 0|' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg15.Dockerfile"
run_neg_df "hardcoded useradd -u 0" "$TMP_DIR/neg15.Dockerfile"

sed 's|^ && useradd.*$| \\|' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg16.Dockerfile"
run_neg_df "missing useradd command" "$TMP_DIR/neg16.Dockerfile"

sed 's|^ && chmod -R a+rX /opt/linkja.*$| \\|' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg17.Dockerfile"
run_neg_df "missing chmod on /opt/linkja" "$TMP_DIR/neg17.Dockerfile"

sed 's|^ && chown linkja:linkja /data$| \&\& true|' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg18.Dockerfile"
run_neg_df "missing chown on /data" "$TMP_DIR/neg18.Dockerfile"

sed -e '/^USER linkja$/d' -e 's|^RUN groupadd|USER linkja\nRUN groupadd|' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg19.Dockerfile"
run_neg_df "USER linkja before chown and user creation" "$TMP_DIR/neg19.Dockerfile"

sed -e '/^USER linkja$/d' -e 's|^ENTRYPOINT.*$|&\nUSER linkja|' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg20.Dockerfile"
run_neg_df "USER linkja after ENTRYPOINT" "$TMP_DIR/neg20.Dockerfile"

sed 's|groupadd -g "[^"]*" linkja|true|' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg21.Dockerfile"
run_neg_df "missing groupadd command" "$TMP_DIR/neg21.Dockerfile"

sed '/^ENTRYPOINT/d' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg22.Dockerfile"
run_neg_df "missing ENTRYPOINT" "$TMP_DIR/neg22.Dockerfile"

sed 's|^USER linkja$|&\nRUN true|' "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/neg23.Dockerfile"
run_neg_df "RUN after USER linkja" "$TMP_DIR/neg23.Dockerfile"

# Each line below is added alone to the valid fixture, before USER linkja. Each must be rejected.
while IFS= read -r extra; do
  while IFS= read -r line; do
    if [ "$line" = "USER linkja" ]; then printf '%s\n' "$extra"; fi
    printf '%s\n' "$line"
  done < "$TMP_DIR/valid.Dockerfile" > "$TMP_DIR/extra.Dockerfile"
  run_neg_df "$extra" "$TMP_DIR/extra.Dockerfile"
done <<'EOF'
RUN ["chown", "-R", "linkja", "/opt/linkja"]
RUN /bin/chown -R linkja /opt/linkja
RUN sh -c "chown -R linkja /opt/linkja"
RUN (chown -R linkja /opt/linkja)
RUN chgrp -R linkja /opt/linkja
RUN chmod -R a+rwX /opt/linkja
RUN ["chmod", "0777", "/opt/linkja/app.sh"]
RUN setfacl -R -m u:linkja:rwX /opt/linkja
RUN usermod -o -u 0 linkja
RUN groupmod -o -g 0 linkja
RUN useradd -u0 other
RUN adduser -u 0 other
RUN groupadd -g0 other
RUN addgroup -g 0 other
RUN sed -i s/10001/0/ /etc/passwd
RUN sed -i s/10001/0/ /etc/group
RUN <<END
COPY --chown=linkja app.sh .
ADD --chmod=0777 app.sh .
ENV LINKJA_UID=0
ARG OTHER=1 LINKJA_GID=0
EOF

printf 'Dockerfile checks: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
