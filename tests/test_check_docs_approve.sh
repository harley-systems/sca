#!/bin/bash
# scripts/check-docs-approve.sh must pass on the repository, and on a fixture
# tree must name each 'sca create crt X' (or crt_pub_ssh, pub, pub_ssh) that
# follows 'sca approve X' in a shell fence of the same '#'/'##' section, unless
# it has -f/--force.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

repo="$(dirname "${tests_dir}")"
check="${repo}/scripts/check-docs-approve.sh"
tree="${HOME}/tree"

assert_succeeds bash "${check}" "${repo}"

# run_check FILE - write stdin to FILE in a fresh fixture tree, run the check
# on it; sets rc and output (stderr)
run_check() {
  rm -rf "${tree}"
  mkdir -p "${tree}/$(dirname "$1")"
  cat > "${tree}/$1"
  output="$(bash "${check}" "${tree}" 2>&1)" && rc=0 || rc=$?
}

# expect_finding NAME LOCATION - the check failed naming LOCATION (file:line)
expect_finding() {
  assert_eq 1 "${rc}" "$1: exit status"
  grep -q "^$2: 'sca create " <<<"${output}" \
    || fail "$1: no finding at $2: ${output}"
}

# expect_pass NAME - the check passed silently
expect_pass() {
  assert_eq 0 "${rc}" "$1: exit status"
  assert_eq "" "${output}" "$1: output"
}

run_check README.md <<'EOF'
# sca

```bash
sca create csr service
sca approve service    # signs
sca create crt service
```
EOF
expect_finding "one block" README.md:6
grep -qx "README.md:6: 'sca create crt service' after 'sca approve service' (line 5): approve already writes the certificate, public key and SSH public key" <<<"${output}" \
  || fail "one block: message: ${output}"

run_check docs/walk.md <<'EOF'
## Part 5

### 5.4 Sign

```bash
sca approve subca
```

### 5.5 Create

```bash
sca create crt subca
```
EOF
expect_finding "two blocks under one ##" docs/walk.md:12

run_check docs/a.md <<'EOF'
```sh
sca approve user
sca create crt_pub_ssh user
```
EOF
expect_finding "crt_pub_ssh" docs/a.md:3

run_check docs/a.md <<'EOF'
```bash
sca approve user

# Create SSH public key
sca create pub_ssh user
```
EOF
expect_finding "pub_ssh" docs/a.md:5

run_check docs/a.md <<'EOF'
```bash
sca approve service
sca create pub service
```
EOF
expect_finding "pub" docs/a.md:3

run_check src/x/help/reference.md <<'EOF'
```bash
sca approve service
sca create crt service
```
EOF
expect_finding "help reference" src/x/help/reference.md:3

run_check docs/a.md <<'EOF'
```console
$ sca -v approve --sign-by ca subca
$ sca create crt subca
```
EOF
expect_finding "options before the entity" docs/a.md:3

run_check docs/a.md <<'EOF'
```bash
sca approve service
sca create crt -f service
sca create crt --force service
sca create crt user
```
EOF
expect_pass "--force or another entity"

run_check docs/a.md <<'EOF'
```bash
sca approve user
sca create pub_ssh -f user
sca create pub_ssh --force user
sca create -f pub user
```
EOF
expect_pass "pub/pub_ssh with --force"

run_check docs/a.md <<'EOF'
```bash
sca approve service
sca create ssh_crt service
sca create key service
sca create csr service
```
EOF
expect_pass "other create subcommands"

run_check docs/a.md <<'EOF'
## SSH CA

```bash
sca create pub_ssh subca
```
EOF
expect_pass "pub_ssh without approve"

run_check docs/a.md <<'EOF'
## Issue

```bash
sca approve service
```

## Troubleshoot

```bash
sca -v create crt service
```
EOF
expect_pass "different ## sections"

run_check docs/a.md <<'EOF'
Run sca approve service, then sca create crt service.

```text
sca approve service
sca create crt service
```
EOF
expect_pass "prose and a non-shell fence"

run_check docs/commands/x.md <<'EOF'
```bash
sca approve service
sca create crt service
```
EOF
expect_pass "generated docs/commands/"

run_check docs/a.md <<'EOF'
```bash
sca create key ca
sca create crt ca
```
EOF
expect_pass "self-signed root"

test_done
