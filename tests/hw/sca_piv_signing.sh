#!/bin/bash
# sca's hardware signing path on the test key, for a root CA held on the key
# (#234): sca puts the CA key in slot 82 (pkcs11 id 05) and the sub-CA key in
# slot 9c (pkcs11 id 02), both touch policy never, and then signs everything
# through the pkcs11 engine:
#
#   create key ca -> create csr ca -> openssl req -verify -> create crt ca
#   create key subca -> create csr subca -> approve subca (signed by the CA key)
#   create key service -> create csr service -> approve service (signed by the
#   sub-CA key)
#
# once with ca_algo=ec-p384 (the default) and once with ca_algo=rsa. a CSR is
# made before its slot holds a certificate, which is the state opensc-pkcs11
# hides a key in: this is what fails when the engine is given that module.
# everything is done with sca's own commands, built from this commit.
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

started=${SECONDS}

# the signing path needs the pkcs11 engine, p11tool (create crt) and hexdump
# (security_key init) on top of what lib.sh needs
openssl engine pkcs11 -t > /dev/null 2>&1 \
  || skip "the pkcs11 engine (libengine-pkcs11-openssl) is not in the test image"
for tool in p11tool hexdump; do
  command -v "${tool}" > /dev/null || skip "${tool} is not in the test image"
done

# /src is read-only and docker mounts /tmp noexec (make runs scripts/build-help.sh
# directly), so build a copy under /state
build="$(mktemp -d /state/sca-build.XXXXXX)" || fail "build: no build folder under /state"
cp -r /src/. "${build}" || fail "build: copying /src"
make_output="$(make -C "${build}" 2>&1)" || { printf '%s\n' "${make_output}" >&2; fail "build: make"; }

# the built sca with stdin closed, so a prompt fails instead of waiting, and a
# bound, so a hang shows up as a FAIL line before the broker's step timeout
sca() {
  timeout -k 5 60 bash "${build}/build/sca.sh" "$@" < /dev/null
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

# check NAME COMMAND... - run COMMAND; on failure print its output and fail as NAME
check() {
  local name=$1 output
  shift
  output="$("$@" 2>&1)" && return 0
  printf '%s\n' "${output}" >&2
  fail "${name}"
}

# same_pubkey NAME SLOT CSR - fail as NAME unless CSR is for the key in SLOT
same_pubkey() {
  local name=$1 slot=$2 csr=$3
  yk piv keys export "${slot}" "/tmp/${slot}-pub.pem" > /dev/null 2>&1 \
    || fail "${name}: no key in slot ${slot}"
  [ "$(openssl req -in "${csr}" -noout -pubkey)" = "$(openssl pkey -pubin -in "/tmp/${slot}-pub.pem")" ] \
    || fail "${name}: the CSR is not for the key in slot ${slot}"
}

device=(--device "${YUBIKEY_FIXTURE_SERIAL}")

# run_chain ALGO - the whole chain on the test key with ca_algo=ALGO
run_chain() {
  local algo=$1
  HOME="$(mktemp -d /tmp/sca-home.XXXXXX)" || fail "setup: no HOME folder"
  export HOME
  unset sca_conf_folder config_file conventions_file demo_folder verbosity

  local keys="${HOME}/.sca/keys/test"
  local ca_key="${keys}/private/test-ca-key.pem"
  local ca_csr="${keys}/test-ca-csr.pem"
  local ca_crt="${keys}/test-ca-crt.pem"
  local subca_key="${keys}/ops/private/test-ops-subca-key.pem"
  local subca_csr="${keys}/ops/test-ops-subca-csr.pem"
  local subca_crt="${keys}/ops/test-ops-subca-crt.pem"
  local service_crt="${keys}/ops/services/web/test-ops-web-crt.pem"

  echo "== ca_algo=${algo}: reset PIV on the test key"
  yk piv reset -f > /dev/null || fail "reset: ykman piv reset"

  echo "== ca_algo=${algo}: config"
  step config config create all
  step config config set ca test "Test Inc"
  step config config set subca ops Aharon Haravon Aharon A.H.
  step config config set service service web
  step config config set ca algo "${algo}"
  local entity
  for entity in ca subca; do
    step config config set "${entity}" use_security_key true
    step config config set "${entity}" security_key_type yubikey
    step config config set "${entity}" security_key_id "${YUBIKEY_FIXTURE_SERIAL}"
    # nothing can touch the key. the pin policy is left at its default
    step config config set "${entity}" yubikey_touch_policy never
  done
  step config config set ca pkcs11_id 05
  step config config set subca pkcs11_id 02
  step config config set service use_security_key false

  echo "== ca_algo=${algo}: security_key init"
  # 'piv reset' above left the applet on the factory management key, which
  # security_key init reads from stdin before it sets a random pin, puk and
  # management key. the sca() wrapper closes stdin, so this call feeds it.
  local output
  output="$(printf '%s\n' "${mgmt_key}" \
    | timeout -k 5 60 bash "${build}/build/sca.sh" security_key init "${device[@]}" ca 2>&1)" || {
    printf '%s\n' "${output}" >&2
    fail "security_key init: sca security_key init ${device[*]} ca exited non-zero"
  }
  # the CA and the sub-CA share this one key, so they share its credentials
  local credential
  mkdir -p "${keys}/ops/private" || fail "security_key init: no sub-CA private folder"
  chmod 700 "${keys}/ops/private" || fail "security_key init: chmod on the sub-CA private folder"
  for credential in key pin puk; do
    cp "${keys}/private/test-ca-yubikey-${credential}.txt" \
      "${keys}/ops/private/test-ops-subca-yubikey-${credential}.txt" \
      || fail "security_key init: copying the ${credential} file for the sub-CA"
  done

  echo "== ca_algo=${algo}: root CA on the test key (slot 82)"
  step "CA key" create key ca
  # from here on the CA key exists only on the test key, so nothing below can
  # sign with the file instead
  mv "${ca_key}" /tmp/ca-key.pem || fail "CA key: moving the key file away"
  step "CA csr" create csr ca
  check "CA csr: openssl req -verify fails" openssl req -in "${ca_csr}" -noout -verify
  same_pubkey "CA csr" 82 "${ca_csr}"
  step "CA crt" create crt ca
  check "CA crt: the self-signed certificate does not verify" \
    openssl verify -CAfile "${ca_crt}" "${ca_crt}"
  echo "the CA certificate is $(openssl x509 -in "${ca_crt}" -noout -text \
    | sed -n 's/^ *Signature Algorithm: *//p' | head -n 1)-signed"

  echo "== ca_algo=${algo}: sub-CA on the test key (slot 9c), signed by the CA key"
  step "sub-CA key" create key subca
  mv "${subca_key}" /tmp/subca-key.pem || fail "sub-CA key: moving the key file away"
  step "sub-CA csr" create csr subca
  check "sub-CA csr: openssl req -verify fails" openssl req -in "${subca_csr}" -noout -verify
  same_pubkey "sub-CA csr" 9c "${subca_csr}"
  step "sub-CA crt" approve subca
  check "sub-CA crt: the certificate does not chain to the CA" \
    openssl verify -CAfile "${ca_crt}" "${subca_crt}"

  echo "== ca_algo=${algo}: service, signed by the sub-CA key"
  step "service key" create key service
  step "service csr" create csr service
  step "service crt" approve service
  [ -s "${service_crt}" ] || fail "service crt: no service certificate"
  check "service crt: the certificate does not chain to the sub-CA" \
    openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" "${service_crt}"
  echo "ca_algo=${algo}: the chain verifies"
}

run_chain ec-p384
run_chain rsa

echo "took $((SECONDS - started)) s"
echo "PASS"
