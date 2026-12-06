#!/bin/bash
# service mtls: two services, each with a certificate from the same sub-CA,
# talk mutual tls with openssl s_server and s_client (#459). the server asks
# for a client certificate: a service certificate must be accepted as the
# client, and a client without a certificate must be refused.
#
# software keys only; the tools that could reach a security key are stubbed
# as in test_ca_flow.sh, so the run can never touch a real key. nothing listens
# on anything but 127.0.0.1.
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

# run_sca - the built sca with stdin closed and a timeout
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

step config create all
step config set ca test "Test Inc"
step config set subca ops Ops Admin Ops O.A.
step config set ca use_security_key false
step config set subca use_security_key false
for entity in ca subca; do
  if ! grep -qx "export ${entity}_use_security_key_default=false" \
    "${HOME}/.sca/config/sca.config"; then
    fail "${entity}_use_security_key_default is not false in sca.config"
    test_done
  fi
done

step create key ca
step create csr ca
step create crt ca
step create key subca
step create csr subca
step approve subca
# the documented procedure: two services, each with its own certificate
for service in api worker; do
  step config set service service "${service}"
  step create key service
  step create csr service
  step approve service
done

keys="${HOME}/.sca/keys/test"
ca_crt="${keys}/test-ca-crt.pem"
subca_crt="${keys}/ops/test-ops-subca-crt.pem"
api_crt="${keys}/ops/services/api/test-ops-api-crt.pem"
api_key="${keys}/ops/services/api/private/test-ops-api-key.pem"
worker_crt="${keys}/ops/services/worker/test-ops-worker-crt.pem"
worker_key="${keys}/ops/services/worker/private/test-ops-worker-key.pem"
for file in "${ca_crt}" "${subca_crt}" "${api_crt}" "${api_key}" \
  "${worker_crt}" "${worker_key}"; do
  assert_file_exists "${file}"
done

# both service certificates are good for either side of tls
for crt in "${api_crt}" "${worker_crt}"; do
  for purpose in sslserver sslclient; do
    assert_succeeds openssl verify -purpose "${purpose}" -CAfile "${ca_crt}" \
      -untrusted "${subca_crt}" "${crt}"
  done
done

server_log="${HOME}/s_server.log"
server_pid=""
# stop_server - kill a server still running. lib.sh owns the EXIT trap, so
# this runs before each test_done; the timeout on the server is the backstop
stop_server() {
  if [ -n "${server_pid}" ]; then
    kill "${server_pid}" 2> /dev/null
    wait "${server_pid}" 2> /dev/null
    server_pid=""
  fi
}

# start_server - api as the server: it sends its chain, asks for a client
# certificate (-Verify), refuses a client without one and trusts only the
# root CA (the client sends the sub-CA). -rev answers each line reversed and
# doesn't read stdin, which would end the server at eof. sets server_port
start_server() {
  local i
  : > "${server_log}"
  timeout -k 2 20 openssl s_server -accept 127.0.0.1:0 -naccept 1 \
    -cert "${api_crt}" -key "${api_key}" -cert_chain "${subca_crt}" \
    -CAfile "${ca_crt}" -Verify 2 -verify_return_error -rev \
    > "${server_log}" 2>&1 < /dev/null &
  server_pid=$!
  server_port=""
  for ((i = 0; i < 100; i++)); do
    server_port="$(sed -n 's/^ACCEPT 127\.0\.0\.1:\([0-9]*\)$/\1/p' "${server_log}")"
    [ -n "${server_port}" ] && return 0
    sleep 0.1
  done
  fail "openssl s_server did not start"
  cat "${server_log}" >&2
  stop_server
  test_done
}

# client [ARGS...] - send one line to the server, as a client that checks the
# server's chain against the root CA (-verify_return_error: a server that
# fails the check gets no line), and wait for the answer: -quiet keeps the
# connection open after stdin ends, and CLOSE makes the -rev server hang up.
# extra ARGS add a client certificate
client() {
  printf 'hello from worker\nCLOSE\n' | timeout -k 2 10 openssl s_client \
    -connect "127.0.0.1:${server_port}" -CAfile "${ca_crt}" \
    -verify_return_error -quiet "$@" 2>&1
}

# accepted: worker presents its service certificate as the client
start_server
client_out="$(client -cert "${worker_crt}" -key "${worker_key}" \
  -cert_chain "${subca_crt}")" || fail "s_client with worker's certificate exited non-zero"
wait "${server_pid}" 2> /dev/null
server_pid=""
grep -q "^rekrow morf olleh$" <<< "${client_out}" \
  || fail "the server did not answer a client with a service certificate"
grep -q "^Peer certificate: .*CN = worker\.test\.com" "${server_log}" \
  || fail "the server did not see worker's certificate"
if [ "${test_failures}" -gt 0 ]; then
  echo "--- s_server:" >&2; cat "${server_log}" >&2
  echo "--- s_client:" >&2; echo "${client_out}" >&2
fi

# refused: a client without a certificate. under tls 1.3 the server's alert
# comes after s_client's side of the handshake, so s_client's exit status
# proves nothing: check that the server never answered and that it refused
# the peer for having no certificate
failures_before="${test_failures}"
start_server
client_out="$(client)"
wait "${server_pid}" 2> /dev/null
server_pid=""
grep -q "rekrow morf olleh" <<< "${client_out}" \
  && fail "the server answered a client without a certificate"
grep -qi "peer did not return a certificate" "${server_log}" \
  || fail "the server did not refuse a client without a certificate"
if [ "${test_failures}" -gt "${failures_before}" ]; then
  echo "--- s_server:" >&2; cat "${server_log}" >&2
  echo "--- s_client:" >&2; echo "${client_out}" >&2
fi

stop_server
# nothing tried to reach a security key
assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
