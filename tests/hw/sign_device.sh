#!/bin/bash
################################################################################
# on a real yubikey: the signing commands sign with the key they name (#255).
# a software ca issues a subca whose key is in slot 9c (pin policy once, touch
# policy never). then, through ykcs11 with the token named by serial:
#   - create csr subca signs with the configured security_key_id;
#   - approve --device SERIAL user signs a certificate that chains to the ca;
#   - create crl --device SERIAL subca signs a crl that verifies;
#   - approve --device 1 user is refused, and no pin is tried: the pin retry
#     counter is unchanged;
#   - approve --device SERIAL user, with the user on a security key that is
#     not attached, succeeds and notes that the upload was skipped (#299).
#   - upload checks what the slot holds (#306): a second subca key is refused
#     without --force, and 9c keeps its key; with 9a holding another key than
#     the user's, approve --device SERIAL user succeeds, notes that the
#     certificate was not uploaded and leaves 9a without one, and upload
#     --force user crt is refused.
# the broker sees one key, so refusing two keys with none chosen is covered
# offline only (tests/test_sign_device.sh).
#
# this RESETS the PIV application of the key: run it only through the fixture
# broker, against a test key:
#   yubikey-fixture run tests/hw/sign_device.sh "$(git rev-parse HEAD)" 4
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

echo "openssl: $(openssl version 2>&1)"
echo "ykman: $(ykman --version 2>&1 | head -n 1)"

build_sca
sca() {
  bash "${SCA_BUILD}/build/sca.sh" -d "$@"
}
work="$(exec_dir sign_device)" || exit 1

# step NAME COMMAND... - run an sca command, show its output, stop if it fails
step() {
  local name="$1"
  shift
  echo "== ${name}"
  "$@" 2>&1 | tee "${work}/out"
  [ "${PIPESTATUS[0]}" -eq 0 ] || fail "${name}"
}

# the pin tries left, as ykman prints them (e.g. 3/3)
pin_tries() {
  yk piv info | awk -F': *' 'tolower($1) ~ /pin tries remaining/ { print $2; exit }'
}

yk piv reset -f >/dev/null || fail "piv reset"

step "config create all" sca config create all
step "config set ca" sca config set ca test "Test Inc"
step "config set subca" sca config set subca ops Aharon Haravon Aharon A.H.
step "config set user" sca config set user alice Aharon Haravon Aharon A.H.
step "ca on disk" sca config set ca use_security_key false
step "user on disk" sca config set user use_security_key false
step "subca touch policy never" sca config set subca yubikey_touch_policy never
step "subca security_key_id" sca config set subca security_key_id "${YUBIKEY_FIXTURE_SERIAL}"

keys="$HOME/.sca/keys/test"
ca_crt="${keys}/test-ca-crt.pem"
subca_crt="${keys}/ops/test-ops-subca-crt.pem"
subca_crl="${keys}/ops/test-ops-subca-crl.pem"
user_crt="${keys}/ops/users/alice/test-ops-alice-crt.pem"

step "create key ca" sca create key ca
step "create csr ca" sca create csr ca
step "create crt ca" sca create crt ca
step "security_key init subca" sca security_key init subca
step "create key subca (uploads the key to 9c)" sca create key subca
# 9c was empty, and ykman says so: no warning that it could not be checked
grep -q "warning: could not check" "${work}/out" && fail "create key subca did not check 9c"
# move the key file away, so that only the security key can sign
mv "${keys}/ops/private/test-ops-subca-key.pem" "${work}/subca-key.pem" || \
  fail "moving the subca key file away"

# another key at the subca key path: uploading it over 9c is refused (#306)
subca_9c_pub="$(yk piv keys export 9c -)" || fail "exporting the 9c public key"
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-384 \
  -out "${keys}/ops/private/test-ops-subca-key.pem" 2>/dev/null || fail "making another subca key"
echo "== security_key upload subca key, 9c holds a key (must be refused)"
if sca security_key upload subca key > "${work}/out" 2>&1; then
  cat "${work}/out"
  fail "upload subca key over the key in 9c was not refused"
fi
cat "${work}/out"
grep -q "slot 9c of the security key ${YUBIKEY_FIXTURE_SERIAL} already holds a private key (ECCP384)" "${work}/out" || \
  fail "upload subca key over 9c: not the expected message"
[ "$(yk piv keys export 9c -)" = "${subca_9c_pub}" ] || fail "upload subca key changed the key in 9c"
rm -f "${keys}/ops/private/test-ops-subca-key.pem"
step "create csr subca (on the key, by security_key_id)" sca create csr subca
openssl req -verify -noout -in "${keys}/ops/test-ops-subca-csr.pem" || \
  fail "the subca csr signed on the key does not verify"
step "approve subca (signed by the ca on disk)" sca approve subca
grep -q "warning: could not check" "${work}/out" && fail "approve subca did not check 9c"

step "create key user" sca create key user
step "create csr user" sca create csr user

step "approve --device ${YUBIKEY_FIXTURE_SERIAL} user" \
  sca approve --device "${YUBIKEY_FIXTURE_SERIAL}" user
grep -q "token=YubiKey%20PIV%20%23${YUBIKEY_FIXTURE_SERIAL};" "$HOME/.sca/log" || \
  fail "approve did not name the key's token in the pkcs11 uri"
openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" "${user_crt}" || \
  fail "the user certificate signed on the key does not chain to the ca"

step "create crl --device ${YUBIKEY_FIXTURE_SERIAL} subca" \
  sca create crl --device "${YUBIKEY_FIXTURE_SERIAL}" subca
openssl crl -in "${subca_crl}" -noout -CAfile "${subca_crt}" -verify || \
  fail "the crl signed on the key does not verify"

tries_before="$(pin_tries)"
[ -n "${tries_before}" ] || fail "reading the pin tries left"
echo "== approve -f --device 1 user (must be refused)"
if sca approve -f --device 1 user > "${work}/out" 2>&1; then
  cat "${work}/out"
  fail "approve --device 1 was not refused"
fi
cat "${work}/out"
grep -q "no security key with serial '1' is attached" "${work}/out" || \
  fail "approve --device 1: not the expected message"
tries_after="$(pin_tries)"
echo "pin tries left: before ${tries_before}, after ${tries_after}"
[ "${tries_before}" = "${tries_after}" ] || fail "approve --device 1 spent a pin try"

# the user's key is configured but not attached (#299): approve signs on the
# test key, does not wait for the user's key, and says the upload was skipped
step "user on security key 1" sca config set user use_security_key true
step "user security_key_id 1" sca config set user security_key_id 1
step "approve -f --device ${YUBIKEY_FIXTURE_SERIAL} user (user key not attached)" \
  sca approve -f --device "${YUBIKEY_FIXTURE_SERIAL}" user
grep -q "note: user's security key (serial 1) is not attached" "${work}/out" || \
  fail "approve with the user's key not attached: no note"
grep -q "detected insertion\|security_key_wait_for" "${work}/out" && \
  fail "approve with the user's key not attached: waited for the user's key"
openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" "${user_crt}" || \
  fail "the user certificate approved without its key does not chain to the ca"

# the user's security_key_id names the test key, whose 9a holds another key
# than the user's (#306): approve signs on 9c, does not upload the user's
# certificate into 9a, and says why
subca_mgmt_key="$(cat "${keys}/ops/private/test-ops-subca-yubikey-key.txt")" || \
  fail "reading the subca management key"
yk piv keys generate -m "${subca_mgmt_key}" -a ECCP256 --pin-policy once --touch-policy never \
  9a "${work}/9a-pub.pem" >/dev/null || fail "generating a key in 9a"
step "user security_key_id ${YUBIKEY_FIXTURE_SERIAL}" \
  sca config set user security_key_id "${YUBIKEY_FIXTURE_SERIAL}"
step "approve -f --device ${YUBIKEY_FIXTURE_SERIAL} user (9a holds another key)" \
  sca approve -f --device "${YUBIKEY_FIXTURE_SERIAL}" user
grep -q "note: user's security key (serial ${YUBIKEY_FIXTURE_SERIAL}) holds a different key in slot 9a, so the certificate was not uploaded" "${work}/out" || \
  fail "approve with another key in 9a: no note"
openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" "${user_crt}" || \
  fail "the user certificate approved with another key in 9a does not chain to the ca"
yk piv certificates export 9a - >/dev/null 2>&1 && \
  fail "approve with another key in 9a put a certificate in 9a"
# the user's management key is the test key's, which the subca holds: upload
# reads it before the slot check refuses
(umask 077; printf '%s' "${subca_mgmt_key}" > "${keys}/ops/users/alice/private/test-ops-alice-yubikey-key.txt") || \
  fail "writing the user management key"
echo "== security_key upload --force user crt, 9a holds another key (must be refused)"
if sca security_key upload --force user crt > "${work}/out" 2>&1; then
  cat "${work}/out"
  fail "upload --force user crt for another key than 9a's was not refused"
fi
cat "${work}/out"
grep -q "is not for the key in slot 9a of the security key ${YUBIKEY_FIXTURE_SERIAL}" "${work}/out" || \
  fail "upload --force user crt: not the expected message"
yk piv certificates export 9a - >/dev/null 2>&1 && \
  fail "upload --force user crt put a certificate in 9a"

yk piv reset -f >/dev/null
echo "PASS"
