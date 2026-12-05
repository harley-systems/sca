#!/bin/bash
# the log: with -v/-d, the first log line creates ~/.sca (0700) and
# ~/.sca/log (0600), so a fresh HOME prints no 'No such file or directory'
# per line. if they can't be created, logging is skipped quietly and the
# command - including any '2>> ${log_file}' redirect it runs - carries on.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

fresh_home="${HOME}"

# without -v/-d nothing is logged, so nothing is created under ~/.sca
sca security_key fido2_init --help >/dev/null 2>&1
[ ! -e "${HOME}/.sca" ] || fail "a run without -v/-d created ${HOME}/.sca"

# fresh HOME: the folder and the log are created, quietly
errors="$(sca -d security_key fido2_init --help 2>&1 >/dev/null)" \
  || fail "sca -d security_key fido2_init --help failed on a fresh HOME"
[[ "${errors}" != *"No such file or directory"* ]] \
  || fail "sca -d on a fresh HOME prints log errors: ${errors}"
assert_eq 700 "$(stat -c %a "${HOME}/.sca")" "mode of ~/.sca"
assert_eq 600 "$(stat -c %a "${HOME}/.sca/log")" "mode of ~/.sca/log"
grep -q 'sca: start' "${HOME}/.sca/log" \
  || fail "${HOME}/.sca/log does not hold the log lines"

# an existing ~/.sca keeps its mode
HOME="$(mktemp -d "${TMPDIR:-/tmp}/sca-test.XXXXXX")"
test_cleanup+=("${HOME}")
mkdir -m 755 "${HOME}/.sca"
sca -d security_key fido2_init --help >/dev/null 2>&1
assert_eq 755 "$(stat -c %a "${HOME}/.sca")" "mode of an existing ~/.sca"
assert_eq 600 "$(stat -c %a "${HOME}/.sca/log")" "mode of ~/.sca/log in an existing ~/.sca"

# unwritable HOME: a path under a regular file can't be created, even by root
# (chmod 555 would not stop root)
touch "${fresh_home}/file"
HOME="${fresh_home}/file/home"
output="$(sca -d security_key fido2_init --help 2>"${fresh_home}/stderr")" \
  || fail "sca -d security_key fido2_init --help fails when the log can't be created"
[[ "${output}" == *fido2_init* ]] \
  || fail "sca -d security_key fido2_init --help prints no help when the log can't be created"
errors="$(cat "${fresh_home}/stderr")"
[[ "${errors}" != *".sca/log"* && "${errors}" != *"Not a directory"* ]] \
  || fail "sca -d prints log errors when the log can't be created: ${errors}"

# unwritable HOME, with a command that runs openssl under a '2>> ${log_file}'
# redirect: the redirect must not stop openssl, so the key is still written.
# the config and the keys live outside HOME.
config_home="${fresh_home}/config_home"
mkdir "${config_home}"
export sca_conf_folder="${config_home}/config/"
HOME="${config_home}" sca config create all >/dev/null 2>&1 \
  || fail "sca config create all failed"
sed -i "s#~/\.sca/#${config_home}/#" "${sca_conf_folder}sca.config"
errors="$(sca -d create key user 2>&1 >/dev/null)" \
  || fail "sca -d create key user fails when the log can't be created: ${errors}"
[[ "${errors}" != *".sca/log"* && "${errors}" != *"Not a directory"* ]] \
  || fail "sca -d create key user prints log errors when the log can't be created: ${errors}"
[ -n "$(find "${config_home}/keys" -name '*-key.pem' 2>/dev/null)" ] \
  || fail "sca -d create key user wrote no key when the log can't be created"

test_done
