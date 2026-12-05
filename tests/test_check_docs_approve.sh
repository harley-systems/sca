#!/bin/bash
# scripts/check-docs-approve.sh must pass on the repository, and on a fixture
# tree must name each 'sca create crt X' (or crt_pub_ssh, pub, pub_ssh) that
# follows 'sca approve X' in a shell fence of the same '#'/'##' section, unless
# it has -f/--force, and each 'sca security_key upload X key' that follows
# 'sca create key X', unless it has -f/--force or --device. It must also name
# each 'sca import' with an argument and each 'sca export X' with X not
# crt_pub_ssh, csr or p12.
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

# --- 'sca security_key upload X key' after 'sca create key X' (#308)

# expect_upload_finding NAME LOCATION - the check failed naming LOCATION
expect_upload_finding() {
  assert_eq 1 "${rc}" "$1: exit status"
  grep -q "^$2: 'sca security_key upload " <<<"${output}" \
    || fail "$1: no finding at $2: ${output}"
}

run_check README.md <<'EOF'
### 2. Setup Sub-CA on YubiKey

```bash
sca create key subca
sca create csr subca
sca approve subca

# Upload to YubiKey
sca security_key upload subca crt
sca security_key upload subca key
```
EOF
expect_upload_finding "upload key after create key" README.md:10
grep -qx "README.md:10: 'sca security_key upload subca key' after 'sca create key subca' (line 4): create key already uploads the key" <<<"${output}" \
  || fail "upload key after create key: message: ${output}"
assert_eq 1 "$(wc -l <<<"${output}")" "upload key after create key: only the key upload is named"

run_check docs/walk.md <<'EOF'
## Part 5

### 5.2 Create

```console
$ sca -v create key --format pkcs8 --device 123 subca
```

### 5.6 Upload

```bash
sca -c x.config security_key upload subca key
```
EOF
expect_upload_finding "options, two blocks under one ##" docs/walk.md:12

run_check docs/a.md <<'EOF'
```bash
sca create key subca
sca security_key upload -f subca key
sca security_key upload --force subca key
sca security_key upload --device 12345678 subca key
sca security_key upload subca crt
sca security_key upload user key
```
EOF
expect_pass "upload with --force or --device, a crt, or another entity"

run_check docs/a.md <<'EOF'
## Create

```bash
sca create key subca
```

## Replace the key

```bash
sca security_key upload subca key
```
EOF
expect_pass "upload in a different ## section"

run_check docs/a.md <<'EOF'
```bash
sca security_key upload subca key
```
EOF
expect_pass "upload without create key"

# --- 'sca import' with an argument, 'sca export' with an unknown type (#314)

# expect_form_finding NAME LOCATION MESSAGE - the check failed with exactly
# MESSAGE at LOCATION (file:line)
expect_form_finding() {
  assert_eq 1 "${rc}" "$1: exit status"
  grep -qxF "$2: $3" <<<"${output}" || fail "$1: no finding '$2: $3': ${output}"
}

run_check docs/a.md <<'EOF'
```bash
sca import csr subca x.tgz
```
EOF
expect_form_finding "import with arguments" docs/a.md:2 \
  "'sca import csr': import takes no arguments, it imports every *.tgz in ~/.sca/transfer/"

run_check docs/a.md <<'EOF'
```console
$ sca -v export crt subca
```
EOF
expect_form_finding "export crt" docs/a.md:2 \
  "'sca export crt': export has no 'crt' subcommand, only crt_pub_ssh, csr and p12"

run_check README.md <<'EOF'
```bash
sca export crt_pub ssh
sca -c x.config import subca
```
EOF
expect_form_finding "export, a near miss" README.md:2 \
  "'sca export crt_pub': export has no 'crt_pub' subcommand, only crt_pub_ssh, csr and p12"
expect_form_finding "import after a global option" README.md:3 \
  "'sca import subca': import takes no arguments, it imports every *.tgz in ~/.sca/transfer/"

run_check docs/a.md <<'EOF'
```bash
sca import
sca import -h
sca -v import
sca import    # unpacks every .tgz
sca export p12 -p x user
sca export crt_pub_ssh service
sca export csr subca
sca export -h
```
EOF
expect_pass "import with no argument, the real export types"

run_check docs/a.md <<'EOF'
Run sca import foo to see the error.

```text
sca import foo
sca export crt subca
```
EOF
expect_pass "prose and a non-shell fence: import and export"

test_done
