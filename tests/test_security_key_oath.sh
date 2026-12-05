#!/bin/bash
# security_key oath: add reads a base32 secret or an otpauth:// URI from the
# terminal or a file and hands it to ykman on stdin only -- never an argv, the
# log or the output --, writes it to a backup key and compares the codes, and
# refuses an existing account without -f. list, code and delete act on exact
# names. a password-protected key is refused without a terminal. no mode needs
# the sca config.
#
# a ykman shim first on PATH (a real file, so calls from subshells and
# pipelines are caught) keeps each key's accounts in $HOME/device/SERIAL,
# records every argv in $HOME/calls and the stdin of every accounts add in
# $HOME/stdin. like ykman 5, it stores and lists an account with a period
# other than 30 s as PERIOD/[issuer:]name, and matches a query against that
# ID as ykman does: an exact ID first, else every ID containing it.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# next to the built sca rather than in TMPDIR, which may be mounted noexec
shim_dir="$(mktemp -d "$(dirname "${SCA}")/test-ykman.XXXXXX")" || exit 2
test_cleanup+=("${shim_dir}")
cat > "${shim_dir}/ykman" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "$HOME/calls"
D="$HOME/device"
[ "$1" = --version ] && { echo "YubiKey Manager (ykman) version: 5.5.1"; exit 0; }
if [ "$1" = --device ]; then serial=$2; shift 2; else serial=$(head -n 1 "$D/serials"); fi
K="$D/$serial"
[ "$1 $2" = "list --serials" ] && { cat "$D/serials"; exit 0; }
[ -d "$K" ] || { echo "Error: no YubiKey $serial" >&2; exit 1; }
# search QUERY - the matching account lines, as ykman's _search: exact first
search() {
  local line hits=()
  while IFS= read -r line; do
    [ "${line%%|*}" = "$1" ] && { printf '%s\n' "$line"; return; }
    [[ "${line%%|*}" == *"$1"* ]] && hits+=("$line")
  done < "$K/accounts"
  [ ${#hits[@]} -gt 0 ] && printf '%s\n' "${hits[@]}"
}
# code SECRET PERIOD - a stand-in for the TOTP, the same for the same secret
code() {
  [ -f "$K/code" ] && { cat "$K/code"; return; }
  printf '%06d\n' $(( $(printf '%s/%s' "$1" "$2" | cksum | cut -d' ' -f1) % 1000000 ))
}
case "$1 $2 $3" in
  "oath info " )
    echo "OATH version: 5.4.3"
    if [ -f "$K/password" ]; then
      echo "Password protection: enabled"
    else
      echo "Password protection: disabled"
    fi
    ;;
  "oath accounts list" )
    cut -d'|' -f1 "$K/accounts"
    ;;
  "oath accounts add" )
    shift 3
    issuer='' opts=''
    while [ $# -gt 0 ]; do
      case "$1" in
        -i ) issuer=$2; shift 2 ;;
        -o|-a|-d|-P ) opts="$opts$1 $2 "; shift 2 ;;
        -t|-f ) opts="$opts$1 "; shift ;;
        -- ) shift; break ;;
        * ) break ;;
      esac
    done
    name=$1
    printf 'Enter a secret key (base32): ' >&2
    IFS= read -r secret
    printf '%s\n' "$secret" >> "$HOME/stdin"
    if [ -f "$K/add_fails" ]; then
      echo "Error: could not store the secret $secret" >&2
      exit 1
    fi
    id="${issuer:+$issuer:}$name"
    period=30
    [[ "$opts" =~ -P\ ([0-9]+) ]] && period=${BASH_REMATCH[1]}
    [ "$period" != 30 ] && id="$period/$id"
    awk -F'|' -v id="$id" '$1 != id' "$K/accounts" > "$K/accounts.new"
    printf '%s|%s|%s|%s\n' "$id" "$secret" "$period" "$opts" >> "$K/accounts.new"
    mv "$K/accounts.new" "$K/accounts"
    ;;
  "oath accounts code" )
    shift 3
    single=false
    [ "${1:-}" = -s ] && { single=true; shift; }
    [ "${1:-}" = -- ] && shift
    if [ $# -eq 0 ]; then
      while IFS='|' read -r id secret period opts; do
        printf '%-20s %s\n' "$id" "$(code "$secret" "$period")"
      done < "$K/accounts"
      exit 0
    fi
    hits=$(search "$1")
    [ -n "$hits" ] || { echo "Error: No matching account found." >&2; exit 1; }
    [ "$(printf '%s\n' "$hits" | wc -l)" -eq 1 ] || \
      { echo "Error: Multiple matches, make the query more specific." >&2; exit 1; }
    IFS='|' read -r id secret period opts <<< "$hits"
    if [ $single = true ]; then code "$secret" "$period"; else printf '%s  %s\n' "$id" "$(code "$secret" "$period")"; fi
    ;;
  "oath accounts delete" )
    shift 3
    [ "$1" = -f ] && shift
    [ "$1" = -- ] && shift
    hits=$(search "$1")
    [ "$(printf '%s\n' "$hits" | awk 'NF' | wc -l)" -eq 1 ] || { echo "Error: no single match" >&2; exit 1; }
    grep -vxF -- "$hits" "$K/accounts" > "$K/accounts.new"
    mv "$K/accounts.new" "$K/accounts"
    echo "Deleted ${hits%%|*}."
    ;;
  * ) echo "shim: unexpected: $*" >&2; exit 2 ;;
esac
EOF
chmod +x "${shim_dir}/ykman"
PATH="${shim_dir}:${PATH}"
# if bash skipped the shim (noexec mount), every check below would pass unseen
if [ "$(command -v ykman)" != "${shim_dir}/ykman" ]; then
  echo "error: can't run the ykman shim in ${shim_dir} (noexec?)" >&2
  exit 2
fi

serial=12345678
backup=87654321
# the RFC 6238 test secret, and a second one
secret=GEZDGNBVGY3DMOJQGEZDGNBVGY3DMOJQ
other=JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP

# two keys, both empty, no password
reset_state() {
  rm -rf "$HOME/device" "$HOME/calls" "$HOME/stdin" "$HOME/out" "$HOME/.sca/log"
  mkdir -p "$HOME/device/$serial" "$HOME/device/$backup" "$HOME/out"
  : > "$HOME/calls"
  : > "$HOME/stdin"
  : > "$HOME/device/$serial/accounts"
  : > "$HOME/device/$backup/accounts"
  echo "$serial" > "$HOME/device/serials"
}

accounts() {
  cut -d'|' -f1 "$HOME/device/${1:-$serial}/accounts"
}

add_calls() {
  grep -c ' oath accounts add ' "$HOME/calls"
}

# secret_file NAME CONTENT - a mode 600 file
secret_file() {
  (umask 077; printf '%s\n' "$2" > "$HOME/out/$1")
  printf '%s\n' "$HOME/out/$1"
}

# assert_not_leaked TEXT WHAT OUTPUT - TEXT is in no argv, no output and not in
# the log
assert_not_leaked() {
  local text=$1 what=$2 output=$3
  ! grep -qiF -- "$text" "$HOME/calls" || fail "$what: the secret is on a ykman command line"
  [[ "${output,,}" != *"${text,,}"* ]] || fail "$what: the secret is in the output"
  ! grep -qiF -- "$text" "$HOME/.sca/log" 2>/dev/null || fail "$what: the secret is in ~/.sca/log"
}

config_file="$HOME/.sca/config/sca.config"
[ ! -e "$config_file" ] || fail "the test starts with a sca config"

# --- -h works without config, unknown modes and arguments are refused
output="$(sca security_key oath -h 2>&1)" || fail "oath -h fails without config: $output"
[[ "$output" == *"oath add"* && "$output" == *"--backup-device"* ]] || fail "oath -h prints no syntax: $output"
output="$(sca security_key oath bogus 2>&1)" && fail "an unknown mode exits 0"
[[ "$output" == *"'add', 'list', 'code' and 'delete'"* ]] || fail "an unknown mode does not list the modes: $output"
output="$(sca security_key oath list extra 2>&1)" && fail "list with an extra argument exits 0"
output="$(sca security_key oath add --secret-uri x 2>&1)" && fail "an unknown option exits 0"

# --- add from a file, with -d: the secret reaches ykman on stdin only
reset_state
file="$(secret_file plain "${secret,,}")"
output="$(sca -d security_key oath add --secret-file "$file" --issuer Example alice 2>&1)"
assert_eq 0 "$?" "add from a file: exit code (output: $output)"
[ -s "$HOME/.sca/log" ] || fail "sca -d wrote no log, so the log check proves nothing"
assert_not_leaked "$secret" "add from a file" "$output"
assert_eq "$secret" "$(cat "$HOME/stdin")" "ykman's stdin: the secret, upper case"
grep -qx -- "--device $serial oath accounts add -o TOTP -i Example -f -- alice" "$HOME/calls" || \
  fail "add argv: $(grep ' add ' "$HOME/calls")"
assert_eq "Example:alice" "$(accounts)" "the account on the key"
assert_eq 0 "$(grep -vc -- "^--device $serial \|^list --serials$" "$HOME/calls")" "ykman calls without --device $serial"
[[ "$output" == *"Example:alice"*"$serial"* ]] || fail "add does not name the account and the key: $output"
[[ "$output" == *"no backup"* ]] || fail "add without a backup does not say so: $output"
[[ "$output" == *"keep its source"*"or destroy it"* ]] || fail "add does not say what to do with the source: $output"
[[ "$output" != *warning* ]] || fail "add warns about a mode 600 file: $output"
[ ! -e "$config_file" ] || fail "add creates a sca config"

# --- an existing account is refused without -f, on either key, and replaced with it
file2="$(secret_file other "$other")"
output="$(sca security_key oath add --secret-file "$file2" --issuer Example alice 2>&1)" && fail "adding an existing account exits 0"
[[ "$output" == *"already has the account 'Example:alice'"*"-f"* ]] || fail "existing account message: $output"
assert_eq 1 "$(add_calls)" "add calls after the refused add"
output="$(sca security_key oath add -f --secret-file "$file2" --issuer Example alice 2>&1)" || fail "add -f fails: $output"
assert_eq "$other" "$(tail -n 1 "$HOME/stdin")" "add -f writes the new secret"
assert_eq 1 "$(accounts | wc -l)" "accounts after add -f"
printf '%s\n' "$serial" "$backup" > "$HOME/device/serials"
printf 'Example:alice|x|30|\n' > "$HOME/device/$backup/accounts"
: > "$HOME/device/$serial/accounts"
output="$(sca security_key oath add --device "$serial" --backup-device "$backup" --secret-file "$file" --issuer Example alice 2>&1)" && \
  fail "an account existing on the backup key is not refused"
[[ "$output" == *"YubiKey $backup already has the account"* ]] || fail "existing on the backup: $output"
assert_eq 0 "$(accounts | wc -l)" "the primary key is written although the backup has the account"

# --- a URI from a file: percent-decoded label, issuer parameter first,
# SHA256, 8 digits, 60 s, an unknown parameter ignored
reset_state
uri="otpauth://totp/Old%20Corp:bob%40example.com?secret=${secret,,}&issuer=New%20Corp&algorithm=sha256&digits=8&period=60&image=https%3A%2F%2Fx"
file="$(secret_file uri "$uri")"
output="$(sca -d security_key oath add --secret-file "$file" 2>&1)" || fail "add from a URI fails: $output"
grep -qx -- "--device $serial oath accounts add -o TOTP -i New Corp -a SHA256 -d 8 -P 60 -f -- bob@example.com" "$HOME/calls" || \
  fail "URI add argv: $(grep ' add ' "$HOME/calls")"
assert_eq "60/New Corp:bob@example.com" "$(accounts)" "the URI account, with its period"
assert_not_leaked "$secret" "add from a URI" "$output"
assert_not_leaked "$uri" "add from a URI" "$output"
# the label's issuer without an issuer parameter; NAME and --issuer win
reset_state
file="$(secret_file uri "otpauth://totp/Old%3A%20carol?secret=$secret")"
output="$(sca security_key oath add --secret-file "$file" 2>&1)" || fail "add from a URI with a label issuer fails: $output"
assert_eq "Old:carol" "$(accounts)" "the label's issuer"
output="$(sca security_key oath add --secret-file "$file" --issuer Mine dave 2>&1)" || fail "add from a URI with NAME and --issuer fails: $output"
assert_eq "Mine:dave" "$(accounts | tail -n 1)" "NAME and --issuer override the URI"
output="$(sca security_key oath add --secret-file "$file" --issuer '' erin 2>&1)" || fail "add with an empty --issuer fails: $output"
assert_eq "erin" "$(accounts | tail -n 1)" "an empty --issuer drops the URI's"

# --- an account with a period other than 30 s, stored as PERIOD/ID: a second
# add is refused, code and delete take the name with or without the period
reset_state
file="$(secret_file uri60 "otpauth://totp/P:sixty?secret=$secret&period=60")"
output="$(sca security_key oath add --secret-file "$file" 2>&1)" || fail "add with period 60 fails: $output"
assert_eq "60/P:sixty" "$(accounts)" "the period 60 account"
output="$(sca security_key oath add --secret-file "$file" 2>&1)" && fail "re-adding a period 60 account exits 0"
[[ "$output" == *"already has the account '60/P:sixty'"*"-f"* ]] || fail "re-adding a period 60 account: $output"
assert_eq 1 "$(add_calls)" "add calls after re-adding a period 60 account"
output="$(sca security_key oath add -f --secret-file "$file" 2>&1)" || fail "add -f with period 60 fails: $output"
assert_eq "60/P:sixty" "$(accounts)" "add -f replaces the period 60 account"
output="$(sca security_key oath code P:sixty 2>&1)" || fail "code by the bare name fails: $output"
[[ "$output" =~ ^P:sixty\ \ [0-9]{6}$ ]] || fail "code by the bare name: $output"
grep -qx -- "--device $serial oath accounts code -s -- 60/P:sixty" "$HOME/calls" || \
  fail "code does not hand ykman the stored ID: $(grep ' code ' "$HOME/calls")"
output="$(sca security_key oath code 60/P:sixty 2>&1)" || fail "code by the stored ID fails: $output"
# the same name with 30 s: the exact name wins; with two other periods: refused
printf '%s\n' 'P:sixty|JBSWY3DPEHPK3PXP|30|' >> "$HOME/device/$serial/accounts"
: > "$HOME/calls"
output="$(sca security_key oath code P:sixty 2>&1)" || fail "code with a 30 s namesake fails: $output"
grep -qx -- "--device $serial oath accounts code -s -- P:sixty" "$HOME/calls" || \
  fail "the exact name does not win: $(grep ' code ' "$HOME/calls")"
printf '%s\n' "90/Q:n|$secret|90|" "60/Q:n|$secret|60|" >> "$HOME/device/$serial/accounts"
output="$(sca security_key oath code Q:n 2>&1)" && fail "a name with two periods exits 0"
[[ "$output" == *"2 accounts named 'Q:n', with different periods: 90/Q:n 60/Q:n"* ]] || fail "a name with two periods: $output"
output="$(sca security_key oath delete -f Q:n 2>&1)" && fail "delete of a name with two periods exits 0"
assert_eq 4 "$(accounts | wc -l)" "accounts after the refused delete"
output="$(sca security_key oath delete -f 90/Q:n 2>&1)" || fail "delete by the stored ID fails: $output"
output="$(sca security_key oath delete -f Q:n 2>&1)" || fail "delete of the one Q:n left fails: $output"
[[ "$output" == *"deleted the account '60/Q:n'"* ]] || fail "delete by the bare name: $output"
grep -qx -- "--device $serial oath accounts delete -f -- 60/Q:n" "$HOME/calls" || \
  fail "delete does not hand ykman the stored ID: $(grep delete "$HOME/calls")"
assert_eq "60/P:sixty P:sixty" "$(accounts | tr '\n' ' ' | sed 's/ $//')" "accounts after the deletes"

# --- refused input, never quoted: HOTP, bad base32, short, no secret, bad parameters
reset_state
check_refused() {
  local what=$1 content=$2 expected=$3 output
  shift 3
  file="$(secret_file bad "$content")"
  output="$(sca -d security_key oath add --secret-file "$file" "$@" 2>&1)" && fail "$what: exits 0"
  [[ "$output" == *"$expected"* ]] || fail "$what: message: $output"
  [[ "$output" != *"$content"* ]] || fail "$what: the input is quoted: $output"
  ! grep -qF -- "$content" "$HOME/.sca/log" 2>/dev/null || fail "$what: the input is in the log"
  assert_eq 0 "$(add_calls)" "$what: add calls"
}
check_refused "HOTP" "otpauth://hotp/x?secret=$secret&counter=1" "only adds TOTP" name
check_refused "bad base32" "${secret}18" "not base32" name
check_refused "short secret" "GEZDGNBVGY3DMOJ" "too short" name
check_refused "URI without a secret" "otpauth://totp/x?issuer=$secret" "no secret parameter" name
check_refused "URI with a bad algorithm" "otpauth://totp/x?secret=$secret&algorithm=MD5" "SHA1, SHA256" name
check_refused "URI with bad digits" "otpauth://totp/x?secret=$secret&digits=9" "6, 7 or 8" name
check_refused "URI with a bad period" "otpauth://totp/x?secret=$secret&period=0" "positive number" name
check_refused "URI with a control character" "otpauth://totp/a%0Ab?secret=$secret" "control character" name
check_refused "URI with a bad escape" "otpauth://totp/a%zzb?secret=$secret" "two hex digits" name
check_refused "two lines" "$secret
$secret" "single line" name
long=$(printf 'n%.0s' {1..60})
check_refused "a long name" "otpauth://totp/Issuer:$long?secret=$secret" "at most 64"
check_refused "a long name with a period" "otpauth://totp/x?secret=$secret&period=60" "with its period prefix" --issuer "${long:0:30}" "${long:0:31}x"
output="$(sca security_key oath add --secret-file "$(secret_file s "$secret")" 2>&1)" && fail "add without NAME exits 0"
[[ "$output" == *"NAME is missing"* ]] || fail "add without NAME: $output"
output="$(sca security_key oath add --secret-file "$HOME/out/missing" x 2>&1)" && fail "a missing secret file exits 0"
[[ "$output" == *"not a readable file"* ]] || fail "a missing secret file: $output"
# no file and no terminal
output="$(sca security_key oath add x < /dev/null 2>&1)" && fail "add with no file and no terminal exits 0"
[[ "$output" == *"--secret-file FILE"* ]] || fail "add with no file and no terminal: $output"
# a readable file is warned about
file="$(secret_file open "$secret")"
chmod 644 "$file"
output="$(sca security_key oath add --secret-file "$file" x 2>&1)" || fail "add from a readable file fails: $output"
[[ "$output" == *"warning"*"other users"* ]] || fail "add does not warn about a readable file: $output"

# --- a failing ykman: its message with the secret replaced
reset_state
: > "$HOME/device/$serial/add_fails"
output="$(sca security_key oath add --secret-file "$(secret_file s "$secret")" x 2>&1)" && fail "a failing add exits 0"
[[ "$output" == *"could not store the secret <secret>"* ]] || fail "a failing add does not show ykman's message: $output"
assert_not_leaked "$secret" "a failing add" "$output"

# --- --backup-device: both keys written, codes compared
reset_state
printf '%s\n' "$serial" "$backup" > "$HOME/device/serials"
output="$(sca -d security_key oath add --device "$serial" --backup-device "$backup" \
  --secret-file "$(secret_file s "$secret")" --issuer Example alice 2>&1)" || fail "add with a backup fails: $output"
assert_eq "Example:alice" "$(accounts)" "the account on the primary key"
assert_eq "Example:alice" "$(accounts "$backup")" "the account on the backup key"
assert_eq "$(printf '%s\n%s' "$secret" "$secret")" "$(cat "$HOME/stdin")" "both keys get the secret on stdin"
grep -q -- "^--device $serial oath accounts code -s -- Example:alice$" "$HOME/calls" || fail "the primary's code is not read"
grep -q -- "^--device $backup oath accounts code -s -- Example:alice$" "$HOME/calls" || fail "the backup's code is not read"
[[ "$output" == *"$serial"*"$backup"*"same code"* ]] || fail "add with a backup does not name both keys: $output"
assert_not_leaked "$secret" "add with a backup" "$output"
# a backup with a period other than 30 s: the codes are read by the stored ID
reset_state
printf '%s\n' "$serial" "$backup" > "$HOME/device/serials"
output="$(sca security_key oath add --device "$serial" --backup-device "$backup" \
  --secret-file "$(secret_file s "otpauth://totp/x?secret=$secret&period=60")" 2>&1)" || fail "add with a backup and period 60 fails: $output"
assert_eq "60/x" "$(accounts "$backup")" "the period 60 account on the backup key"
grep -q -- "^--device $backup oath accounts code -s -- 60/x$" "$HOME/calls" || fail "the backup's code is not read by the stored ID"
# a mismatch, twice: an error naming both keys (period 1, so the retry is quick)
reset_state
printf '%s\n' "$serial" "$backup" > "$HOME/device/serials"
echo 111111 > "$HOME/device/$serial/code"
echo 222222 > "$HOME/device/$backup/code"
output="$(sca security_key oath add --device "$serial" --backup-device "$backup" \
  --secret-file "$(secret_file s "otpauth://totp/x?secret=$secret&period=1")" 2>&1)" && fail "a code mismatch exits 0"
[[ "$output" == *"YubiKey $serial and the backup YubiKey $backup give different codes"* ]] || fail "mismatch message: $output"
assert_eq 4 "$(grep -c ' oath accounts code -s ' "$HOME/calls")" "codes read for a mismatch (once more after the period)"
# a failing backup write says the primary has it
reset_state
printf '%s\n' "$serial" "$backup" > "$HOME/device/serials"
: > "$HOME/device/$backup/add_fails"
output="$(sca security_key oath add --device "$serial" --backup-device "$backup" \
  --secret-file "$(secret_file s "$secret")" x 2>&1)" && fail "a failing backup write exits 0"
[[ "$output" == *"backup YubiKey $backup failed"*"YubiKey $serial already has the account"*"-f"* ]] || fail "failing backup message: $output"
# the same serial twice, no --device, a backup not attached
output="$(sca security_key oath add --device "$serial" --backup-device "$serial" --secret-file "$HOME/out/s" x 2>&1)" && fail "the same serial twice exits 0"
[[ "$output" == *"both name the YubiKey $serial"* ]] || fail "same serial twice: $output"
output="$(sca security_key oath add --backup-device "$backup" --secret-file "$HOME/out/s" x 2>&1)" && fail "--backup-device without --device exits 0"
[[ "$output" == *"needs --device"* ]] || fail "--backup-device without --device: $output"
output="$(sca security_key oath add --device "$serial" --backup-device 11112222 --secret-file "$HOME/out/s" y 2>&1)" && fail "a backup key not attached exits 0"
[[ "$output" == *"no security key with serial '11112222'"* ]] || fail "backup not attached: $output"

# --- list, code, delete
reset_state
printf '%s\n' 'a:b|GEZDGNBVGY3DMOJQ|30|' 'a:bc|JBSWY3DPEHPK3PXP|30|' > "$HOME/device/$serial/accounts"
output="$(sca security_key oath list 2>&1)" || fail "list fails: $output"
[[ "$output" == *"2 OATH account(s) on the YubiKey $serial"*"  a:b"*"  a:bc"* ]] || fail "list output: $output"
output="$(sca security_key oath code 2>&1)" || fail "code fails: $output"
[[ "$output" == *"a:b "*"a:bc "* ]] || fail "code output: $output"
output="$(sca security_key oath code a:b 2>&1)" || fail "code a:b fails: $output"
[[ "$output" =~ ^a:b\ \ [0-9]{6}$ ]] || fail "code a:b output: $output"
output="$(sca security_key oath code a 2>&1)" && fail "code for a name that only part of others is exits 0"
[[ "$output" == *"no account named exactly 'a'"*"oath list"* ]] || fail "code a: $output"
output="$(sca security_key oath delete a:b < /dev/null 2>&1)" && fail "delete without a terminal or -f exits 0"
[[ "$output" == *"not a terminal"*"-f"* ]] || fail "delete without a terminal: $output"
output="$(sca security_key oath delete -f a 2>&1)" && fail "delete of a partial name exits 0"
assert_eq 2 "$(accounts | wc -l)" "accounts after the refused deletes"
output="$(sca security_key oath delete -f a:b 2>&1)" || fail "delete -f a:b fails: $output"
assert_eq "a:bc" "$(accounts)" "delete a:b keeps a:bc"
[[ "$output" == *"this"*"key only"* ]] || fail "delete does not say it is this key only: $output"
grep -qx -- "--device $serial oath accounts delete -f -- a:b" "$HOME/calls" || fail "delete argv: $(grep delete "$HOME/calls")"
# at a terminal: asks, and only y deletes. script(1) provides the terminal
if command -v script >/dev/null 2>&1; then
  printf '%s\n' n | script -qec "bash '${SCA}' security_key oath delete a:bc" /dev/null > "$HOME/tty.out" 2>&1
  grep -q "delete it? \[y/N\]" "$HOME/tty.out" || fail "no question at the terminal: $(cat "$HOME/tty.out")"
  assert_eq "a:bc" "$(accounts)" "n at the terminal keeps the account"
  printf '%s\n' y | script -qec "bash '${SCA}' security_key oath delete a:bc" /dev/null > "$HOME/tty.out" 2>&1
  assert_eq "" "$(accounts)" "y at the terminal deletes the account"
  output="$(sca security_key oath list 2>&1)" || fail "list of an empty key fails: $output"
  [[ "$output" == "no OATH accounts on the YubiKey $serial." ]] || fail "empty list: $output"

  # add from the terminal: the secret typed hidden, never echoed
  reset_state
  # typed once read -s has turned the echo off, as a person would
  { sleep 2; printf '%s\n' "$secret"; } | script -qec "bash '${SCA}' -d security_key oath add tty" /dev/null > "$HOME/tty.out" 2>&1
  assert_eq "tty" "$(accounts)" "add from the terminal"
  assert_eq "$secret" "$(cat "$HOME/stdin")" "add from the terminal: ykman's stdin"
  grep -q "Enter the secret" "$HOME/tty.out" || fail "no prompt at the terminal: $(cat "$HOME/tty.out")"
  assert_not_leaked "$secret" "add from the terminal" "$(cat "$HOME/tty.out")"
  # a URI typed at the terminal
  { sleep 2; printf '%s\n' "otpauth://totp/T:typed?secret=$other"; } | script -qec "bash '${SCA}' security_key oath add" /dev/null > "$HOME/tty.out" 2>&1
  assert_eq "T:typed" "$(accounts | tail -n 1)" "a URI typed at the terminal"
  assert_not_leaked "$other" "a URI typed at the terminal" "$(cat "$HOME/tty.out")"
fi

# --- an OATH password: refused without a terminal, before any account is read
reset_state
: > "$HOME/device/$serial/password"
for args in "list" "code" "delete -f x" "add --secret-file $(secret_file s "$secret") x"; do
  # shellcheck disable=SC2086 # the mode's words are split on purpose
  output="$(sca security_key oath $args < /dev/null 2>&1)" && fail "$args with a password and no terminal exits 0"
  [[ "$output" == *"protected by a password"*"not a terminal"* ]] || fail "$args with a password: $output"
done
! grep -q ' oath accounts ' "$HOME/calls" || fail "ykman oath accounts is run on a password-protected key without a terminal"
assert_eq 0 "$(add_calls)" "add calls with a password"

# --- device selection, ykman missing
reset_state
printf '%s\n' "$serial" "$backup" > "$HOME/device/serials"
output="$(sca security_key oath list 2>&1)" && fail "list with two keys and no --device exits 0"
[[ "$output" == *"more than one security key is attached"* ]] || fail "two keys and no --device: $output"
output="$(sca security_key oath list --device "$backup" 2>&1)" || fail "list --device fails: $output"
[[ "$output" == *"YubiKey $backup"* ]] || fail "list --device: $output"
no_ykman="$(mktemp -d "$(dirname "${SCA}")/test-noykman.XXXXXX")" || exit 2
test_cleanup+=("${no_ykman}")
for tool in bash getopt awk sed grep cat dirname find wc date tr id head; do
  p="$(PATH="${PATH#"${shim_dir}:"}" command -v "$tool")" && ln -s "$p" "${no_ykman}/$tool"
done
for mode in list code "delete -f x" "add x"; do
  # shellcheck disable=SC2086 # the mode's words are split on purpose
  output="$(PATH="${no_ykman}" bash "${SCA}" security_key oath $mode < /dev/null 2>&1)" && fail "$mode without ykman exits 0"
  [[ "$output" == *"ykman not found"*"sca install --yubikey-support"* ]] || fail "$mode without ykman: $output"
done

[ ! -e "$config_file" ] || fail "oath created a sca config"
test_done
