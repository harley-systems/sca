#!/bin/bash
################################################################################
# hardware check for sca security_key openpgp_reset, on the test YubiKey only.
# the fixture broker runs it (yubikey-fixture run tests/hw/openpgp_reset.sh
# ...); make check doesn't.
#
# it RESETS the OpenPGP applet of the key (deleting its OpenPGP keys) before
# and after. it moves the card off its defaults first: new PINs and retry
# counters with openpgp_init, a fresh key's subkeys with openpgp_key create and
# to_card, and the signature key's touch policy on. then it checks that
# openpgp_reset without --yes and without a terminal changes nothing; that with
# --yes the PIN tries are back to 3 0 3, no key is on the card, and the next
# steps name the backup folder and the touch policy; and that openpgp_init
# works on the card again. no touch is needed: setting a touch policy needs
# none, and no key on the card is used.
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
pins="$(exec_dir openpgp_reset)" || exit 1

# ykman can't reach the card while scdaemon holds it
ykpgp() {
  gpgconf --kill scdaemon >/dev/null 2>&1
  yk openpgp "$@"
}
reset_applet() {
  ykpgp reset --force >/dev/null 2>&1
}
trap 'reset_applet || echo "warning: the OpenPGP applet was not reset" >&2' EXIT

# prints "<user> <reset code> <admin>" tries remaining
counters() {
  ykpgp info 2>/dev/null | awk -F: '
    /^PIN tries remaining/ { u = $2 }
    /^Reset code tries remaining/ { r = $2 }
    /^Admin PIN tries remaining/ { a = $2 }
    END { gsub(/[[:space:]]/, "", u); gsub(/[[:space:]]/, "", r); gsub(/[[:space:]]/, "", a); print u, r, a }'
}
# prints the fingerprints ykman shows (5.6 and later shows a block per key on
# the card), one per line
ykman_fprs() {
  ykpgp info 2>/dev/null | awk '/^ +Fingerprint:/ { print $2 }'
}

printf '%s\n' hw-user-111 > "${pins}/user"
printf '%s\n' hw-admin-2222 > "${pins}/admin"
printf '%s\n' hw-user-444 > "${pins}/user2"
printf '%s\n' hw-admin-5555 > "${pins}/admin2"
printf '%s\n' sca-hw-test-passphrase > "${pins}/passphrase"
chmod 600 "${pins}"/*

# 1. the card off its defaults: PINs, counters, keys and a touch policy
reset_applet || fail "ykman openpgp reset"
output="$(sca security_key openpgp_init --device "${serial}" --retries 5 \
  --user-pin-file "${pins}/user" --admin-pin-file "${pins}/admin" 2>&1 </dev/null)" ||
  fail "openpgp_init: ${output}"
firmware="$(yk info | awk -F': *' '/^Firmware version/ { print $2; exit }')"
algo=ed25519
[[ "${firmware}" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+) ]] &&
  [ $(( BASH_REMATCH[1] * 10000 + BASH_REMATCH[2] * 100 + BASH_REMATCH[3] )) -lt 50203 ] && algo=rsa4096
output="$(sca security_key openpgp_key create --name "SCA Reset Test" --email sca-reset-test@example.com \
  --algo "${algo}" --passphrase-file "${pins}/passphrase" 2>&1 </dev/null)" || fail "openpgp_key create: ${output}"
fpr="$(gpg --batch --list-secret-keys --with-colons 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"
[ ${#fpr} = 40 ] || fail "no key in the keyring after openpgp_key create"
[ -s "${HOME}/.sca/keys/openpgp/${fpr}/subkeys.asc" ] || fail "openpgp_key create wrote no backup for ${fpr}"
output="$(sca security_key openpgp_key to_card --device "${serial}" --passphrase-file "${pins}/passphrase" \
  --admin-pin-file "${pins}/admin" 2>&1 </dev/null)" || fail "openpgp_key to_card: ${output}"
output="$(sca security_key openpgp_key touch --device "${serial}" --admin-pin-file "${pins}/admin" \
  sig on 2>&1 </dev/null)" || fail "touch sig on: ${output}"
before_counters="$(counters)"
before_fprs="$(ykman_fprs)"
echo "before: counters '${before_counters}', fingerprints: ${before_fprs//$'\n'/ }"
[[ "${before_counters}" == "5 "*" 5" ]] || fail "counters after openpgp_init: '${before_counters}'"
[ "$(printf '%s\n' "${before_fprs}" | grep -c .)" = 3 ] || fail "no three keys on the card before the reset"
echo "ok: the card is off its defaults"

# 2. without --yes and without a terminal: refused, nothing changed
output="$(sca security_key openpgp_reset --device "${serial}" 2>&1 </dev/null)" &&
  fail "openpgp_reset without --yes exits 0: ${output}"
[[ "${output}" == *"nothing was changed; rerun with --yes"* ]] || fail "without --yes: message: ${output}"
[ "$(counters)" = "${before_counters}" ] || fail "without --yes: counters changed to '$(counters)'"
[ "$(ykman_fprs)" = "${before_fprs}" ] || fail "without --yes: the keys changed"
echo "ok: without --yes nothing was changed"

# 3. with --yes: the applet is reset, and the next steps fit
output="$(sca security_key openpgp_reset --yes --device "${serial}" 2>&1 </dev/null)" ||
  fail "openpgp_reset --yes: ${output}"
echo "${output}"
[ "$(counters)" = "3 0 3" ] || fail "after the reset: counters '$(counters)', not '3 0 3'"
[ -z "$(ykman_fprs)" ] || fail "after the reset: keys on the card: $(ykman_fprs)"
[[ "${output}" =~ "signature key:      "[0-9A-F]{40} ]] || fail "the fingerprints were not shown before the reset"
[[ "${output}" == *"openpgp_init --device ${serial}"* ]] || fail "no openpgp_init step"
[[ "${output}" == *"to_card --from-backup --fingerprint ${fpr} --device ${serial}"*"(backup: ${HOME}/.sca/keys/openpgp/${fpr})"* ]] ||
  fail "the to_card step does not name the backup"
[[ "${output}" == *"use_card --device ${serial}"* ]] || fail "no use_card step"
[[ "${output}" == *"openpgp_key touch --device ${serial} sig on"* ]] || fail "no touch step for sig on"
echo "ok: the applet is reset, and the next steps name the backup and the touch policy"

# 4. the card is usable again: openpgp_init on the factory defaults
output="$(sca security_key openpgp_init --device "${serial}" \
  --user-pin-file "${pins}/user2" --admin-pin-file "${pins}/admin2" 2>&1 </dev/null)" ||
  fail "openpgp_init after the reset: ${output}"
ykpgp access change-pin --pin hw-user-444 --new-pin hw-user-444 >/dev/null 2>&1 ||
  fail "the user PIN set after the reset is rejected"
echo "ok: openpgp_init works after the reset"

# 5. the applet is reset on exit
echo "all checks passed"
