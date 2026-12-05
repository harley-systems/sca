#!/bin/bash
# sca stops before doing anything on a bash older than 4.4 or a non-GNU getopt
# (stock macOS), with one message saying what it found and what to install
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

fakebin="$(mktemp -d "${TMPDIR:-/tmp}/sca-test-bin.XXXXXX")" || exit 2
test_cleanup+=("${fakebin}")
bash_bin="$(command -v bash)"
# shellcheck disable=SC2016 # the literal line sca prints
brew_line='On macOS: brew install bash gnu-getopt, and put $(brew --prefix gnu-getopt)/bin first in PATH.'
bash_found="bash ${BASH_VERSION}"

# write_getopt STATUS - a fake getopt that exits STATUS (BSD getopt exits 0
# on -T, util-linux getopt exits 4)
write_getopt() {
  printf '#!/bin/sh\nexit %s\n' "$1" > "${fakebin}/getopt"
  chmod 755 "${fakebin}/getopt"
}

# assert_refused FOUND COMMAND... - sca exits 1 with exactly the message
# naming FOUND, and writes nothing under $HOME
assert_refused() {
  local found="$1" output status
  shift
  output="$("$@" 2>&1)"
  status=$?
  assert_eq 1 "${status}" "exit status of: ${*:2}"
  assert_eq "sca needs bash 4.4 or newer and GNU getopt (found ${bash_found}, ${found}).
${brew_line}" "${output}" "message of: ${*:2}"
  [ -z "$(ls -A "${HOME}")" ] || fail "${*:2} wrote under \$HOME: $(ls -A "${HOME}")"
}

# a non-GNU getopt: every entry point is refused, before parsing or logging
write_getopt 0
for args in "config get" "--help" "-h" "completion bash" "-v config get"; do
  # shellcheck disable=SC2086 # split args into words
  assert_refused "a non-GNU getopt" env PATH="${fakebin}:${PATH}" "${bash_bin}" "${SCA}" ${args}
done

# getopt fails some other way: still a non-GNU getopt
write_getopt 2
assert_refused "a non-GNU getopt" env PATH="${fakebin}:${PATH}" "${bash_bin}" "${SCA}" config get

# no getopt on PATH at all
rm -f "${fakebin}/getopt"
assert_refused "no getopt" env PATH="${fakebin}" "${bash_bin}" "${SCA}" config get

# the bash version check, with fake versions (sourcing defines the functions
# without running sca; its last line, the run guard, returns 1; with a fake
# getopt, sourcing prints its own message and stops after the function)
check_version() {
  # shellcheck source=/dev/null
  (. "${SCA}" 2>/dev/null; sca_check_requirements "$@")
}
for version in "3 2 3.2.57" "4 3 4.3.48"; do
  # shellcheck disable=SC2086 # split version into its three arguments
  output="$(check_version ${version} 2>&1)" && fail "bash ${version##* } accepted"
  assert_eq "sca needs bash 4.4 or newer and GNU getopt (found bash ${version##* }, GNU getopt).
${brew_line}" "${output}" "message for bash ${version##* }"
done
for version in "4 4 4.4.0" "5 2 5.2.21" "10 0 10.0.0"; do
  # shellcheck disable=SC2086 # split version into its three arguments
  output="$(check_version ${version} 2>&1)" || fail "bash ${version##* } refused"
  assert_eq "" "${output}" "output for bash ${version##* }"
done

# old bash and non-GNU getopt: one message names both
write_getopt 0
# an installed sca on PATH, so the sourcing probe below can't mistake it for the function
printf '#!/bin/sh\nexit 0\n' > "${fakebin}/sca"
chmod 755 "${fakebin}/sca"
output="$(PATH="${fakebin}:${PATH}" check_version 3 2 3.2.57 2>&1)" && fail "bash 3.2 with non-GNU getopt accepted"
assert_eq "sca needs bash 4.4 or newer and GNU getopt (found bash 3.2.57, a non-GNU getopt).
${brew_line}" "${output}" "message for bash 3.2 with a non-GNU getopt"

# sourcing from a shell that fails the check stops the sourcing, not the shell
# shellcheck disable=SC2016 # expanded by the inner bash
output="$(PATH="${fakebin}:${PATH}" "${bash_bin}" -c '. "$1"; echo "still here $(declare -F sca > /dev/null && echo function)"' _ "${SCA}" 2>/dev/null)"
assert_eq "still here " "${output}" "sourcing with a non-GNU getopt"

# the normal path: real getopt and this bash print nothing extra
output="$(sca --help 2>&1)" || fail "sca --help fails with the real getopt"
[[ "${output}" != *"sca needs bash"* ]] || fail "sca --help prints the requirements message"

test_done
