#!/bin/bash
################################################################################
# on a real yubikey: sca security_key fido2_credentials list reads the FIDO2
# credentials with the real ykman's --csv output, with the PIN from a file,
# and lists as many as ykman does, ssh:sca-hwtest among them when it is there;
# delete refuses a prefix that matches nothing, and changes nothing. no touch
# is needed.
#
# it never deletes a credential (ssh:sca-hwtest must survive for
# fido2_ssh_restore_sign.sh), never resets FIDO2 and never changes the PIN.
# it skips (exit 77) when no FIDO2 PIN is set or fewer than 4 retries are
# left, and, after the other checks passed, when the test key has no
# ssh:sca-hwtest credential (optional, see CONTRIBUTING.md; the skip is the
# expected result without it).
#
#   yubikey-fixture run tests/hw/fido2_credentials.sh "$(git rev-parse HEAD)" 4

# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

application=sca-hwtest

echo "ykman: $(ykman --version 2>&1 | head -n 1)"

# a FIDO2 lockout takes a reset, and a reset takes a touch: never be the test
# that spends the last retries
fido_info="$(yk fido info 2>&1)" || fail "ykman fido info: ${fido_info}"
echo "== ykman fido info"
echo "${fido_info}"
! printf '%s\n' "${fido_info}" | grep -qiE 'PIN.*not set' || \
  skip "no FIDO2 PIN is set (optional setup, see CONTRIBUTING.md#optional-a-fido2-ssh-credential-for-the-fido2-tests)"
retries() {
  yk fido info 2>/dev/null | sed -n 's/.*PIN.*[^0-9]\([0-9][0-9]*\) attempt.*/\1/p' | head -n 1
}
retries_before="$(retries)"
[ -n "${retries_before}" ] || fail "no 'N attempt(s) remaining' for the PIN in ykman fido info"
[ "${retries_before}" -ge 4 ] || \
  skip "only ${retries_before} FIDO2 PIN retries are left (at least 4 needed): check the PIN" \
    "by hand before a lockout, which needs a touch to reset"
# after every use of the PIN: a right PIN puts the counter back to 8, so it may
# go up but never down
check_retries() {
  local retries_after
  retries_after="$(retries)"
  [ "${retries_after:-0}" -ge "${retries_before}" ] || \
    fail "the FIDO2 PIN retries went from ${retries_before} to ${retries_after}: fido2_pin in" \
      "tests/hw/lib.sh is not the test key's PIN"
}

# --- sca, with its own empty HOME (it needs no config), and the PIN in a
# mode-600 file, never on a command line or in the output
umask 077
build_sca
work="$(exec_dir fido2-credentials)" || exit 1
trap 'rm -rf "${work}"' EXIT
export HOME="${work}/home"
mkdir -p "${HOME}"
printf '%s\n' "${fido2_pin}" > "${work}/pin"

# --- what ykman itself lists, to compare with: its CSV has one header row,
# then one row per credential (no field here holds a line break)
echo "== ykman fido credentials list --csv"
csv="$(timeout 30 ykman --device "${YUBIKEY_FIXTURE_SERIAL}" fido credentials list --csv \
  <"${work}/pin" 2>&1)"
rc=$?
check_retries
[ ${rc} -ne 124 ] || fail "ykman waited for the PIN on a terminal"
[ ${rc} -eq 0 ] || fail "ykman fido credentials list --csv exited ${rc}: ${csv}"
printf '%s\n' "${csv}" | tr -d '\r' | sed -n 1p
header="$(printf '%s\n' "${csv}" | tr -d '\r' | sed -n 1p)"
case ",${header}," in
  *,credential_id,*rp_id,* ) ;;
  * ) fail "ykman's CSV header has no credential_id and rp_id columns: '${header}'" ;;
esac
expected="$(printf '%s\n' "${csv}" | tr -d '\r' | awk 'NR > 1 && NF' | wc -l | tr -d ' ')"
echo "ykman lists ${expected} credential(s)"

# --- sca security_key fido2_credentials list
echo "== sca security_key fido2_credentials list"
out="$(timeout 60 bash "${SCA_BUILD}/build/sca.sh" security_key fido2_credentials list \
  --device "${YUBIKEY_FIXTURE_SERIAL}" --pin-file "${work}/pin" </dev/null 2>&1)"
rc=$?
echo "${out}"
list_out="${out}"
check_retries
[ ${rc} -ne 124 ] || fail "list waited for input"
[ ${rc} -eq 0 ] || fail "list exited ${rc}"
if [ "${expected}" -eq 0 ]; then
  grep -q "^no passkeys or resident SSH keys on the YubiKey ${YUBIKEY_FIXTURE_SERIAL}\.$" <<<"${out}" || \
    fail "list does not say the key has no credentials"
else
  grep -q "^${expected} passkey(s) and resident SSH key(s) on the YubiKey ${YUBIKEY_FIXTURE_SERIAL}:$" <<<"${out}" || \
    fail "list does not count the ${expected} credential(s) ykman lists"
fi
if printf '%s\n' "${fido_info}" | grep -q 'Credential storage remaining'; then
  grep -q "^room for [0-9][0-9]* more on the key\.$" <<<"${out}" || \
    fail "ykman fido info says how many more fit, and list does not"
fi
grep -q "${fido2_pin}" <<<"${out}" && fail "the PIN is in list's output"

# --- delete: a prefix that matches no credential is refused, nothing changes.
# -f, so it gets as far as matching the prefix without a terminal
prefix=0
while printf '%s\n' "${csv}" | tr -d '\r' | awk -F, -v p="${prefix}" 'NR > 1 && index($1, p) == 1 { f = 1 } END { exit !f }'; do
  prefix="${prefix}0"
done
echo "== sca security_key fido2_credentials delete -f ${prefix}"
out="$(timeout 60 bash "${SCA_BUILD}/build/sca.sh" security_key fido2_credentials delete \
  --device "${YUBIKEY_FIXTURE_SERIAL}" --pin-file "${work}/pin" -f "${prefix}" </dev/null 2>&1)"
rc=$?
echo "${out}"
check_retries
[ ${rc} -ne 0 ] || fail "delete of a prefix that matches nothing exited 0"
grep -q "no credential ID on the YubiKey ${YUBIKEY_FIXTURE_SERIAL} starts with '${prefix}'.*nothing was deleted" <<<"${out}" || \
  fail "delete does not say that nothing matched"
after="$(timeout 30 ykman --device "${YUBIKEY_FIXTURE_SERIAL}" fido credentials list --csv \
  <"${work}/pin" 2>/dev/null | tr -d '\r' | awk 'NR > 1 && NF' | wc -l | tr -d ' ')"
check_retries
[ "${after}" = "${expected}" ] || fail "the key had ${expected} credential(s), and has ${after} after the refused delete"

# --- ssh:sca-hwtest, as a whole field, so ssh:sca-hwtest2 is not it
if ! printf '%s\n' "${csv}" | tr -d '\r' | awk -F, -v rp="ssh:${application}" \
    'NR > 1 && $2 == rp { found = 1 } END { exit !found }'; then
  skip "list and the delete refusal passed, but there is no ssh:${application} credential" \
    "on the test key to find (optional; creating one needs a touch, see CONTRIBUTING.md#touch-is-never-tested)"
fi
grep -qE "^  [0-9a-f]{8,}  ssh:${application}( |$)" <<<"${list_out}" || \
  fail "list does not show ssh:${application}"

echo "PASS (${expected} credential(s), ssh:${application} listed)"
