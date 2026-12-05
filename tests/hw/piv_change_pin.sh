#!/bin/bash
# sca security_key change_pin on a real yubikey: after init and create key for
# the user, the pin is changed to one chosen in a file, the pin file follows,
# and verify signs with it. a wrong pin in the pin file is refused once, with
# the tries left, and leaves the file as it was. the pin is then changed back,
# which leaves the tries counter full again.
# pin policy once and touch policy never: the key checks the pin, and nothing
# can touch the key.
#
# this RESETS the PIV application of the key, on exit too, pass or fail: run
# it only through the fixture broker, against a test key:
#   yubikey-fixture run tests/hw/piv_change_pin.sh "$(git rev-parse HEAD)" 4
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

[ "${YUBIKEY_FIXTURE_SERIAL}" = 38263298 ] || \
  fail "this resets PIV: it runs on the test key 38263298 only, not '${YUBIKEY_FIXTURE_SERIAL}'"
for tool in ykman yubico-piv-tool pkcs11-tool opensc-tool openssl make; do
  command -v "${tool}" >/dev/null 2>&1 || skip "${tool} is not installed in the test image"
done

build_sca
work="$(exec_dir piv_change_pin)" || exit 1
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

# no_pins NAME - neither pin in the last output
no_pins() {
  grep -qF -- "${old_pin}" "${work}/out" && fail "${1}: the old pin is in the output"
  grep -qF -- "${new_pin}" "${work}/out" && fail "${1}: the new pin is in the output"
  return 0
}

# verify NAME - the user key signs with the pin in the pin file
verify() {
  step "${1}: security_key verify user" sca security_key verify user
  grep -q SUCCESS "${work}/out" || fail "${1}: verify did not sign"
}

# tries_full NAME - ykman shows 3 pin tries left
tries_full() {
  yk piv info > "${work}/info" 2>&1 || { cat "${work}/info"; fail "${1}: piv info"; }
  grep -Eq "^PIN tries remaining:[[:space:]]+3(/3)?[[:space:]]*$" "${work}/info" || \
    { cat "${work}/info"; fail "${1}: the pin tries are not 3/3"; }
}

yk piv reset -f >/dev/null || fail "piv reset"

sca config create all >/dev/null 2>&1 || fail "config create all"
cat >> "${HOME}/.sca/config/sca.config" <<EOF
export user_use_security_key=true
export user_security_key_type=yubikey
export user_security_key_id=${YUBIKEY_FIXTURE_SERIAL}
export user_yubikey_pin_policy=once
export user_yubikey_touch_policy=never
EOF

step "security_key init user" sca security_key init user
step "create key user" sca create key user
pin_file="$(find "${HOME}/.sca" -path '*/users/*' -name '*-yubikey-pin.txt')"
key_file="$(find "${HOME}/.sca" -path '*/users/*' -name '*-key.pem')"
[ -f "${pin_file}" ] || fail "init: no user pin file"
[ -f "${key_file}" ] || fail "create key: no user key file"
crt_file="$(dirname "$(dirname "${key_file}")")/$(basename "${key_file%key.pem}")crt.pem"
openssl req -x509 -new -key "${key_file}" -subj /CN=sca-piv-change-pin-test -days 1 \
  -out "${crt_file}" || fail "a certificate to upload"
step "security_key upload user crt" sca security_key upload user crt
verify "after init"

old_pin="$(cat "${pin_file}")"
new_pin="Ab3x9z!q"
printf '%s\n' "${new_pin}" > "${work}/new-pin.txt"

# --- change to a chosen pin: the pin file follows, and verify signs with it
step "change_pin to a chosen pin" sca security_key change_pin \
  --new-pin-file "${work}/new-pin.txt" user
no_pins "change_pin"
[ "$(cat "${pin_file}")" = "${new_pin}" ] || fail "change_pin: the pin file does not hold the new pin"
[ "$(stat -c '%a' "${pin_file}")" = 600 ] || fail "change_pin: the pin file is not mode 600"
[ "$(wc -c < "${pin_file}" | tr -d ' ')" = "${#new_pin}" ] || fail "change_pin: the pin file has a newline"
[ -z "$(find "${HOME}/.sca" -name '*.new.*')" ] || fail "change_pin: temporary files left"
verify "after change_pin"
tries_full "after change_pin"

# --- a wrong pin in the pin file: tried once, refused, the file left alone
printf '%s' 99999999 > "${pin_file}"
printf '%s' "${old_pin}" > "${work}/new-pin.txt"
echo "== change_pin with a wrong pin in the pin file"
sca security_key change_pin --new-pin-file "${work}/new-pin.txt" user < /dev/null > "${work}/out" 2>&1 && \
  { cat "${work}/out"; fail "change_pin with a wrong pin exits 0"; }
cat "${work}/out"
no_pins "change_pin with a wrong pin"
grep -q "2 pin tries remain" "${work}/out" || fail "change_pin with a wrong pin: the tries left are not given"
grep -q "out of step" "${work}/out" || fail "change_pin with a wrong pin: the stale pin file is not named"
[ "$(cat "${pin_file}")" = 99999999 ] || fail "change_pin with a wrong pin: the pin file changed"
yk piv info 2>&1 | grep -Eq "^PIN tries remaining:[[:space:]]+2(/3)?[[:space:]]*$" || fail "change_pin with a wrong pin: not exactly one try spent"

# --- change back: the right pin, and the tries counter is full again
printf '%s' "${new_pin}" > "${pin_file}"
step "change_pin back" sca security_key change_pin --new-pin-file "${work}/new-pin.txt" user
no_pins "change_pin back"
[ "$(cat "${pin_file}")" = "${old_pin}" ] || fail "change_pin back: the pin file does not hold the old pin"
verify "after change_pin back"
tries_full "after change_pin back"

echo "PASS"
