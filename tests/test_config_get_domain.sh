#!/bin/bash
# config get domain prints the ca's full domain, name + domain suffix (#482);
# a bare config get, or domain with an id, fails with a short error; every
# example in config get's help runs; completion offers domain.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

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

step config create all

# the shipped defaults
assert_eq "example.com" "$(run_sca config get domain)" "config get domain (defaults)"

# every example in the help runs
reference="${src_dir}/config/get/help/reference.md"
examples="$(fence_commands "${reference}" "**Examples:**")"
[ -n "${examples}" ] || fail "no examples found in ${reference}"
while read -r example; do
  read -ra words <<< "${example#sca }"
  run_sca "${words[@]}" > /dev/null 2>&1 || fail "help example exited $?: ${example}"
done <<< "${examples}"

# after changing the ca and its suffix
step config set ca acme "Acme Inc"
step config set ca domain .io
assert_eq "acme.io" "$(run_sca config get domain)" "config get domain (acme .io)"

# the entity output is unchanged and still quoted
assert_eq '"acme" "Acme Inc"' "$(run_sca config get ca)" "config get ca"

# a bare config get: exit 1, a short error, nothing on stdout
stdout="$(run_sca config get 2>/dev/null)"
status=$?
assert_eq 1 "${status}" "config get (no setting) exit status"
assert_eq "" "${stdout}" "config get (no setting) stdout"
stderr="$(run_sca config get 2>&1 >/dev/null)"
[[ "${stderr}" == *"setting is missing"* ]] || fail "config get (no setting) error: ${stderr}"
[[ "${stderr}" == *"'domain'"* ]] || fail "config get (no setting) error does not list domain: ${stderr}"

# domain takes no id
stdout="$(run_sca config get domain other 2>/dev/null)"
status=$?
assert_eq 1 "${status}" "config get domain other exit status"
assert_eq "" "${stdout}" "config get domain other stdout"

# an unknown setting lists domain among the supported values
stderr="$(run_sca config get foo 2>&1 >/dev/null)" && fail "config get foo succeeded"
[[ "${stderr}" == *"'domain'"* ]] || fail "config get foo error does not list domain: ${stderr}"

# complete_get WORD... - the suggestions for 'sca config get WORD...', the
# last word being the one completed
complete_get() {
  (
    # shellcheck source=/dev/null
    . <(sca completion bash) 2>/dev/null
    # shellcheck disable=SC2034 # COMP_* and current_word are read by the completion
    {
      COMP_WORDS=(sca config get "$@")
      COMP_CWORD=$((${#COMP_WORDS[@]} - 1))
      current_word="${COMP_WORDS[COMP_CWORD]}"
    }
    suggestions=()
    _sca_config_get_complete 2
    echo "${suggestions[*]}"
  )
}
assert_eq "ca subca host service user domain" "$(complete_get "")" "sca config get <TAB>"
assert_eq "domain" "$(complete_get d)" "sca config get d<TAB>"
assert_eq "" "$(complete_get domain "")" "sca config get domain <TAB>"

test_done
