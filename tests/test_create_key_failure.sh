#!/bin/bash
# create key when openssl fails to write the key (#372): sca stops with an
# error naming the key file, leaves no key file behind, keeps a --force backup
# of the previous key, and uploads nothing to a security key. a real openssl
# still creates the key.
#
# no security key is used. openssl is stubbed as an exported shell function
# (fail: exit 1; empty: exit 0 without writing a key; anything else: the real
# openssl), and the tools that could reach a security key are stubbed to
# record the call and fail, as in test_create_key_force.sh.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

key_tools_log="${HOME}/key-tools.log"
openssl_mode_file="${HOME}/openssl-mode"
: > "${key_tools_log}"
: > "${openssl_mode_file}"
# shellcheck disable=SC2317 # the stubs are called by sca
{
  ykman() { echo "ykman $*" >> "${key_tools_log}"; return 1; }
  yubico-piv-tool() { echo "yubico-piv-tool $*" >> "${key_tools_log}"; return 1; }
  pkcs11-tool() { echo "pkcs11-tool $*" >> "${key_tools_log}"; return 1; }
  p11tool() { echo "p11tool $*" >> "${key_tools_log}"; return 1; }
  gpg() { echo "gpg $*" >> "${key_tools_log}"; return 1; }
  openssl() {
    case "$1" in
      genrsa|genpkey )
        case "$(cat "${openssl_mode_file}")" in
          fail ) echo "stub-openssl-marker: genkey failed" >&2; return 1 ;;
          empty ) return 0 ;;
        esac
      ;;
    esac
    command openssl "$@"
  }
}
export key_tools_log openssl_mode_file
export -f ykman yubico-piv-tool pkcs11-tool p11tool gpg openssl

# run_sca ARGS... - the built sca with stdin closed and a timeout; sets status
# and err
run_sca() {
  timeout -k 5 60 bash "${SCA}" "$@" </dev/null >/dev/null 2>"${HOME}/err"
  status=$?
  err=$(cat "${HOME}/err")
}

# step ARGS... - run sca ARGS; on failure report it and stop the file
step() {
  run_sca "$@"
  [ "${status}" -eq 0 ] && return 0
  fail "sca $* exited ${status}: ${err}"
  test_done
}

# openssl_mode MODE - fail, empty, or '' for the real openssl
openssl_mode() { echo "$1" > "${openssl_mode_file}"; }

step config create all
step config set ca test "Test Inc"
step config set subca ops Ops Admin Ops O.A.

private="${HOME}/.sca/keys/test/ops/users/example-user/private"
key="${private}/test-ops-example-user-key.pem"

# check_failed CASE - the last run stopped on a failed key generation
check_failed() {
  assert_eq 1 "${status}" "$1: exit status"
  [[ "${err}" == *"create_key: could not generate the ec-p256 key for 'user' in ${key}"* ]] \
    || fail "$1: message: ${err}"
  [[ "${err}" != *"stub-openssl-marker"* ]] || fail "$1: openssl's stderr in the message: ${err}"
  [ -e "${key}" ] && fail "$1: a key file was left behind"
}

# --- openssl fails: error, no key file
openssl_mode fail
run_sca create key user
check_failed "failing openssl"

# --- openssl exits 0 but writes nothing: the same
openssl_mode empty
run_sca create key user
check_failed "empty key"

# --- the real openssl: the key is created
openssl_mode ''
step create key user
assert_file_exists "${key}" "real openssl: key"
grep -q -- "-----BEGIN PRIVATE KEY-----" "${key}" 2>/dev/null || fail "real openssl: not a key"

# --- --force over an existing key, openssl fails: the old key is kept in its
# backup, named in the message
old_key=$(cat "${key}")
openssl_mode fail
run_sca create key --force user
check_failed "--force"
bak=$(find "${private}" -maxdepth 1 -name 'test-ops-example-user-key.pem.*.bak')
assert_eq 1 "$(grep -c . <<<"${bak}")" "--force: number of key backups"
assert_eq "${old_key}" "$(cat "${bak}" 2>/dev/null)" "--force: backup holds the old key"
[[ "${err}" == *"the previous key is kept in ${bak}"* ]] \
  || fail "--force: message names the backup: ${err}"

# --- an entity on a yubikey: nothing is uploaded after a failed generation
step config set user use_security_key true
step config set user security_key_type yubikey
echo "dummy management key" > "${private}/test-ops-example-user-yubikey-key.txt"
openssl_mode fail
run_sca create key user
check_failed "yubikey"
[[ "${err}" != *"back it up offline"* ]] || fail "yubikey: backup note printed: ${err}"
assert_eq "" "$(cat "${key_tools_log}")" "yubikey: security key tools were called"

# --- with -d, a log that can't be written (#360): the 2>> redirect fails, so
# openssl never runs and create key stops. sca makes an existing log file
# writable again at start, so a folder stands in the log's place.
step config set user use_security_key false
openssl_mode ''
log="${HOME}/.sca/log"
rm -f "${log}"
mkdir "${log}"
run_sca -d create key user
rmdir "${log}"
check_failed "unwritable log"

test_done
