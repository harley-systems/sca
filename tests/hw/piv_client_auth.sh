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
#   -> s_client with the 9a key: the server sees the user's certificate
#   -> s_client with no certificate: the server refuses it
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
cleanup() {
  [ -n "${server_pid}" ] && kill "${server_pid}" 2> /dev/null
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
step config config set subca subca ops
step config config set service service web
step config config set user user alice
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
server_log="$(mktemp /tmp/server.XXXXXX)" || fail "s_server: no log file"
for _ in 1 2 3 4 5; do
  port=$((20000 + RANDOM % 20000))
  openssl s_server -accept "127.0.0.1:${port}" -cert "${service_crt}" -key "${service_key}" \
    -CAfile "${chain}" -Verify 1 -www > "${server_log}" 2>&1 &
  server_pid=$!
  for _ in $(seq 50); do
    grep -q '^ACCEPT' "${server_log}" && break 2
    kill -0 "${server_pid}" 2> /dev/null || break
    sleep 0.1
  done
  kill "${server_pid}" 2> /dev/null
  server_pid=''
done
[ -n "${server_pid}" ] || { cat "${server_log}" >&2; fail "s_server: did not start"; }

# connect [ARGS...] - GET / from the server with s_client ARGS; prints its output.
# -ign_eof waits for the reply after the request: with TLS 1.3 the server's
# verdict on the client certificate comes after s_client sees the handshake
# done, so its exit status alone proves nothing
connect() {
  printf 'GET / HTTP/1.0\r\n\r\n' | PKCS11_MODULE_PATH="${module}" timeout -k 5 30 \
    openssl s_client -connect "127.0.0.1:${port}" -CAfile "${chain}" -ign_eof "$@" 2>&1
}

user_cn="$(openssl x509 -in "${user_crt}" -noout -subject -nameopt multiline \
  | sed -n 's/^ *commonName *= //p')"
[ -n "${user_cn}" ] || fail "user crt: no common name"

echo "== s_client with the 9a key"
# the PIN reaches the engine as a file name in the URI, never as the PIN
output="$(connect -engine pkcs11 -keyform engine \
  -key "pkcs11:id=%01;type=private;pin-source=file:${user_pin_file}" -cert "${user_crt}")"
printf '%s\n' "${output}" >> "${outputs}"
grep -qF 'HTTP/1.0 200 ok' <<< "${output}" \
  || { printf '%s\n' "${output}" >&2; cat "${server_log}" >&2; fail "s_client with the 9a key: no reply"; }
grep -qx 'Client certificate' <<< "${output}" \
  || { printf '%s\n' "${output}" >&2; fail "s_client with the 9a key: the server got no client certificate"; }
grep -qF "depth=0 " <<< "$(grep -F "CN = ${user_cn}" "${server_log}")" \
  || { cat "${server_log}" >&2; fail "s_client with the 9a key: the server did not see ${user_cn}"; }
echo "the server saw CN = ${user_cn}"

echo "== s_client with no client certificate"
output="$(connect)"
printf '%s\n' "${output}" >> "${outputs}"
grep -qF 'HTTP/1.0 200 ok' <<< "${output}" \
  && { printf '%s\n' "${output}" >&2; fail "s_client with no client certificate got a reply"; }
grep -qF 'peer did not return a certificate' "${server_log}" \
  || { cat "${server_log}" >&2; fail "s_server did not refuse the connection with no certificate"; }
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
echo "PASS"
