#!/bin/bash
# create key --force on a ca/subca (#322): the newcerts folder, the copies of
# every certificate the entity issued, is moved aside to
# newcerts.<UTC timestamp>[.<n>].bak, never deleted, and a fresh empty one is
# made. an empty newcerts folder is left as it is, and db.txt is kept.
#
# software keys only. the tools that could reach a security key are stubbed
# to record the call and fail, as in test_create_crt_force.sh.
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

step config create all
step config set ca test "Test Inc"
step config set subca ops Aharon Haravon Aharon A.H.
step config set subca use_security_key false
step create key subca

subca_dir="${HOME}/.sca/keys/test/ops"
newcerts="${subca_dir}/newcerts"
db="${subca_dir}/test-ops-subca-db.txt"
[ -d "${newcerts}" ] || { fail "create key subca: no ${newcerts}"; test_done; }
assert_file_exists "${db}"

# baks - the newcerts backup folders, one per line
baks() { find "${subca_dir}" -maxdepth 1 -name 'newcerts.*.bak' | sort; }

# --- two issued certificates: moved aside unchanged, newcerts empty again
echo "certificate 01" > "${newcerts}/01.pem"
echo "certificate 02" > "${newcerts}/02.pem"
echo "V	301231000000Z		01	unknown	/CN=one" > "${db}"
db_before=$(cat "${db}")
step create key --force subca
bak=$(baks)
assert_eq 1 "$(grep -c . <<<"${bak}")" "first --force: number of backups"
[[ "$(basename "${bak}")" =~ ^newcerts\.[0-9]{8}T[0-9]{6}Z\.bak$ ]] \
  || fail "first --force: backup name: '${bak}'"
assert_eq "certificate 01" "$(cat "${bak}/01.pem" 2>/dev/null)" "first --force: 01.pem kept"
assert_eq "certificate 02" "$(cat "${bak}/02.pem" 2>/dev/null)" "first --force: 02.pem kept"
[ -d "${newcerts}" ] || fail "first --force: ${newcerts} missing"
assert_eq "" "$(ls -A "${newcerts}")" "first --force: newcerts is empty"
assert_eq "${db_before}" "$(cat "${db}")" "first --force: db.txt unchanged"
[[ "${err}" == *"${bak}"* ]] || fail "first --force: stderr names the backup: ${err}"

# --- an empty newcerts: no new backup, no note
step create key --force subca
assert_eq "${bak}" "$(baks)" "empty newcerts: no new backup"
[[ "${err}" != *"newcerts"* ]] || fail "empty newcerts: stderr mentions newcerts: ${err}"

# --- the same second twice: both backups kept side by side, none nested
# shellcheck disable=SC2317 # called by sca
date() { echo 20261204T120000Z; }
export -f date
for run in 1 2; do
  echo "certificate 0${run}" > "${newcerts}/0${run}.pem"
  step create key --force subca
done
unset -f date
export -n date
same="${subca_dir}/newcerts.20261204T120000Z"
assert_eq "certificate 01" "$(cat "${same}.bak/01.pem" 2>/dev/null)" "same second: first backup"
assert_eq "certificate 02" "$(cat "${same}.1.bak/02.pem" 2>/dev/null)" "same second: second backup"
assert_eq 3 "$(baks | grep -c .)" "same second: number of backups"
assert_eq "" "$(find "${subca_dir}" -mindepth 2 -name 'newcerts*.bak')" \
  "same second: no nested backups"

# --- without --force a newcerts folder is still refused
run_sca create key subca
assert_eq 1 "${status}" "without --force: exit status"
[[ "${err}" == *"already exist"* ]] || fail "without --force: message: ${err}"

# --- the move fails: stops before a new key is written, nothing deleted
if [ "$(id -u)" -ne 0 ]; then
  key="${subca_dir}/private/test-ops-subca-key.pem"
  echo "certificate 03" > "${newcerts}/03.pem"
  chmod 555 "${subca_dir}"
  run_sca create key --force subca
  chmod 755 "${subca_dir}"
  assert_eq 1 "${status}" "failed move: exit status"
  [[ "${err}" == *"could not move the newcerts folder"* ]] \
    || fail "failed move: message: ${err}"
  assert_eq "certificate 03" "$(cat "${newcerts}/03.pem" 2>/dev/null)" "failed move: newcerts kept"
  [ -e "${key}" ] && fail "failed move: a new key was written"
fi

# nothing tried to reach a security key
assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
