#!/bin/bash
# config get <entity> <other-id> reads that id's names from its certificate,
# or without one its csr, on disk (#400): it never waits for or talks to a
# security key, even when the entity is set to use one, and prints nothing to
# stderr when the id has neither file.
#
# software keys only; the security key tools are stubbed to fail, as in
# test_config_set_names.sh, so the run can never touch a real key.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

key_tools_log="${HOME}/key-tools.log"
: > "${key_tools_log}"
# shellcheck disable=SC2317 # the stubs are called by sca
{
  ykman() { echo "ykman $*" >> "${key_tools_log}"; return 1; }
  yubico-piv-tool() { echo "yubico-piv-tool $*" >> "${key_tools_log}"; return 1; }
  pkcs11-tool() { echo "pkcs11-tool $*" >> "${key_tools_log}"; return 1; }
  p11tool() { echo "p11tool $*" >> "${key_tools_log}"; return 1; }
  gpg() { echo "gpg $*" >> "${key_tools_log}"; return 1; }
}
export key_tools_log
export -f ykman yubico-piv-tool pkcs11-tool p11tool gpg

run_sca() {
  timeout -k 5 60 bash "${SCA}" "$@" < /dev/null
}

# step ARGS... - run sca ARGS; stop the file if it fails
step() {
  local output
  output="$(run_sca "$@" 2>&1)" && return 0
  fail "sca $* exited $?"
  [ -n "${output}" ] && echo "${output}" >&2
  test_done
}

step config create all
step config set ca use_security_key false
step config set subca use_security_key false
step config set user use_security_key false
# a second ca with a csr only
step config set ca other "Other Org"
step create key ca
step create csr ca
# the ca in use, with a certificate
step config set ca test "Test Inc"
step create key ca
step create csr ca
step create crt ca
# sub-cas: two signed, and one requested only
step request subca signed "Signed Admin" Admin Signed S.A.
step approve subca signed
step request subca pending "Pending Admin" Admin Pending P.A.
step config set subca ops "Ops Admin" Admin Ops O.A.
step request subca ops
step approve subca ops
# the crt wins over a csr with other names
signed="${HOME}/.sca/keys/test/signed"
openssl req -new -key "${signed}/private/test-signed-subca-key.pem" \
  -subj "/name=Newer Name/SN=Name/GN=Newer/initials=N.N." \
  -out "${signed}/test-signed-subca-csr.pem" 2> /dev/null \
  || fail "replacing subca signed's csr"
step config set subca ops
# from here on both use a security key, as is usual
step config set ca use_security_key true
step config set subca use_security_key true

config="${HOME}/.sca/config/sca.config"
before_config="$(cat "${config}")"

# looked_up EXPECTED ARGS... - sca ARGS prints EXPECTED at once, with nothing
# on stderr and without calling a security key tool
looked_up() {
  local expected="$1" out err status
  shift
  : > "${key_tools_log}"
  out="$(timeout -k 1 5 bash "${SCA}" "$@" < /dev/null 2> "${HOME}/stderr")"
  status=$?
  err="$(cat "${HOME}/stderr")"
  assert_eq 0 "${status}" "exit status of sca $* (124: it waited)"
  assert_eq "${expected}" "${out}" "output of sca $*"
  assert_eq "" "${err}" "stderr of sca $*"
  assert_eq "" "$(cat "${key_tools_log}")" "security key tools called by sca $*"
}

looked_up '"signed" "Signed Admin" "Admin" "Signed" "S.A."' config get subca signed
looked_up '"pending" "Pending Admin" "Admin" "Pending" "P.A."' config get subca pending
looked_up '"other" "Other Org"' config get ca other
looked_up '' config get subca nosuch
looked_up '' config get ca nosuch

# the current entities are unchanged, and nothing was saved
looked_up '"ops" "Ops Admin" "Admin" "Ops" "O.A."' config get subca
looked_up '"test" "Test Inc"' config get ca
assert_eq "${before_config}" "$(cat "${config}")" "sca.config after the lookups"

test_done
