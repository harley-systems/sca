#!/bin/bash
# export crt_pub_ssh (and approve, which ends with it): the bundle holds the
# crt, pub and pub_ssh of the ca, the sub-ca and the entity, each once and
# only those that exist, with no tar errors; a missing or failing ssh-keygen
# leaves no ssh public key file anywhere, never an empty one; an empty one
# from an earlier run is replaced without --force; and a failing tar fails
# the export and approve.
#
# no security key is used: the tools that could reach one are stubbed as
# exported shell functions that record the call and fail.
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

bash_bin="$(command -v bash)"

# run_sca ARGS... - the built sca with stdin closed and a timeout; sets
# status and err (stderr)
run_sca() {
  local err_file="${HOME}/stderr"
  timeout -k 5 60 "${bash_bin}" "${SCA}" "$@" < /dev/null > /dev/null 2> "${err_file}"
  status=$?
  err="$(cat "${err_file}")"
}

# step ARGS... - run sca ARGS; on failure report it and stop the file
step() {
  run_sca "$@"
  [ "${status}" -eq 0 ] && return 0
  fail "sca $* exited ${status}: ${err}"
  test_done
}

# no_tar_errors NAME - the last sca run printed nothing from tar
no_tar_errors() {
  grep -q "tar:" <<< "${err}" && fail "$1: tar printed errors: ${err}"
}

# members ARCHIVE - the sorted member list of ARCHIVE
members() {
  tar tzf "$1" 2>&1 | sort
}

# no_duplicates NAME ARCHIVE - no member of ARCHIVE is listed twice
no_duplicates() {
  local dups
  dups="$(tar tzf "$2" 2>&1 | sort | uniq -d)"
  assert_eq "" "${dups}" "$1: members listed twice"
}

have_ssh_keygen=false
command -v ssh-keygen > /dev/null && have_ssh_keygen=true

step config create all
step config set ca test "Test Inc"
step config set subca ops Aharon Haravon Aharon A.H.
step config set service service web
step config set ca use_security_key false
step config set subca use_security_key false
step config set service use_security_key false

keys="${HOME}/.sca/keys"
transfer="${HOME}/.sca/transfer/"
service_dir="${keys}/test/ops/services/web"
service_pub_ssh="${service_dir}/test-ops-web-pub.ssh"
service_bundle="${transfer}test-ops-web-crt.pem.tgz"
subca_bundle="${transfer}test-ops-subca-crt.pem.tgz"

step create key ca
step create csr ca
step create crt ca
step create key subca
step create csr subca
step approve subca
no_tar_errors "approve subca"
no_duplicates "approve subca" "${subca_bundle}"
step create key service
step create csr service
step approve service
no_tar_errors "approve service"
no_duplicates "approve service" "${service_bundle}"

# an ordinary ec leaf with ssh-keygen: the same nine members as always
all_members="test/ops/services/web/test-ops-web-crt.pem
test/ops/services/web/test-ops-web-pub.pem
test/ops/services/web/test-ops-web-pub.ssh
test/ops/test-ops-subca-crt.pem
test/ops/test-ops-subca-pub.pem
test/ops/test-ops-subca-pub.ssh
test/test-ca-crt.pem
test/test-ca-pub.pem
test/test-ca-pub.ssh"
no_ssh_members="$(grep -v 'pub\.ssh$' <<< "${all_members}")"
if [ "${have_ssh_keygen}" = true ]; then
  assert_eq "${all_members}" "$(members "${service_bundle}")" "members of the service bundle"
  [ -s "${service_pub_ssh}" ] || fail "approve left no or an empty ${service_pub_ssh}"
  [ -s "${transfer}test/ops/services/web/test-ops-web-pub.ssh" ] \
    || fail "the service's pub.ssh is not in the transfer folder"
else
  echo "  skip: ssh-keygen not installed, the nine-member bundle is not checked"
fi

# a leaf whose pub.ssh is gone: no tar errors, and the bundle has exactly the
# files that exist (no stale copy of the service's pub.ssh either)
rm -f "${service_pub_ssh}"
step export crt_pub_ssh service
no_tar_errors "export, no service pub.ssh"
expected="$(grep -v 'web-pub\.ssh$' <<< "${all_members}")"
[ "${have_ssh_keygen}" = true ] || expected="${no_ssh_members}"
assert_eq "${expected}" "$(members "${service_bundle}")" "members without the service's pub.ssh"
[ -e "${transfer}test/ops/services/web/test-ops-web-pub.ssh" ] \
  && fail "export left a stale service pub.ssh in the transfer folder"

# ssh-keygen hidden from PATH: approve warns naming the package, exits 0,
# and no pub.ssh exists in the key folder, the transfer folder or the bundle
no_keygen_bin="$(mktemp -d "${TMPDIR:-/tmp}/sca-no-keygen.XXXXXX")"
test_cleanup+=("${no_keygen_bin}")
built=true
IFS=: read -ra path_dirs <<< "${PATH}"
for dir in "${path_dirs[@]}"; do
  [ -d "${dir}" ] || continue
  for tool in "${dir}"/*; do
    name="$(basename "${tool}")"
    [ "${name}" = ssh-keygen ] && continue
    if [ ! -x "${tool}" ] || [ -d "${tool}" ] || [ -e "${no_keygen_bin}/${name}" ]; then
      continue
    fi
    ln -s "${tool}" "${no_keygen_bin}/${name}" 2> /dev/null || built=false
  done
done
if [ "${built}" = true ] && ! PATH="${no_keygen_bin}" command -v ssh-keygen > /dev/null; then
  PATH="${no_keygen_bin}" run_sca approve -f service
  assert_eq 0 "${status}" "approve without ssh-keygen: exit status (${err})"
  assert_contains_warning="warning: no ssh public key for 'service': ssh-keygen is not installed (package openssh-client; 'sca install' installs it)."
  grep -qF "${assert_contains_warning}" <<< "${err}" \
    || fail "approve without ssh-keygen: no warning naming openssh-client: ${err}"
  no_tar_errors "approve without ssh-keygen"
  [ -e "${service_pub_ssh}" ] && fail "approve without ssh-keygen left ${service_pub_ssh}"
  [ -e "${transfer}test/ops/services/web/test-ops-web-pub.ssh" ] \
    && fail "approve without ssh-keygen left a pub.ssh in the transfer folder"
  grep -q 'web-pub\.ssh$' <<< "$(members "${service_bundle}")" \
    && fail "approve without ssh-keygen put a pub.ssh in the bundle"
else
  echo "  skip: could not build a PATH without ssh-keygen"
fi

# ssh-keygen that fails and prints nothing: the "can't convert" warning, and
# no file left behind
failing_bin="$(mktemp -d "${TMPDIR:-/tmp}/sca-failing-keygen.XXXXXX")"
test_cleanup+=("${failing_bin}")
printf '#!/bin/sh\nexit 1\n' > "${failing_bin}/ssh-keygen"
chmod +x "${failing_bin}/ssh-keygen"
rm -f "${service_pub_ssh}"
PATH="${failing_bin}:${PATH}" run_sca create pub_ssh service
assert_eq 0 "${status}" "create pub_ssh, failing ssh-keygen: exit status (${err})"
grep -q "can't convert the key" <<< "${err}" \
  || fail "create pub_ssh, failing ssh-keygen: no warning: ${err}"
[ -e "${service_pub_ssh}" ] && fail "a failing ssh-keygen left ${service_pub_ssh}"
leftovers="$(find "${service_dir}" -name 'test-ops-web-pub.ssh*')"
assert_eq "" "${leftovers}" "files left by a failing ssh-keygen"

# ssh-keygen that succeeds but prints nothing: no empty file either
printf '#!/bin/sh\nexit 0\n' > "${failing_bin}/ssh-keygen"
PATH="${failing_bin}:${PATH}" run_sca create pub_ssh service
assert_eq 0 "${status}" "create pub_ssh, silent ssh-keygen: exit status (${err})"
[ -e "${service_pub_ssh}" ] && fail "a silent ssh-keygen left an empty ${service_pub_ssh}"

# an empty pub.ssh from an earlier run is replaced without --force; a real
# one still needs --force
if [ "${have_ssh_keygen}" = true ]; then
  : > "${service_pub_ssh}"
  run_sca create pub_ssh service
  assert_eq 0 "${status}" "create pub_ssh over an empty file: exit status (${err})"
  [ -s "${service_pub_ssh}" ] || fail "the empty ${service_pub_ssh} was not replaced"
  assert_eq "" "$(find "${service_dir}" -name 'test-ops-web-pub.ssh.*.bak')" \
    "backups of an empty pub.ssh"
  run_sca create pub_ssh service
  assert_eq 1 "${status}" "create pub_ssh over a real file without --force: exit status"
  grep -q "already exists" <<< "${err}" \
    || fail "create pub_ssh over a real file: no 'already exists': ${err}"
else
  echo "  skip: ssh-keygen not installed, replacing an empty pub.ssh is not checked"
fi

# a failing tar fails the export and approve, naming the archive
rm -f "${service_bundle}"
mkdir "${service_bundle}"
run_sca export crt_pub_ssh service
assert_eq 1 "${status}" "export with a failing tar: exit status"
grep -qF "could not create '${service_bundle}'" <<< "${err}" \
  || fail "export with a failing tar: the archive is not named: ${err}"
run_sca approve -f service
assert_eq 1 "${status}" "approve with a failing tar: exit status"
grep -qF "could not create '${service_bundle}'" <<< "${err}" \
  || fail "approve with a failing tar: the archive is not named: ${err}"
rmdir "${service_bundle}"

# an unknown entity is refused before anything is read
run_sca export crt_pub_ssh 'bogus'
assert_eq 1 "${status}" "export of an unknown entity: exit status"
grep -q "invalid entity 'bogus'" <<< "${err}" \
  || fail "export of an unknown entity: no message: ${err}"

# nothing tried to reach a security key
assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
