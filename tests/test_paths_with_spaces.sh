#!/bin/bash
# a config file or a HOME whose path contains a space works exactly as one
# without (#332): sca -c PATH and config load PATH use that file, and config
# create, config set, create key and create csr run without shell errors.
#
# software keys only; the security key tools are stubbed to fail, as in
# test_config_set_names.sh, so the run can never touch a real key.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

export HOME="${test_home}/home dir"
mkdir -p "${HOME}"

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

# step ARGS... - sca ARGS must exit 0 and write nothing to stderr
step() {
  local status=0
  timeout -k 5 60 bash "${SCA}" "$@" < /dev/null > /dev/null 2> "${err}" || status=$?
  [ "${status}" -eq 0 ] || fail "sca $* exited ${status}"
  [ -s "${err}" ] && { fail "sca $* wrote to stderr:"; cat "${err}" >&2; }
}

# (a) a HOME with a space: the whole software ca flow up to the csr
step config create all
step config set ca use_security_key false
step config set ca algo rsa
step config set ca test "Test Inc"
step create key ca
step create csr ca
assert_file_exists "${HOME}/.sca/keys/test/private/test-ca-key.pem" "ca key written under the spaced HOME"
assert_file_exists "${HOME}/.sca/keys/test/test-ca-csr.pem" "ca csr written under the spaced HOME"

# (b) sca -c with a spaced path uses that file, not ~/.sca/config/sca.config
other_dir="${test_home}/some dir"
mkdir -p "${other_dir}"
other="${other_dir}/x.config"
sed 's/^export name_default=.*/export name_default=other/' \
  "${HOME}/.sca/config/sca.config" > "${other}"
out="$(bash "${SCA}" -c "${other}" config get ca 2> "${err}")"
assert_eq '"other" "Test Inc"' "${out}" "sca -c with a spaced path reads that file"
[ -s "${err}" ] && { fail "sca -c with a spaced path wrote to stderr:"; cat "${err}" >&2; }

# (c) config load with a spaced path
step config load "${other}"

# (d) the log (-d) under a spaced HOME: no ambiguous redirect
step -d config get ca
assert_file_exists "${HOME}/.sca/log" "log written under the spaced HOME"

# (e) with the log on, the stderr redirect prepended to eval'd openssl
# commands must keep the spaced log path whole: the key is written and no
# stray file appears at the path cut at the space
key="${HOME}/.sca/keys/test/private/test-ca-key.pem"
step -d create key ca --force
assert_file_exists "${key}" "ca key written with the log on under the spaced HOME"
[ -e "${test_home}/home" ] && fail "stray file at the log path cut at the space"

test_done
