#!/bin/bash
# approve --sign-by: only ca and subca can sign. any other value (an entity
# that can't sign, a typo) must stop approve with an error before it switches
# the configuration or creates a file (#247).
#
# software keys only; the security key tools are stubbed to fail, as in
# test_ca_flow.sh, so the run can never touch a real key.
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
step config set ca test "Test Inc"
step config set subca ops Aharon Haravon Aharon A.H.
step config set user alice Aharon Haravon Aharon A.H.
step config set ca use_security_key false
step config set subca use_security_key false
step create key ca
step create csr ca
step create crt ca
step create key subca
step create csr subca
step approve subca
# bob has a csr, so a bad --sign-by would have something to sign
step request user bob "Bob B" B Bob BB

config="${HOME}/.sca/config/sca.config"
bob_crt="${HOME}/.sca/keys/test/ops/users/bob/test-ops-bob-crt.pem"

# snapshot_files - every file under ~/.sca except the log, which sca may
# write to on any run
snapshot_files() {
  find "${HOME}/.sca" -type f ! -name '*.log' | sort
}

before_files="$(snapshot_files)"
before_config="$(cat "${config}")"

# rejected EXPECTED_VALUE ARGS... - sca ARGS must exit 1 with the --sign-by
# message for EXPECTED_VALUE, and change nothing under ~/.sca
rejected() {
  local value="$1" output status
  shift
  output="$(run_sca "$@" 2>&1)"
  status=$?
  assert_eq 1 "${status}" "exit status of sca $*"
  assert_eq "invalid value '${value}' for --sign-by. supported values are 'ca' and 'subca'." \
    "${output}" "output of sca $*"
  assert_eq "${before_files}" "$(snapshot_files)" "files under ~/.sca after sca $*"
  assert_eq "${before_config}" "$(cat "${config}")" "sca.config after sca $*"
}

rejected user approve user bob --sign-by user
rejected bogus approve user bob --sign-by bogus
rejected usr approve user bob -s usr
rejected 'x"; touch pwned' approve user bob -s 'x"; touch pwned'
rejected host approve user --sign-by host
rejected bogus approve ca --sign-by bogus
[ -e "${HOME}/pwned" ] || [ -e pwned ] && fail "a --sign-by value was run as a command"
[ -f "${bob_crt}" ] && fail "bob's certificate was created by a rejected approve"

# the valid values still work
step approve user bob --sign-by subca
assert_file_exists "${bob_crt}"
assert_succeeds openssl verify -CAfile "${HOME}/.sca/keys/test/test-ca-crt.pem" \
  -untrusted "${HOME}/.sca/keys/test/ops/test-ops-subca-crt.pem" "${bob_crt}"
assert_eq "${before_config}" "$(cat "${config}")" "sca.config after approve user bob"
step request user carol "Carol C" C Carol CC
step approve user carol -s ca
assert_succeeds openssl verify -CAfile "${HOME}/.sca/keys/test/test-ca-crt.pem" \
  "${HOME}/.sca/keys/test/ops/users/carol/test-ops-carol-crt.pem"

assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
