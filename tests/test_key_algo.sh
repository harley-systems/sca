#!/bin/bash
# key algorithm: <entity>_algo picks the algorithm of the entity's key. a new
# config defaults to ec p-384 for the ca and sub-ca and ec p-256 for the rest;
# a config from before *_algo stays rsa; rsa runs exactly the genrsa command it
# always did; ec, ed25519 and (with openssl 3.5) ml-dsa keys must issue and
# verify; and every combination that can't work (a yubikey with a non-piv
# algorithm, pkcs1 with a non-rsa key, ml-dsa without openssl support, unknown
# values) must be refused before anything is created or saved.
#
# no security key is used: the tools that could reach one are stubbed as
# exported shell functions that record the call and fail.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

key_tools_log="${HOME}/key-tools.log"
: > "${key_tools_log}"
# shellcheck disable=SC2317 # the stubs are called by sca
{
  ykman() { echo "ykman $*" >> "${key_tools_log}"; return 1; }
  yubico-piv-tool() { echo "yubico-piv-tool $*" >> "${key_tools_log}"; return 1; }
  pkcs11-tool() { echo "pkcs11-tool $*" >> "${key_tools_log}"; return 1; }
  p11tool() { echo "p11tool $*" >> "${key_tools_log}"; return 1; }
  gpg() { echo "gpg $*" >> "${key_tools_log}"; return 1; }
}
export key_tools_log
export -f ykman yubico-piv-tool pkcs11-tool p11tool gpg

config="${HOME}/.sca/config/sca.config"
conventions="${HOME}/.sca/config/sca.conventions"

# run_sca - the built sca with stdin closed, so a prompt fails instead of
# waiting, and a timeout, so a hang fails fast
run_sca() {
  timeout -k 5 60 bash "${SCA}" "$@" < /dev/null
}

# step ARGS... - run sca ARGS; on failure report it and stop the file
step() {
  local output status
  output="$(run_sca "$@" 2>&1)"
  status=$?
  [ "${status}" -eq 0 ] && return 0
  fail "sca $* exited ${status}"
  [ -n "${output}" ] && echo "${output}" >&2
  test_done
}

# refused PATTERN ARGS... - sca ARGS must exit 1 with PATTERN in its output
refused() {
  local pattern="$1" output status
  shift
  output="$(run_sca "$@" 2>&1)"
  status=$?
  assert_eq 1 "${status}" "exit status of sca $*"
  grep -q -- "${pattern}" <<< "${output}" \
    || fail "sca $* did not say '${pattern}': ${output}"
}

# key_type FILE - the first line of openssl's text dump of a private key
key_type() {
  openssl pkey -in "$1" -noout -text 2>&1 | head -n 1
}

step config create all
step config set ca test "Test Inc"
step config set subca ops Aharon Haravon Aharon A.H.
step config set service service web
step config set ca use_security_key false
step config set subca use_security_key false

keys="${HOME}/.sca/keys/test"
ca_key="${keys}/private/test-ca-key.pem"
ca_crt="${keys}/test-ca-crt.pem"
subca_key="${keys}/ops/private/test-ops-subca-key.pem"
subca_crt="${keys}/ops/test-ops-subca-crt.pem"
service_dir="${keys}/ops/services/web"
service_key="${service_dir}/private/test-ops-web-key.pem"
service_crt="${service_dir}/test-ops-web-crt.pem"

# a new config: ec-p384 for the ca and sub-ca, ec-p256 for the rest
for entity in ca subca; do
  grep -qx "export ${entity}_algo_default=ec-p384" "${config}" \
    || fail "${entity}_algo_default is not ec-p384 in sca.config"
done
for entity in service host user; do
  grep -qx "export ${entity}_algo_default=ec-p256" "${config}" \
    || fail "${entity}_algo_default is not ec-p256 in sca.config"
done

# unknown values, and ec without a curve, are refused and not saved
before_config="$(cat "${config}")"
refused "unsupported key algorithm" config set service algo dsa
refused "unsupported key algorithm" config set service algo 'rsa;touch pwned'
refused "ec-p256" config set service algo ec
assert_eq "${before_config}" "$(cat "${config}")" "config file after refused algo values"

# a yubikey (piv) can't hold an ed25519 key: config set refuses the algorithm
# while use_security_key is true, and use_security_key while the algorithm is
# ed25519, and saves neither
step config set service use_security_key true
refused "YubiKey PIV" config set service algo ed25519
step config set service use_security_key false
step config set service algo ed25519
refused "YubiKey PIV" config set service use_security_key true
assert_eq "export service_use_security_key_default=false" \
  "$(grep '^export service_use_security_key_default=' "${config}")" \
  "service_use_security_key_default after a refused change"
step config set service algo ec-p256

# and create key refuses it too (a hand-edited config), before creating
# anything or calling a security key tool
sed -i -e 's/^export service_use_security_key_default=.*/export service_use_security_key_default=true/' \
  -e 's/^export service_algo_default=.*/export service_algo_default=ed25519/' "${config}"
refused "YubiKey PIV" create key service
[ -e "${service_dir}" ] && fail "create key left ${service_dir} behind"
assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"
sed -i -e 's/^export service_use_security_key_default=.*/export service_use_security_key_default=false/' \
  -e 's/^export service_algo_default=.*/export service_algo_default=ec-p256/' "${config}"

# ml-dsa needs openssl 3.5: without it, it is refused naming the version
if openssl list -signature-algorithms 2>/dev/null | grep -qi "ML-DSA-65"; then
  have_ml_dsa=true
else
  have_ml_dsa=false
  refused "needs OpenSSL 3.5 or newer; this system has OpenSSL" config set service algo ml-dsa-65
  refused "needs OpenSSL 3.5 or newer" config set service algo ML-DSA-65
fi

# an ed25519 root ca: pkcs1 is refused up front, the configured bits are
# ignored with a warning, and the certificate is ed25519
step config set ca bits 4096
step config set ca algo ED25519
refused "pkcs1 is an RSA-only format" create key --format pkcs1 ca
[ -e "${keys}" ] && fail "a refused create key left ${keys} behind"
output="$(run_sca create key ca 2>&1)" || fail "sca create key ca failed: ${output}"
grep -q "ca_bits (4096) is ignored: ed25519 keys have a fixed size" <<< "${output}" \
  || fail "no warning that ca_bits is ignored: ${output}"
assert_eq "ED25519 Private-Key:" "$(key_type "${ca_key}")" "ca key type"
assert_eq "-----BEGIN PRIVATE KEY-----" "$(head -n 1 "${ca_key}")" "ca key is pkcs8"
step create csr ca
step create crt ca
grep -q "Public Key Algorithm: ED25519" <<< "$(run_sca display crt ca 2>&1)" \
  || fail "sca display crt ca does not show an ED25519 public key"

# an ec chain under it: a p-384 sub-ca and a p-256 service through approve
step config set subca algo ec-p384
step config set service algo ec-p256
step create key subca
step create csr subca
step approve subca
step create key service
step create csr service
step approve service
assert_eq "Private-Key: (384 bit)" "$(key_type "${subca_key}")" "sub-ca key type"
grep -q "NIST CURVE: P-384" <<< "$(openssl pkey -in "${subca_key}" -noout -text)" \
  || fail "sub-ca key is not on P-384"
grep -q "NIST CURVE: P-256" <<< "$(openssl pkey -in "${service_key}" -noout -text)" \
  || fail "service key is not on P-256"
assert_succeeds openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" "${service_crt}"
assert_succeeds openssl verify -purpose sslserver -CAfile "${ca_crt}" \
  -untrusted "${subca_crt}" "${service_crt}"

# a default user key is ec p-256: --format pkcs1 is refused before anything
# is created, and the unchanged user_bits is ignored without a warning
user_dir="${keys}/ops/users/aharon"
user_key="${user_dir}/private/test-ops-aharon-key.pem"
refused "pkcs1 is an RSA-only format; 'ec-p256' keys" create key --format pkcs1 user
[ -e "${user_dir}" ] && fail "a refused create key left ${user_dir} behind"
output="$(run_sca create key user 2>&1)" || fail "sca create key user failed: ${output}"
grep -q "is ignored" <<< "${output}" \
  && fail "default user key warned about the shipped user_bits: ${output}"
grep -q "NIST CURVE: P-256" <<< "$(openssl pkey -in "${user_key}" -noout -text)" \
  || fail "default user key is not on P-256"

# bits outside 2048..16384, or not a whole number, are refused and not saved
before_bits="$(grep '^export user_bits_default=' "${config}")"
for bits in abc 1024 2047 16385 "" 02048 +3072 99999999999999999999; do
  refused "from 2048 to 16384" config set user bits "${bits}"
done
assert_eq "${before_bits}" "$(grep '^export user_bits_default=' "${config}")" \
  "user_bits_default after refused bits values"

# bits the user changed are ignored by an ec key with a warning
step config set user bits 4096
output="$(run_sca create key --force user 2>&1)" \
  || fail "sca create key --force user failed: ${output}"
grep -q "user_bits (4096) is ignored: ec-p256 keys have a fixed size" <<< "${output}" \
  || fail "no warning that the changed user_bits is ignored: ${output}"

# rsa is set back with algo rsa and bits 3072: create key runs exactly the
# genrsa command it always did, with no warning, and pkcs1 works again
step config set user algo rsa
step config set user bits 3072
output="$(run_sca -v create key --force --format pkcs1 user 2>&1)" \
  || fail "sca create key user as rsa failed: ${output}"
grep -q "is ignored" <<< "${output}" && fail "rsa user key warned about bits: ${output}"
grep -qxF "2> /dev/null openssl genrsa -out ${user_key} 3072" "${HOME}/.sca/log" \
  || fail "create key user did not run the rsa genrsa command"
assert_eq "Private-Key: (3072 bit, 2 primes)" "$(key_type "${user_key}")" "rsa user key type"
assert_eq "-----BEGIN RSA PRIVATE KEY-----" "$(head -n 1 "${user_key}")" "rsa user key is pkcs1"

# a config and conventions file from before *_algo: keys are rsa at the
# saved bits, with no warning, and config set adds the missing line once
sed -i '/_algo_default=/d' "${config}"
sed -i '/_algo=/d' "${conventions}"
host_key="${keys}/ops/hosts/black/private/test-ops-black-key.pem"
output="$(run_sca create key host 2>&1)" || fail "sca create key host failed: ${output}"
grep -q "is ignored" <<< "${output}" && fail "old config host key warned about bits: ${output}"
assert_eq "Private-Key: (2048 bit, 2 primes)" "$(key_type "${host_key}")" "old config host key"
step config set host algo ec-p256
step config set host algo ec-p384
assert_eq "export host_algo_default=ec-p384" "$(grep '_algo_default=' "${config}")" \
  "host_algo_default added once to an old config"
step create key --force host
grep -q "NIST CURVE: P-384" <<< "$(openssl pkey -in "${host_key}" -noout -text)" \
  || fail "host key on an old config is not on P-384"

# with openssl 3.5, a full ml-dsa chain issues and verifies, and has no ssh
# form
if [ "${have_ml_dsa}" = true ]; then
  step config create --recreate all
  step config set ca pq "PQ Inc"
  step config set subca ops Aharon Haravon Aharon A.H.
  step config set service service web
  step config set ca use_security_key false
  step config set subca use_security_key false
  for entity in ca subca service; do
    step config set "${entity}" algo ml-dsa-65
  done
  step create key ca
  step create csr ca
  step create crt ca
  step create key subca
  step create csr subca
  step approve subca
  step create key service
  step create csr service
  # approve's stderr is kept: the bundle must be built without tar errors
  approve_err="$(run_sca approve service 2>&1 >/dev/null)" \
    || fail "sca approve service (ml-dsa) failed: ${approve_err}"
  grep -q "tar:" <<< "${approve_err}" \
    && fail "approve service (ml-dsa) printed tar errors: ${approve_err}"
  pq="${HOME}/.sca/keys/pq"
  pq_service_dir="${pq}/ops/services/web"
  pq_service_crt="${pq_service_dir}/pq-ops-web-crt.pem"
  assert_succeeds openssl verify -CAfile "${pq}/pq-ca-crt.pem" \
    -untrusted "${pq}/ops/pq-ops-subca-crt.pem" "${pq_service_crt}"
  grep -q "Public Key Algorithm: ML-DSA-65" \
    <<< "$(openssl x509 -in "${pq_service_crt}" -noout -text)" \
    || fail "service certificate is not ML-DSA-65"
  [ -e "${pq_service_dir}/pq-ops-web-pub.ssh" ] \
    && fail "an ml-dsa key got an ssh public key file"
  # the bundle has the crt and pub of the ca, sub-ca and service, and no
  # ssh public key
  assert_eq "pq/ops/pq-ops-subca-crt.pem
pq/ops/pq-ops-subca-pub.pem
pq/ops/services/web/pq-ops-web-crt.pem
pq/ops/services/web/pq-ops-web-pub.pem
pq/pq-ca-crt.pem
pq/pq-ca-pub.pem" "$(tar tzf "${HOME}/.sca/transfer/pq-ops-web-crt.pem.tgz" 2>&1 | sort)" \
    "members of the ml-dsa service bundle"
else
  echo "  skip: $(openssl version | cut -d ' ' -f 1-2) has no ML-DSA, the ml-dsa chain is not checked"
fi

# a fresh config: no entity's key warns about the shipped bits, and the
# whole range of bits is accepted and saved
step config create --recreate all
step config set ca fresh "Fresh Inc"
step config set subca ops Aharon Haravon Aharon A.H.
step config set service service web
step config set ca use_security_key false
step config set subca use_security_key false
for entity in ca subca service host user; do
  output="$(run_sca create key "${entity}" 2>&1)" \
    || fail "sca create key ${entity} on a fresh config failed: ${output}"
  grep -q "is ignored" <<< "${output}" \
    && fail "fresh ${entity} key warned about the shipped bits: ${output}"
  [ "${entity}" = ca ] && { step create csr ca; step create crt ca; }
  [ "${entity}" = subca ] && { step create csr subca; step approve subca; }
done
for bits in 2048 3072 4096 16384; do
  step config set service bits "${bits}"
  assert_eq "export service_bits_default=${bits}" \
    "$(grep '^export service_bits_default=' "${config}")" "saved service bits ${bits}"
done

# nothing tried to reach a security key
assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
