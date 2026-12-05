#!/bin/bash
# a fresh config holds a placeholder identity (#426): create csr and request
# refuse to issue anything in its name, and say which command sets it, before
# a key or a csr is written. once it is set, the certificates carry it and no
# country, state or city. init demo brings its own identity and leaves the
# user's sca.config alone.
#
# software keys only; the security key tools are stubbed to fail, as in
# test_config_set_names.sh, so the run can never touch a real key.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# shellcheck disable=SC2317 # the stubs are called by sca
{
  ykman() { return 1; }
  yubico-piv-tool() { return 1; }
  pkcs11-tool() { return 1; }
  p11tool() { return 1; }
  gpg() { return 1; }
}
export -f ykman yubico-piv-tool pkcs11-tool p11tool gpg

src="$(dirname "${tests_dir}")/src"
config="${HOME}/.sca/config/sca.config"
keys="${HOME}/.sca/keys"

run_sca() {
  timeout -k 5 120 bash "${SCA}" "$@" < /dev/null
}

# step ARGS... - run sca ARGS; stop the file if it fails
step() {
  local output
  output="$(run_sca "$@" 2>&1)" && return 0
  fail "sca $* exited $?"
  [ -n "${output}" ] && echo "${output}" >&2
  test_done
}

# snapshot_files - every file under ~/.sca except the log
snapshot_files() {
  find "${HOME}/.sca" -type f ! -name '*.log' | sort
}

# refused MESSAGE ARGS... - sca ARGS exits 1 with MESSAGE on stderr and writes,
# moves or removes no file under ~/.sca
refused() {
  local message="$1" output status before_files
  shift
  before_files="$(snapshot_files)"
  output="$(run_sca "$@" 2>&1 >/dev/null)"
  status=$?
  assert_eq 1 "${status}" "exit status of sca $*"
  assert_eq "${message}" "${output}" "stderr of sca $*"
  assert_eq "${before_files}" "$(snapshot_files)" "files under ~/.sca after sca $*"
}

ca_hint="sca config set ca <name> \"<Organisation>\" (and its domain with sca config set ca domain <.tld>)"
subca_hint="sca config set subca <subca> <name> <surname> <given_name> <initials>"
user_hint="sca config set user <user> <name> <surname> <given_name> <initials>"

# --- the placeholders refused are the ones config create writes
for var in name caps_name subca subca_name subca_surname subca_given_name \
    subca_initials user user_name user_surname user_given_name user_initials; do
  # shellcheck source=/dev/null
  assert_eq "$(. "${src}/config/create/default_sca_config.sh"; v="${var}_default"; printf '%s.' "${!v}")" \
    "$(. "${src}/common/placeholder.sh"; v="common_placeholder_${var}"; printf '%s.' "${!v}")" \
    "placeholder ${var} matches default_sca_config.sh"
done

step config create all

# --- init demo has its own identity, and leaves sca.config as it was
before_config="$(cat "${config}")"
step init demo "${HOME}/demo"
assert_eq "${before_config}" "$(cat "${config}")" "sca.config after init demo"
assert_file_exists "${HOME}/demo/user-key/demo/demo-subca/services/vpn/demo-demo-subca-vpn-crt.pem" \
  "the demo's service certificate"

step config set ca use_security_key false
step config set subca use_security_key false
step config set user use_security_key false

# --- create csr refuses the placeholder ca, and leaves an existing csr alone
ca_csr="${keys}/example/example-ca-csr.pem"
refused "the ca still has the placeholder name 'example', which the ca certificate would carry. set it first: ${ca_hint}" \
  create csr ca
[ -e "${ca_csr}" ] && fail "a refused create csr wrote ${ca_csr}"
mkdir -p "$(dirname "${ca_csr}")"
echo "an earlier csr" > "${ca_csr}"
refused "the ca still has the placeholder name 'example', which the ca certificate would carry. set it first: ${ca_hint}" \
  create csr --force ca
assert_eq "an earlier csr" "$(cat "${ca_csr}")" "the existing csr after a refused create csr --force"
rm -rf "${keys}/example"

# --- the organisation is checked on its own
step config set ca caps_name "Test Inc"
refused "the ca still has the placeholder name 'example', which the service certificate would carry. set it first: ${ca_hint}" \
  create csr service
step config set ca test "Example Org"
refused "the ca still has the placeholder caps_name 'Example Org', which the host certificate would carry. set it first: ${ca_hint}" \
  create csr host

# --- request refuses before create_key, so no key is left behind
step config set ca example "Example Org"
refused "the ca still has the placeholder name 'example', which the subca certificate would carry. set it first: ${ca_hint}" \
  request subca
refused "the ca still has the placeholder name 'example', which the user certificate would carry. set it first: ${ca_hint}" \
  request user
# names given on the command line get past the user's own check
refused "the ca still has the placeholder name 'example', which the user certificate would carry. set it first: ${ca_hint}" \
  request user bob "Bob B" B Bob B.B.

# --- a real ca: its certificate carries it, and no country, state or city
step config set ca test "Test Inc"
step create key ca
step create csr ca
step create crt ca
ca_crt="${keys}/test/test-ca-crt.pem"
assert_eq "subject=O = Test Inc, OU = IT, CN = Test Inc CA, emailAddress = it@test.com" \
  "$(openssl x509 -in "${ca_crt}" -noout -subject)" "subject of the ca certificate"

# --- the subca's own fields, each in turn
refused "the subca still has the placeholder id 'example-subca'. set it first: ${subca_hint}" \
  request subca
[ -e "${keys}/test/example-subca" ] && fail "a refused request subca left a folder behind"
step config set subca ops Ops Admin Ops O.A.
for field in name:Example surname:Subca given_name:Example initials:X.X.; do
  step config set subca "${field%%:*}" "${field#*:}"
  refused "the subca still has the placeholder ${field%%:*} '${field#*:}'. set it first: ${subca_hint}" \
    create csr subca
  refused "the subca still has the placeholder ${field%%:*} '${field#*:}'. set it first: ${subca_hint}" \
    request subca
  [ -e "${keys}/test/ops/private/test-ops-subca-key.pem" ] \
    && fail "a refused request subca left a key behind (${field%%:*})"
  step config set subca ops Ops Admin Ops O.A.
done

# --- the ca signs a subca and a leaf from the new template: policy_c_o_match
# accepts a subject with no country
step request subca
step approve subca
subca_crt="${keys}/test/ops/test-ops-subca-crt.pem"
assert_succeeds openssl verify -CAfile "${ca_crt}" "${subca_crt}"
step request service api
step approve service api
assert_succeeds openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" \
  "${keys}/test/ops/services/api/test-ops-api-crt.pem"

# --- the user: refused with its placeholders, issued with names of its own
refused "the user still has the placeholder id 'example-user'. set it first: ${user_hint}" \
  request user
step request user bob "Bob B" B Bob B.B.
step approve user bob
assert_succeeds openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" \
  "${keys}/test/ops/users/bob/test-ops-bob-crt.pem"

test_done
