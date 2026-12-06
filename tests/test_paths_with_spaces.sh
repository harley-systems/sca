#!/bin/bash
# a config file or a HOME whose path contains a space works exactly as one
# without (#332): sca -c PATH and config load PATH use that file, and config
# create, config set, create key and create csr run without shell errors.
# the signing chain too (#429): create crt, approve, export p12 and request.
#
# software keys only; the security key tools are stubbed to fail, as in
# test_config_set_names.sh, so the run can never touch a real key.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

export HOME="${test_home}/home dir"
mkdir -p "${HOME}"

key_tools_log="${test_home}/key-tools.log"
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

err="${test_home}/stderr"

# step ARGS... - sca ARGS must exit 0 and write nothing to stderr. without
# ssh-keygen, create pub_ssh warns that it writes no ssh public key: that one
# warning is allowed
step() {
  local status=0
  timeout -k 5 60 bash "${SCA}" "$@" < /dev/null > /dev/null 2> "${err}" || status=$?
  [ "${status}" -eq 0 ] || fail "sca $* exited ${status}"
  if ! command -v ssh-keygen > /dev/null; then
    sed -i '/^warning: no ssh public key for .*ssh-keygen is not installed/d' "${err}"
  fi
  [ -s "${err}" ] && { fail "sca $* wrote to stderr:"; cat "${err}" >&2; }
}

# (a) a HOME with a space: the whole software ca flow up to the csr
step config create all
step config set ca use_security_key false
step config set ca algo rsa
step config set ca test "Test Inc"
step create key ca
step create csr ca
assert_file_exists "${HOME}/.sca/keys/test/private/test-ca-key.pem" "ca key written under the spaced HOME"
assert_file_exists "${HOME}/.sca/keys/test/test-ca-csr.pem" "ca csr written under the spaced HOME"

# (b) sca -c with a spaced path uses that file, not ~/.sca/config/sca.config
other_dir="${test_home}/some dir"
mkdir -p "${other_dir}"
other="${other_dir}/x.config"
sed 's/^export name_default=.*/export name_default=other/' \
  "${HOME}/.sca/config/sca.config" > "${other}"
out="$(bash "${SCA}" -c "${other}" config get ca 2> "${err}")"
assert_eq '"other" "Test Inc"' "${out}" "sca -c with a spaced path reads that file"
[ -s "${err}" ] && { fail "sca -c with a spaced path wrote to stderr:"; cat "${err}" >&2; }

# (c) config load with a spaced path
step config load "${other}"

# (d) the log (-d) under a spaced HOME: no ambiguous redirect
step -d config get ca
assert_file_exists "${HOME}/.sca/log" "log written under the spaced HOME"

# (e) with the log on, the stderr redirect prepended to eval'd openssl
# commands must keep the spaced log path whole: the key is written and no
# stray file appears at the path cut at the space
key="${HOME}/.sca/keys/test/private/test-ca-key.pem"
step -d create key ca --force
assert_file_exists "${key}" "ca key written with the log on under the spaced HOME"
[ -e "${test_home}/home" ] && fail "stray file at the log path cut at the space"

# (f) the signing chain under the spaced HOME (#429): ca, sub-ca, service,
# its p12 and a user request. approve subca runs with the log on (-d)
p12_password="paths-with-spaces-password"
# sca refuses to issue for the placeholder sub-ca identity (#436)
step config set subca ops Ops Admin Ops O.A.
for entity in subca service user; do
  step config set "${entity}" use_security_key false
  step config set "${entity}" algo rsa
done
# (e) replaced the ca key: its csr must follow
step create csr ca --force
step create crt ca
step create key subca
step create csr subca
step -d approve subca
step create key service
step create csr service
step approve service
step export p12 service -p "${p12_password}"
step request user bob Bob Builder Bob B

keys="${HOME}/.sca/keys/test"
ca_crt="${keys}/test-ca-crt.pem"
subca_crt="$(find "${keys}" -name '*-subca-crt.pem' | head -n 1)"
service_crt="$(find "${keys}" -path '*/services/*' -name '*-crt.pem' | head -n 1)"
p12="$(find "${HOME}/.sca/transfer" -name '*.p12' | head -n 1)"
assert_file_exists "${ca_crt}" "ca certificate under the spaced HOME"
assert_file_exists "${subca_crt}" "sub-ca certificate under the spaced HOME"
assert_file_exists "${service_crt}" "service certificate under the spaced HOME"
assert_eq "${service_crt}: OK" \
  "$(openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" "${service_crt}" 2>&1)" \
  "openssl verify of the service chain"
assert_file_exists "${p12}" "service p12 under the spaced HOME"
P12_PASSWORD="${p12_password}" assert_succeeds \
  openssl pkcs12 -in "${p12}" -passin env:P12_PASSWORD -nodes
csr_archive="$(find "${HOME}/.sca/transfer" -maxdepth 1 -name '*-bob-csr.pem.tgz' | head -n 1)"
assert_file_exists "${csr_archive}" "bob's csr archive in the transfer folder"
[ -f "${csr_archive}" ] && { tar tzf "${csr_archive}" | grep -q -- '-bob-csr\.pem$' || \
  fail "bob's csr archive does not list the csr"; }
[ -e "${test_home}/home" ] && fail "stray file at a path cut at the space"

# (g) create crt with an existing certificate under the spaced HOME refuses
# without --force, and with --force backs the old one up
out="$(bash "${SCA}" create crt ca < /dev/null 2>&1)" && \
  fail "create crt ca over an existing certificate succeeded without --force"
[[ "${out}" == *"already exists"* ]] || \
  fail "create crt ca without --force did not say the certificate exists: ${out}"
step create crt ca --force
backups=("${ca_crt}".*.bak)
[ -f "${backups[0]}" ] || fail "create crt ca --force left no backup of the old certificate"

# (h) request fails, with an export csr error, when the archive can't be
# written: the transfer folder is a file
mv "${HOME}/.sca/transfer" "${HOME}/.sca/transfer.saved"
: > "${HOME}/.sca/transfer"
out="$(bash "${SCA}" request user carol Carol Builder Carol C < /dev/null 2>&1)" && \
  fail "request succeeded with a transfer folder that is a file"
[[ "${out}" == *"export csr: could not"* ]] || \
  fail "request without a transfer folder gave no export csr error: ${out}"

test_done
