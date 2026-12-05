#!/bin/bash
# sca request <entity> <other id> puts the loose csr copy in that id's own
# transfer folder, not the current entity's (#428). the transfer folders are
# set by config_resolve once the folder suffixes are known, so the first
# resolve of a run doesn't put the copy at the transfer root either, and a
# conventions file written by an older sca, which still sets them, is
# overridden. export p12 without -o still writes to the transfer root.
#
# software keys only; the security key tools are stubbed to fail, as in
# test_ca_flow.sh, so the run can never touch a real key.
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

run_sca() {
  timeout -k 5 60 bash "${SCA}" "$@" < /dev/null
}

# step ARGS... - run sca ARGS; stop the file if it fails
step() {
  local output
  output="$(run_sca "$@" 2>&1)" && return 0
  fail "sca $* exited $?"
  [ -n "${output}" ] && echo "${output}" >&2
  test_done
}

transfer="${HOME}/.sca/transfer"

# no_loose_csr_at_root - the transfer root holds archives only
no_loose_csr_at_root() {
  local loose
  loose="$(find "${transfer}" -maxdepth 1 -name '*-csr.pem')"
  [ -z "${loose}" ] || fail "loose csr at the transfer root: ${loose}"
}

# absent FILE MESSAGE
absent() {
  [ -e "$1" ] && fail "$2: $1"
}

step config create all
for entity in ca subca service host user; do
  step config set "${entity}" use_security_key false
done
step config set ca test "Test Inc"
step config set subca ops Ops Admin Ops O.A.
step config set service service web
step config set host host www
step config set user alice Alice Smith Alice AS

step create key ca
step create csr ca
step create crt ca

# a sub-ca with the same id as the current one: the copy goes to its folder
step request subca ops
step approve subca ops
assert_file_exists "${transfer}/test/ops/test-ops-subca-csr.pem" "request subca ops copy"
no_loose_csr_at_root

# the current user, no switch: under users/alice, not at the root
step request user alice
assert_file_exists "${transfer}/test/ops/users/alice/test-ops-alice-csr.pem" "request user alice copy"
no_loose_csr_at_root

# another user while alice is current
before_config="$(cat "${HOME}/.sca/config/sca.config")"
step request user bob Bob Smith Bob BS
assert_file_exists "${transfer}/test/ops/users/bob/test-ops-bob-csr.pem" "request user bob copy"
absent "${transfer}/test/ops/users/alice/test-ops-bob-csr.pem" "bob's csr in alice's folder"
assert_file_exists "${transfer}/test-ops-bob-csr.pem.tgz" "request user bob archive"
assert_eq "test/ops/users/bob/test-ops-bob-csr.pem" \
  "$(tar tzf "${transfer}/test-ops-bob-csr.pem.tgz")" "request user bob archive content"
no_loose_csr_at_root
assert_eq '"alice" "Alice" "Smith" "Alice" "AS"' "$(run_sca config get user)" \
  "config get user after request user bob"

# another host while www is current, and the current host
step request host db
assert_file_exists "${transfer}/test/ops/hosts/db/test-ops-db-csr.pem" "request host db copy"
absent "${transfer}/test/ops/hosts/www" "a www host folder after request host db"
assert_eq '"www"' "$(run_sca config get host)" "config get host after request host db"
step request host www
assert_file_exists "${transfer}/test/ops/hosts/www/test-ops-www-csr.pem" "request host www copy"
absent "${transfer}/test/ops/hosts/www/test-ops-db-csr.pem" "db's csr in www's folder"

# another service while web is current
step request service api
assert_file_exists "${transfer}/test/ops/services/api/test-ops-api-csr.pem" "request service api copy"
absent "${transfer}/test/ops/services/web" "a web service folder after request service api"
assert_eq '"web"' "$(run_sca config get service)" "config get service after request service api"
no_loose_csr_at_root
assert_eq "${before_config}" "$(cat "${HOME}/.sca/config/sca.config")" \
  "config file after the requests"

# export csr of the current service goes to its own folder too
step create key service
step create csr service
step export csr service
assert_file_exists "${transfer}/test/ops/services/web/test-ops-web-csr.pem" "export csr service copy"
no_loose_csr_at_root

# export p12 without -o still writes to the transfer root
step approve service
step export p12 service -p "p12-test-password"
assert_file_exists "${transfer}/web.p12" "export p12 default output"
absent "${transfer}/test/ops/services/web/web.p12" "p12 in the service folder"

# a conventions file from an older sca still sets the transfer folders, to
# the transfer root on a first resolve: config_resolve overrides them
conventions="${HOME}/.sca/config/sca.conventions"
for entity in ca subca service host user; do
  echo "export ${entity}_transfer_files_folder=\${transfer_folder}\${${entity}_files_folder_suffix}" \
    >> "${conventions}"
done
step request user carol Carol Smith Carol CS
assert_file_exists "${transfer}/test/ops/users/carol/test-ops-carol-csr.pem" \
  "request user carol copy with old conventions"
absent "${transfer}/test/ops/users/alice/test-ops-carol-csr.pem" \
  "carol's csr in alice's folder with old conventions"
no_loose_csr_at_root

[ -s "${key_tools_log}" ] && fail "a security key tool was called: $(cat "${key_tools_log}")"

test_done
