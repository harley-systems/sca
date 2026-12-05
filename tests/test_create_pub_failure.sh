#!/bin/bash
# create pub when openssl can't read the certificate (#444): it stops with
# openssl's reason and leaves no .pub (and no .pub.new) behind. --force on a
# bad certificate keeps the old .pub byte-identical with no new .bak; on
# success one .bak holds the old key. an empty .pub left by an older sca is
# treated as missing. create pub_ssh on a bad certificate leaves no .pub or
# ssh key, and display csr on a corrupt request exits non-zero.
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

# run_sca ARGS... - the built sca with stdin closed and a timeout; sets
# status, out and err
run_sca() {
  timeout -k 5 60 bash "${SCA}" "$@" </dev/null >"${HOME}/out" 2>"${HOME}/err"
  status=$?
  out=$(cat "${HOME}/out")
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
mode() { stat -c '%a' "$1"; }

step config create all
step config set ca test "Test Inc"
step config set subca ops Ops Admin Ops O.A.
step config set service service web
step config set ca use_security_key false
step config set subca use_security_key false
step config set service use_security_key false

step create key ca
step create csr ca
step create crt ca
step create key subca
step create csr subca
step approve subca
step create key service
step create csr service
step approve service

service_dir="${HOME}/.sca/keys/test/ops/services/web"
service_crt="${service_dir}/test-ops-web-crt.pem"
service_csr="${service_dir}/test-ops-web-csr.pem"
service_pub="${service_dir}/test-ops-web-pub.pem"
service_pub_ssh="${service_dir}/test-ops-web-pub.ssh"
assert_file_exists "${service_crt}"
assert_file_exists "${service_pub}"
good_crt="${HOME}/good-crt.pem"
cp "${service_crt}" "${good_crt}"
orig_pub_sha=$(sha "${service_pub}")
# the mode a shell redirect would have left, as before #444
assert_eq "$(printf '%o' $(( 0666 & ~0$(umask) )))" "$(mode "${service_pub}")" \
  "approve: mode of the public key"

garbage_crt() { echo "this is not a certificate" > "${service_crt}"; }

# --- (a) garbage certificate, no .pub: stops with openssl's reason, no .pub
garbage_crt
rm -f "${service_pub}"
run_sca create pub service
assert_eq 1 "${status}" "create pub, garbage crt: exit status"
[[ "${err}" == *"create pub: could not extract the public key from ${service_crt}."* ]] \
  || fail "create pub, garbage crt: message: ${err}"
# openssl's own words follow the message
[ "$(grep -c . <<<"${err}")" -ge 2 ] \
  || fail "create pub, garbage crt: openssl's stderr not shown: ${err}"
[ -e "${service_pub}" ] && fail "create pub, garbage crt: ${service_pub} left behind"
[ -e "${service_pub}.new" ] && fail "create pub, garbage crt: ${service_pub}.new left behind"

# --- (a) openssl exits 0 but writes nothing: the same
cp "${good_crt}" "${service_crt}"
# shellcheck disable=SC2317 # called by sca
openssl() {
  [ "$1" = x509 ] && return 0
  command openssl "$@"
}
export -f openssl
run_sca create pub service
assert_eq 1 "${status}" "create pub, empty output: exit status"
[[ "${err}" == *"create pub: could not extract the public key"* ]] \
  || fail "create pub, empty output: message: ${err}"
[ -e "${service_pub}" ] && fail "create pub, empty output: ${service_pub} left behind"
[ -e "${service_pub}.new" ] && fail "create pub, empty output: ${service_pub}.new left behind"
unset -f openssl
export -n openssl

# --- (b) --force on a garbage certificate: the old .pub stays, no .bak
step create pub service
assert_eq "${orig_pub_sha}" "$(sha "${service_pub}")" "create pub, good crt: public key"
garbage_crt
run_sca create pub --force service
assert_eq 1 "${status}" "create pub --force, garbage crt: exit status"
assert_eq "${orig_pub_sha}" "$(sha "${service_pub}")" "create pub --force, garbage crt: public key"
assert_eq "" "$(baks "${service_pub}")" "create pub --force, garbage crt: .bak files"
[ -e "${service_pub}.new" ] && fail "create pub --force, garbage crt: ${service_pub}.new left behind"

# --- (b) --force on a good certificate: one .bak with the old key; a
# leftover .new of a killed run is cleared and does not count
cp "${good_crt}" "${service_crt}"
echo "leftover" > "${service_pub}.new"
step create pub --force service
bak=$(baks "${service_pub}")
assert_eq 1 "$(grep -c . <<<"${bak}")" "create pub --force: number of .bak files"
assert_eq "${orig_pub_sha}" "$(sha "${bak}")" "create pub --force: .bak holds the old key"
assert_eq "${orig_pub_sha}" "$(sha "${service_pub}")" "create pub --force: public key"
[ -e "${service_pub}.new" ] && fail "create pub --force: ${service_pub}.new left behind"
rm -f "${bak}"

# --- (c) an empty .pub does not block create pub and is not backed up
: > "${service_pub}"
step create pub service
assert_eq "${orig_pub_sha}" "$(sha "${service_pub}")" "create pub over an empty .pub: public key"
assert_eq "" "$(baks "${service_pub}")" "create pub over an empty .pub: .bak files"
assert_eq "$(printf '%o' $(( 0666 & ~0$(umask) )))" "$(mode "${service_pub}")" \
  "create pub: mode of the public key"

# --- (d) create pub_ssh on a garbage certificate, with no .pub and with an
# empty one, leaves no .pub, ssh key or temp file. a file entity reports the
# missing .pub; one on a security key runs create pub, which stops on openssl
assert_ssh_clean() {
  [ -e "${service_pub}" ] && fail "$1: ${service_pub} left behind"
  [ -e "${service_pub}.new" ] && fail "$1: ${service_pub}.new left behind"
  [ -e "${service_pub_ssh}" ] && fail "$1: ${service_pub_ssh} left behind"
  local tmp
  tmp=$(find "${service_dir}" -maxdepth 1 -name "$(basename "${service_pub_ssh}").*" ! -name '*.bak')
  [ -n "${tmp}" ] && fail "$1: temp file left behind: ${tmp}"
}
garbage_crt
rm -f "${service_pub_ssh}"
for use_security_key in false true; do
  step config set service use_security_key "${use_security_key}"
  for pub in none empty; do
    name="create pub_ssh (use_security_key=${use_security_key}, ${pub} .pub)"
    rm -f "${service_pub}"
    [ "${pub}" = empty ] && : > "${service_pub}"
    run_sca create pub_ssh service
    assert_eq 1 "${status}" "${name}: exit status"
    if [ "${use_security_key}" = true ]; then
      [[ "${err}" == *"create pub: could not extract the public key from ${service_crt}."* ]] \
        || fail "${name}: message: ${err}"
    else
      [[ "${err}" == *"public key not found"* ]] || fail "${name}: message: ${err}"
    fi
    assert_ssh_clean "${name}"
  done
done
step config set service use_security_key false
cp "${good_crt}" "${service_crt}"

# --- (e) display csr: a good request is shown, a corrupt one exits non-zero
step display csr service
[[ "${out}" == *"Certificate Request:"* ]] || fail "display csr: output: ${out}"
echo "this is not a request" > "${service_csr}"
run_sca display csr service
assert_eq 1 "${status}" "display csr, corrupt csr: exit status"
[[ "${err}" == *"display csr: could not read the certificate signing request ${service_csr}."* ]] \
  || fail "display csr, corrupt csr: message: ${err}"
[ "$(grep -c . <<<"${err}")" -ge 2 ] \
  || fail "display csr, corrupt csr: openssl's stderr not shown: ${err}"

# nothing tried to reach a security key
assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
