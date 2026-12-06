#!/bin/bash
# name constraints on the root and the sub-CA certificates (#463). strongSwan
# 6 refuses every certificate under a CA whose name constraints hold a form
# its constraints plugin can't check ("NameConstraint not supported"): it
# knows email, DNS, IP and directory names, not URIs. so a default root and
# sub-CA certificate permit exactly the email, DNS and IP names they did
# before, with no URI and no other form, and a normal host certificate still
# verifies against the chain.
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

# step ARGS... - run sca ARGS; on failure report it and stop the file
step() {
  local output status
  output="$(timeout -k 5 60 bash "${SCA}" "$@" 2>&1 </dev/null)"
  status=$?
  [ "${status}" -eq 0 ] && return 0
  fail "sca $* exited ${status}"
  [ -n "${output}" ] && echo "${output}" >&2
  test_done
}

# names CRT - the name constraints of CRT, one per line, without the
# Permitted:/Excluded: headers and the indentation
names() {
  openssl x509 -in "$1" -noout -ext nameConstraints \
    | sed -e '1d' -e 's/^ *//' -e '/^Permitted:$/d' -e '/^Excluded:$/d'
}

# unsupported CRT - the name constraints of CRT strongSwan can't check:
# anything that isn't an email, DNS, IP or directory name
unsupported() {
  names "$1" | grep -Ev '^(email|DNS|IP|DirName):'
}

keys="${HOME}/.sca/keys/test"
ca_crt="${keys}/test-ca-crt.pem"
subca_crt="${keys}/ops/test-ops-subca-crt.pem"
host_crt="${keys}/ops/hosts/box/test-ops-box-crt.pem"

step config create all
step config set ca test "Test Inc"
step config set subca ops Ops Admin Ops O.A.
step config set ca use_security_key false
step config set subca use_security_key false
step config set host box
step create key ca
step create csr ca
step create crt ca
step create key subca
step create csr subca
step approve subca
step create key host
step create csr host
step approve host
for file in "${ca_crt}" "${subca_crt}" "${host_crt}"; do
  assert_file_exists "${file}"
done

# the permitted subtrees a default CA had before #463, less the URIs
# (full_domain is test.com for ca test, local_domain is cluster.local)
expected="email:test.com
email:.test.com
DNS:test.com
DNS:.test.com
DNS:cluster.local
DNS:.cluster.local
IP:0.0.0.0/255.255.255.255
IP:0:0:0:0:0:0:0:0/FFFF:FFFF:FFFF:FFFF:FFFF:FFFF:FFFF:FFFF"
for crt in "${ca_crt}" "${subca_crt}"; do
  assert_eq "" "$(unsupported "${crt}")" \
    "name constraints strongSwan can't check in $(basename "${crt}")"
  names "${crt}" | grep -q '^URI:' && fail "$(basename "${crt}") has a URI name constraint"
  assert_eq "${expected}" "$(names "${crt}")" "name constraints of $(basename "${crt}")"
done

# the constraints that are left still let a normal host certificate through
assert_eq "${host_crt}: OK" \
  "$(openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" "${host_crt}" 2>&1)" \
  "openssl verify of the host certificate"

# the check finds a URI constraint: a root from a template with the old
# lines back in
template="${HOME}/.sca/config/openssl_template.ini"
sed -i 's/^#\(permitted;URI\.[0-9]=\)/\1/' "${template}"
grep -q '^permitted;URI\.0=' "${template}" || fail "no URI line to put back in the template"
step config create all
step create crt --force ca
[ -n "$(unsupported "${ca_crt}")" ] \
  || fail "a root with URI name constraints passed the check: $(names "${ca_crt}")"

assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
