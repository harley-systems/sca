#!/bin/bash
################################################################################
# hardware check for sca security_key openpgp_key touch, on the test YubiKey
# only. the fixture broker runs it (yubikey-fixture run tests/hw/openpgp_touch.sh
# ...); make check doesn't.
#
# it RESETS the OpenPGP applet of the key (deleting its OpenPGP keys and
# setting every touch policy to off) before and after. ykman 5.6 and later
# shows a touch policy only for a key on the card, so it moves a fresh key's
# subkeys there with sca security_key openpgp_key create and to_card. then it
# sets the signature key's policy to on, and all of them to off, with the
# admin PIN in a file, and checks each time with --show and with ykman openpgp
# info. setting a policy needs no touch; using a key whose policy is on would,
# so that stays untested.
#
# it acts only on the test key, serial 38263298, and refuses any other. needs
# ykman, make, gpg and gpgconf.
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
for tool in gpg gpgconf; do
  command -v "${tool}" >/dev/null 2>&1 ||
    skip "${tool} is not in the test image; rebuild it with tools/yubikey-touch/broker/install.sh"
done
ykman list --serials | grep -qx "${serial}" || fail "the test key ${serial} is not attached"
ykman --version

# a gpg home of its own; scdaemon reaches the key through the container's
# pcscd, which would lose the key to scdaemon's own CCID driver
export HOME=/tmp/home
export GNUPGHOME="${HOME}/.gnupg"
mkdir -p "${GNUPGHOME}" && chmod 700 "${GNUPGHOME}"
echo disable-ccid > "${GNUPGHOME}/scdaemon.conf"
build_sca
pins="$(exec_dir openpgp_touch)" || exit 1

# ykman can't reach the card while scdaemon holds it
ykpgp() {
  gpgconf --kill scdaemon >/dev/null 2>&1
  yk openpgp "$@"
}
reset_applet() {
  ykpgp reset --force >/dev/null 2>&1
}
trap 'reset_applet || echo "warning: the OpenPGP applet was not reset" >&2' EXIT

# ykman openpgp info, as "<key> <policy>" lines with ykman's own policy names.
# ykman before 5.6 lists every key after "Touch policies"; 5.6 and later
# prints a block per key on the card, with a "Touch policy:" line in it
ykman_policies() {
  ykpgp info | awk '
    BEGIN { name["Signature"] = "sig"; name["Encryption"] = "dec"
            name["Decryption"] = "dec"; name["Authentication"] = "aut"
            name["Attestation"] = "att" }
    /^ *Touch policies/ { block = 1; next }
    block && /^ *[A-Z][a-z]+ key:? / {
      sub(/^ +/, ""); label = $1; sub(/^[A-Za-z]+ key:? +/, ""); print name[label], $0; next }
    { block = 0 }
    /^[A-Z][a-z]+ key: *$/ { key = $1; next }
    key && /^ +Touch policy:/ { sub(/^ +Touch policy: */, ""); print name[key], $0; key = "" }'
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
  grep -qx "sig $3" <<<"${info}" || fail "$1: ykman shows no 'sig $3'"
  grep -v '^sig ' <<<"${info}" | grep -qvx '[a-z]* Off' && fail "$1: ykman shows another key not Off"
  echo "ok: $1"
}

# 1. a factory-fresh applet: every policy off, and listed only by ykman
#    before 5.6, which also lists the attestation key from firmware 5.2
reset_applet || fail "ykman openpgp reset"
att=''
if ykpgp info | grep -q '^ *Touch policies'; then
  ykman_policies | grep -q '^att ' && att=$'\natt off'
  check "after the reset" "sig off
dec off
aut off${att}" Off
else
  output="$(sca security_key openpgp_key touch --device "${serial}" --show 2>&1 </dev/null)" &&
    fail "after the reset: --show exits 0 with no key on the card: ${output}"
  [[ "${output}" == *"lists no touch policies"*"ykman 5.6 and later"* ]] ||
    fail "after the reset: --show message: ${output}"
  echo "ok: after the reset, ykman lists no policies"
fi

# 2. the admin PIN and the key's passphrase in files, never on a command line
printf '%s\n' 12345678 > "${pins}/admin"
printf '%s\n' sca-hw-test-passphrase > "${pins}/passphrase"
chmod 600 "${pins}/admin" "${pins}/passphrase"

# 3. a key's subkeys on the card, so ykman 5.6 and later lists them
firmware="$(yk info | awk -F': *' '/^Firmware version/ { print $2; exit }')"
algo=ed25519
[[ "${firmware}" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+) ]] &&
  [ $(( BASH_REMATCH[1] * 10000 + BASH_REMATCH[2] * 100 + BASH_REMATCH[3] )) -lt 50203 ] && algo=rsa4096
output="$(sca security_key openpgp_key create --name "SCA Touch Test" --email sca-touch-test@example.com \
  --algo "${algo}" --passphrase-file "${pins}/passphrase" 2>&1 </dev/null)" || fail "openpgp_key create: ${output}"
output="$(sca security_key openpgp_key to_card --device "${serial}" --passphrase-file "${pins}/passphrase" \
  --admin-pin-file "${pins}/admin" 2>&1 </dev/null)" || fail "openpgp_key to_card: ${output}"
check "with the keys on the card" "sig off
dec off
aut off${att}" Off

# 4. sig on
output="$(sca security_key openpgp_key touch --device "${serial}" --admin-pin-file "${pins}/admin" \
  sig on 2>&1 </dev/null)" || fail "touch sig on: ${output}"
echo "${output}"
[ "${output}" = "touch policies of the YubiKey ${serial}:
sig on" ] || fail "touch sig on printed: ${output}"
check "after sig on" "sig on
dec off
aut off${att}" On

# 5. all off
output="$(sca security_key openpgp_key touch --device "${serial}" --admin-pin-file "${pins}/admin" \
  all off 2>&1 </dev/null)" || fail "touch all off: ${output}"
echo "${output}"
check "after all off" "sig off
dec off
aut off${att}" Off

# 6. the applet is reset on exit
echo "all checks passed"
