#!/bin/bash
# sca init demo works when the demo folder or HOME contains a space (#480):
# it exits 0, builds the same folders and config files as a space-free run,
# signs a service certificate that verifies against the demo ca and sub-ca,
# and creates nothing at the path cut at the space.
#
# software keys only; the security key tools are stubbed to fail, as in
# test_paths_with_spaces.sh, so the run can never touch a real key.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

key_tools_log="${test_home}/key-tools.log"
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

err="${test_home}/stderr"
# run sca from an empty folder, so a path split at the space shows up here
work_dir="${test_home}/cwd"
mkdir -p "${work_dir}"
cd "${work_dir}" || exit 2

# step ARGS... - sca ARGS must exit 0 and write nothing to stderr. without
# ssh-keygen, create pub_ssh warns that it writes no ssh public key: that one
# warning is allowed. init demo reads a prompt only when its folder exists:
# stdin is /dev/null and every demo folder is fresh
step() {
  local status=0
  timeout -k 5 300 bash "${SCA}" "$@" < /dev/null > /dev/null 2> "${err}" || status=$?
  [ "${status}" -eq 0 ] || fail "sca $* exited ${status}"
  if ! command -v ssh-keygen > /dev/null; then
    sed -i '/^warning: no ssh public key for .*ssh-keygen is not installed/d' "${err}"
  fi
  [ -s "${err}" ] && { fail "sca $* wrote to stderr:"; cat "${err}" >&2; }
}

# check_demo DEMO_FOLDER - the demo's folders and config files exist, and
# its service certificate verifies against the demo ca and sub-ca
check_demo() {
  local demo="$1" f
  for f in ca-key ca-transfer subca-key subca-transfer user-key user-transfer; do
    [ -d "${demo}/${f}" ] || fail "no ${f}/ in ${demo}"
  done
  for f in ca-demo ca-test subca-demo-subca subca-daniel user-demo-user; do
    assert_file_exists "${demo}/${f}-sca.config" "${f}-sca.config in ${demo}"
  done
  local keys="${demo}/user-key/demo"
  local ca_crt="${keys}/demo-ca-crt.pem"
  local subca_crt="${keys}/demo-subca/demo-demo-subca-subca-crt.pem"
  local service_crt="${keys}/demo-subca/services/gitlab/demo-demo-subca-gitlab-crt.pem"
  assert_file_exists "${service_crt}" "demo service certificate in ${demo}"
  assert_eq "${service_crt}: OK" \
    "$(openssl verify -CAfile "${ca_crt}" -untrusted "${subca_crt}" "${service_crt}" 2>&1)" \
    "openssl verify of the demo service chain in ${demo}"
}

# (a) a HOME with a space and the demo folder under it
export HOME="${test_home}/home dir"
mkdir -p "${HOME}"
step config create all
step init demo "${HOME}/demo"
check_demo "${HOME}/demo"
[ -e "${test_home}/home" ] && fail "stray file at the spaced HOME cut at the space"

# (b) a demo folder with a space under a space-free HOME
export HOME="${test_home}/plain"
mkdir -p "${HOME}" "${test_home}/demo dir"
step config create all
step init demo "${test_home}/demo dir/demo"
check_demo "${test_home}/demo dir/demo"
[ -e "${test_home}/demo" ] && fail "stray file at the spaced demo folder cut at the space"

[ -z "$(ls -A "${work_dir}")" ] || \
  fail "init demo wrote into the current folder: $(ls -A "${work_dir}")"
[ -s "${key_tools_log}" ] && { fail "a security key tool was called:"; cat "${key_tools_log}" >&2; }

test_done
