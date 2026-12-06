#!/bin/bash
# sca --help (and sca -h) opens with the sca logo: one empty line and the
# hedgehog from docs/logo/, then the help exactly as before (#478). verb
# and subcommand help, and everything that is not help, stay without it.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

banner="$(cat <<'EOF'
      .##.  .##.
  .##.###########.##.
 .####################.
 ##########'    `"#####
 ########'           `##.
 #######'     O       `-@      sca
 '######.           `-' /      Simple Certificate Authority
   UU UU  `-.______.-'
EOF
)"
banner_sha256=95a628a77fa94fb9cff42d8ab096161368fac1e4a2aaf84bbbc8c2a078caa0e9

output="$(sca --help 2>"${HOME}/err")" || fail "sca --help exited non-zero"
[ -s "${HOME}/err" ] && fail "sca --help wrote to stderr: $(cat "${HOME}/err")"

assert_eq "" "$(sed -n 1p <<< "${output}")" "line 1"
assert_eq "${banner}" "$(sed -n 2,9p <<< "${output}")" "lines 2 to 9"
assert_eq "${banner_sha256}" "$(sed -n 2,9p <<< "${output}" | sha256sum | cut -d ' ' -f 1)" \
  "sha256 of lines 2 to 9"
assert_eq "" "$(sed -n 10p <<< "${output}")" "line 10"
[[ "$(sed -n 11p <<< "${output}")" == "simple certificate authority "* ]] ||
  fail "line 11 is not the help title: $(sed -n 11p <<< "${output}")"

# from line 10 on, the output is what sca_help prints: the built help, with
# the version stamped in, between two empty lines
version="$(grep -m 1 '^sca_version=' "${SCA}" | cut -d '"' -f 2)"
help="$(echo; sed "s/@@@SCA VERSION@@@/${version}/g" "${tests_dir}/../build/help/help.txt"; echo)"
assert_eq "${help}" "$(tail -n +10 <<< "${output}")" "the help below the banner"

assert_eq 1 "$(grep -c 'UU UU' <<< "${output}")" "hedgehogs in sca --help"
LC_ALL=C grep -n '[^ -~]' <<< "${output}" && fail "sca --help prints a character that is not printable ASCII"
grep -n ' $' <<< "${output}" && fail "sca --help prints a line ending in a blank"
grep -nE '^.{81}' <<< "${output}" && fail "sca --help prints a line over 80 columns"

assert_eq "${output}" "$(sca -h 2>&1)" "sca -h"
assert_eq "${output}" "$(sca -v --help 2>&1)" "sca -v --help"

# no hedgehog anywhere else
for args in "create --help" "create key --help" "version -h" "config --help" \
  "security_key info --help"; do
  # shellcheck disable=SC2086 # split the arguments
  assert_eq 0 "$(sca ${args} 2>&1 | grep -c 'UU UU')" "hedgehogs in sca ${args}"
done
for args in "version" "completion bash"; do
  # shellcheck disable=SC2086 # split the arguments
  other="$(sca ${args} 2>&1)" || fail "sca ${args} exited non-zero"
  assert_eq 0 "$(grep -c 'UU UU' <<< "${other}")" "hedgehogs in sca ${args}"
done

test_done
