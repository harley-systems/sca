#!/bin/bash
# TLS client authentication with a user key on the test key (#259): sca puts
# the user's key in slot 9a (pkcs11 id 01, touch policy never, the default pin
# policy never), and the user's certificate, signed by a software sub-CA, goes
# into the same slot. openssl s_client then uses the 9a key through ykcs11 to
# reach an openssl s_server that demands a client certificate:
#
#   security_key init user -> create key user (uploads to 9a) -> create csr user
#   -> approve user (signs and uploads the certificate, prints the PKCS#11 hint)
#   -> security_key upload --force user crt (prints it again)
#   -> s_client with the 9a key: s_server accepts it and logs the user's certificate
#   -> s_client through pkcs11-provider and ykcs11: s_server accepts it
#   -> s_client through pkcs11-provider and OpenSC, as docs/procedures.md has
#      it: s_server accepts it, and s_client gets the server's reply (#288)
#   -> curl through pkcs11-provider and ykcs11, as docs/procedures.md has it,
#      gets a page (#288)
#   -> s_client with no certificate: s_server refuses it
#
# without pkcs11-provider or OpenSC in the image the other checks still run,
# and the test ends with SKIP instead of PASS. without curl only the curl step
# is left out. a provider step that fails doesn't stop the test: the steps
# after it still run, and the test fails at the end.
#
# the CSR is made with pin policy never, which still needs a login with ykcs11:
# sca hands openssl the PIN file (pin-source), never the PIN. the PIN is never
# on a command line or in the output, and PIV is reset when the test ends.
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

started=${SECONDS}

openssl engine pkcs11 -t > /dev/null 2>&1 \
  || skip "the pkcs11 engine (libengine-pkcs11-openssl) is not in the test image"
compgen -G "/usr/lib/*/libykcs11.so*" > /dev/null || skip "ykcs11 is not in the test image"
# pkcs11-provider is the provider pkcs11.so in openssl's modules folder
modules_dir="$(openssl version -m | sed -n 's/^MODULESDIR: "\(.*\)"$/\1/p')"
have_provider=''
[ -f "${modules_dir}/pkcs11.so" ] && have_provider=1
opensc_module="$(compgen -G "/usr/lib/*/opensc-pkcs11.so" | head -n 1)"

build_sca

# the built sca with stdin closed, so a prompt fails instead of waiting, and a
# bound, so a hang shows up as a FAIL line before the broker's step timeout
sca() {
  timeout -k 5 60 bash "${SCA_BUILD}/build/sca.sh" "$@" < /dev/null
}

# every output this test captures, checked for secrets at the end
outputs="$(mktemp /tmp/outputs.XXXXXX)" || fail "setup: no outputs file"

# step NAME ARGS... - run sca ARGS, keeping its output in step_output; on
# failure print it and fail as NAME
step() {
  local name=$1 status
  shift
  step_output="$(sca "$@" 2>&1)"
  status=$?
  printf '%s\n' "${step_output}" >> "${outputs}"
  [ "${status}" -eq 0 ] && return 0
  printf '%s\n' "${step_output}" >&2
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

server_pid=''
www_pid=''
cleanup() {
  [ -n "${server_pid}" ] && kill "${server_pid}" 2> /dev/null
  [ -n "${www_pid}" ] && kill "${www_pid}" 2> /dev/null
  rm -f /tmp/user-key.pem
  yk piv reset -f > /dev/null
}

HOME="$(mktemp -d /tmp/sca-home.XXXXXX)" || fail "setup: no HOME folder"
export HOME
unset sca_conf_folder config_file conventions_file demo_folder verbosity

keys="${HOME}/.sca/keys/test"
ca_crt="${keys}/test-ca-crt.pem"
subca_crt="${keys}/ops/test-ops-subca-crt.pem"
service_crt="${keys}/ops/services/web/test-ops-web-crt.pem"
service_key="${keys}/ops/services/web/private/test-ops-web-key.pem"
user_files="${keys}/ops/users/alice"
user_key="${user_files}/private/test-ops-alice-key.pem"
user_csr="${user_files}/test-ops-alice-csr.pem"
user_crt="${user_files}/test-ops-alice-crt.pem"
user_pin_file="${user_files}/private/test-ops-alice-yubikey-pin.txt"

echo "== reset PIV on the test key"
yk piv reset -f > /dev/null || fail "reset: ykman piv reset"
trap cleanup EXIT

echo "== config: software CA, sub-CA and service; the user on the test key"
step config config create all
step config config set ca test "Test Inc"
step config config set subca ops Aharon Haravon Aharon A.H.
step config config set service service web
step config config set user alice Aharon Haravon Aharon A.H.
for entity in ca subca service; do
  step config config set "${entity}" use_security_key false
done
step config config set user use_security_key true
step config config set user security_key_type yubikey
step config config set user security_key_id "${YUBIKEY_FIXTURE_SERIAL}"
step config config set user pkcs11_id 01
# nothing can touch the key. the pin policy is left at its default, never
step config config set user yubikey_touch_policy never

echo "== software CA, sub-CA and service certificate"
for args in "key ca" "csr ca" "crt ca" "key subca" "csr subca"; do
  # shellcheck disable=SC2086 # split on purpose
  step "create ${args}" create ${args}
done
step "approve subca" approve subca
for args in "key service" "csr service"; do
  # shellcheck disable=SC2086 # split on purpose
  step "create ${args}" create ${args}
done
step "approve service" approve service
check "service crt: the certificate does not chain to the sub-CA" \
  openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" "${service_crt}"
chain="$(mktemp /tmp/chain.XXXXXX)" || fail "setup: no chain file"
cat "${subca_crt}" "${ca_crt}" > "${chain}" || fail "setup: building the CA chain"

echo "== security_key init user"
# 'piv reset' above left the applet on the factory management key, which
# security_key init reads from stdin. the sca() wrapper closes stdin, so this
# call feeds it.
output="$(printf '%s\n' "${mgmt_key}" | timeout -k 5 60 bash "${SCA_BUILD}/build/sca.sh" \
  security_key init --device "${YUBIKEY_FIXTURE_SERIAL}" user 2>&1)" || {
  printf '%s\n' "${output}" >&2
  fail "security_key init: sca security_key init user exited non-zero"
}
printf '%s\n' "${output}" >> "${outputs}"
[ -s "${user_pin_file}" ] || fail "security_key init: no PIN file at ${user_pin_file}"

echo "== the user key in slot 9a, and its CSR"
step "user key" create key user
# from here on the user key exists only on the test key
mv "${user_key}" /tmp/user-key.pem || fail "user key: moving the key file away"
step "user csr" create csr user
check "user csr: openssl req -verify fails" openssl req -in "${user_csr}" -noout -verify
yk piv keys export 9a /tmp/9a-pub.pem > /dev/null 2>&1 || fail "user csr: no key in slot 9a"
[ "$(openssl req -in "${user_csr}" -noout -pubkey)" = "$(openssl pkey -pubin -in /tmp/9a-pub.pem)" ] \
  || fail "user csr: the CSR is not for the key in slot 9a"

echo "== approve user, and the PKCS#11 hint"
# check_hint NAME - step_output names the 9a URI and a ykcs11 module; sets module
check_hint() {
  local name=$1
  grep -qx '  key:    pkcs11:id=%01;type=private' <<< "${step_output}" \
    || { printf '%s\n' "${step_output}" >&2; fail "${name}: no 9a URI in the hint"; }
  module="$(sed -n 's/^  module: //p' <<< "${step_output}")"
  [ -f "${module}" ] || { printf '%s\n' "${step_output}" >&2; fail "${name}: no ykcs11 module in the hint"; }
}
step "approve user" approve user
check_hint "approve user"
check "user crt: the certificate does not chain to the sub-CA" \
  openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" "${user_crt}"
[ "$(yk piv certificates export 9a - 2> /dev/null)" = "$(openssl x509 -in "${user_crt}")" ] \
  || fail "approve user: slot 9a does not hold the user's certificate"
# approve has filled the slot, so a separate upload needs --force
step "upload user crt" security_key upload --force user crt
check_hint "upload user crt"
echo "the hint names ${module}"

echo "== s_server that demands a client certificate"
# -rev sends each line back reversed, and logs every connection: CONNECTION
# ESTABLISHED, the peer certificate and "Verification: OK" once it has checked
# the client's certificate, CertificateVerify and Finished, or CONNECTION
# FAILURE and why. that log is what this test trusts. s_client's own output
# proves little: with TLS 1.3 it reports the handshake done before the server
# has judged the client certificate, and with the pkcs11 engine it can stop
# right after the handshake on an error the engine left behind (#259)
#
# start_server DIR LOG ARGS... - start an s_server in DIR with the service
# certificate, demanding a client certificate from the CA chain, with ARGS
# added and its output in LOG. sets started_pid and started_port, or returns 1
# if it did not start on any of five random ports
start_server() {
  local dir=$1 log=$2
  shift 2
  for _ in 1 2 3 4 5; do
    started_port=$((20000 + RANDOM % 20000))
    (cd "${dir}" && exec openssl s_server -accept "127.0.0.1:${started_port}" \
      -cert "${service_crt}" -key "${service_key}" -CAfile "${chain}" -Verify 1 "$@") \
      < /dev/null > "${log}" 2>&1 &
    started_pid=$!
    for _ in $(seq 50); do
      grep -q '^ACCEPT' "${log}" && return 0
      kill -0 "${started_pid}" 2> /dev/null || break
      sleep 0.1
    done
    kill "${started_pid}" 2> /dev/null
  done
  started_pid=''
  return 1
}
server_log="$(mktemp /tmp/server.XXXXXX)" || fail "s_server: no log file"
start_server / "${server_log}" -rev || { cat "${server_log}" >&2; fail "s_server: did not start"; }
server_pid=${started_pid}
port=${started_port}

# connect [NAME=VALUE...] [ARGS...] - send "ping" to the server with s_client
# ARGS, and the NAME=VALUE pairs in its environment, then wait for the server
# to log how the connection ended. sets client_output, client_status and
# server_said (what the server logged for this connection)
connect() {
  local from environment=()
  while [[ "${1:-}" =~ ^[A-Z0-9_]+= ]]; do
    environment+=("$1")
    shift
  done
  from=$(($(wc -l < "${server_log}") + 1))
  client_output="$({ printf 'ping\n'; sleep 2; } | env PKCS11_MODULE_PATH="${module}" "${environment[@]}" \
    timeout -k 5 30 openssl s_client -connect "127.0.0.1:${port}" -CAfile "${chain}" "$@" 2>&1)"
  client_status=$?
  printf '%s\n' "${client_output}" >> "${outputs}"
  for _ in $(seq 50); do
    grep -qE '^(CONNECTION (CLOSED|FAILURE)|ERROR)' <<< "$(tail -n "+${from}" "${server_log}")" && break
    sleep 0.1
  done
  server_said="$(tail -n "+${from}" "${server_log}")"
}

# refused NAME - print what both sides said, and fail as NAME
refused() {
  printf '%s\n' "--- s_client (exit ${client_status}):" "${client_output}" \
    "--- s_server:" "${server_said}" >&2
  fail "$1"
}

# missed NAME - print what both sides said, as refused does, but go on: the
# test fails at the end with every NAME in failures
failures=()
missed() {
  printf '%s\n' "--- s_client (exit ${client_status}):" "${client_output}" \
    "--- s_server:" "${server_said}" >&2
  echo "FAILED (the test goes on): $1"
  failures+=("$1")
}

# accepted - succeeds if the server accepted the connection and the user's
# certificate; otherwise prints what it missed and fails
accepted() {
  grep -qx 'CONNECTION ESTABLISHED' <<< "${server_said}" \
    || { echo "the server did not accept the connection"; return 1; }
  grep -qx 'Verification: OK' <<< "${server_said}" \
    || { echo "the server did not verify the client certificate"; return 1; }
  grep '^Peer certificate: ' <<< "${server_said}" | grep -qF "CN=${user_cn}" \
    || { echo "the server did not see ${user_cn}"; return 1; }
}

user_cn="$(openssl x509 -in "${user_crt}" -noout -subject -nameopt multiline \
  | sed -n 's/^ *commonName *= //p')"
[ -n "${user_cn}" ] || fail "user crt: no common name"

echo "== s_client with the 9a key"
# the PIN reaches the engine as a file name in the URI, never as the PIN
connect -engine pkcs11 -keyform engine \
  -key "pkcs11:id=%01;type=private;pin-source=file:${user_pin_file}" -cert "${user_crt}"
grep -qx 'CONNECTION ESTABLISHED' <<< "${server_said}" \
  || refused "s_client with the 9a key: the server did not accept the connection"
grep -qx 'Verification: OK' <<< "${server_said}" \
  || refused "s_client with the 9a key: the server did not verify the client certificate"
grep '^Peer certificate: ' <<< "${server_said}" | grep -qF "CN=${user_cn}" \
  || refused "s_client with the 9a key: the server did not see ${user_cn}"
echo "the server accepted the 9a key and saw CN=${user_cn}"
# not a check: whether s_client itself got through, for the docs (#259)
if grep -qF 'gnip' <<< "${client_output}"; then
  echo "s_client got the server's reply (exit ${client_status})"
else
  echo "note: s_client exited ${client_status} without the server's reply. its errors:"
  grep -E ':error:' <<< "${client_output}" | sed 's/^/  /'
fi

# the 9a key through pkcs11-provider, the way docs/procedures.md (client
# certificate on a YubiKey, step 4) has it: the module in the environment, the
# PIN file's name in the URI
provider_key="pkcs11:id=%01;type=private?pin-source=file:${user_pin_file}"

echo "== s_client with the 9a key through pkcs11-provider and ykcs11"
# ykcs11 (2.7.1, and upstream's master) asks for the RSA form of every key it
# starts a signature with, so with an EC key it leaves "expecting an rsa key"
# on openssl's error queue. s_client takes that left-over error for a TLS
# error at its first read after the handshake, so its reply is not a check.
# curl clears the queue before each read and write (#288)
if [ -z "${have_provider}" ]; then
  echo "note: no pkcs11-provider (${modules_dir}/pkcs11.so) in the test image: step left out"
else
  connect PKCS11_PROVIDER_MODULE="${module}" -provider default -provider pkcs11 \
    -key "${provider_key}" -cert "${user_crt}"
  if why="$(accepted)"; then
    echo "the server accepted the 9a key and saw CN=${user_cn}"
    if grep -qF 'gnip' <<< "${client_output}"; then
      echo "s_client got the server's reply (exit ${client_status})"
    else
      echo "note: s_client exited ${client_status} without the server's reply. its errors:"
      grep -E ':error:' <<< "${client_output}" | sed 's/^/  /'
    fi
  else
    missed "s_client through pkcs11-provider and ykcs11: ${why}"
  fi
fi

echo "== s_client with the 9a key through pkcs11-provider and OpenSC"
if [ -z "${have_provider}" ]; then
  echo "note: no pkcs11-provider in the test image: step left out"
elif [ -z "${opensc_module}" ]; then
  echo "note: no OpenSC module (opensc-pkcs11.so) in the test image: step left out"
else
  connect PKCS11_PROVIDER_MODULE="${opensc_module}" -provider default -provider pkcs11 \
    -key "${provider_key}" -cert "${user_crt}"
  if ! why="$(accepted)"; then
    missed "s_client through pkcs11-provider and OpenSC: ${why}"
  elif ! grep -qF 'gnip' <<< "${client_output}"; then
    missed "s_client through pkcs11-provider and OpenSC: no reply from the server"
  else
    echo "the server accepted the 9a key, and s_client got its reply (exit ${client_status})"
  fi
fi

echo "== curl with the 9a key through pkcs11-provider and ykcs11"
# curl 8.12 is the first to take --key-type PROV
curl_version="$(curl --version 2> /dev/null | sed -n '1s/^curl \([0-9]*\.[0-9]*\).*/\1/p')"
if [ -z "${have_provider}" ]; then
  echo "note: no pkcs11-provider in the test image: step left out"
elif [ -z "${curl_version}" ]; then
  echo "note: no curl in the test image: step left out"
elif [ "$(printf '%s\n' 8.12 "${curl_version}" | sort -V | head -n 1)" != 8.12 ]; then
  echo "note: curl ${curl_version} has no --key-type PROV: step left out"
else
  # s_server -WWW sends files from its folder as HTTP replies. curl checks
  # the server's name, so it goes to one in the service certificate
  www="$(mktemp -d /tmp/www.XXXXXX)" || fail "curl: no folder for s_server"
  echo "hello alice" > "${www}/hello.txt" || fail "curl: no page for s_server"
  www_log="$(mktemp /tmp/www-server.XXXXXX)" || fail "curl: no log file"
  start_server "${www}" "${www_log}" -WWW || { cat "${www_log}" >&2; fail "curl: s_server did not start"; }
  www_pid=${started_pid}
  service_name="$(openssl x509 -in "${service_crt}" -noout -ext subjectAltName \
    | grep -o 'DNS:[^,]*' | head -n 1 | sed 's/^DNS://')"
  [ -n "${service_name}" ] || fail "service crt: no DNS name"
  curl_output="$(PKCS11_PROVIDER_MODULE="${module}" timeout -k 5 30 curl -sS --cacert "${chain}" \
    --resolve "${service_name}:${started_port}:127.0.0.1" \
    --key "${provider_key}" --key-type PROV --cert "${user_crt}" \
    "https://${service_name}:${started_port}/hello.txt" < /dev/null 2>&1)"
  curl_status=$?
  printf '%s\n' "${curl_output}" >> "${outputs}"
  cat "${www_log}" >> "${outputs}"
  if [ "${curl_status}" -ne 0 ] || [ "${curl_output}" != "hello alice" ]; then
    printf '%s\n' "--- curl (exit ${curl_status}):" "${curl_output}" "--- s_server:" >&2
    cat "${www_log}" >&2
    echo "FAILED (the test goes on): curl through pkcs11-provider and ykcs11: no page from the server"
    failures+=("curl through pkcs11-provider and ykcs11: no page from the server")
  else
    echo "curl got the page"
  fi
fi

echo "== s_client with no client certificate"
connect
grep -qx 'CONNECTION ESTABLISHED' <<< "${server_said}" \
  && refused "s_client with no client certificate: the server accepted it"
grep -qF 'peer did not return a certificate' <<< "${server_said}" \
  || refused "s_client with no client certificate: the server did not refuse it for that"
grep -qF 'gnip' <<< "${client_output}" \
  && refused "s_client with no client certificate got a reply"
echo "the server refused it"

echo "== no secret in the output"
cat "${server_log}" >> "${outputs}"
for credential in pin puk key; do
  secret="$(cat "${user_files}/private/test-ops-alice-yubikey-${credential}.txt")"
  [ -n "${secret}" ] || fail "no ${credential} file"
  grep -qF -- "${secret}" "${outputs}" && fail "the user's ${credential} is in the output"
done
grep -q 'pin-value' "${outputs}" && fail "a pin-value is in the output"

echo "took $((SECONDS - started)) s"
if [ "${#failures[@]}" -gt 0 ]; then
  printf '  %s\n' "${failures[@]}" >&2
  fail "${#failures[@]} provider step(s) failed, listed above"
fi
[ -n "${have_provider}" ] \
  || skip "pkcs11-provider is not in the test image: the provider steps did not run (the rest passed)"
[ -n "${opensc_module}" ] \
  || skip "OpenSC is not in the test image: s_client through OpenSC did not run (the rest passed)"
echo "PASS"
