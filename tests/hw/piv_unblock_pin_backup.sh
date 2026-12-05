#!/bin/bash
# the pin, puk and management key files of an entity are shared by all its
# keys (#365), on a real yubikey. the test key stands in for a backup key: the
# user entity is configured for another serial, and the test key is named with
# --device.
# - init --roll-keys --device on the backup is refused, and changes nothing.
# - unblock_pin --device on the backup sets the pin already in the pin file,
#   leaves the file as it was, and resets the pin tries, also while the pin is
#   not blocked.
# - change_pin --device on the backup notes how to set the new pin on the
#   configured key, and that command (unblock_pin --keep-pin, run with the test
#   key as the configured key) works.
# pin policy once and touch policy never: nothing can touch the key.
#
# this RESETS the PIV application of the key, on exit too, pass or fail: run
# it only through the fixture broker, against a test key:
#   yubikey-fixture run tests/hw/piv_unblock_pin_backup.sh "$(git rev-parse HEAD)" 4
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

[ "${YUBIKEY_FIXTURE_SERIAL}" = 38263298 ] || \
  fail "this resets PIV: it runs on the test key 38263298 only, not '${YUBIKEY_FIXTURE_SERIAL}'"
for tool in ykman yubico-piv-tool opensc-tool make; do
  command -v "${tool}" >/dev/null 2>&1 || skip "${tool} is not installed in the test image"
done

build_sca
work="$(exec_dir piv_unblock_pin_backup)" || exit 1
export HOME="${work}/home"
mkdir -m 700 "${HOME}"

cleanup() {
  local rc=$?
  if ! yk piv reset -f >/dev/null 2>&1; then
    echo "FAIL: cleanup: could not reset PIV" >&2
    rc=1
  fi
  exit "${rc}"
}
trap cleanup EXIT

# step NAME COMMAND... - run a command with stdin closed, show its output, stop
# if it fails
step() {
  local name="$1"
  shift
  echo "== ${name}"
  "$@" < /dev/null > "${work}/out" 2>&1
  local rc=$?
  cat "${work}/out"
  [ "${rc}" -eq 0 ] || fail "${name}"
}

# no_secrets NAME - no value from the credential files in the last output
no_secrets() {
  local f
  for f in "${pin_file}" "${puk_file}" "${key_file}"; do
    grep -qF -- "$(cat "${f}")" "${work}/out" && fail "${1}: a secret is in the output"
  done
  return 0
}

# tries NAME N - ykman shows N pin tries left
tries() {
  yk piv info > "${work}/info" 2>&1 || { cat "${work}/info"; fail "${1}: piv info"; }
  grep -Eq "^PIN tries remaining:[[:space:]]+${2}(/3)?[[:space:]]*$" "${work}/info" || \
    { cat "${work}/info"; fail "${1}: the pin tries are not ${2}"; }
}

files_state() {
  cat "${key_file}" "${pin_file}" "${puk_file}" | sha256sum
}

yk piv reset -f >/dev/null || fail "piv reset"

sca config create all >/dev/null 2>&1 || fail "config create all"
cat >> "${HOME}/.sca/config/sca.config" <<EOF
export user_use_security_key=true
export user_security_key_type=yubikey
export user_security_key_id=1111111
export user_yubikey_pin_policy=once
export user_yubikey_touch_policy=never
EOF

step "security_key init --device on a backup key" sca security_key init \
  --device "${YUBIKEY_FIXTURE_SERIAL}" user
pin_file="$(find "${HOME}/.sca" -path '*/users/*' -name '*-yubikey-pin.txt')"
puk_file="$(find "${HOME}/.sca" -path '*/users/*' -name '*-yubikey-puk.txt')"
key_file="$(find "${HOME}/.sca" -path '*/users/*' -name '*-yubikey-key.txt')"
[ -s "${pin_file}" ] && [ -s "${puk_file}" ] && [ -s "${key_file}" ] || fail "init: credential files"
grep -q '^export user_security_key_id=1111111$' "${HOME}/.sca/config/sca.config" || \
  fail "init: the configured id changed"

# --- --roll-keys on the backup key: refused, nothing changed
before="$(files_state)"
echo "== init --roll-keys --device on a backup key"
sca security_key init --roll-keys --device "${YUBIKEY_FIXTURE_SERIAL}" user \
  < /dev/null > "${work}/out" 2>&1 && { cat "${work}/out"; fail "the backup roll exits 0"; }
cat "${work}/out"
no_secrets "the backup roll"
grep -q "configured key 1111111" "${work}/out" || fail "the backup roll: the configured key is not named"
[ "$(files_state)" = "${before}" ] || fail "the backup roll: the files changed"
[ -z "$(find "${HOME}/.sca" -name '*.bak' -o -name '*.new.*')" ] || fail "the backup roll: files left"
tries "after the backup roll" 3

# --- unblock_pin on the backup key: one wrong pin spent first, then the pin
# file's pin is set, the file kept, the tries full again
cp "${pin_file}" "${work}/pin-before"
yk piv access change-pin -P 99999999 -n 87654321 >/dev/null 2>&1 && \
  fail "a wrong pin was taken"
tries "after a wrong pin" 2
step "unblock_pin --device on a backup key" sca security_key unblock_pin \
  --device "${YUBIKEY_FIXTURE_SERIAL}" user
no_secrets "unblock_pin on the backup"
grep -q "configured key 1111111" "${work}/out" || fail "unblock_pin on the backup: no note"
cmp -s "${pin_file}" "${work}/pin-before" || fail "unblock_pin on the backup: the pin file changed"
[ -z "$(find "${HOME}/.sca" -name '*.new.*')" ] || fail "unblock_pin on the backup: temporary files left"
tries "after unblock_pin on the backup" 3

# --- change_pin on the backup key: it takes the pin file's pin as the current
# pin (so unblock_pin set it), and notes the command for the configured key
new_pin="Ab3x9z!q"
printf '%s\n' "${new_pin}" > "${work}/new-pin.txt"
step "change_pin --device on a backup key" sca security_key change_pin \
  --device "${YUBIKEY_FIXTURE_SERIAL}" --new-pin-file "${work}/new-pin.txt" user
no_secrets "change_pin on the backup"
grep -qF "${new_pin}" "${work}/out" && fail "change_pin on the backup: the new pin is in the output"
note_command="sca security_key unblock_pin --keep-pin user"
grep -qF "'${note_command}'" "${work}/out" || fail "change_pin on the backup: the note does not give '${note_command}'"
[ "$(cat "${pin_file}")" = "${new_pin}" ] || fail "change_pin on the backup: the pin file does not hold the new pin"

# --- the note's command, with the test key as the configured key: the pin is
# not blocked, unblock-pin sets the file's pin anyway
echo "export user_security_key_id=${YUBIKEY_FIXTURE_SERIAL}" >> "${HOME}/.sca/config/sca.config"
cp "${pin_file}" "${work}/pin-before"
# shellcheck disable=SC2086 # the command as the note gives it
step "the note's command" ${note_command}
no_secrets "the note's command"
grep -q "note:" "${work}/out" && fail "the note's command: a backup note on the configured key"
cmp -s "${pin_file}" "${work}/pin-before" || fail "the note's command: the pin file changed"
tries "after the note's command" 3
# the key has the file's pin: change_pin takes it as the current pin
printf '%s\n' 24681357 > "${work}/new-pin.txt"
step "change_pin on the configured key" sca security_key change_pin \
  --new-pin-file "${work}/new-pin.txt" user
grep -q "note:" "${work}/out" && fail "change_pin on the configured key: a backup note"
tries "after change_pin on the configured key" 3

echo "PASS"
