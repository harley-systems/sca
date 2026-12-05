#!/bin/bash
# switching to another ca, subca or user never keeps the previous one's name
# fields (#321): those not given are read from the new id's own certificate or
# csr, and with neither the command stops before it creates or saves anything.
# the same id given with fewer fields keeps its other fields.
#
# software keys only; the security key tools are stubbed to fail, as in
# test_approve_sign_by.sh, so the run can never touch a real key.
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
step config set ca test "Test Inc"
step config set subca ops "Ops Admin" Admin Ops O.A.
step config set user alice "Alice Smith" Smith Alice A.S.
step create key ca
step create csr ca
step create crt ca
step request subca
step approve subca

config="${HOME}/.sca/config/sca.config"
keys="${HOME}/.sca/keys"
users="${keys}/test/ops/users"
alice_get='"alice" "Alice Smith" "Smith" "Alice" "A.S."'

# snapshot_files - every file under ~/.sca except the log, which sca may
# write to on any run
snapshot_files() {
  find "${HOME}/.sca" -type f ! -name '*.log' | sort
}

# subject FILE - the subject of a csr or certificate, one field per line
subject() {
  if [[ "$1" == *-csr.pem ]]; then
    openssl req -in "$1" -noout -subject -nameopt multiline
  else
    openssl x509 -in "$1" -noout -subject -nameopt multiline
  fi
}

# assert_names FILE NAME SURNAME GIVEN_NAME INITIALS - the subject of FILE has
# these name fields, and none of alice's
assert_names() {
  local file="$1" got
  got="$(subject "${file}")"
  assert_eq "$2" "$(config_field name <<< "${got}")" "name in ${file}"
  assert_eq "$3" "$(config_field surname <<< "${got}")" "surname in ${file}"
  assert_eq "$4" "$(config_field givenName <<< "${got}")" "givenName in ${file}"
  assert_eq "$5" "$(config_field initials <<< "${got}")" "initials in ${file}"
  [[ "${got}" == *Alice* || "${got}" == *A.S.* ]] && fail "alice's names in ${file}: ${got}"
}

# config_field FIELD - the value of FIELD in a subject read on stdin
config_field() {
  sed -n "s/^ *$1 *= *//p" | head -n 1
}

# alice_unchanged CONTEXT - the config file and config get user are alice's
alice_unchanged() {
  assert_eq "${before_config}" "$(cat "${config}")" "sca.config after $1"
  assert_eq "${alice_get}" "$(run_sca config get user)" "config get user after $1"
}

# refused MESSAGE ARGS... - sca ARGS must exit 1 with MESSAGE, and change
# nothing under ~/.sca
refused() {
  local message="$1" output status before_files
  shift
  before_files="$(snapshot_files)"
  output="$(run_sca "$@" 2>&1)"
  status=$?
  assert_eq 1 "${status}" "exit status of sca $*"
  assert_eq "${message}" "${output}" "output of sca $*"
  assert_eq "${before_files}" "$(snapshot_files)" "files under ~/.sca after sca $*"
  alice_unchanged "sca $*"
}

before_config="$(cat "${config}")"
assert_eq "${alice_get}" "$(run_sca config get user)" "config get user at the start"

# a new user without names: nothing is created
refused "request: no name given for new user 'bob' (missing: name surname given_name initials). use: sca request user bob <name> <surname> <given_name> <initials> (see sca request -h)" \
  request user bob
refused "request: no name given for new user 'bob' (missing: surname given_name initials). use: sca request user bob <name> <surname> <given_name> <initials> (see sca request -h)" \
  request user bob "Bob B"
refused "approve: no name given for new user 'bob' (missing: name surname given_name initials). use: sca approve user bob <name> <surname> <given_name> <initials> (see sca approve -h)" \
  approve user bob
refused "config set: no name given for new user 'bob' (missing: name surname given_name initials). use: sca config set user bob <name> <surname> <given_name> <initials> (see sca config set -h)" \
  config set user bob
[ -e "${users}/bob" ] && fail "a folder was created for bob"

# a new user with names: bob's csr has bob's names only
step request user bob "Bob B" B Bob BB
bob_csr="${users}/bob/test-ops-bob-csr.pem"
bob_crt="${users}/bob/test-ops-bob-crt.pem"
assert_names "${bob_csr}" "Bob B" B Bob BB
alice_unchanged "request user bob with names"

# bob now has a csr: approve, config get, display and request without names
# use bob's own
step approve user bob
assert_names "${bob_crt}" "Bob B" B Bob BB
alice_unchanged "approve user bob"
assert_eq '"bob" "Bob B" "B" "Bob" "BB"' "$(run_sca config get user bob)" "config get user bob"
display_subject="$(run_sca display crt user bob | openssl x509 -noout -subject -nameopt multiline)"
assert_eq "$(subject "${bob_crt}")" "${display_subject}" "display crt user bob"
alice_unchanged "display crt user bob"
# a new key and csr for bob: the names come from his certificate
rm -f "${users}/bob/private/test-ops-bob-key.pem" "${bob_csr}"
step request user bob
assert_names "${bob_csr}" "Bob B" B Bob BB
alice_unchanged "request user bob without names"
# partly given: the name from the command line, the rest from bob's files
rm -f "${users}/bob/private/test-ops-bob-key.pem" "${bob_csr}"
step request user bob "Bob X"
assert_names "${bob_csr}" "Bob X" B Bob BB
alice_unchanged "request user bob with a name only"

# a user with only a csr: approve takes the names from it
step request user carol "Carol C" C Carol CC
step approve user carol
assert_names "${users}/carol/test-ops-carol-crt.pem" "Carol C" C Carol CC
alice_unchanged "approve user carol"

# config set to a user with a certificate reads its names, and saves them
step config set user bob
assert_eq '"bob" "Bob B" "B" "Bob" "BB"' "$(run_sca config get user)" "config get user after config set user bob"
printf '%s\n' "${before_config}" > "${config}"

# the key-value form of a new id follows the same rules (#427): to a user
# with neither a certificate nor a csr it stops, to one with them it reads
# their names, and the same id again changes nothing
refused "config set: no name given for new user 'dave' (missing: name surname given_name initials). use: sca config set user dave <name> <surname> <given_name> <initials> (see sca config set -h)" \
  config set user user dave
[ -e "${users}/dave" ] && fail "a folder was created for dave"
step config set user user carol
assert_eq '"carol" "Carol C" "C" "Carol" "CC"' "$(run_sca config get user)" \
  "config get user after config set user user carol"
printf '%s\n' "${before_config}" > "${config}"
step config set user user alice
alice_unchanged "config set user user alice"

# the same user with fewer fields keeps the others
step config set user alice "Alice Jones"
assert_eq '"alice" "Alice Jones" "Smith" "Alice" "A.S."' "$(run_sca config get user)" \
  "config get user after config set user alice with a name only"
printf '%s\n' "${before_config}" > "${config}"

# subca: the same rules
refused "request: no name given for new subca 'ops2' (missing: name surname given_name initials). use: sca request subca ops2 <name> <surname> <given_name> <initials> (see sca request -h)" \
  request subca ops2
refused "config set: no name given for new subca 'ops2' (missing: name surname given_name initials). use: sca config set subca ops2 <name> <surname> <given_name> <initials> (see sca config set -h)" \
  config set subca ops2
[ -e "${keys}/test/ops2" ] && fail "a folder was created for subca ops2"
step request subca ops2 "Ops Two" Two Ops O.T.
assert_names "${keys}/test/ops2/test-ops2-subca-csr.pem" "Ops Two" Two Ops O.T.
[[ "$(subject "${keys}/test/ops2/test-ops2-subca-csr.pem")" == *"Ops Admin"* ]] \
  && fail "subca ops's names in ops2's csr"
alice_unchanged "request subca ops2"
step approve subca ops2
assert_names "${keys}/test/ops2/test-ops2-subca-crt.pem" "Ops Two" Two Ops O.T.
alice_unchanged "approve subca ops2"
assert_eq '"ops2" "Ops Two" "Two" "Ops" "O.T."' "$(run_sca config get subca ops2)" "config get subca ops2"
# the key-value form: ops2 has a certificate, ops3 nothing
step config set subca subca ops2
assert_eq '"ops2" "Ops Two" "Two" "Ops" "O.T."' "$(run_sca config get subca)" \
  "config get subca after config set subca subca ops2"
printf '%s\n' "${before_config}" > "${config}"
refused "config set: no name given for new subca 'ops3' (missing: name surname given_name initials). use: sca config set subca ops3 <name> <surname> <given_name> <initials> (see sca config set -h)" \
  config set subca subca ops3
[ -e "${keys}/test/ops3" ] && fail "a folder was created for subca ops3"
step config set subca subca ops
alice_unchanged "config set subca subca ops"

# ca: a new name needs its caps_name
refused "config set: no name given for new ca 'newco' (missing: caps_name). use: sca config set ca newco <caps_name> (see sca config set -h)" \
  config set ca newco
refused "request: no name given for new ca 'newco' (missing: caps_name). use: sca request ca newco <caps_name> (see sca request -h)" \
  request ca newco
[ -e "${keys}/newco" ] && fail "a folder was created for ca newco"
step config set ca newco "New Co"
step create key ca
step create csr ca
step create crt ca
newco_subject="$(subject "${keys}/newco/newco-ca-crt.pem")"
assert_eq "New Co" "$(config_field organizationName <<< "${newco_subject}")" "O of newco's certificate"
[[ "${newco_subject}" == *"Test Inc"* || "${newco_subject}" == *"Example Org"* ]] \
  && fail "another ca's name in newco's certificate: ${newco_subject}"
# back to test: its caps_name comes from its certificate
step config set ca test
assert_eq '"test" "Test Inc"' "$(run_sca config get ca)" "config get ca after config set ca test"
step config set ca newco
assert_eq '"newco" "New Co"' "$(run_sca config get ca)" "config get ca after config set ca newco"
step config set ca test
alice_unchanged "config set ca test"
# the key-value form: newco has a certificate, newco2 nothing
step config set ca name newco
assert_eq '"newco" "New Co"' "$(run_sca config get ca)" "config get ca after config set ca name newco"
printf '%s\n' "${before_config}" > "${config}"
refused "config set: no name given for new ca 'newco2' (missing: caps_name). use: sca config set ca newco2 <caps_name> (see sca config set -h)" \
  config set ca name newco2
[ -e "${keys}/newco2" ] && fail "a folder was created for ca newco2"
step config set ca name test
alice_unchanged "config set ca name test"

assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
