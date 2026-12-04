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
step "config set subca" sca config set subca subca ops
step "config set user" sca config set user user alice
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
# move the key file away, so that only the security key can sign
mv "${keys}/ops/private/test-ops-subca-key.pem" "${work}/subca-key.pem" || \
  fail "moving the subca key file away"
step "create csr subca (on the key, by security_key_id)" sca create csr subca
openssl req -verify -noout -in "${keys}/ops/test-ops-subca-csr.pem" || \
  fail "the subca csr signed on the key does not verify"
step "approve subca (signed by the ca on disk)" sca approve subca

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

yk piv reset -f >/dev/null
echo "PASS"
