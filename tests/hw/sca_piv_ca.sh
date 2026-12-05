#!/bin/bash
# sca's PIV CA path on the test key: a software root CA, a sub-CA whose key sca
# puts in slot 9c (touch policy never), a service certificate the sub-CA signs
# through PKCS#11, security_key verify, and unblock_pin after the PIN is blocked.
# everything is done with sca's own commands, built from this commit.
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

started=${SECONDS}

# the signing path needs the pkcs11 engine and p11tool (create crt) on top of
# what lib.sh needs
openssl engine pkcs11 -t > /dev/null 2>&1 \
  || skip "the pkcs11 engine (libengine-pkcs11-openssl) is not in the test image"
command -v p11tool > /dev/null || skip "p11tool is not in the test image"

build_sca

HOME="$(mktemp -d /tmp/sca-home.XXXXXX)" || fail "setup: no HOME folder"
export HOME
unset sca_conf_folder config_file conventions_file demo_folder verbosity

# the built sca with stdin closed, so a prompt fails instead of waiting, and a
# bound, so a hang shows up as a FAIL line before the broker's step timeout
sca() {
  timeout -k 5 60 bash "${SCA_BUILD}/build/sca.sh" "$@" < /dev/null
}

# step NAME ARGS... - run sca ARGS; on failure print its output and fail as NAME
step() {
  local name=$1 output status
  shift
  output="$(sca "$@" 2>&1)"
  status=$?
  [ "${status}" -eq 0 ] && return 0
  printf '%s\n' "${output}" >&2
  [ "${status}" -eq 124 ] && fail "${name}: sca $* timed out after 60 s"
  fail "${name}: sca $* exited ${status}"
}

# verify NAME - sca security_key verify subca must exit 0 and say SUCCESS
verify() {
  local output
  output="$(sca security_key verify "${device[@]}" subca 2>&1)" && grep -q SUCCESS <<< "${output}" \
    && return 0
  printf '%s\n' "${output}" >&2
  fail "$1: sca security_key verify ${device[*]} subca did not sign"
}

# pin_tries - the PIN retries left on the test key, from ykman piv info
pin_tries() {
  yk piv info | sed -n 's/^PIN tries remaining: *\([0-9]*\).*/\1/Ip'
}

device=(--device "${YUBIKEY_FIXTURE_SERIAL}")
keys="${HOME}/.sca/keys/test"
ca_crt="${keys}/test-ca-crt.pem"
subca_crt="${keys}/ops/test-ops-subca-crt.pem"
subca_key="${keys}/ops/private/test-ops-subca-key.pem"
subca_pin_file="${keys}/ops/private/test-ops-subca-yubikey-pin.txt"
service_crt="${keys}/ops/services/web/test-ops-web-crt.pem"

echo "== reset PIV on the test key"
yk piv reset -f > /dev/null || fail "reset: ykman piv reset"

echo "== config"
step config config create all
step config config set ca test "Test Inc"
step config config set subca ops Aharon Haravon Aharon A.H.
step config config set service service web
step config config set ca use_security_key false
step config config set subca use_security_key true
step config config set subca security_key_type yubikey
step config config set subca security_key_id "${YUBIKEY_FIXTURE_SERIAL}"
step config config set subca pkcs11_id 02
step config config set subca yubikey_slot 9c
# the default is always: never also shows that sca applies the configured policy
step config config set subca yubikey_touch_policy never

echo "== root CA (software)"
step "root CA" create key ca
step "root CA" create csr ca
step "root CA" create crt ca

echo "== sub-CA on the test key"
# 'piv reset' above left the applet on the factory management key (mgmt_key in
# lib.sh), which security_key init reads from stdin before it sets a random
# pin, puk and management key. the sca() wrapper closes stdin, so this call
# feeds it.
output="$(printf '%s\n' "${mgmt_key}" \
  | timeout -k 5 60 bash "${SCA_BUILD}/build/sca.sh" security_key init "${device[@]}" subca 2>&1)" || {
  printf '%s\n' "${output}" >&2
  fail "security_key init: sca security_key init ${device[*]} subca exited non-zero"
}
# create key uploads the key to 9c, approve uploads the certificate
step "sub-CA key" create key subca
# from here on the sub-CA key exists only on the test key, so the CSR and
# everything the sub-CA signs below can only have been signed by the token
mv "${subca_key}" /tmp/subca-key.pem || fail "sub-CA key: moving the key file away"
step "sub-CA csr" create csr subca
step "sub-CA crt" approve subca
key_info="$(yk piv keys info 9c 2>&1)" || { printf '%s\n' "${key_info}" >&2; fail "sub-CA key: no key in slot 9c"; }
grep -qiE '^touch[^:]*: *never' <<< "${key_info}" \
  || { printf '%s\n' "${key_info}" >&2; fail "sub-CA key: slot 9c touch policy is not NEVER"; }
grep -qi '^algorithm: *eccp384' <<< "${key_info}" \
  || { printf '%s\n' "${key_info}" >&2; fail "sub-CA key: slot 9c is not an ECCP384 key"; }
yk piv certificates export 9c /tmp/9c-crt.pem > /dev/null 2>&1 \
  || fail "sub-CA crt: no certificate in slot 9c"
[ "$(openssl x509 -in /tmp/9c-crt.pem -noout -fingerprint -sha256)" = \
  "$(openssl x509 -in "${subca_crt}" -noout -fingerprint -sha256)" ] \
  || fail "sub-CA crt: the certificate in slot 9c is not the sub-CA certificate"
output="$(openssl verify -CAfile "${ca_crt}" "${subca_crt}" 2>&1)" \
  || { printf '%s\n' "${output}" >&2; fail "sub-CA crt: the certificate does not chain to the CA"; }

echo "== service, signed by the sub-CA on the test key"
step "service key" create key service
step "service csr" create csr service
# a wrong PIN first: approve must fail with an error, not hang or sign
cp "${subca_pin_file}" /tmp/subca-pin.txt || fail "approve service: saving the PIN file"
wrong_pin=000000
[ "$(cat "${subca_pin_file}")" = "${wrong_pin}" ] && wrong_pin=111111
printf '%s' "${wrong_pin}" > "${subca_pin_file}"
if output="$(sca approve service 2>&1)"; then
  fail "approve service: succeeded with a wrong PIN in the PIN file"
fi
[ -s "${service_crt}" ] && fail "approve service: wrote a certificate with a wrong PIN"
echo "with a wrong PIN, sca approve service failed as it should:"
printf '%s\n' "${output}" | sed 's/^/  /'
if [ -e "${service_crt}" ]; then
  echo "note: the failed approve left an empty ${service_crt##*/}; removing it"
  rm -f "${service_crt}"
fi
cp /tmp/subca-pin.txt "${subca_pin_file}" || fail "approve service: restoring the PIN file"
step "approve service" approve service
[ -s "${service_crt}" ] || fail "approve service: no service certificate"
output="$(openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" "${service_crt}" 2>&1)" \
  || { printf '%s\n' "${output}" >&2; fail "approve service: the service certificate does not chain to the sub-CA"; }
echo "${output}"

echo "== security_key verify"
verify verify

echo "== block the PIN, then unblock_pin"
for _ in 1 2 3 4 5; do
  [ "$(pin_tries)" = 0 ] && break
  yk piv access change-pin -P "${wrong_pin}" -n "${wrong_pin}" > /dev/null 2>&1
done
[ "$(pin_tries)" = 0 ] || fail "block PIN: $(yk piv info | grep -i 'pin tries')"
echo "PIN blocked: $(yk piv info | grep -i 'pin tries')"
if output="$(sca security_key verify "${device[@]}" subca 2>&1)"; then
  fail "verify with a blocked PIN: succeeded"
fi
echo "with the PIN blocked, verify failed as it should:"
printf '%s\n' "${output}" | sed 's/^/  /'
step "unblock_pin" security_key unblock_pin "${device[@]}" subca
[ "$(pin_tries)" = 3 ] || fail "unblock_pin: $(yk piv info | grep -i 'pin tries')"
verify "verify after unblock_pin"

# leave the key at its factory PIN, PUK and management key for the next test
yk piv reset -f > /dev/null || fail "cleanup: ykman piv reset"
echo "took $((SECONDS - started)) s"
echo "PASS"
