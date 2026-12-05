#!/bin/bash
# sca security_key info on the test key: it exits 0, prints the PIV heading
# and then the key, OpenPGP, FIDO2 and OTP sections in that order, names the
# key's serial, and leaves the OpenPGP and FIDO2 PIN retry counters as they
# were. then the same without yubico-piv-tool on PATH: the PIV section says
# why it was not read, the key is picked with ykman, and the other sections
# are the same. read-only: it changes nothing on the key, and nothing needs a
# touch.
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

# the checks on the output of security_key info that hold with or without
# PIV: the headings (a line followed by '=' of the same length) and the four
# sections. $1 names the run in the messages
check_sections() {
  local run="$1" headings expected
  headings="$(printf '%s\n' "${output}" | awk 'prev != "" && /^=+$/ && length($0) == length(prev) { print prev } { prev = $0 }')"
  expected="$(printf 'YubiKey PIV Slot Information\nYubiKey %s\nOpenPGP\nFIDO2\nOTP' "${serial}")"
  [ "${headings}" = "${expected}" ] || fail "${run}: headings: expected '${expected}', got '${headings}'"
  grep -q "^Serial:   ${serial}$" <<<"${output}" || fail "${run}: the key section does not name serial ${serial}"
  grep -q '^PIN tries left: user [0-9]*, reset code [0-9]*, admin [0-9]*$' <<<"${output}" \
    || fail "${run}: no OpenPGP PIN tries line"
  grep -qE '^PIN: (set, [0-9]+ tries left|not set\.)' <<<"${output}" || fail "${run}: no FIDO2 PIN line"
  grep -qE '^Slot 1: (programmed|empty)$' <<<"${output}" || fail "${run}: no OTP slot 1 line"
  grep -qE '^Slot 2: (programmed|empty)$' <<<"${output}" || fail "${run}: no OTP slot 2 line"
  ! grep -q 'could not read\|could not parse' <<<"${output}" || fail "${run}: a section could not be read or parsed"
}

check_sections "with PIV"
! grep -q '^PIV: not read:' <<<"${output}" || fail "with PIV: PIV was not read"

# a PATH that finds every tool PATH finds, but yubico-piv-tool
nopiv="$(exec_dir nopiv)" || exit 1
IFS=: read -ra path_dirs <<<"${PATH}"
for d in "${path_dirs[@]}"; do
  for f in "${d}"/*; do
    name="${f##*/}"
    [ "${name}" = yubico-piv-tool ] && continue
    [ -x "${f}" ] && [ ! -e "${nopiv}/${name}" ] && ln -s "${f}" "${nopiv}/${name}"
  done
done
[ -z "$(PATH="${nopiv}" command -v yubico-piv-tool)" ] || fail "yubico-piv-tool is still on the PATH"

output="$(PATH="${nopiv}" sca security_key info 2>&1)" || { echo "${output}"; fail "security_key info without yubico-piv-tool exited non-zero"; }
echo "${output}"
check_sections "without yubico-piv-tool"
grep -q '^PIV: not read: yubico-piv-tool not found' <<<"${output}" \
  || fail "without yubico-piv-tool: no 'PIV: not read: yubico-piv-tool not found' line"

after="$(counters)"
echo "counters after:"
echo "${after}"
[ "${before}" = "${after}" ] || fail "the PIN retry counters changed"

echo "PASS"
