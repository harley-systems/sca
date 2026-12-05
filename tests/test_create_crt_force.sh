#!/bin/bash
# create crt --force (#298): the old certificate is backed up only once the
# new one has been signed. when signing fails, the old certificate is left
# byte-identical, with no new .bak and no <crt>.new behind; when it succeeds,
# one .bak holds the old certificate and the new one is in place. without
# --force an existing certificate is still refused.
#
# software keys only. the tools that could reach a security key are stubbed
# to record the call and fail, as in test_ca_flow.sh.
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

# run_sca ARGS... - the built sca with stdin closed and a timeout; sets status
# and err
run_sca() {
  timeout -k 5 60 bash "${SCA}" "$@" </dev/null >/dev/null 2>"${HOME}/err"
  status=$?
  err=$(cat "${HOME}/err")
}

# step ARGS... - run sca ARGS; on failure report it and stop the file
step() {
  run_sca "$@"
  [ "${status}" -eq 0 ] && return 0
  fail "sca $* exited ${status}: ${err}"
  test_done
}

sha() { sha256sum "$1" | cut -d' ' -f1; }
baks() { find "$(dirname "$1")" -maxdepth 1 -name "$(basename "$1").*.bak" | sort; }

# assert_untouched NAME - the service certificate is the original one, with
# no .bak and no .new
assert_untouched() {
  assert_eq "${orig_sha}" "$(sha "${service_crt}")" "$1: certificate sha256"
  assert_eq "" "$(baks "${service_crt}")" "$1: .bak files"
  [ -e "${service_crt}.new" ] && fail "$1: ${service_crt}.new left behind"
}

step config create all
step config set ca test "Test Inc"
step config set subca ops Aharon Haravon Aharon A.H.
step config set service service web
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
step create key service
step create csr service
step approve service

keys="${HOME}/.sca/keys/test"
ca_crt="${keys}/test-ca-crt.pem"
subca_crt="${keys}/ops/test-ops-subca-crt.pem"
subca_key="${keys}/ops/private/test-ops-subca-key.pem"
service_crt="${keys}/ops/services/web/test-ops-web-crt.pem"
assert_file_exists "${service_crt}"
assert_file_exists "${subca_key}"
orig_sha=$(sha "${service_crt}")

# --- (c) without --force: refused, openssl not run, nothing changes
run_sca create crt service
assert_eq 1 "${status}" "create crt without --force: exit status"
[[ "${err}" == *"already exists in the file-system. use --force"* ]] \
  || fail "create crt without --force: message: ${err}"
assert_untouched "create crt without --force"

# --- (a) the signer's key file is gone: signing fails before openssl
mv "${subca_key}" "${subca_key}.away"
for cmd in "create crt --force" "approve -f"; do
  read -ra args <<<"${cmd}"
  run_sca "${args[@]}" service
  assert_eq 1 "${status}" "${cmd}, no signer key: exit status"
  assert_untouched "${cmd}, no signer key"
done
mv "${subca_key}.away" "${subca_key}"

# --- (a) openssl ca fails: the old certificate stays
# shellcheck disable=SC2317 # called by sca
openssl() {
  [ "$1" = ca ] && { echo "stub: openssl ca refused" >&2; return 1; }
  command openssl "$@"
}
export -f openssl
for cmd in "create crt --force" "approve -f"; do
  read -ra args <<<"${cmd}"
  run_sca "${args[@]}" service
  assert_eq 1 "${status}" "${cmd}, openssl ca fails: exit status"
  [[ "${err}" == *"stub: openssl ca refused"* ]] \
    || fail "${cmd}, openssl ca fails: openssl's stderr not shown: ${err}"
  assert_untouched "${cmd}, openssl ca fails"
done

# --- (a) openssl ca exits 0 but writes nothing: never swapped in
# shellcheck disable=SC2317 # called by sca
openssl() {
  [ "$1" = ca ] && return 0
  command openssl "$@"
}
export -f openssl
run_sca create crt --force service
assert_eq 1 "${status}" "create crt --force, empty output: exit status"
assert_untouched "create crt --force, empty output"
unset -f openssl
export -n openssl

# --- a leftover .new from a killed run is cleared, and does not count
echo "leftover" > "${service_crt}.new"
# --- (b) signing succeeds: one .bak with the old certificate, a new one in place
step create crt --force service
bak=$(baks "${service_crt}")
assert_eq 1 "$(grep -c . <<<"${bak}")" "create crt --force: number of .bak files"
assert_eq "${orig_sha}" "$(sha "${bak}")" "create crt --force: .bak holds the old certificate"
[ "${orig_sha}" = "$(sha "${service_crt}")" ] && fail "create crt --force: certificate not replaced"
[ -e "${service_crt}.new" ] && fail "create crt --force: ${service_crt}.new left behind"
assert_succeeds openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" "${service_crt}"

# --- (b) approve -f too
second_sha=$(sha "${service_crt}")
step approve -f service
assert_eq 2 "$(baks "${service_crt}" | grep -c .)" "approve -f: number of .bak files"
grep -qx "${second_sha}" <<<"$(baks "${service_crt}" | while read -r f; do sha "$f"; done)" \
  || fail "approve -f: no .bak holds the replaced certificate"
assert_succeeds openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" "${service_crt}"

# --- (d) the self-signed root is re-issued with the old one still in place
old_ca_sha=$(sha "${ca_crt}")
step create key --force ca
step create csr --force ca
step create crt --force ca
assert_eq "${old_ca_sha}" "$(sha "$(baks "${ca_crt}")")" "create crt --force ca: .bak holds the old root"
assert_succeeds openssl verify -CAfile "${ca_crt}" "${ca_crt}"

# nothing tried to reach a security key
assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
