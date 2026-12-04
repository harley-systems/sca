#!/bin/bash
# sca security_key info on the test key: it exits 0, prints the PIV heading
# and then the key, OpenPGP, FIDO2 and OTP sections in that order, names the
# key's serial, and leaves the OpenPGP and FIDO2 PIN retry counters as they
# were. read-only: it changes nothing on the key, and nothing needs a touch.
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

# shellcheck disable=SC2317 # called by the trap
cleanup() {
  rm -rf /tmp/home
}
trap cleanup EXIT

echo "ykman: $(ykman --version)"

# sca, with a throwaway HOME and the default config
build_sca
mkdir -m 700 /tmp/home
export HOME=/tmp/home
serial="${YUBIKEY_FIXTURE_SERIAL}"
sca config create all >/dev/null 2>&1 || fail "sca config create all"

# the PIN retry counters, one key=value per line
counters() {
  yk openpgp info 2>/dev/null | sed -n \
    -e 's/^PIN tries remaining:[[:space:]]*/openpgp_pin=/p' \
    -e 's/^Reset code tries remaining:[[:space:]]*/openpgp_reset_code=/p' \
    -e 's/^Admin PIN tries remaining:[[:space:]]*/openpgp_admin=/p'
  yk fido info 2>/dev/null | sed -n 's/.*PIN.*[^0-9]\([0-9][0-9]*\) attempt.*/fido_pin=\1/p'
}

before="$(counters)"
echo "counters before:"
echo "${before}"
[ "$(grep -c . <<<"${before}")" -ge 3 ] || fail "could not read the OpenPGP retry counters"

output="$(sca security_key info --device "${serial}" 2>&1)" || { echo "${output}"; fail "security_key info exited non-zero"; }
echo "${output}"

# the headings: a line followed by '=' of the same length
headings="$(printf '%s\n' "${output}" | awk 'prev != "" && /^=+$/ && length($0) == length(prev) { print prev } { prev = $0 }')"
expected="$(printf 'YubiKey PIV Slot Information\nYubiKey %s\nOpenPGP\nFIDO2\nOTP' "${serial}")"
[ "${headings}" = "${expected}" ] || fail "headings: expected '${expected}', got '${headings}'"
grep -q "^Serial:   ${serial}$" <<<"${output}" || fail "the key section does not name serial ${serial}"
grep -q '^PIN tries left: user [0-9]*, reset code [0-9]*, admin [0-9]*$' <<<"${output}" \
  || fail "no OpenPGP PIN tries line"
grep -qE '^PIN: (set, [0-9]+ tries left|not set\.)' <<<"${output}" || fail "no FIDO2 PIN line"
grep -qE '^Slot 1: (programmed|empty)$' <<<"${output}" || fail "no OTP slot 1 line"
grep -qE '^Slot 2: (programmed|empty)$' <<<"${output}" || fail "no OTP slot 2 line"
! grep -q 'could not read\|could not parse' <<<"${output}" || fail "a section could not be read or parsed"

after="$(counters)"
echo "counters after:"
echo "${after}"
[ "${before}" = "${after}" ] || fail "the PIN retry counters changed"

echo "PASS"
