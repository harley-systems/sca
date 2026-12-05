#!/bin/bash
################################################################################
# sca test helpers - source this at the top of every tests/test_*.sh
#
# Sourcing this file:
#   - moves HOME to a fresh temporary folder (removed on exit), so a test can
#     never read or write the real ~/.sca. Add any other temporary path to
#     test_cleanup (test_cleanup+=(PATH)) to have it removed too; don't set
#     your own EXIT trap
#   - clears the environment variables sca would otherwise pick up from the
#     caller's shell (sca_conf_folder, config_file, ...)
#   - defines SCA (path to the built build/sca.sh) and the sca() wrapper
#
# A test file is a plain bash script: call the assert_* functions, then end
# with test_done, which exits non-zero if any assertion failed. A file that
# exits without calling test_done (forgotten, or an early exit) fails too, so
# failed assertions can't be hidden.

tests_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCA="${SCA:-$(dirname "${tests_dir}")/build/sca.sh}"
if [ ! -f "${SCA}" ]; then
  echo "error: ${SCA} not found. run 'make' (or 'make check') first." >&2
  exit 2
fi

test_home="$(mktemp -d "${TMPDIR:-/tmp}/sca-test.XXXXXX")" || exit 2

test_failures=0
test_done_called=false
# extra paths to remove on exit
test_cleanup=()

# test_exit - EXIT trap: remove the temporary folders; fail a file that
# ended without test_done, so a skipped or early exit can't hide failures
test_exit() {
  local status=$?
  rm -rf "${test_home}" "${test_cleanup[@]}"
  if [ "${test_done_called}" != true ]; then
    echo "  FAIL: $0 exited without test_done (${test_failures} assertion(s) failed)" >&2
    [ "${status}" -ne 0 ] || status=1
  fi
  exit "${status}"
}
trap test_exit EXIT

export HOME="${test_home}"
unset sca_conf_folder config_file conventions_file demo_folder verbosity

# run the built sca, the same way a user would run the installed one
sca() {
  bash "${SCA}" "$@"
}

fail() {
  echo "  FAIL: $*" >&2
  test_failures=$((test_failures + 1))
}

# assert_eq EXPECTED ACTUAL [MESSAGE]
assert_eq() {
  [ "$1" == "$2" ] || fail "${3:-values differ}: expected '$1', got '$2'"
}

# assert_file_exists FILE [MESSAGE]
assert_file_exists() {
  [ -f "$1" ] || fail "${2:-file missing}: $1"
}

# assert_succeeds COMMAND [ARGS...] - command must exit 0
assert_succeeds() {
  local output
  if ! output="$("$@" 2>&1)"; then
    fail "expected success: $*"
    [ -n "${output}" ] && echo "${output}" >&2
  fi
}

# assert_fails COMMAND [ARGS...] - command must exit non-zero
assert_fails() {
  "$@" >/dev/null 2>&1 && fail "expected failure: $*"
}

# fence_commands FILE HEADING - the command lines (no comments or blank lines)
# of the first shell fence after the line HEADING in FILE, for tests that run
# a doc's steps as written
fence_commands() {
  awk -v heading="$2" '
    $0 == heading { found = 1; next }
    found && !in_fence && /^```(bash|sh)$/ { in_fence = 1; next }
    in_fence && /^```/ { exit }
    in_fence && !/^[ \t]*(#|$)/ { print }
  ' "$1"
}

# path_without TOOL DIR - fill the empty folder DIR with links to every
# command on PATH except TOOL, so PATH="DIR" hides TOOL from sca. fails when
# a link can't be made or TOOL is still found
path_without() {
  local tool=$1 bin=$2 built=true dir cmd name
  local -a path_dirs
  IFS=: read -ra path_dirs <<< "${PATH}"
  for dir in "${path_dirs[@]}"; do
    [ -d "${dir}" ] || continue
    for cmd in "${dir}"/*; do
      name="$(basename "${cmd}")"
      [ "${name}" = "${tool}" ] && continue
      if [ ! -x "${cmd}" ] || [ -d "${cmd}" ] || [ -e "${bin}/${name}" ]; then
        continue
      fi
      ln -s "${cmd}" "${bin}/${name}" 2> /dev/null || built=false
    done
  done
  [ "${built}" = true ] && ! PATH="${bin}" command -v "${tool}" > /dev/null
}

# the subcommands each dispatcher accepts, read from its source, for tests
# that must cover every subcommand without a typed list
src_dir="$(dirname "${tests_dir}")/src"

# command:variable the dispatcher in src/<command>/<command>.sh switches on.
# import takes no subcommand, so it has nothing to check.
# shellcheck disable=SC2034 # used by the tests that source this file
dispatchers=(
  security_key:security_key_command
  create:document_type
  display:document_type
  export:document_type
  config:config_verb
  init:system
  list:list_entity
  request:entity
)

# command:name accepted only to reject it, so not listed in help
# shellcheck disable=SC2034 # used by the tests that source this file
dispatcher_excluded=(
  init:yubikey # replaced by security_key init, see test_init_yubikey_removed.sh
)

# dispatcher_names COMMAND VARIABLE [FILE] - print the arm labels of the case
# on VARIABLE in FILE (default src/<command>/<command>.sh), one per line. The
# block ends at the esac with the same indentation as its case, so a case
# nested in an arm (display matches "$1" in one) is skipped; labels starting
# with - (options like -h) are dropped as well.
dispatcher_names() {
  local variable=$2 file=${3:-${src_dir}/$1/$1.sh}
  awk -v var="${variable}" '
    !inside && $0 ~ "^ *case \"?\\$" var "\"? in *$" {
      inside = 1
      match($0, /^ */); indent = RLENGTH
      next
    }
    inside {
      match($0, /^ */)
      if ($1 == "esac" && RLENGTH == indent) exit
      if ($1 == "case") { nested++; next }
      if ($1 == "esac") { nested--; next }
      if (nested) next
      # an arm label line: name|name... ) with nothing after it
      if ($0 ~ /^ *[^()#;"$]+\) *$/) {
        sub(/\).*/, ""); gsub(/ /, "")
        n = split($0, labels, "|")
        for (i = 1; i <= n; i++)
          if (labels[i] != "*" && labels[i] !~ /^-/) print labels[i]
      }
    }
  ' "${file}"
}

# test_done - report the result of this test file and exit with it
test_done() {
  test_done_called=true
  if [ "${test_failures}" -gt 0 ]; then
    echo "  ${test_failures} assertion(s) failed" >&2
    exit 1
  fi
  exit 0
}
