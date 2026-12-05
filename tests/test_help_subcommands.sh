#!/bin/bash
# every subcommand a dispatcher's case accepts is listed in the command's
# --help, and a subcommand's own further_read.txt replaces its parent's.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# --help may need a configuration to exist
sca config create all >/dev/null 2>&1

for entry in "${dispatchers[@]}"; do
  command=${entry%%:*}
  variable=${entry#*:}
  names=$(dispatcher_names "${command}" "${variable}")
  if [ -z "${names}" ]; then
    fail "${command}: no subcommands found in the case on \$${variable}"
    continue
  fi
  help=$(sca "${command}" --help 2>&1)
  while IFS= read -r name; do
    [[ " ${dispatcher_excluded[*]} " == *" ${command}:${name} "* ]] && continue
    grep -qE "^ *(- +)?${name} +- " <<< "${help}" \
      || fail "sca ${command} --help does not list '${name}'"
  done <<< "${names}"
done

# a subcommand's own further_read.txt replaces its parent's
help=$(sca create key --help 2>&1)
grep -qF "sca security_key init --help" <<< "${help}" \
  || fail "sca create key --help lacks its own further read text"
grep -qF "Run 'sca create <document_type> -h'" <<< "${help}" \
  && fail "sca create key --help shows its parent's further read text"

# an empty one falls back to the parent's
help=$(sca create csr --help 2>&1)
grep -qF "Run 'sca create <document_type> -h'" <<< "${help}" \
  || fail "sca create csr --help lacks its parent's further read text"

test_done
