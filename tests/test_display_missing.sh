#!/bin/bash
# display csr and display pub_ssh when the document is missing (#447): each
# exits 1 with a message that says what is missing and why, and never runs
# cat on a file that isn't there. display csr names the request's path and,
# for the current entity only, how to create it. display pub_ssh names the
# entity and the one reason it has no ssh form: an ML-DSA key (checked
# first) or a missing ssh-keygen, for file-based and security key entities.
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

bash_bin="$(command -v bash)"

# run_sca ARGS... - the built sca with stdin closed and a timeout; sets
# status and err (stderr)
run_sca() {
  local err_file="${HOME}/stderr"
  timeout -k 5 60 "${bash_bin}" "${SCA}" "$@" < /dev/null > /dev/null 2> "${err_file}"
  status=$?
  err="$(cat "${err_file}")"
}

# step ARGS... - run sca ARGS; on failure report it and stop the file
step() {
  run_sca "$@"
  [ "${status}" -eq 0 ] && return 0
  fail "sca $* exited ${status}: ${err}"
  test_done
}

# refused NAME MESSAGE - the last sca run exited 1, printed MESSAGE and no
# cat error
refused() {
  assert_eq 1 "${status}" "$1: exit status (${err})"
  grep -qF -- "$2" <<< "${err}" || fail "$1: no '$2': ${err}"
  grep -q "cat:" <<< "${err}" && fail "$1: cat printed an error: ${err}"
}

# chain - a file-based ca, sub-ca and service through approve
chain() {
  step create key ca
  step create csr ca
  step create crt ca
  step create key subca
  step create csr subca
  step approve subca
  step create key service
  step create csr service
  step approve service
}

step config create all
step config set ca test "Test Inc"
step config set subca ops Ops Admin Ops O.A.
step config set service service web
step config set ca use_security_key false
step config set subca use_security_key false
step config set service use_security_key false

service_dir="${HOME}/.sca/keys/test/ops/services/web"
service_csr="${service_dir}/test-ops-web-csr.pem"
service_pub="${service_dir}/test-ops-web-pub.pem"
service_pub_ssh="${service_dir}/test-ops-web-pub.ssh"

# (a) display csr with no request: its path and how to create it
run_sca display csr service
refused "display csr, no request" \
  "display csr: certificate signing request not found: ${service_csr}. create it with: sca create csr service"

# for an entity_id other than the current one, the path and no hint: create
# csr would make the current entity's request
run_sca display csr user bob
refused "display csr user bob" \
  "display csr: certificate signing request not found: ${HOME}/.sca/keys/test/ops/users/bob/test-ops-bob-csr.pem."
grep -q "create it with" <<< "${err}" \
  && fail "display csr user bob: hint for another entity: ${err}"

chain

# a request that exists is still shown
run_sca display csr service
assert_eq 0 "${status}" "display csr, request present: exit status (${err})"

# (c) ssh-keygen hidden from PATH
no_keygen_bin="$(mktemp -d "${TMPDIR:-/tmp}/sca-no-keygen.XXXXXX")"
test_cleanup+=("${no_keygen_bin}")
keygen_reason="display pub_ssh: no OpenSSH public key for service: ssh-keygen was not found (package openssh-client; 'sca install' installs it)"
if path_without ssh-keygen "${no_keygen_bin}"; then
  # a file-based entity
  rm -f "${service_pub_ssh}"
  PATH="${no_keygen_bin}" run_sca display pub_ssh service
  refused "display pub_ssh, file-based, no ssh-keygen" "${keygen_reason}"

  # a security key entity whose public key is on disk: create pub_ssh does
  # not need the key, and gives up for the same reason
  step config set service use_security_key true
  assert_file_exists "${service_pub}" "public key before display pub_ssh"
  PATH="${no_keygen_bin}" run_sca display pub_ssh service
  refused "display pub_ssh, security key, no ssh-keygen" "${keygen_reason}"
  grep -q "warning: no ssh public key for 'service'" <<< "${err}" \
    || fail "display pub_ssh, security key: no warning from create pub_ssh: ${err}"
  [ -e "${service_pub_ssh}" ] && fail "display pub_ssh without ssh-keygen left ${service_pub_ssh}"
  step config set service use_security_key false
else
  echo "  skip: could not build a PATH without ssh-keygen"
fi

# a file-based entity with neither file: the message is as before
rm -f "${service_pub_ssh}"
mv "${service_pub}" "${HOME}/pub.pem"
run_sca display pub_ssh service
refused "display pub_ssh, no public key" "the security document is not available."
mv "${HOME}/pub.pem" "${service_pub}"

# with ssh-keygen, pub_ssh is still shown
if command -v ssh-keygen > /dev/null; then
  step create pub_ssh service
  run_sca display pub_ssh service
  assert_eq 0 "${status}" "display pub_ssh, file present: exit status (${err})"
else
  echo "  skip: ssh-keygen not installed, showing a pub_ssh is not checked"
fi

# (b) an ml-dsa service (openssl 3.5): the ML-DSA reason, even without
# ssh-keygen
if openssl list -signature-algorithms 2>/dev/null | grep -qi "ML-DSA-65"; then
  step config create --recreate all
  step config set ca pq "PQ Inc"
  step config set subca ops Ops Admin Ops O.A.
  step config set service service web
  step config set ca use_security_key false
  step config set subca use_security_key false
  step config set service use_security_key false
  for entity in ca subca service; do
    step config set "${entity}" algo ml-dsa-65
  done
  chain
  ml_dsa_reason="display pub_ssh: no OpenSSH public key for service: the key algorithm (ML-DSA) has no OpenSSH form"
  run_sca display pub_ssh service
  refused "display pub_ssh, ml-dsa" "${ml_dsa_reason}"
  if path_without ssh-keygen "${no_keygen_bin}"; then
    PATH="${no_keygen_bin}" run_sca display pub_ssh service
    refused "display pub_ssh, ml-dsa, no ssh-keygen" "${ml_dsa_reason}"
  fi
else
  echo "  skip: $(openssl version | cut -d ' ' -f 1-2) has no ML-DSA, display pub_ssh of an ml-dsa key is not checked"
fi

# nothing tried to reach a security key
assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
