#!/bin/bash
# config set ca domain: the domain is a suffix appended to the ca name, so
# `sca config set ca domain acme.com` for ca acme would make the ca domain
# acmeacme.com. a domain that is not empty and doesn't start with '.' must
# fail with a hint and leave sca.config byte for byte as it was. setting the
# ca name or domain prints the resulting ca domain; other settings, and the
# commands that switch an entity for a moment, don't.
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

# refused HINT ARGS... - sca ARGS must fail, give HINT on stderr, and leave
# the config file as it was
refused() {
  local hint="$1" output status before="${HOME}/before.config"
  shift
  cp "${config}" "${before}"
  output="$(run_sca "$@" 2>&1 > /dev/null)"
  status=$?
  [ "${status}" -ne 0 ] || fail "sca $* exited 0"
  assert_eq "${hint}" "${output}" "stderr of sca $*"
  cmp -s "${before}" "${config}" \
    || fail "config file changed by sca $*: $(diff "${before}" "${config}")"
}

# prints EXPECTED ARGS... - sca ARGS must succeed and print exactly EXPECTED
prints() {
  local expected="$1" output
  shift
  output="$(run_sca "$@" 2> /dev/null)" || fail "sca $* exited non-zero"
  assert_eq "${expected}" "${output}" "stdout of sca $*"
}

step config create all
prints "ca domain: acme.com (name 'acme' + suffix '.com')" config set ca acme "Acme Inc"

# the whole domain: the hint gives the suffix
refused "domain is a suffix appended to the ca name 'acme'; for acme.com use: sca config set ca domain .com" \
  config set ca domain acme.com
assert_sourced domain .com
# anything else without a leading dot: the hint adds the dot
refused "domain is a suffix appended to the ca name 'acme'; to get acme.com use: sca config set ca domain .com" \
  config set ca domain com
refused "domain is a suffix appended to the ca name 'acme'; to get acme.example.org use: sca config set ca domain .example.org" \
  config set ca domain example.org

prints "ca domain: acme.org (name 'acme' + suffix '.org')" config set ca domain .org
assert_sourced domain .org
prints "ca domain: acme.com (name 'acme' + suffix '.com')" config set ca domain .com
assert_sourced domain .com

# an empty suffix, for a ca whose name is already its domain
prints "ca domain: acme (name 'acme' + suffix '')" config set ca domain ""
assert_sourced domain ""
prints "ca domain: acme (name 'acme' + suffix '')" config set ca acme
step config set ca domain .com

# the name in both forms
prints "ca domain: newco.com (name 'newco' + suffix '.com')" config set ca newco "New Co"
prints "ca domain: newco.com (name 'newco' + suffix '.com')" config set ca name newco
prints "ca domain: acme.com (name 'acme' + suffix '.com')" config set ca acme "Acme Inc"

# other ca settings print nothing
prints "" config set ca caps_name "Acme Inc"
prints "" config set ca use_security_key false

# a request for another ca switches the ca for a moment, without the line
output="$(run_sca request ca other "Other Inc" 2> /dev/null)" || fail "sca request ca other exited non-zero"
[[ "${output}" != *"ca domain:"* ]] || fail "sca request ca other printed the ca domain: ${output}"
assert_eq '"acme" "Acme Inc"' "$(run_sca config get ca)" "config get ca after request"

test_done
