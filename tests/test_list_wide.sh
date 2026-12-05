#!/bin/bash
# list -o wide users, subcas and cas (#430) list every entity with its names
# from this process: they run with no sca on PATH, write nothing to stderr,
# skip only the subca folders named exactly newcerts and private, and exit
# non-zero when config get fails for one of the rows. list users (ids) is
# unchanged.
#
# software keys only; the security key tools are stubbed to fail, as in
# test_config_get_other_id.sh, so the run can never touch a real key.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

key_tools_log="${test_home}/key-tools.log"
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

# PATH without any folder that holds an sca, so a run that starts sca again
# fails
no_sca_path=""
IFS=: read -r -a path_dirs <<< "${PATH}"
for dir in "${path_dirs[@]}"; do
  [ -e "${dir}/sca" ] && continue
  no_sca_path="${no_sca_path:+${no_sca_path}:}${dir}"
done

run_sca() {
  PATH="${no_sca_path}" timeout -k 5 60 bash "${SCA}" "$@" < /dev/null
}

# step ARGS... - run sca ARGS; stop the file if it fails
step() {
  local output
  output="$(run_sca "$@" 2>&1)" && return 0
  fail "sca $* exited $?"
  [ -n "${output}" ] && echo "${output}" >&2
  test_done
}

err="${test_home}/stderr"

# listed EXPECTED ARGS... - sca ARGS prints EXPECTED, exits 0 and writes
# nothing to stderr
listed() {
  local expected="$1" out status
  shift
  out="$(run_sca "$@" 2> "${err}")"
  status=$?
  assert_eq 0 "${status}" "exit status of sca $*"
  assert_eq "${expected}" "${out}" "output of sca $*"
  assert_eq "" "$(cat "${err}")" "stderr of sca $*"
}

step config create all
step config set ca use_security_key false
step config set subca use_security_key false
step config set user use_security_key false

# an empty parent folder: the header only
mkdir -p "${HOME}/.sca/keys/test/ops/users"
step config set ca test "Test Inc"
step config set subca ops "Ops Admin" Admin Ops O.A.
listed "$(printf 'name\t\tuser_name\tuser_surname\t\tuser_given_name\tuser_initials')" \
  list -o wide users

# a second ca with a csr only, and the ca in use with a certificate
step config set ca other "Other Org"
step create key ca
step create csr ca
step config set ca test "Test Inc"
step create key ca
step create csr ca
step create crt ca
# sub-cas: one whose name holds 'private', and the one in use
step request subca privateops "Private Ops" Ops Private P.O.
step approve subca privateops
step config set subca ops "Ops Admin" Admin Ops O.A.
step request subca ops
step approve subca ops
# users: one other, and the one in use
step request user bob Bob Builder Robert B.B.
step approve user bob
step config set user alice Alice Smith Alicia A.S.
step request user alice
step approve user alice
assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

listed "$(printf '%s\n' \
  'name	caps_name' \
  'other	Other Org' \
  'test	Test Inc')" \
  list -o wide cas
listed "$(printf '%s\n' \
  'name		subca_name	subca_surname	subca_given_name	subca_initials' \
  'ops		Ops Admin		Admin		Ops		O.A.' \
  'privateops		Private Ops		Ops		Private		P.O.')" \
  list -o wide subcas
listed "$(printf '%s\n' \
  'name		user_name	user_surname		user_given_name	user_initials' \
  'alice		Alice		Smith		Alicia		A.S.' \
  'bob		Bob		Builder		Robert		B.B.')" \
  list -o wide users
# the ids format is as before
listed "alice bob" list users

# a failing config get for one row: the other rows, then a non-zero status
# shellcheck disable=SC2016 # expanded by the inner bash
out="$(PATH="${no_sca_path}" SCA="${SCA}" timeout -k 5 60 bash -c '
  . "${SCA}"
  # shellcheck disable=SC2317 # called by list_wide
  config_get_user() { [ "$1" == bob ] && return 1; echo "\"$1\" \"x\""; }
  sca list -o wide users' 2> "${err}" < /dev/null)"
status=$?
assert_eq 1 "${status}" "exit status of list -o wide users with a failing row"
assert_eq "$(printf '%s\n' \
  'name		user_name	user_surname		user_given_name	user_initials' \
  'alice		x')" "${out}" "output of list -o wide users with a failing row"

# a failing config get that stops with error: it stops that row only
# shellcheck disable=SC2016 # expanded by the inner bash
out="$(PATH="${no_sca_path}" SCA="${SCA}" timeout -k 5 60 bash -c '
  . "${SCA}"
  # shellcheck disable=SC2317 # called by list_wide
  config_get_user() { [ "$1" == bob ] && error "no bob" 1; echo "\"$1\" \"x\""; }
  sca list -o wide users' 2> /dev/null < /dev/null)"
status=$?
assert_eq 1 "${status}" "exit status of list -o wide users with a row that errors"
assert_eq "$(printf '%s\n' \
  'name		user_name	user_surname		user_given_name	user_initials' \
  'alice		x')" "${out}" "output of list -o wide users with a row that errors"

# folders and ids with spaces, and only whole names are excluded
parent="${HOME}/with space/subcas"
mkdir -p "${parent}/bob smith" "${parent}/private" "${parent}/newcerts" "${parent}/newcertsx"
# shellcheck disable=SC2016 # expanded by the inner bash
out="$(SCA="${SCA}" bash -c '
  . "${SCA}"
  # shellcheck disable=SC2317 # called by list_wide
  config_get_subca() { echo "\"$1\" \"n\""; }
  list_wide subca "\t\t" "$1" newcerts private' list_wide "${parent}" 2> "${err}" < /dev/null)"
status=$?
assert_eq 0 "${status}" "exit status of list_wide with spaces"
assert_eq "$(printf '%s\n' 'bob smith		n' 'newcertsx		n')" "${out}" "output of list_wide with spaces"
assert_eq "" "$(cat "${err}")" "stderr of list_wide with spaces"

assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
