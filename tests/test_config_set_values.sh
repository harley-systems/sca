#!/bin/bash
# config set values: every value given to `sca config set` must be saved and
# read back exactly as given. spaces, quotes and shell syntax must not split
# the value, break the sed that saves it, or run when the config is sourced.
# commands that switch an entity for a moment (request, display) must put the
# spaced values back exactly, and leave the config file alone when they fail.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

config="${HOME}/.sca/config/sca.config"

# run_sca - the built sca with stdin closed, so a prompt fails instead of
# waiting, and a timeout, so a hang fails fast
run_sca() {
  timeout -k 5 60 bash "${SCA}" "$@" < /dev/null
}

# step ARGS... - run sca ARGS; on failure report it and stop the file
step() {
  local output status
  output="$(run_sca "$@" 2>&1)"
  status=$?
  [ "${status}" -eq 0 ] && return 0
  fail "sca $* exited ${status}"
  [ -n "${output}" ] && echo "${output}" >&2
  test_done
}

# assert_sourced VAR EXPECTED [FILE] - sourcing FILE (the config by default;
# set -u, in a subshell) gives VAR_default exactly EXPECTED
assert_sourced() {
  local actual file="${3:-${config}}"
  # shellcheck source=/dev/null
  actual="$(set -u; . "${file}" > /dev/null 2>&1; v="$1_default"; printf '%s.' "${!v}")"
  assert_eq "$2." "${actual}" "sourced $1_default from ${file##*/}"
}

step config create all
assert_succeeds bash -n "${config}"
# the shipped default holds a space too
assert_sourced caps_name "Harley Systems"

# a value with every character that used to break: two spaces, $(...),
# backticks, / & \ ' " and a glob
nasty="a\$(touch \"${HOME}/pwned\")\`touch \"${HOME}/pwned2\"\`/&'\"\\*  b"

# key-value form
step config set ca caps_name "Test Inc"
assert_eq '"harley" "Test Inc"' "$(run_sca config get ca)" "config get ca (key-value)"
assert_sourced caps_name "Test Inc"

# positional form
step config set ca test "Test  Inc *"
assert_eq '"test" "Test  Inc *"' "$(run_sca config get ca)" "config get ca (positional)"
assert_sourced name test
assert_sourced caps_name "Test  Inc *"

step config set ca caps_name "${nasty}"
assert_eq "\"test\" \"${nasty}\"" "$(run_sca config get ca)" "config get ca (shell characters)"
assert_sourced caps_name "${nasty}"

step config set subca ops "Ops Team" "Van Der Berg" "Anna Maria" "A. M."
assert_eq '"ops" "Ops Team" "Van Der Berg" "Anna Maria" "A. M."' \
  "$(run_sca config get subca)" "config get subca"
assert_sourced subca_surname "Van Der Berg"

step config set user use_security_key false
step config set user alice "Alice Smith" "Smith Jones" "Alice B" "A. B."
assert_eq '"alice" "Alice Smith" "Smith Jones" "Alice B" "A. B."' \
  "$(run_sca config get user)" "config get user"
assert_sourced user_given_name "Alice B"

step config set user surname "${nasty}"
assert_eq "\"alice\" \"Alice Smith\" \"${nasty}\" \"Alice B\" \"A. B.\"" \
  "$(run_sca config get user)" "config get user (shell characters)"
assert_sourced user_surname "${nasty}"

# nothing in any value ran, and the config file still parses and sources
[ -e "${HOME}/pwned" ] && fail "a \$(...) in a value ran"
[ -e "${HOME}/pwned2" ] && fail "a backtick command in a value ran"
assert_succeeds bash -n "${config}"
assert_succeeds bash -c "set -u; . '${config}'"

# config save writes the same values, quoted, to a file that sources back to
# exactly them. the path has spaces, and is new: with stdin closed the
# overwrite prompt would return without writing
step config set user name "Test  Inc *"
saved_dir="${HOME}/saved dir"
saved="${saved_dir}/s a.config"
mkdir -p "${saved_dir}"
step config save "${saved}"
assert_file_exists "${saved}"
assert_eq "s a.config" "$(ls "${saved_dir}")" "config save writes exactly the given path"
assert_succeeds bash -n "${saved}"
assert_eq "" "$(bash -c "set -u; . \"\$1\"" _ "${saved}" 2>&1)" "sourcing the saved config prints nothing"
assert_sourced name test "${saved}"
assert_sourced caps_name "${nasty}" "${saved}"
assert_sourced subca_surname "Van Der Berg" "${saved}"
assert_sourced user_name "Test  Inc *" "${saved}"
assert_sourced user_surname "${nasty}" "${saved}"
assert_sourced user_given_name "Alice B" "${saved}"
assert_sourced caps_suffix "" "${saved}"
[ -e "${HOME}/pwned" ] && fail "a \$(...) in a saved value ran"
[ -e "${HOME}/pwned2" ] && fail "a backtick command in a saved value ran"

# config save writes every *_algo, and config reset puts them back to the
# defaults in the config file
step config set ca use_security_key false
step config set subca use_security_key false
step config set ca algo ed25519
step config set subca algo ec-p384
step config set service algo ec-p256
step config set host algo ED25519
algo_saved="${saved_dir}/algo.config"
step config save "${algo_saved}"
assert_sourced ca_algo ed25519 "${algo_saved}"
assert_sourced subca_algo ec-p384 "${algo_saved}"
assert_sourced service_algo ec-p256 "${algo_saved}"
assert_sourced host_algo ED25519 "${algo_saved}"
assert_sourced user_algo ec-p256 "${algo_saved}"
# sca.sh is sourced (it runs nothing then), so reset's exports can be read
# back in the same shell. reset reads the defaults from a config saved before
# any *_algo was set
reset_config="${HOME}/reset.config"
cp "${saved}" "${reset_config}"
assert_eq "ec-p384 ec-p384 ec-p256 ec-p256 ec-p256" \
  "$(ca_algo=ec-p256 subca_algo=ed25519 service_algo=ed25519 host_algo=ec-p384 \
    user_algo=ed25519 bash -c '. "$1"; sca -c "$2" config reset > /dev/null 2>&1
    echo "${ca_algo} ${subca_algo} ${service_algo} ${host_algo} ${user_algo}"' \
    _ "${SCA}" "${reset_config}" < /dev/null)" \
  "*_algo after config reset"

# switching to another user for a moment puts the spaced values back. openssl
# reads '$' in its config as a variable, so issue with plain spaced names
step config set ca caps_name "Test Inc"
step config set user surname "Smith Jones"
before_config="$(cat "${config}")"
before_get="$(run_sca config get user)"
step request user bob "Bob B" B Bob BB
step display csr user bob
step display key user bob
assert_eq "${before_get}" "$(run_sca config get user)" "config get user after switching"
assert_eq "${before_config}" "$(cat "${config}")" "config file after switching"

# switch_fails ARGS... - sca ARGS, which switches to another entity id for a
# moment, must fail with an error and leave the config file and config get as
# they were
switch_fails() {
  local output status
  output="$(run_sca "$@" 2>&1)"
  status=$?
  [ "${status}" -ne 0 ] || fail "sca $* exited 0"
  [ -n "${output}" ] || fail "sca $* failed without an error message"
  assert_eq "${before_get}" "$(run_sca config get user)" "config get user after sca $*"
  cmp -s "${before_file}" "${config}" \
    || fail "config file changed by sca $*: $(diff "${before_file}" "${config}")"
  # put it back, so the next command starts from the same config
  cp "${before_file}" "${config}"
}

before_file="${HOME}/before.config"
cp "${config}" "${before_file}"
# carol has no files, so each of these fails after the switch
switch_fails display crt user carol
switch_fails display csr user carol
switch_fails display pub user carol
switch_fails display key user carol
switch_fails approve user carol "Carol C" C Carol CC
# request has nothing missing to fail on, so fail its openssl
# shellcheck disable=SC2317 # called by sca
openssl() { return 1; }
export -f openssl
switch_fails request user carol "Carol C" C Carol CC
unset -f openssl

test_done
