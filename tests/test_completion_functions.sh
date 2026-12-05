#!/bin/bash
# the bash completion script defines every _sca_* function it calls, so a
# merge that drops one from a src/**/complete_bash.sh can't pass unnoticed,
# and registers _sca_complete for sca
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

script="${test_home}/sca-completion.bash"
sca completion bash > "${script}" 2>&1 \
  || fail "sca completion bash fails: $(cat "${script}")"

# in a clean shell: source the script, then print 'registered: ' and the
# complete line for sca, and 'missing: NAME' for each referenced _sca_* name
# that is not a defined function. The match is anchored, so the _sca_ inside
# a longer name (get_sca_usb_stick_boards) is not taken for a function.
# shellcheck disable=SC2016 # expanded by the inner shell
output=$(bash --norc --noprofile -c '
  source "$1" 2> "$2" >/dev/null
  [ ! -s "$2" ] || echo "source error: $(cat "$2")"
  echo "registered: $(complete -p sca 2>&1)"
  names=$(grep -oE "(^|[^[:alnum:]_])_sca_[[:alnum:]_]+" "$1" \
    | sed "s/^[^_]//" | sort -u)
  echo "found: $(wc -w <<< "${names}")"
  for name in ${names}; do
    declare -F "${name}" >/dev/null || echo "missing: ${name}"
  done
' bash "${script}" "${test_home}/source-errors" 2>&1)

while IFS= read -r line; do
  case "${line}" in
    "source error: "*) fail "sourcing the completion script prints ${line#source error: }" ;;
    "missing: "*) fail "the completion script calls ${line#missing: } but does not define it" ;;
    "registered: "*)
      [[ "${line}" =~ \ -F\ _sca_complete\ (.*\ )?sca$ ]] \
        || fail "the completion for sca is not _sca_complete: ${line#registered: }" ;;
    "found: "*)
      [ "${line#found: }" -gt 0 ] \
        || fail "no _sca_* names found in the completion script" ;;
    *) fail "unexpected output: ${line}" ;;
  esac
done <<< "${output}"

test_done
