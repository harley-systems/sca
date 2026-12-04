#!/bin/bash
# Check that README.md and the top-level help name every sca command
#
# Usage: check-readme-commands.sh [REPO_ROOT]
#
# The commands are the src/<command>/ directories with help files
# (src/<command>/help/command_title.txt), the same set build-docs.sh renders a
# page for. Fails, naming each command, when either of these differs from it:
#   README.md         - the `<command>` rows of the table under '## Commands'
#   src/help/syntax.txt - the '  - <verb>   - ...' lines 'sca --help' prints
# Only the set of names is compared: the README's descriptions are written for
# a new reader and may differ from the help's. Run by 'make docs-check'.
#
# REPO_ROOT defaults to the repository this script is in.

set -e

cd "${1:-$(dirname "$0")/..}"
export LC_ALL=C

tmp=$(mktemp -d)
trap 'rm -rf "${tmp}"' EXIT

# commands are the src/ directories with help files; src/common/help only
# holds the help template
for title in src/*/help/command_title.txt; do
    [ -f "${title}" ] || continue
    command=${title#src/}
    echo "${command%%/*}"
done | sort -u > "${tmp}/src"

# the first column of the table rows between '## Commands' and the next '## '
# heading, so the README's other tables are never read
awk '
    /^## / { in_commands = ($0 == "## Commands") ; next }
    in_commands && match($0, /^\| `[^`]+` \|/) {
        name = substr($0, 4, RLENGTH - 6)
        print name
    }
' README.md | sort -u > "${tmp}/readme"

sed -n 's/^  - \([^ ]*\) .*/\1/p' src/help/syntax.txt | sort -u > "${tmp}/syntax"

status=0
# compare FILE NAME - report the commands FILE lists that sca doesn't have,
# and the ones it's missing
compare() {
    local list=$1 name=$2 command
    for command in $(comm -23 "${tmp}/src" "${tmp}/${list}"); do
        echo "${name} is missing: ${command}" >&2
        status=1
    done
    for command in $(comm -13 "${tmp}/src" "${tmp}/${list}"); do
        echo "${name} lists a command sca doesn't have: ${command}" >&2
        status=1
    done
}
compare readme README.md
compare syntax src/help/syntax.txt

if [ "${status}" -ne 0 ]; then
    echo "a command is a src/<command>/ directory with help/command_title.txt;" \
        "list each one in README.md's Commands table and in src/help/syntax.txt" >&2
fi
exit "${status}"
