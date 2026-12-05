#!/bin/bash
# config set yubikey policies: `sca config set <entity> yubikey_touch_policy`
# and `... yubikey_pin_policy` take only the values yubico-piv-tool accepts on
# import-key. any other value must fail with the allowed values and leave
# sca.config byte for byte as it was, instead of failing later at upload.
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

# assert_sourced VAR EXPECTED - sourcing the config (set -u, in a subshell)
# gives VAR_default exactly EXPECTED
assert_sourced() {
  local actual
  # shellcheck source=/dev/null
  actual="$(set -u; . "${config}" > /dev/null 2>&1; v="$1_default"; printf '%s.' "${!v}")"
  assert_eq "$2." "${actual}" "sourced $1_default"
}

# refused ALLOWED ARGS... - sca ARGS must fail, name the ALLOWED values in its
# error, and leave the config file as it was
refused() {
  local allowed="$1" output status before="${HOME}/before.config"
  shift
  cp "${config}" "${before}"
  output="$(run_sca "$@" 2>&1)"
  status=$?
  [ "${status}" -ne 0 ] || fail "sca $* exited 0"
  [[ "${output}" == *"${allowed}"* ]] \
    || fail "sca $* did not list the allowed values: ${output}"
  cmp -s "${before}" "${config}" \
    || fail "config file changed by sca $*: $(diff "${before}" "${config}")"
}

touch_values="'never', 'always' and 'cached'"
pin_values="'never', 'once' and 'always'"

step config create all

refused "${touch_values}" config set subca yubikey_touch_policy cachd
refused "${pin_values}" config set user yubikey_pin_policy sometimes
for entity in ca subca user host service; do
  refused "${touch_values}" config set "${entity}" yubikey_touch_policy ''
  refused "${pin_values}" config set "${entity}" yubikey_pin_policy ''
  # matched exactly: yubico-piv-tool takes lowercase only
  refused "${touch_values}" config set "${entity}" yubikey_touch_policy Cached
  # once is a pin policy, not a touch policy, and cached the other way round
  refused "${touch_values}" config set "${entity}" yubikey_touch_policy once
  refused "${pin_values}" config set "${entity}" yubikey_pin_policy cached
done

for entity in ca subca user host service; do
  for value in never always cached; do
    step config set "${entity}" yubikey_touch_policy "${value}"
    assert_sourced "${entity}_yubikey_touch_policy" "${value}"
  done
  for value in never once always; do
    step config set "${entity}" yubikey_pin_policy "${value}"
    assert_sourced "${entity}_yubikey_pin_policy" "${value}"
  done
done

test_done
