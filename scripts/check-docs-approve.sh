#!/bin/bash
# Check that no doc re-creates, after 'sca approve X', what approve wrote, or
# re-uploads, after 'sca create key X', the key create key uploaded, or runs
# an 'sca import' or 'sca export' form the dispatchers reject
#
# Usage: check-docs-approve.sh [REPO_ROOT]
#
# 'sca approve X' already signs the CSR and writes X's certificate, public key
# and SSH public key, so a following 'sca create crt X' (or crt_pub_ssh, pub,
# pub_ssh) stops with "already exists ... use --force". And 'sca create key X'
# already uploads the key when X is on a security key, so a following
# 'sca security_key upload X key' imports it a second time. Fails, naming file
# and line, for each such 'create' without -f/--force, and each such 'upload'
# without -f/--force or --device (replacing a slot, or a second key). It also
# fails for each 'sca import' with an argument (import takes none: it imports
# every *.tgz in ~/.sca/transfer/), and each 'sca export X' where X isn't
# crt_pub_ssh, csr or p12. It reads:
#   README.md
#   docs/**/*.md     - except the generated docs/commands.md and docs/commands/
#   src/**/help/reference.md - the sources of the generated pages
# Only lines in ```bash, sh, shell or console fences are read, and the
# approved and created entities are forgotten at every '#' or '##' heading.
# Entities are compared literally, so '<entity>' matches '<entity>'. Run by
# 'make docs-check'.
#
# REPO_ROOT defaults to the repository this script is in.

set -e

cd "${1:-$(dirname "$0")/..}"
export LC_ALL=C

files=()
[ -f README.md ] && files+=(README.md)
while IFS= read -r file; do
    files+=("${file}")
done < <(
    { [ -d docs ] && find docs -name '*.md' \
        ! -path docs/commands.md ! -path 'docs/commands/*'
      [ -d src ] && find src -path '*/help/reference.md'
    } | sort
)
[ "${#files[@]}" -gt 0 ] || exit 0

awk '
    FNR == 1 { in_fence = 0; delete approved; delete created }
    # a fence opens with ``` and an info string, and closes with a bare ```
    /^[ \t]*```/ {
        if (in_fence) { in_fence = 0; next }
        info = $0
        sub(/^[ \t]*```[ \t]*/, "", info)
        sub(/[ \t].*/, "", info)
        in_fence = 1
        shell = (info == "bash" || info == "sh" || info == "shell" \
            || info == "console")
        next
    }
    !in_fence && /^##?[ \t]/ { delete approved; delete created; next }
    !in_fence || !shell { next }
    {
        line = $0
        sub(/^[ \t]*\$[ \t]+/, "", line)
        sub(/[ \t]+#.*/, "", line)
        n = split(line, w, /[ \t]+/)
        i = 1
        if (w[i] == "") i++
        if (w[i] != "sca") next
        # skip sca global options; -c/--config-file takes a value
        for (i++; i <= n && w[i] ~ /^-/; i++)
            if (w[i] == "-c" || w[i] == "--config-file") i++
        if (w[i] == "import") {
            for (j = i + 1; j <= n && w[j] ~ /^-/; j++) ;
            if (j > n) next
            printf "%s:%d: '\''sca import %s'\'': import takes no arguments, it imports every *.tgz in ~/.sca/transfer/\n", \
                FILENAME, FNR, w[j] > "/dev/stderr"
            found = 1
            next
        }
        if (w[i] == "export") {
            for (j = i + 1; j <= n && w[j] ~ /^-/; j++) ;
            if (j > n || w[j] == "crt_pub_ssh" || w[j] == "csr" \
                || w[j] == "p12") next
            printf "%s:%d: '\''sca export %s'\'': export has no '\''%s'\'' subcommand, only crt_pub_ssh, csr and p12\n", \
                FILENAME, FNR, w[j], w[j] > "/dev/stderr"
            found = 1
            next
        }
        if (w[i] == "approve") {
            for (i++; i <= n && w[i] ~ /^-/; i++)
                if (w[i] == "-s" || w[i] == "--sign-by") i++
            if (i <= n) approved[w[i]] = FNR
            next
        }
        if (w[i] == "security_key" && w[i + 1] == "upload") {
            force = 0
            for (i += 2; i <= n && w[i] ~ /^-/; i++) {
                if (w[i] == "-f" || w[i] == "--force") force = 1
                if (w[i] == "--device") { force = 1; i++ }
            }
            if (force || w[i + 1] != "key" || !(w[i] in created)) next
            printf "%s:%d: '\''sca security_key upload %s key'\'' after '\''sca create key %s'\'' (line %d): create key already uploads the key\n", \
                FILENAME, FNR, w[i], w[i], created[w[i]] > "/dev/stderr"
            found = 1
            next
        }
        if (w[i] != "create") next
        force = 0
        for (i++; i <= n && w[i] ~ /^-/; i++)
            if (w[i] == "-f" || w[i] == "--force") force = 1
        if (w[i] == "key") {
            # --format and --device take a value
            for (i++; i <= n && w[i] ~ /^-/; i++)
                if (w[i] == "--format" || w[i] == "--device") i++
            if (i <= n) created[w[i]] = FNR
            next
        }
        if (w[i] != "crt" && w[i] != "crt_pub_ssh" && w[i] != "pub" \
            && w[i] != "pub_ssh") next
        document = w[i]
        for (i++; i <= n && w[i] ~ /^-/; i++)
            if (w[i] == "-f" || w[i] == "--force") force = 1
        if (force || i > n || !(w[i] in approved)) next
        printf "%s:%d: '\''sca create %s %s'\'' after '\''sca approve %s'\'' (line %d): approve already writes the certificate, public key and SSH public key\n", \
            FILENAME, FNR, document, w[i], w[i], approved[w[i]] > "/dev/stderr"
        found = 1
    }
    END { exit found }
' "${files[@]}"
