#!/bin/bash
# sca security_key reset on a real yubikey: after init and create key, reset
# --yes with no terminal resets PIV on the test key, moves the sub-CA's pin,
# puk and management key files aside (mode 600), and leaves slot 9c empty.
# init then starts over from the factory defaults, and the same key, uploaded
# again from the file create key kept, signs with its certificate, as the
# command's next steps say.
# touch policy never throughout: nothing can touch the key.
#
# this RESETS the PIV application of the key, on exit too, pass or fail: run
# it only through the fixture broker, against a test key:
#   yubikey-fixture run tests/hw/piv_reset.sh "$(git rev-parse HEAD)" 4
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

[ "${YUBIKEY_FIXTURE_SERIAL}" = 38263298 ] || \
  fail "this resets PIV: it runs on the test key 38263298 only, not '${YUBIKEY_FIXTURE_SERIAL}'"

build_sca
work="$(exec_dir piv_reset)" || exit 1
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

file_of() {
  find "${HOME}/.sca" -name "*-subca-yubikey-$1.txt"
}

# set_up NAME - init, create key and a certificate in 9c, then verify
set_up() {
  step "${1}: security_key init subca" sca security_key init subca
  step "${1}: create key subca" sca create key subca
  local key_file crt_file
  key_file="$(find "${HOME}/.sca" -name '*-subca-key.pem')"
  crt_file="$(dirname "$(dirname "${key_file}")")/$(basename "${key_file%key.pem}")crt.pem"
  openssl req -x509 -new -key "${key_file}" -subj /CN=sca-piv-reset-test -days 1 \
    -out "${crt_file}" || fail "${1}: a certificate to upload"
  step "${1}: security_key upload subca crt" sca security_key upload subca crt
  step "${1}: security_key verify subca" sca security_key verify subca
  grep -q SUCCESS "${work}/out" || fail "${1}: verify did not sign"
}

yk piv reset -f >/dev/null || fail "piv reset"

sca config create all >/dev/null 2>&1 || fail "config create all"
cat >> "${HOME}/.sca/config/sca.config" <<EOF
export subca_security_key_id=${YUBIKEY_FIXTURE_SERIAL}
export subca_yubikey_touch_policy=never
EOF

set_up "before the reset"
old_pin="$(cat "$(file_of pin)")"

step "security_key reset --yes subca" sca security_key reset --yes subca
for name in key pin puk; do
  [ -z "$(file_of "${name}")" ] || fail "reset: the ${name} file is still in place"
  backup="$(find "${HOME}/.sca" -name "*-subca-yubikey-${name}.txt.reset-*.bak")"
  [ -f "${backup}" ] || fail "reset: no backup of the ${name} file"
  [ "$(stat -c '%a' "${backup}")" = 600 ] || fail "reset: the ${name} backup is not mode 600"
  [ "${name}" = pin ] && { [ "$(cat "${backup}")" = "${old_pin}" ] || fail "reset: the pin backup changed"; }
done
if yk piv keys export 9c "${work}/9c.pem" >/dev/null 2>&1; then
  fail "reset: slot 9c still holds a key"
fi
echo "slot 9c is empty"

# the steps reset prints: the key file create key kept is still there, so the
# same key and its certificate go back on the key, and verify signs with it
grep -q "sca security_key upload subca key" "${work}/out" || \
  fail "reset: the next steps do not name upload key"
step "after the reset: security_key init subca" sca security_key init subca
step "after the reset: security_key upload subca key" sca security_key upload subca key
step "after the reset: security_key upload subca crt" sca security_key upload subca crt
step "after the reset: security_key verify subca" sca security_key verify subca
grep -q SUCCESS "${work}/out" || fail "after the reset: verify did not sign"

echo "PASS"
