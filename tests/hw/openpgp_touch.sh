#!/bin/bash
################################################################################
# hardware check for sca security_key openpgp_key touch, on the test YubiKey
# only. the fixture broker runs it (yubikey-fixture run tests/hw/openpgp_touch.sh
# ...); make check doesn't.
#
# it RESETS the OpenPGP applet of the key (deleting its OpenPGP keys and
# setting every touch policy to off) before and after, then sets the signature
# key's policy to on, and all of them to off, with the admin PIN in a file, and
# checks each time with --show and with ykman openpgp info. setting a policy
# needs no touch; using a key whose policy is on would, so that stays untested.
#
# it acts only on the test key, serial 38263298, and refuses any other. needs
# ykman and make; gpg is not needed.
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

test_serial=38263298
serial="${YUBIKEY_FIXTURE_SERIAL}"
if [ "${serial}" != "${test_serial}" ]; then
  echo "error: this check only runs on the test key ${test_serial}, not '${serial}'." >&2
  exit 2
fi
for tool in ykman make; do
  command -v "${tool}" >/dev/null 2>&1 || { echo "error: ${tool} not found." >&2; exit 2; }
done
ykman list --serials | grep -qx "${serial}" || fail "the test key ${serial} is not attached"

export HOME=/tmp/home
mkdir -p "${HOME}"
build_sca
pins="$(exec_dir openpgp_touch)" || exit 1

# ykman can't reach the card while scdaemon holds it
reset_applet() {
  command -v gpgconf >/dev/null 2>&1 && gpgconf --kill scdaemon >/dev/null 2>&1
  yk openpgp reset --force >/dev/null 2>&1
}
trap 'reset_applet || echo "warning: the OpenPGP applet was not reset" >&2' EXIT

# ykman openpgp info, as "<key> <policy>" lines in ykman's own words
ykman_policies() {
  yk openpgp info | awk '
    /^[ \t]*Touch policies:?[ \t]*$/ { block = 1; next }
    block && /^[ \t]*(Signature|Encryption|Authentication|Attestation) key:?[ \t]/ {
      line = $0; sub(/^[ \t]+/, "", line); print line; next }
    block { block = 0 }'
}

# check WHAT WANT_SHOW WANT_YKMAN_SIG - --show prints WANT_SHOW, and ykman
# shows the signature key as WANT_YKMAN_SIG and no other key on
check() {
  local show info
  show="$(sca security_key openpgp_key touch --device "${serial}" --show 2>&1 </dev/null)" ||
    fail "$1: --show failed: ${show}"
  [ "${show}" = "$2" ] || fail "$1: --show printed '${show}', expected '$2'"
  info="$(ykman_policies)"
  echo "${info}"
  grep -Eq "^Signature key:?[[:space:]]+$3\$" <<<"${info}" || fail "$1: ykman shows no 'Signature key ... $3'"
  grep -v '^Signature' <<<"${info}" | grep -Eqv '[[:space:]]Off$' && fail "$1: ykman shows another key not Off"
  echo "ok: $1"
}

# 1. a factory-fresh applet, every policy off
reset_applet || fail "ykman openpgp reset"
# an attestation key from firmware 5.2: --show lists it when the key has one
att=''
ykman_policies | grep -q '^Attestation' && att=$'\natt off'
check "after the reset" "sig off
dec off
aut off${att}" Off

# 2. the admin PIN in a file, never on a command line
printf '%s\n' 12345678 > "${pins}/admin"
chmod 600 "${pins}/admin"

# 3. sig on
output="$(sca security_key openpgp_key touch --device "${serial}" --admin-pin-file "${pins}/admin" \
  sig on 2>&1 </dev/null)" || fail "touch sig on: ${output}"
echo "${output}"
[ "${output}" = "touch policies of the YubiKey ${serial}:
sig on" ] || fail "touch sig on printed: ${output}"
check "after sig on" "sig on
dec off
aut off${att}" On

# 4. all off
output="$(sca security_key openpgp_key touch --device "${serial}" --admin-pin-file "${pins}/admin" \
  all off 2>&1 </dev/null)" || fail "touch all off: ${output}"
echo "${output}"
check "after all off" "sig off
dec off
aut off${att}" Off

# 5. the applet is reset on exit
echo "all checks passed"
