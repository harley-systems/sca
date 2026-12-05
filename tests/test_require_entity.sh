#!/bin/bash
# every command that takes an entity checks it first, with one message: a
# missing, empty or unknown entity (a typo, shell code) stops the command with
# exit 1 before it reaches eval, a file, the config or a security key (#443).
#
# the security key tools are stubbed to fail and log, as in
# test_create_crt_args.sh, so a run that got past the check would show.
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

# a valid config; the entities keep their default security key settings, so
# a command that got past the check would reach for a key
sca config create all > /dev/null 2>&1 || { fail "sca config create all"; test_done; }

# the commands run from an empty folder, which must stay empty
work_dir="$(mktemp -d "${TMPDIR:-/tmp}/sca-test-work.XXXXXX")" || exit 2
test_cleanup+=("${work_dir}")
cd "${work_dir}" || exit 2

config="${HOME}/.sca/config/sca.config"

# snapshot_files - every file under ~/.sca except the log, which sca may
# write to on any run
snapshot_files() {
  find "${HOME}/.sca" -type f ! -name '*.log' | sort
}

before_files="$(snapshot_files)"
before_config="$(cat "${config}")"

all_entities=(ca subca user host service)

# msg_required COMMAND - the message for a missing entity
msg_required() {
  printf "sca %s: entity is required.\nuse sca %s -h for help." "$1" "$1"
}
# msg_invalid COMMAND VALUE ALLOWED... - the message for an unknown entity
msg_invalid() {
  local command="$1" value="$2"
  shift 2
  local list="" i
  for (( i = 1; i <= $#; i++ )); do
    if [ "$i" -eq 1 ]; then
      list="'${!i}'"
    elif [ "$i" -eq $# ]; then
      list+=" and '${!i}'"
    else
      list+=", '${!i}'"
    fi
  done
  printf "sca %s: invalid entity '%s'. supported values are %s.\nuse sca %s -h for help." \
    "${command}" "${value}" "${list}" "${command}"
}

# rejected MESSAGE ARGS... - sca ARGS must exit 1 with MESSAGE on stderr and
# nothing on stdout, and change nothing under ~/.sca or in the work folder
rejected() {
  local message="$1" out err status
  shift
  err="$(run_sca "$@" 2>&1 >"${HOME}/stdout")"
  status=$?
  out="$(cat "${HOME}/stdout")"
  rm -f "${HOME}/stdout"
  assert_eq 1 "${status}" "exit status of sca ${*@Q}"
  assert_eq "${message}" "${err}" "stderr of sca ${*@Q}"
  assert_eq "" "${out}" "stdout of sca ${*@Q}"
  if grep -qE 'unary operator|command not found' <<< "${err}"; then
    fail "shell error from sca ${*@Q}: ${err}"
  fi
  assert_eq "" "$(ls -A "${work_dir}")" "files in the work folder after sca ${*@Q}"
  assert_eq "${before_files}" "$(snapshot_files)" "files under ~/.sca after sca ${*@Q}"
  assert_eq "${before_config}" "$(cat "${config}")" "sca.config after sca ${*@Q}"
}

# check_command ALLOWED_LIST COMMAND... - the table row of one command: no
# entity, an empty one, an unknown one, shell code, and -h without an entity
check_command() {
  local -a allowed
  read -r -a allowed <<< "$1"
  shift
  local -a words=("$@")
  local command="${words[*]}" value
  rejected "$(msg_required "${command}")" "${words[@]}"
  rejected "$(msg_required "${command}")" "${words[@]}" ''
  for value in bogus 'x;touch pwned'; do
    rejected "$(msg_invalid "${command}" "${value}" "${allowed[@]}")" "${words[@]}" "${value}"
  done
  assert_succeeds run_sca "${words[@]}" -h
}

all="${all_entities[*]}"
check_command "${all}" approve
check_command "${all}" request
check_command "${all}" create key
check_command "${all}" create csr
check_command "${all}" create crt
check_command "${all}" create pub
check_command "${all}" create pub_ssh
check_command "${all}" create crt_pub_ssh
check_command "${all}" display key
check_command "${all}" display csr
check_command "${all}" display crt
check_command "${all}" display pub
check_command "${all}" display pub_ssh
check_command "${all}" export csr
check_command "${all}" export crt_pub_ssh
check_command "user host service" export p12
check_command "subca user host service" revoke

# the commands that take a subset refuse the others
rejected "$(msg_invalid "export p12" ca user host service)" export p12 ca
rejected "$(msg_invalid "export p12" subca user host service)" export p12 subca
rejected "$(msg_invalid revoke ca subca user host service)" revoke ca

# the entity is checked before the signer
rejected "$(msg_invalid approve bogus "${all_entities[@]}")" approve bogus --sign-by bogus
rejected "$(msg_invalid revoke bogus subca user host service)" revoke --sign-by bogus bogus

{ [ -e "${HOME}/pwned" ] || [ -e "${work_dir}/pwned" ]; } && fail "an entity argument was run as a command"
assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
