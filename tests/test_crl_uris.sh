#!/bin/bash
# crl distribution points of the certificates sca signs (#462). every
# certificate carries one, and each is an http:// or https:// address: the
# root certificate points at the root's crl, and the sub-CA, user, host and
# service certificates at the sub-CA's crl. user certificates used to carry
# the words ca_crl_uris and subca_crl_uris, section names of the template's
# [ subca_crls ] list written in as text.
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

# step ARGS... - run the built sca with stdin closed and a timeout; on
# failure report it and stop the file
step() {
  local output status
  output="$(timeout -k 5 60 bash "${SCA}" "$@" 2>&1 < /dev/null)"
  status=$?
  [ "${status}" -eq 0 ] && return 0
  fail "sca $* exited ${status}"
  [ -n "${output}" ] && echo "${output}" >&2
  test_done
}

# crl_uris CRT - the URI: entries of CRT's crl distribution points, one a line
crl_uris() {
  openssl x509 -in "$1" -noout -ext crlDistributionPoints 2> /dev/null \
    | sed -n 's/^ *URI://p'
}

# assert_crl_uri EXPECTED CRT NAME - CRT's only crl distribution point is
# EXPECTED, and every one it has is an http:// or https:// address
assert_crl_uri() {
  local uris uri
  if [ ! -f "$2" ]; then
    fail "$3: $2 missing"
    return
  fi
  uris="$(crl_uris "$2")"
  [ -n "${uris}" ] || fail "$3 certificate has no crl distribution point"
  while IFS= read -r uri; do
    [ -z "${uri}" ] && continue
    [[ "${uri}" =~ ^https?:// ]] \
      || fail "$3 certificate has a crl distribution point that is not an address: ${uri}"
  done <<< "${uris}"
  assert_eq "$1" "${uris}" "$3 certificate crl distribution points"
}

# the default template has no list of crl section names to bring the bug back
template="${HOME}/.sca/config/openssl_template.ini"
step config create all
assert_file_exists "${template}"
grep -n 'crls *\]\|@ca_crls\|@subca_crls' "${template}" \
  && fail "the default template has a crls section or refers to one"

step config set ca test "Test Inc"
step config set ca domain .lab
step config set subca ops Ops Admin Ops O.A.
step config set ca use_security_key false
step config set subca use_security_key false
step create key ca
step create csr ca
step create crt ca
step create key subca
step create csr subca
step approve subca
step request user alice "Alice Smith" Smith Alice A.S.
step approve user alice
step request host nas
step approve host nas
step request service web
step approve service web

keys="${HOME}/.sca/keys/test"
ca_crl="http://crl.test.lab/test/test-ca-crl.pem"
subca_crl="http://crl.test.lab/test/ops/test-ops-subca-crl.pem"
assert_crl_uri "${ca_crl}" "${keys}/test-ca-crt.pem" "root"
assert_crl_uri "${subca_crl}" "${keys}/ops/test-ops-subca-crt.pem" "sub-CA"
assert_crl_uri "${subca_crl}" "${keys}/ops/users/alice/test-ops-alice-crt.pem" "user"
assert_crl_uri "${subca_crl}" "${keys}/ops/hosts/nas/test-ops-nas-crt.pem" "host"
assert_crl_uri "${subca_crl}" "${keys}/ops/services/web/test-ops-web-crt.pem" "service"

# nothing tried to reach a security key
assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
