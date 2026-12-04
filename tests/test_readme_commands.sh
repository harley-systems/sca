#!/bin/bash
# scripts/check-readme-commands.sh must pass on the repository, and on a
# fixture tree must name every command README.md's Commands table or
# src/help/syntax.txt is missing, or lists without a src/<command>/ directory.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

repo="$(dirname "${tests_dir}")"
check="${repo}/scripts/check-readme-commands.sh"
tree="${HOME}/tree"

assert_succeeds bash "${check}" "${repo}"

# add_command NAME - a src/NAME/ directory with help files
add_command() {
  mkdir -p "${tree}/src/$1/help"
  echo "$1" > "${tree}/src/$1/help/command_title.txt"
}

# fixture: commands a and b, listed everywhere; src/common/help has no
# command_title.txt, and a table outside '## Commands' names `other`
mkdir -p "${tree}/src/help" "${tree}/src/common/help"
touch "${tree}/src/common/help/template.txt"
add_command a
add_command b
cat > "${tree}/src/help/syntax.txt" <<'EOF'
sca [<sca_options>] <verb>

allowed values for the verb are:

  - a                     - do a
  - b                     - do b
EOF
cat > "${tree}/README.md" <<'EOF'
# sca

| Route | sca |
|-------|-----|
| `other` | not a command |

## Commands

| Command | Description |
|---------|-------------|
| `a` | Do a |
| `b` | Do b |

## Documentation

| `after` | not a command either |
EOF

# run_check - output (stderr) of the check on the fixture tree; sets rc
run_check() {
  output="$(bash "${check}" "${tree}" 2>&1)" && rc=0 || rc=$?
}

run_check
assert_eq 0 "${rc}" "matching fixture: exit status"
assert_eq "" "${output}" "matching fixture: output"

# a new command directory fails until both lists name it
add_command c
run_check
assert_eq 1 "${rc}" "new command: exit status"
grep -qx "README.md is missing: c" <<<"${output}" \
  || fail "new command: README.md not reported missing c: ${output}"
grep -qx "src/help/syntax.txt is missing: c" <<<"${output}" \
  || fail "new command: syntax.txt not reported missing c: ${output}"

sed -i 's/^| `b` | Do b |$/&\n| `c` | Do c |/' "${tree}/README.md"
echo "  - c                     - do c" >> "${tree}/src/help/syntax.txt"
run_check
assert_eq 0 "${rc}" "new command listed: exit status"

# a removed command fails until both lists stop naming it
rm -r "${tree}/src/c"
run_check
assert_eq 1 "${rc}" "removed command: exit status"
grep -qx "README.md lists a command sca doesn't have: c" <<<"${output}" \
  || fail "removed command: README.md extra c not reported: ${output}"
grep -qx "src/help/syntax.txt lists a command sca doesn't have: c" <<<"${output}" \
  || fail "removed command: syntax.txt extra c not reported: ${output}"
grep -q "other\|after\|common" <<<"${output}" \
  && fail "names outside the Commands table or src/common reported: ${output}"

test_done
