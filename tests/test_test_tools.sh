#!/bin/bash
# sca test: the air-gapped run needs qemu-img, qemu-system-x86_64 and
# mkfs.ext4. when one is missing, sca test stops before the online checks and
# names sca install --usb-stick-tools. -s and -a (inside the guest) don't check.
#
# PATH is a folder linking every tool of this host except the qemu ones, so the
# test runs the same whether or not the host has qemu.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

tools_bin="$(mktemp -d "${TMPDIR:-/tmp}/sca-test-bin.XXXXXX")" || exit 2
test_cleanup+=("${tools_bin}")
for dir in /usr/local/sbin /usr/local/bin /usr/sbin /usr/bin /sbin /bin; do
  for tool in "${dir}"/*; do
    case "${tool##*/}" in qemu-img | qemu-system-x86_64 ) continue ;; esac
    [ -e "${tools_bin}/${tool##*/}" ] || ln -s "${tool}" "${tools_bin}/${tool##*/}"
  done
done

# run sca test from the built sca with the checks stubbed out: each says it was
# reached, and the air-gapped run is never started
# shellcheck disable=SC2317 # the stubs are called by sca
sca_test() {
  (
    # shellcheck source=/dev/null
    . "${SCA}"
    tests_online() { echo "online checks reached"; echo "PASS stub" > "$2"; }
    tests_offline() { echo "offline checks reached"; echo "PASS stub" > "$2"; }
    download_ubuntu_sha256sums() { echo "download reached" >&2; exit 3; }
    sca test "$@"
  )
}

sca config create all >/dev/null 2>&1 || fail "config create all"

# no qemu: exit 1 naming the missing tools and the install option, before the
# online checks
output="$(PATH="${tools_bin}" sca_test 2>&1)"
status=$?
assert_eq 1 "${status}" "sca test without qemu exits 1: ${output}"
[[ "${output}" == *"missing tools: qemu-img qemu-system-x86_64. run 'sca install --usb-stick-tools' to install them."* ]] \
  || fail "the missing tools and sca install --usb-stick-tools are named: ${output}"
[[ "${output}" != *"online checks reached"* ]] \
  || fail "the online checks are not run without qemu: ${output}"
[[ "${output}" != *"download reached"* ]] || fail "nothing is downloaded: ${output}"

# -s skips the air-gapped run, so qemu is not needed
output="$(PATH="${tools_bin}" sca_test -s 2>&1)"
status=$?
assert_eq 0 "${status}" "sca test -s without qemu exits 0: ${output}"
[[ "${output}" == *"online checks reached"* ]] || fail "-s runs the online checks: ${output}"
[[ "${output}" != *"--usb-stick-tools"* ]] || fail "-s does not check for qemu: ${output}"

# -a runs inside the guest, which has no qemu
output="$(PATH="${tools_bin}" sca_test -a 2>&1)"
status=$?
assert_eq 0 "${status}" "sca test -a without qemu exits 0: ${output}"
[[ "${output}" == *"offline checks reached"* ]] || fail "-a runs the checks: ${output}"
[[ "${output}" != *"--usb-stick-tools"* ]] || fail "-a does not check for qemu: ${output}"

test_done
