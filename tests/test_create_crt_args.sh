#!/bin/bash
# create crt <entity> [<sign_by_entity>]: the entity must be one sca knows,
# and only ca and subca can sign. any other value (a typo, an entity that
# can't sign, shell code) must stop create crt with an error before it
# reaches eval, a file or a security key (#297).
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
step config set subca ops Ops Admin Ops O.A.
step config set user alice Alice Smith Alice A.S.
step config set ca use_security_key false
step config set subca use_security_key false
step create key ca
step create csr ca
step create crt ca
step create key subca
step create csr subca
step create crt subca
# alice has a csr, so a bad argument would have something to sign
step create key user
step create csr user

config="${HOME}/.sca/config/sca.config"
ca_crt="${HOME}/.sca/keys/test/test-ca-crt.pem"
subca_crt="${HOME}/.sca/keys/test/ops/test-ops-subca-crt.pem"
alice_crt="${HOME}/.sca/keys/test/ops/users/alice/test-ops-alice-crt.pem"

# snapshot_files - every file under ~/.sca except the log, which sca may
# write to on any run
snapshot_files() {
  find "${HOME}/.sca" -type f ! -name '*.log' | sort
}

before_files="$(snapshot_files)"
before_config="$(cat "${config}")"

# rejected MESSAGE ARGS... - sca ARGS must exit 1 with MESSAGE, and change
# nothing under ~/.sca
rejected() {
  local message="$1" output status
  shift
  output="$(run_sca "$@" 2>&1)"
  status=$?
  assert_eq 1 "${status}" "exit status of sca $*"
  assert_eq "${message}" "${output}" "output of sca $*"
  assert_eq "${before_files}" "$(snapshot_files)" "files under ~/.sca after sca $*"
  assert_eq "${before_config}" "$(cat "${config}")" "sca.config after sca $*"
}

# bad_entity VALUE - the message for an entity sca doesn't know, or none
bad_entity() {
  if [ -z "$1" ]; then
    echo "sca create crt: entity is required."
  else
    echo "sca create crt: invalid entity '$1'. supported values are 'ca', 'subca', 'user', 'host' and 'service'."
  fi
  echo "use sca create crt -h for help."
}
# bad_signer VALUE - the message for a sign_by_entity that can't sign
bad_signer() {
  echo "invalid value '$1' for sign_by_entity. supported values are 'ca' and 'subca'."
}

rejected "$(bad_entity bogus)" create crt bogus
rejected "$(bad_entity '')" create crt
rejected "$(bad_entity 'x;touch pwned')" create crt 'x;touch pwned'
# the entity is checked first
rejected "$(bad_entity bogus)" create crt bogus host
rejected "$(bad_signer host)" create crt user host
rejected "$(bad_signer user)" create crt user user
rejected "$(bad_signer bogus)" create crt user bogus
rejected "$(bad_signer 'x;touch pwned')" create crt user 'x;touch pwned'
rejected "$(bad_signer user)" create crt subca user
{ [ -e "${HOME}/pwned" ] || [ -e pwned ]; } && fail "an argument of create crt was run as a command"
[ -f "${alice_crt}" ] && fail "alice's certificate was created by a rejected create crt"

# the valid values still work: the default signer for a user is the subca
step create crt user
assert_file_exists "${alice_crt}"
assert_succeeds openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" "${alice_crt}"
# and the ca can sign one too
step create crt --force user ca
assert_succeeds openssl verify -CAfile "${ca_crt}" "${alice_crt}"
assert_eq "${before_config}" "$(cat "${config}")" "sca.config after create crt user"

assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
