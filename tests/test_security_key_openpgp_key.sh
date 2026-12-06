#!/bin/bash
# security_key openpgp_key: create makes a [C] master key with [S], [E] and
# [A] subkeys and four mode-600 backup files it never overwrites; to_card moves
# the right subkey to the right slot of the right card, refuses filled slots,
# a missing backup, another card and old firmware, answers each secret prompt
# at most as often as gpg can legitimately ask, never saves after a failure,
# and keeps the passphrase and admin PIN out of argv, the environment and the
# log. neither mode needs the sca configuration.
#
# create, extend, rotate and revoke run the real gpg, in a temporary GNUPGHOME, and
# are skipped when gpg is not installed. to_card runs against gpg, ykman and gpg-connect-agent
# stubs (exported shell functions, as in test_security_key_openpgp_ssh.sh);
# the gpg stub plays the --edit-key --command-fd/--status-fd dialogue of
# GnuPG 2.2 and reads what it reports from files in $HOME/device.
#
# to_card --from-backup and use_card use the same stubs, plus gpgconf. the
# gpg stub keeps the keyring listing in $GNUPGHOME/listing when GNUPGHOME is
# set ($HOME/device/listing otherwise), and logs the GNUPGHOME of every gpg,
# gpgconf and gpg-connect-agent call to $HOME/homes.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

config_file="$HOME/.sca/config/sca.config"
passphrase='correct horse battery'
admin_pin='87654321'
mkdir -p "$HOME/.sca" "$HOME/secrets"
printf '%s\n' "$passphrase" > "$HOME/secrets/passphrase"
printf '%s\n' "$admin_pin" > "$HOME/secrets/admin-pin"

# the secrets must never be in an argv, an environment or the log
assert_no_secrets() {
  local file
  for file in "$HOME/calls" "$HOME/env" "$HOME/.sca/log"; do
    [ -f "$file" ] || continue
    grep -qF -- "$passphrase" "$file" && fail "$1: the passphrase is in $file"
    grep -qF -- "$admin_pin" "$file" && fail "$1: the admin PIN is in $file"
  done
}

# everything below runs with no sca configuration
[ ! -e "$config_file" ] || fail "the test starts with a sca config"

# --- -h works without config
output="$(sca security_key openpgp_key -h 2>&1)" || fail "openpgp_key -h fails without config: $output"
[[ "$output" == *"openpgp_key create"*"openpgp_key to_card"* ]] || fail "openpgp_key -h prints no syntax: $output"
sca security_key openpgp_key create -h >/dev/null 2>&1 || fail "create -h fails"
sca security_key openpgp_key to_card -h >/dev/null 2>&1 || fail "to_card -h fails"

# --- bad options and arguments are refused, before gpg runs
assert_fails sca security_key openpgp_key
assert_fails sca security_key openpgp_key frobnicate
assert_fails sca security_key openpgp_key create --no-such-option
assert_fails sca security_key openpgp_key create --name A --email a@b.c extra
assert_fails sca security_key openpgp_key to_card extra
assert_fails sca security_key openpgp_key to_card --device
for args in "--email a@example.org" "--name A" "--name A<b --email a@example.org" \
    "--name A --email not-an-email" "--name A --email a@example.org --algo dsa" \
    "--name A --email a@example.org --expire soon"; do
  # shellcheck disable=SC2086 # split into options on purpose
  output="$(sca security_key openpgp_key create $args 2>&1)" && fail "create $args exits 0"
  [[ "$output" == *"openpgp_key create"* ]] || fail "create $args: $output"
done
sca security_key openpgp_key extend -h >/dev/null 2>&1 || fail "extend -h fails"
assert_fails sca security_key openpgp_key extend extra
assert_fails sca security_key openpgp_key extend --fingerprint
for args in "--expire soon" "--expire 0" "--show --expire 1y" "--show --passphrase-file x" \
    "--show --backup-dir x"; do
  # shellcheck disable=SC2086 # split into options on purpose
  output="$(sca security_key openpgp_key extend $args 2>&1)" && fail "extend $args exits 0"
  [[ "$output" == *"openpgp_key extend"* ]] || fail "extend $args: $output"
done
sca security_key openpgp_key rotate -h >/dev/null 2>&1 || fail "rotate -h fails"
assert_fails sca security_key openpgp_key rotate extra
assert_fails sca security_key openpgp_key rotate --fingerprint
for args in "--reason lost" "--algo dsa" "--expire soon" "--expire 0" "--yes extra"; do
  # shellcheck disable=SC2086 # split into options on purpose
  output="$(sca security_key openpgp_key rotate $args 2>&1)" && fail "rotate $args exits 0"
  [[ "$output" == *"openpgp_key rotate"* ]] || fail "rotate $args: $output"
done
sca security_key openpgp_key revoke -h >/dev/null 2>&1 || fail "revoke -h fails"
assert_fails sca security_key openpgp_key revoke extra
assert_fails sca security_key openpgp_key revoke --fingerprint
assert_fails sca security_key openpgp_key revoke --yes --output

################################################################################
# create, with the real gpg
if ! command -v gpg >/dev/null 2>&1 || ! command -v gpgconf >/dev/null 2>&1; then
  echo "  skip: gpg is not installed, so openpgp_key create is not tested"
else
  GNUPGHOME="$(mktemp -d "${TMPDIR:-/tmp}/sca-gnupg.XXXXXX")" || exit 2
  export GNUPGHOME
  test_cleanup+=("$GNUPGHOME")
  # count_keys - the number of master keys in the keyring
  count_keys() {
    gpg --batch --list-secret-keys --with-colons 2>/dev/null | grep -c '^sec:'
  }
  output="$(sca -d security_key openpgp_key create --name "Test User" --email test@example.org \
    --algo ed25519 --expire 1y --passphrase-file "$HOME/secrets/passphrase" 2>&1)"
  assert_eq 0 "$?" "create exit code: $output"
  listing="$(gpg --batch --list-secret-keys --with-colons 2>/dev/null)"
  fpr="$(printf '%s\n' "$listing" | awk -F: '$1 == "fpr" { print $10; exit }')"
  assert_eq 1 "$(count_keys)" "number of keys after create"
  # the lower case letters are the key's own capabilities
  assert_eq "sec:c" "$(printf '%s\n' "$listing" | awk -F: '$1 == "sec" { gsub(/[A-Z]/, "", $12); print $1 ":" $12 }')" "the master key only certifies"
  assert_eq "ssb:s:ed25519 ssb:e:cv25519 ssb:a:ed25519" \
    "$(printf '%s\n' "$listing" | awk -F: '$1 == "ssb" { printf "%s%s:%s:%s", sep, $1, $12, $17; sep = " " }')" "the subkeys"
  [ -z "$(printf '%s\n' "$listing" | awk -F: '$1 == "sec" { print $7 }')" ] || fail "the master key expires"
  [ -n "$(printf '%s\n' "$listing" | awk -F: '$1 == "ssb" { print $7; exit }')" ] || fail "the subkeys do not expire"
  printf '%s\n' "$listing" | grep -q '^uid:.*Test User <test@example.org>' || fail "the user ID: $listing"
  [[ "$output" == *"created the OpenPGP key $fpr"* ]] || fail "create does not print the fingerprint: $output"
  [[ "$output" == *"passphrase"*"keep the passphrase with them"* ]] || fail "create does not say to keep the passphrase: $output"
  backup_dir="$HOME/.sca/keys/openpgp/$fpr"
  [[ "$output" == *"$backup_dir"* ]] || fail "create does not print the backup folder: $output"
  for file in master-and-subkeys.asc subkeys.asc public.asc revoke.asc; do
    assert_file_exists "$backup_dir/$file" "backup file"
    assert_eq 600 "$(stat -c %a "$backup_dir/$file" 2>/dev/null)" "mode of $file"
  done
  assert_eq 700 "$(stat -c %a "$backup_dir")" "mode of the backup folder"
  grep -q 'BEGIN PGP PRIVATE KEY BLOCK' "$backup_dir/master-and-subkeys.asc" || fail "master-and-subkeys.asc holds no secret key"
  grep -q 'BEGIN PGP PRIVATE KEY BLOCK' "$backup_dir/subkeys.asc" || fail "subkeys.asc holds no secret key"
  grep -q 'BEGIN PGP PUBLIC KEY BLOCK' "$backup_dir/public.asc" || fail "public.asc holds no public key"
  grep -q 'BEGIN PGP PUBLIC KEY BLOCK' "$backup_dir/revoke.asc" || fail "revoke.asc holds no revocation certificate"
  gpg --batch --show-keys --with-colons "$backup_dir/master-and-subkeys.asc" 2>/dev/null | grep -q "^fpr:::::::::$fpr:" \
    || fail "master-and-subkeys.asc is not a backup of $fpr"
  [ "$(find "$backup_dir" -name '.sca-openpgp-key.*' | wc -l)" = 0 ] || fail "create leaves temporary files"
  [ ! -e "$config_file" ] || fail "create creates a sca config"
  assert_no_secrets "create"

  # --backup-dir puts the files there, and a second run into it is refused
  # before any key is made
  output="$(sca security_key openpgp_key create --name "Other User" --email other@example.org \
    --backup-dir "$HOME/backup" --passphrase-file "$HOME/secrets/passphrase" 2>&1)"
  assert_eq 0 "$?" "create --backup-dir exit code: $output"
  for file in master-and-subkeys.asc subkeys.asc public.asc revoke.asc; do
    assert_eq 600 "$(stat -c %a "$HOME/backup/$file" 2>/dev/null)" "mode of --backup-dir $file"
  done
  before="$(md5sum "$HOME/backup/"*)"
  output="$(sca security_key openpgp_key create --name "Third User" --email third@example.org \
    --backup-dir "$HOME/backup" --passphrase-file "$HOME/secrets/passphrase" 2>&1)" \
    && fail "create into a folder with backups exits 0"
  [[ "$output" == *"already exists"* ]] || fail "create into a folder with backups: $output"
  assert_eq 2 "$(count_keys)" "keys after a refused create"
  assert_eq "$before" "$(md5sum "$HOME/backup/"*)" "existing backups after a refused create"
  # one existing file is enough
  mkdir -p "$HOME/backup2"
  echo keep > "$HOME/backup2/revoke.asc"
  assert_fails sca security_key openpgp_key create --name "Third User" --email third@example.org \
    --backup-dir "$HOME/backup2" --passphrase-file "$HOME/secrets/passphrase"
  assert_eq 2 "$(count_keys)" "keys after a refused create (one file)"
  assert_eq keep "$(cat "$HOME/backup2/revoke.asc")" "an existing revoke.asc"

  # bad passphrase files are refused before any key is made
  : > "$HOME/secrets/empty"
  printf 'one\ntwo\n' > "$HOME/secrets/two-lines"
  for file in "$HOME/secrets/empty" "$HOME/secrets/two-lines" "$HOME/secrets/missing"; do
    assert_fails sca security_key openpgp_key create --name "Fourth User" --email fourth@example.org \
      --backup-dir "$HOME/backup3" --passphrase-file "$file"
  done
  assert_eq 2 "$(count_keys)" "keys after bad passphrase files"
  [[ "$(sca security_key openpgp_key create --name "Fifth User" --email fifth@example.org \
    --backup-dir "$HOME/backup4" --passphrase-file "$HOME/secrets/passphrase" 2>&1)" == \
    *"run 'sca security_key openpgp_key extend' there"* ]] || fail "create does not point to extend"
  other_fpr="$(gpg --batch --list-keys --with-colons other@example.org 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"

  ##############################################################################
  # extend, with the real gpg
  # expiries KEY - "<type>:<expiry>" of the key and each subkey
  expiries() {
    gpg --batch --list-keys --with-colons "$1" 2>/dev/null | awk -F: '$1 == "pub" || $1 == "sub" { printf "%s%s:%s", sep, $1, $7; sep = " " }'
  }
  # sub_expires_in KEY DAYS - every subkey of KEY expires DAYS days from now,
  # give or take two
  sub_expires_in() {
    local want=$(( $(date -u +%s) + $2 * 86400 ))
    gpg --batch --list-keys --with-colons "$1" 2>/dev/null | awk -F: -v want="$want" '
      $1 == "sub" { n++; d = $7 - want; if ($7 == "" || d > 172800 || d < -172800) bad++ }
      END { exit (n == 0 || bad) }'
  }

  # --- several keys and no --fingerprint: refused, naming them
  output="$(sca security_key openpgp_key extend --passphrase-file "$HOME/secrets/passphrase" 2>&1)" \
    && fail "extend with three keys exits 0"
  [[ "$output" == *"$fpr"* && "$output" == *"$other_fpr"* && "$output" == *"--fingerprint"* ]] \
    || fail "extend with three keys does not list them: $output"

  # --- --show changes nothing
  before="$(md5sum "$GNUPGHOME/pubring.kbx" "$GNUPGHOME/trustdb.gpg" "$backup_dir"/*)"
  output="$(sca security_key openpgp_key extend --fingerprint "$fpr" --show 2>&1)"
  assert_eq 0 "$?" "extend --show exit code: $output"
  assert_eq 3 "$(printf '%s\n' "$output" | grep -cE '^  \[[SEA]\] [0-9A-F]{40} expires [0-9]{4}-[0-9]{2}-[0-9]{2} \([0-9]+ days left\)$')" \
    "subkey lines of extend --show: $output"
  assert_eq "$before" "$(md5sum "$GNUPGHOME/pubring.kbx" "$GNUPGHOME/trustdb.gpg" "$backup_dir"/*)" "keyring and backup after --show"

  # --- extend: the three subkeys, 3 years out; the master and other keys
  # unchanged; a new public-*.asc, and public.asc as it was
  cp "$backup_dir/public.asc" "$HOME/public.asc.before"
  master_before="$(expiries "$fpr" | cut -d' ' -f1)"
  other_before="$(expiries "$other_fpr")"
  output="$(sca -d security_key openpgp_key extend --fingerprint "$fpr" --expire 3y \
    --passphrase-file "$HOME/secrets/passphrase" 2>&1)"
  assert_eq 0 "$?" "extend exit code: $output"
  sub_expires_in "$fpr" $((3 * 365)) || fail "the subkeys do not expire in 3 years: $(expiries "$fpr")"
  assert_eq 3 "$(expiries "$fpr" | tr ' ' '\n' | grep -c '^sub:')" "subkeys after extend"
  assert_eq "pub:" "$master_before" "the master key expires"
  assert_eq "$master_before" "$(expiries "$fpr" | cut -d' ' -f1)" "the master key after extend"
  assert_eq "$other_before" "$(expiries "$other_fpr")" "another key after extend"
  new_files=("$backup_dir"/public-*.asc)
  assert_eq 1 "${#new_files[@]}" "public-*.asc files after extend"
  [[ "${new_files[0]}" =~ /public-[0-9]{8}T[0-9]{6}Z\.asc$ ]] || fail "the exported file's name: ${new_files[0]}"
  assert_eq 600 "$(stat -c %a "${new_files[0]}" 2>/dev/null)" "mode of the exported public key"
  cmp -s "$HOME/public.asc.before" "$backup_dir/public.asc" || fail "extend changed public.asc"
  gpg --batch --show-keys --with-colons "${new_files[0]}" 2>/dev/null | grep -q "^fpr:::::::::$fpr:" \
    || fail "the exported file is not the public key of $fpr"
  [ "$(gpg --batch --show-keys --with-colons "${new_files[0]}" 2>/dev/null | grep -c '^sec\|^ssb')" = 0 ] \
    || fail "the exported file holds a secret key"
  [[ "$output" == *"${new_files[0]}"* && "$output" == *"gpg --import"* && "$output" == *"no to_card is needed"* \
    && "$output" == *"master-and-subkeys.asc and subkeys.asc"*"old"* ]] || fail "extend's next steps: $output"
  assert_eq 3 "$(printf '%s\n' "$output" | grep -c 'days left')" "subkey lines after extend: $output"
  [[ "$output" == *"$passphrase"* ]] && fail "extend prints the passphrase"
  assert_no_secrets "extend"

  # --- a refused date changes nothing and exports nothing
  before="$(expiries "$fpr")"
  output="$(sca security_key openpgp_key extend --fingerprint "$fpr" --expire 2001-01-01 \
    --backup-dir "$HOME/refused" --passphrase-file "$HOME/secrets/passphrase" 2>&1)" \
    && fail "extend to a past date exits 0"
  [[ "$output" == *"nothing was exported"* ]] || fail "extend to a past date: $output"
  assert_eq "$before" "$(expiries "$fpr")" "expiry after a refused date"
  assert_eq 0 "$(find "$HOME/refused" -name 'public-*.asc' | wc -l)" "public-*.asc files after a refused date"

  # --- --backup-dir, and an expired subkey: gpg's '*' would skip it
  # made_past ARGS... - gpg, two years ago
  made_past() {
    gpg --batch --pinentry-mode loopback --passphrase-file "$HOME/secrets/passphrase" \
      --faked-system-time "$(( $(date -u +%s) - 2 * 365 * 86400 ))!" "$@" >/dev/null 2>&1 \
      || fail "making the expired key: $1"
  }
  made_past --quick-generate-key "Expired <expired@example.org>" ed25519 cert never
  expired_fpr="$(gpg --batch --list-keys --with-colons expired@example.org 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"
  made_past --quick-add-key "$expired_fpr" ed25519 sign 1y
  made_past --quick-add-key "$expired_fpr" cv25519 encr 1y
  output="$(sca security_key openpgp_key extend --fingerprint "$expired_fpr" --show 2>&1)"
  assert_eq 2 "$(printf '%s\n' "$output" | grep -c 'expired .* days ago')" "--show of expired subkeys: $output"
  output="$(sca security_key openpgp_key extend --fingerprint "$expired_fpr" --expire 1y \
    --backup-dir "$HOME/extended" --passphrase-file "$HOME/secrets/passphrase" 2>&1)"
  assert_eq 0 "$?" "extend of expired subkeys exit code: $output"
  sub_expires_in "$expired_fpr" 365 || fail "the expired subkeys were not extended: $(expiries "$expired_fpr")"
  assert_eq 700 "$(stat -c %a "$HOME/extended" 2>/dev/null)" "mode of a new --backup-dir"
  assert_eq 1 "$(find "$HOME/extended" -name 'public-*.asc' | wc -l)" "public-*.asc in --backup-dir"

  ##############################################################################
  # rotate, with the real gpg
  # subkeys_of KEY - "<validity>:<caps>:<algo>:<length>:<curve>" per subkey
  subkeys_of() {
    gpg --batch --list-keys --with-colons "$1" 2>/dev/null | awk -F: '$1 == "sub" { printf "%s%s:%s:%s:%s:%s", sep, $2, $12, $4, $3, $17; sep = " " }'
  }
  # sub_fprs KEY - the fingerprints of the subkeys of KEY, one per line
  sub_fprs() {
    gpg --batch --list-keys --with-colons "$1" 2>/dev/null | awk -F: '$1 == "sub" { want = 1; next } $1 == "fpr" && want { print $10; want = 0 }'
  }
  # reasons FILE - the revocation reason codes in FILE, one per line
  reasons() {
    gpg --batch --list-packets "$1" 2>/dev/null | sed -n 's/.*revocation reason \(0x[0-9a-f]*\).*/\1/p'
  }
  # keyring - the hash of the keyring and of every backup file
  keyring() {
    md5sum "$GNUPGHOME/pubring.kbx"
    find "$HOME/.sca/keys" "$HOME/rotated" -type f -exec md5sum {} + 2>/dev/null | sort
  }
  old_subs="$(sub_fprs "$fpr")"
  assert_eq 3 "$(printf '%s\n' "$old_subs" | grep -c .)" "subkeys before rotate"

  # --- no terminal and no --yes: refused, after listing the subkeys
  before="$(keyring)"
  output="$(sca security_key openpgp_key rotate --fingerprint "$fpr" \
    --passphrase-file "$HOME/secrets/passphrase" 2>&1 </dev/null)" && fail "rotate without --yes or a terminal exits 0"
  [[ "$output" == *"will be revoked (reason: compromised)"*"not a terminal"*"--yes"*"nothing was changed"* ]] \
    || fail "rotate without --yes or a terminal: $output"
  assert_eq 3 "$(printf '%s\n' "$output" | grep -cE '^  \[[SEA]\] [0-9A-F]{40} expires')" "subkeys listed before rotate: $output"
  assert_eq "$before" "$(keyring)" "keyring and backups after rotate without --yes"

  # --- a backup file of this second, or the next few, already exists
  mkdir -p "$HOME/taken"
  now=$(date -u +%s)
  for i in 0 1 2 3 4 5; do
    echo keep > "$HOME/taken/subkeys-$(date -u -d "@$((now + i))" +%Y%m%dT%H%M%SZ).asc"
  done
  before="$(keyring; md5sum "$HOME/taken/"*)"
  output="$(sca security_key openpgp_key rotate --fingerprint "$fpr" --yes --backup-dir "$HOME/taken" \
    --passphrase-file "$HOME/secrets/passphrase" 2>&1)" && fail "rotate onto an existing backup file exits 0"
  [[ "$output" == *"already exists and is never overwritten"*"nothing was changed"* ]] \
    || fail "rotate onto an existing backup file: $output"
  assert_eq "$before" "$(keyring; md5sum "$HOME/taken/"*)" "keyring and backups after a taken backup file"

  # --- rotate: the three old subkeys revoked as compromised, three new
  # ed25519/cv25519 ones like them, three new backup files, the old ones as
  # they were
  before="$(find "$backup_dir" -type f -exec md5sum {} + | sort)"
  other_before="$(subkeys_of "$other_fpr")"
  output="$(sca -d security_key openpgp_key rotate --fingerprint "$fpr" --yes --expire 1y \
    --passphrase-file "$HOME/secrets/passphrase" 2>&1)"
  assert_eq 0 "$?" "rotate exit code: $output"
  new_subs="$(sub_fprs "$fpr" | grep -vxF "$old_subs")"
  assert_eq "r:s:22:255:ed25519 r:e:18:255:cv25519 r:a:22:255:ed25519 u:s:22:255:ed25519 u:e:18:255:cv25519 u:a:22:255:ed25519" \
    "$(subkeys_of "$fpr")" "the subkeys after rotate"
  assert_eq 3 "$(printf '%s\n' "$new_subs" | grep -c .)" "new subkeys after rotate"
  assert_eq "$other_before" "$(subkeys_of "$other_fpr")" "another key after rotate"
  # the old files, byte for byte
  while read -r sum file; do
    assert_eq "$sum" "$(md5sum < "$file" | cut -d' ' -f1)" "$file after rotate"
  done <<< "$before"
  # extend wrote a public-<time>.asc already
  files=("$backup_dir"/master-and-subkeys-[0-9]*Z.asc)
  assert_eq 1 "${#files[@]}" "master-and-subkeys-<time>.asc after rotate"
  time=${files[0]##*/master-and-subkeys-}
  time=${time%.asc}
  for name in master-and-subkeys subkeys public; do
    assert_eq 600 "$(stat -c %a "$backup_dir/$name-$time.asc" 2>/dev/null)" "mode of $name-$time.asc"
    [[ "$output" == *"$name-$time.asc"* ]] || fail "rotate does not name $name-$time.asc: $output"
  done
  assert_eq "0x02 0x02 0x02" "$(reasons "$backup_dir/public-$time.asc" | paste -sd' ')" "revocation reasons (compromised)"
  for sub in $new_subs; do
    gpg --batch --show-keys --with-colons "$backup_dir/subkeys-$time.asc" 2>/dev/null | grep -q "^fpr:::::::::$sub:" \
      || fail "subkeys-$time.asc does not hold the new subkey $sub"
  done
  grep -q 'BEGIN PGP PRIVATE KEY BLOCK' "$backup_dir/subkeys-$time.asc" || fail "subkeys-$time.asc holds no secret key"
  [ "$(find "$backup_dir" -name '.sca-openpgp-key.*' | wc -l)" = 0 ] || fail "rotate leaves temporary files"
  [[ "$output" == *"revoked (reason: compromised)"*"new subkeys"*"to_card --device"*"to_card --from-backup"*"--force"*"gpg --import public-"* ]] \
    || fail "rotate's next steps: $output"
  grep -q "answering 'revkey'" "$HOME/.sca/log" || fail "rotate -d logs no dialogue"
  [[ "$output" == *"$passphrase"* ]] && fail "rotate prints the passphrase"
  assert_no_secrets "rotate"

  # --- again, as superseded, with --algo rsa4096 and --backup-dir
  output="$(sca security_key openpgp_key rotate --fingerprint "$fpr" --yes --reason superseded \
    --algo rsa4096 --backup-dir "$HOME/rotated" --passphrase-file "$HOME/secrets/passphrase" 2>&1)"
  assert_eq 0 "$?" "rotate --reason superseded --algo rsa4096: $output"
  assert_eq "r:s:22:255:ed25519 r:e:18:255:cv25519 r:a:22:255:ed25519 r:s:22:255:ed25519 r:e:18:255:cv25519 r:a:22:255:ed25519 u:s:1:4096: u:e:1:4096: u:a:1:4096:" \
    "$(subkeys_of "$fpr")" "the subkeys after the second rotate"
  rotated_public=("$HOME/rotated"/public-[0-9]*Z.asc)
  # the first three were revoked as compromised, and keep that reason
  assert_eq "0x02 0x02 0x02 0x01 0x01 0x01" "$(reasons "${rotated_public[0]}" | paste -sd' ')" "revocation reasons (superseded)"
  assert_eq 700 "$(stat -c %a "$HOME/rotated" 2>/dev/null)" "mode of a new --backup-dir"
  assert_eq 3 "$(find "$HOME/rotated" -name '*-[0-9]*Z.asc' -perm 600 | wc -l)" "backup files in --backup-dir"
  # and the default algorithm is now the [S] subkey's, rsa4096
  output="$(sca security_key openpgp_key rotate --fingerprint "$fpr" --yes --backup-dir "$HOME/rotated2" \
    --passphrase-file "$HOME/secrets/passphrase" 2>&1)"
  assert_eq 0 "$?" "rotate after rsa4096: $output"
  assert_eq "u:s:1:4096: u:e:1:4096: u:a:1:4096:" \
    "$(subkeys_of "$fpr" | tr ' ' '\n' | grep '^u:' | paste -sd' ')" "the algorithm the third rotate inherits"

  # --- nothing to revoke: a master key alone gets subkeys of its algorithm,
  # with no question asked
  gpg --batch --pinentry-mode loopback --passphrase-file "$HOME/secrets/passphrase" \
    --quick-generate-key "Bare <bare@example.org>" ed25519 cert never >/dev/null 2>&1 || fail "making the bare key"
  bare_fpr="$(gpg --batch --list-keys --with-colons bare@example.org 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"
  output="$(sca security_key openpgp_key rotate --fingerprint "$bare_fpr" --backup-dir "$HOME/bare" \
    --passphrase-file "$HOME/secrets/passphrase" 2>&1 </dev/null)"
  assert_eq 0 "$?" "rotate with nothing to revoke: $output"
  [[ "$output" == *"nothing was revoked"* ]] || fail "rotate with nothing to revoke: $output"
  assert_eq "u:s:22:255:ed25519 u:e:18:255:cv25519 u:a:22:255:ed25519" "$(subkeys_of "$bare_fpr")" "subkeys of the bare key"

  # --- a failure after the keyring changed says what was done, and whether
  # rotate may run again: gpg fails to add the [E] subkey
  gpg --batch --pinentry-mode loopback --passphrase-file "$HOME/secrets/passphrase" \
    --quick-generate-key "Half <half@example.org>" ed25519 cert never >/dev/null 2>&1 || fail "making the half key"
  half_fpr="$(gpg --batch --list-keys --with-colons half@example.org 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"
  gpg --batch --pinentry-mode loopback --passphrase-file "$HOME/secrets/passphrase" \
    --quick-add-key "$half_fpr" ed25519 sign 1y >/dev/null 2>&1 || fail "adding the half key's subkey"
  half_sub="$(sub_fprs "$half_fpr")"
  # shellcheck disable=SC2317 # called by sca
  gpg() {
    [[ "$*" == *"--quick-add-key"*" encr "* ]] && { echo "gpg: no encryption key today" >&2; return 2; }
    command gpg "$@"
  }
  export -f gpg
  output="$(sca security_key openpgp_key rotate --fingerprint "$half_fpr" --yes --backup-dir "$HOME/half" \
    --passphrase-file "$HOME/secrets/passphrase" 2>&1)" && fail "rotate exits 0 when a subkey can't be added"
  export -n -f gpg
  unset -f gpg
  [[ "$output" == *"could not add the [E] subkey"*"revoked: $half_sub. added: [S]. backups written: none."*"don't run rotate again"*"section 3.2"* ]] \
    || fail "rotate failing to add a subkey: $output"
  assert_eq 0 "$(find "$HOME/half" -type f | wc -l)" "backup files after a failed rotate"

  # --- an algorithm sca doesn't make subkeys for: refused, unless --algo
  gpg --batch --pinentry-mode loopback --passphrase-file "$HOME/secrets/passphrase" \
    --quick-generate-key "Small <small@example.org>" rsa2048 cert never >/dev/null 2>&1 || fail "making the rsa2048 key"
  small_fpr="$(gpg --batch --list-keys --with-colons small@example.org 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"
  before="$(keyring)"
  output="$(sca security_key openpgp_key rotate --fingerprint "$small_fpr" --yes --backup-dir "$HOME/small" \
    --passphrase-file "$HOME/secrets/passphrase" 2>&1)" && fail "rotate of an rsa2048 key exits 0"
  [[ "$output" == *"the master key of $small_fpr is rsa2048"*"--algo"*"nothing was changed"* ]] || fail "rotate of an rsa2048 key: $output"
  assert_eq "$before" "$(keyring)" "keyring after a refused algorithm"

  # --- a wrong passphrase: nothing revoked, nothing added. gpg-agent would
  # use the passphrase it cached, so it is stopped first
  printf 'wrong\n' > "$HOME/secrets/wrong"
  gpgconf --kill gpg-agent 2>/dev/null
  before="$(keyring)"
  output="$(sca security_key openpgp_key rotate --fingerprint "$fpr" --yes --backup-dir "$HOME/wrong" \
    --passphrase-file "$HOME/secrets/wrong" 2>&1)" && fail "rotate with a wrong passphrase exits 0"
  [[ "$output" == *"could not unlock the master key of $fpr"*"nothing was changed"* ]] \
    || fail "rotate with a wrong passphrase: $output"
  assert_eq "$before" "$(keyring)" "keyring after a wrong passphrase"
  assert_eq 0 "$(find "$HOME/wrong" -type f | wc -l)" "backup files after a wrong passphrase"
  # past that check (the export stubbed to succeed), gpg failing the first
  # revocation signature still changes nothing
  gpgconf --kill gpg-agent 2>/dev/null
  # shellcheck disable=SC2317 # called by sca
  gpg() {
    [[ "$*" == *"--export-secret-keys"* ]] && return 0
    command gpg "$@"
  }
  export -f gpg
  output="$(sca security_key openpgp_key rotate --fingerprint "$fpr" --yes --backup-dir "$HOME/wrong" \
    --passphrase-file "$HOME/secrets/wrong" 2>&1)" && fail "rotate past the passphrase check exits 0"
  export -n -f gpg
  unset -f gpg
  [[ "$output" == *"could not sign the revocation"*"nothing was changed"* ]] \
    || fail "rotate with a wrong passphrase, past the passphrase check: $output"
  assert_eq "$before" "$(keyring)" "keyring after a wrong passphrase, past the passphrase check"
  assert_eq 0 "$(find "$HOME/wrong" -type f | wc -l)" "backup files after a wrong passphrase, past the passphrase check"
  # extend: nothing changed, no public-<time>.asc
  gpgconf --kill gpg-agent 2>/dev/null
  before="$(keyring)"
  output="$(sca security_key openpgp_key extend --fingerprint "$fpr" --expire 3y --backup-dir "$HOME/wrong" \
    --passphrase-file "$HOME/secrets/wrong" 2>&1)" && fail "extend with a wrong passphrase exits 0"
  [[ "$output" == *"could not unlock the master key of $fpr"*"nothing was changed"* ]] \
    || fail "extend with a wrong passphrase: $output"
  assert_eq "$before" "$(keyring)" "keyring after extend with a wrong passphrase"
  assert_eq 0 "$(find "$HOME/wrong" -type f | wc -l)" "backup files after extend with a wrong passphrase"
  assert_no_secrets "rotate refusals"

  # --- only the public key: extend is refused, --show works
  main_home=$GNUPGHOME
  GNUPGHOME="$(mktemp -d "${TMPDIR:-/tmp}/sca-gnupg.XXXXXX")" || exit 2
  test_cleanup+=("$GNUPGHOME")
  gpg --homedir "$main_home" --batch --armor --export "$fpr" | gpg --batch --import 2>/dev/null
  output="$(sca security_key openpgp_key extend --fingerprint "$fpr" \
    --passphrase-file "$HOME/secrets/passphrase" 2>&1)" && fail "extend with only the public key exits 0"
  [[ "$output" == *"secret"*"is not in this GNUPGHOME"*"nothing was changed"* ]] \
    || fail "extend with only the public key: $output"
  output="$(sca security_key openpgp_key extend --passphrase-file "$HOME/secrets/passphrase" 2>&1)" \
    && fail "extend with only a public key and no --fingerprint exits 0"
  [[ "$output" == *"is not in this GNUPGHOME"* ]] || fail "extend with only a public key, no --fingerprint: $output"
  output="$(sca security_key openpgp_key extend --show 2>&1)"
  assert_eq 0 "$?" "extend --show with only the public key: $output"
  assert_eq 3 "$(printf '%s\n' "$output" | grep -c 'days left')" "--show with only the public key: $output"
  # rotate too, changing neither the keyring nor the backup folder
  before="$(md5sum "$GNUPGHOME/pubring.kbx"; find "$HOME/.sca/keys" -type f -exec md5sum {} + | sort)"
  output="$(sca security_key openpgp_key rotate --yes --passphrase-file "$HOME/secrets/passphrase" 2>&1)" \
    && fail "rotate with only the public key exits 0"
  [[ "$output" == *"is not in this GNUPGHOME"*"nothing was changed"*"rotate must run where the master key is"* ]] \
    || fail "rotate with only the public key: $output"
  assert_eq "$before" "$(md5sum "$GNUPGHOME/pubring.kbx"; find "$HOME/.sca/keys" -type f -exec md5sum {} + | sort)" \
    "keyring and backups after rotate with only the public key"
  gpgconf --kill gpg-agent 2>/dev/null

  # --- a stub master key, as on a machine with only the subkeys
  GNUPGHOME="$(mktemp -d "${TMPDIR:-/tmp}/sca-gnupg.XXXXXX")" || exit 2
  test_cleanup+=("$GNUPGHOME")
  gpg --homedir "$main_home" --batch --pinentry-mode loopback --passphrase-file "$HOME/secrets/passphrase" \
    --armor --export-secret-subkeys "$fpr" | gpg --batch --pinentry-mode loopback \
    --passphrase-file "$HOME/secrets/passphrase" --import 2>/dev/null
  gpg --batch --list-secret-keys --with-colons "$fpr" 2>/dev/null | grep -q '^sec:.*:#:' \
    || fail "the stub test has no stub master key"
  before="$(expiries "$fpr")"
  output="$(sca security_key openpgp_key extend --passphrase-file "$HOME/secrets/passphrase" 2>&1)" \
    && fail "extend with a stub master key exits 0"
  [[ "$output" == *"only stubs"*"$fpr"*"is not in this GNUPGHOME"* ]] || fail "extend with a stub master key: $output"
  assert_fails sca security_key openpgp_key extend --fingerprint "$fpr" --passphrase-file "$HOME/secrets/passphrase"
  assert_eq "$before" "$(expiries "$fpr")" "expiry after a refused stub extend"
  sca security_key openpgp_key extend --show >/dev/null 2>&1 || fail "extend --show with a stub master key"
  before="$(md5sum "$GNUPGHOME/pubring.kbx"; find "$HOME/.sca/keys" -type f -exec md5sum {} + | sort)"
  output="$(sca security_key openpgp_key rotate --fingerprint "$fpr" --yes \
    --passphrase-file "$HOME/secrets/passphrase" 2>&1)" && fail "rotate with a stub master key exits 0"
  [[ "$output" == *"only stubs"*"$fpr"*"can't be rotated here"*"nothing was changed"* ]] \
    || fail "rotate with a stub master key: $output"
  assert_eq "$before" "$(md5sum "$GNUPGHOME/pubring.kbx"; find "$HOME/.sca/keys" -type f -exec md5sum {} + | sort)" \
    "keyring and backups after rotate with a stub master key"
  assert_no_secrets "extend and rotate refusals"
  gpgconf --kill gpg-agent 2>/dev/null

  ##############################################################################
  # revoke, with the real gpg, in its own GNUPGHOME: a key to revoke and
  # another one, each with its backup
  GNUPGHOME="$(mktemp -d "${TMPDIR:-/tmp}/sca-gnupg.XXXXXX")" || exit 2
  test_cleanup+=("$GNUPGHOME")
  for who in doomed spare; do
    output="$(sca security_key openpgp_key create --name "$who" --email "$who@example.org" \
      --backup-dir "$HOME/revoke-$who" --passphrase-file "$HOME/secrets/passphrase" 2>&1)" \
      || fail "create $who for revoke: $output"
  done
  doomed_fpr="$(gpg --batch --list-keys --with-colons doomed@example.org 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"
  spare_fpr="$(gpg --batch --list-keys --with-colons spare@example.org 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"
  # validity KEY - gpg's validity field of KEY (r: revoked)
  validity() {
    gpg --batch --list-keys --with-colons "$1" 2>/dev/null | awk -F: '$1 == "pub" { print $2; exit }'
  }
  # revoke_state - the hash of the keyring and of every file under $HOME/revoke-*
  revoke_state() {
    md5sum "$GNUPGHOME/pubring.kbx"
    find "$HOME"/revoke-* -type f -exec md5sum {} + 2>/dev/null | sort
  }
  grep -q '^:-----BEGIN PGP PUBLIC KEY BLOCK-----' "$HOME/revoke-doomed/revoke.asc" \
    || fail "revoke.asc has no ':' guard"
  revoke_sum="$(md5sum < "$HOME/revoke-doomed/revoke.asc")"
  # tmp_count - the folders mktemp -d made under TMPDIR
  tmp_count() {
    find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'tmp.*' -type d 2>/dev/null | wc -l
  }
  tmp_before="$(tmp_count)"

  # --- two keys and no --fingerprint: refused, naming them
  output="$(sca security_key openpgp_key revoke --yes 2>&1)" && fail "revoke with two keys exits 0"
  [[ "$output" == *"$doomed_fpr"*"$spare_fpr"*"--fingerprint"* || "$output" == *"$spare_fpr"*"$doomed_fpr"*"--fingerprint"* ]] \
    || fail "revoke with two keys: $output"

  # --- no terminal and no --yes: refused, after saying what it would do
  before="$(revoke_state)"
  output="$(sca security_key openpgp_key revoke --fingerprint "$doomed_fpr" --backup-dir "$HOME/revoke-doomed" 2>&1 </dev/null)" \
    && fail "revoke without --yes or a terminal exits 0"
  [[ "$output" == *"$doomed_fpr (doomed <doomed@example.org>) will be revoked"*"can't be undone"*"not a terminal"*"--yes"*"nothing was imported"* ]] \
    || fail "revoke without --yes or a terminal: $output"
  [[ "$(validity "$doomed_fpr")" == *r* ]] && fail "revoke without --yes revoked the key"
  assert_eq "$before" "$(revoke_state)" "keyring and backups after revoke without --yes"

  # --- the certificate of another key: refused
  output="$(sca security_key openpgp_key revoke --fingerprint "$doomed_fpr" --backup-dir "$HOME/revoke-doomed" \
    --revocation-file "$HOME/revoke-spare/revoke.asc" --yes 2>&1)" && fail "revoke with another key's certificate exits 0"
  [[ "$output" == *"is the revocation certificate of $spare_fpr, not $doomed_fpr"*"nothing was imported"* ]] \
    || fail "revoke with another key's certificate: $output"
  assert_eq "$before" "$(revoke_state)" "keyring and backups after another key's certificate"

  # --- not a revocation certificate: public.asc, a text file, a missing file
  printf 'hello\n' > "$HOME/not-a-cert.txt"
  for file in "$HOME/revoke-doomed/public.asc" "$HOME/not-a-cert.txt"; do
    output="$(sca security_key openpgp_key revoke --fingerprint "$doomed_fpr" --backup-dir "$HOME/revoke-doomed" \
      --revocation-file "$file" --yes 2>&1)" && fail "revoke with $file exits 0"
    [[ "$output" == *"is not a revocation certificate"*"nothing was imported"* ]] || fail "revoke with $file: $output"
  done
  output="$(sca security_key openpgp_key revoke --fingerprint "$doomed_fpr" --backup-dir "$HOME/revoke-nowhere" --yes 2>&1)" \
    && fail "revoke with no revoke.asc exits 0"
  [[ "$output" == *"no revocation certificate"*"--backup-dir"*"--revocation-file"*"nothing was imported"* ]] \
    || fail "revoke with no revoke.asc: $output"
  [ -e "$HOME/revoke-nowhere" ] && fail "revoke with no revoke.asc created the backup folder"
  assert_eq "$before" "$(revoke_state)" "keyring and backups after refused certificates"

  # --- an existing --output: refused before the import
  echo keep > "$HOME/taken-output.asc"
  output="$(sca security_key openpgp_key revoke --fingerprint "$doomed_fpr" --backup-dir "$HOME/revoke-doomed" \
    --output "$HOME/taken-output.asc" --yes 2>&1)" && fail "revoke onto an existing --output exits 0"
  [[ "$output" == *"already exists and is never overwritten"*"nothing was imported"* ]] \
    || fail "revoke onto an existing --output: $output"
  assert_eq keep "$(cat "$HOME/taken-output.asc")" "an existing --output"
  assert_eq "$before" "$(revoke_state)" "keyring and backups after an existing --output"

  # --- a key not in the keyring: the import to run
  output="$(sca security_key openpgp_key revoke --fingerprint 0123456789ABCDEF0123456789ABCDEF01234567 --yes 2>&1)" \
    && fail "revoke of a key not in the keyring exits 0"
  [[ "$output" == *"no key"*"gpg --import $HOME/.sca/keys/openpgp/0123456789ABCDEF0123456789ABCDEF01234567/public.asc"* ]] \
    || fail "revoke of a key not in the keyring: $output"

  # --- revoke: the key listed as revoked, the revoked public key written with
  # mode 644, the backup's revoke.asc as it was, the other key untouched
  spare_before="$(validity "$spare_fpr")"
  output="$(sca -d security_key openpgp_key revoke --fingerprint "$doomed_fpr" --backup-dir "$HOME/revoke-doomed" --yes 2>&1)"
  assert_eq 0 "$?" "revoke exit code: $output"
  [[ "$(validity "$doomed_fpr")" == *r* ]] || fail "the key is not revoked after revoke: $(validity "$doomed_fpr")"
  assert_eq "$spare_before" "$(validity "$spare_fpr")" "another key after revoke"
  revoked_file="$HOME/revoke-doomed/revoked-public-$doomed_fpr.asc"
  assert_file_exists "$revoked_file" "revoked public key"
  assert_eq 644 "$(stat -c %a "$revoked_file" 2>/dev/null)" "mode of the revoked public key"
  gpg --batch --show-keys --with-colons "$revoked_file" 2>/dev/null | grep -q "^pub:r:" \
    || fail "the revoked public key file does not hold the revoked key"
  [ "$(gpg --batch --show-keys --with-colons "$revoked_file" 2>/dev/null | grep -c '^sec\|^ssb')" = 0 ] \
    || fail "the revoked public key file holds a secret key"
  assert_eq "$revoke_sum" "$(md5sum < "$HOME/revoke-doomed/revoke.asc")" "revoke.asc after revoke"
  grep -q '^:-----BEGIN PGP PUBLIC KEY BLOCK-----' "$HOME/revoke-doomed/revoke.asc" \
    || fail "revoke removed the ':' from revoke.asc"
  [ "$(find "$HOME/revoke-doomed" -name '.sca-openpgp-key.*' | wc -l)" = 0 ] || fail "revoke leaves temporary files"
  assert_eq "$tmp_before" "$(tmp_count)" "temporary folders after revoke"
  [[ "$output" == *"revoked the master key $doomed_fpr"*"$revoked_file"*"Git host"*"key servers"*"URL stored on the"*"gpg --import revoked-public-$doomed_fpr.asc"*"section 3"* ]] \
    || fail "revoke's next steps: $output"
  # the log has paths and fingerprints, not the certificate
  body="$(sed -n '/BEGIN PGP PUBLIC KEY BLOCK/,$p' "$HOME/revoke-doomed/revoke.asc" | sed -n '3p')"
  [ -n "$body" ] && grep -qF -- "$body" "$HOME/.sca/log" && fail "revoke logs the certificate"
  assert_no_secrets "revoke"

  # --- a second run: already revoked, nothing imported or written
  before="$(revoke_state)"
  output="$(sca security_key openpgp_key revoke --fingerprint "$doomed_fpr" --backup-dir "$HOME/revoke-doomed" 2>&1 </dev/null)"
  assert_eq 0 "$?" "revoke of a revoked key: $output"
  [[ "$output" == *"$doomed_fpr is already revoked. nothing was changed."* ]] || fail "revoke of a revoked key: $output"
  assert_eq "$before" "$(revoke_state)" "keyring and backups after revoking a revoked key"

  # --- a daily machine: only the public key, a certificate stripped by hand,
  # the default output folder created
  gpgconf --kill gpg-agent 2>/dev/null
  revoke_home=$GNUPGHOME
  GNUPGHOME="$(mktemp -d "${TMPDIR:-/tmp}/sca-gnupg.XXXXXX")" || exit 2
  test_cleanup+=("$GNUPGHOME")
  gpg --batch --import "$HOME/revoke-spare/public.asc" 2>/dev/null || fail "importing the spare public key"
  sed 's/^:-----BEGIN/-----BEGIN/' "$HOME/revoke-spare/revoke.asc" > "$HOME/stripped-revoke.asc"
  output="$(sca security_key openpgp_key revoke --revocation-file "$HOME/stripped-revoke.asc" --yes 2>&1)"
  assert_eq 0 "$?" "revoke with only the public key: $output"
  [[ "$(validity "$spare_fpr")" == *r* ]] || fail "the public-only key is not revoked"
  assert_eq 700 "$(stat -c %a "$HOME/.sca/keys/openpgp/$spare_fpr" 2>/dev/null)" "mode of the new default folder"
  assert_eq 644 "$(stat -c %a "$HOME/.sca/keys/openpgp/$spare_fpr/revoked-public-$spare_fpr.asc" 2>/dev/null)" \
    "mode of the revoked public key in the default folder"
  gpgconf --kill gpg-agent 2>/dev/null
  GNUPGHOME=$revoke_home
  gpgconf --kill gpg-agent 2>/dev/null
  GNUPGHOME=$main_home
  unset GNUPGHOME
fi

################################################################################
# to_card, with stubs
master=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
other=BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB
sig=1111111111111111111111111111111111111111
enc=2222222222222222222222222222222222222222
aut=3333333333333333333333333333333333333333
export master other sig enc aut

# the subkeys are listed [A], [S], [E], so the slots are not the gpg key order
reset_state() {
  rm -rf "$HOME/device" "$HOME/calls" "$HOME/env" "$HOME/commands" "$HOME/hidden" "$HOME/.sca/keys" "$HOME/homes"
  mkdir -p "$HOME/device" "$HOME/.sca/keys/openpgp/$master"
  : > "$HOME/calls"
  : > "$HOME/.sca/log"
  cat > "$HOME/device/listing" <<EOF
sec:u:255:22:AAAAAAAAAAAAAAAA:1700000000:::u:::cSEA:::+::ed25519:::0:
fpr:::::::::$master:
grp:::::::::A0A0A0A0A0A0A0A0A0A0A0A0A0A0A0A0A0A0A0A0:
uid:u::::1700000000::HASH::Test User <test@example.org>::::::::::0:
ssb:u:255:22:3333333333333333:1700000000:1800000000:::::a:::+::ed25519::
fpr:::::::::$aut:
grp:::::::::A3A3A3A3A3A3A3A3A3A3A3A3A3A3A3A3A3A3A3A3:
ssb:u:255:22:1111111111111111:1700000000:1800000000:::::s:::+::ed25519::
fpr:::::::::$sig:
grp:::::::::A1A1A1A1A1A1A1A1A1A1A1A1A1A1A1A1A1A1A1A1:
ssb:u:255:18:2222222222222222:1700000000:1800000000:::::e:::+::cv25519::
fpr:::::::::$enc:
grp:::::::::A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2:
EOF
  cat > "$HOME/device/card_status" <<EOF
Reader:Yubico YubiKey OTP FIDO CCID 00 00:AID:D2760001240103040006123456780000:openpgp-card
version:0304
vendor:0006:Yubico:
serial:12345678:
keyattr:1:1:2048:
keyattr:2:1:2048:
keyattr:3:1:2048:
fpr::::
EOF
  echo 12345678 > "$HOME/device/serials"
  echo 5.4.3 > "$HOME/device/firmware"
  printf '%s\n' "$passphrase" > "$HOME/device/passphrase"
  printf '%s\n' "$admin_pin" > "$HOME/device/admin_pin"
  # card key attributes differ from the keys: GnuPG 2.2 asks the PIN twice
  echo 2 > "$HOME/device/pin_asks"
  echo "backup of $master" > "$HOME/.sca/keys/openpgp/$master/master-and-subkeys.asc"
}

# the edit-key dialogue. "key N" toggles subkey N, keytocard asks for the slot,
# replace_key if the slot is filled, then in loopback mode the passphrase and
# $HOME/device/pin_asks admin PINs, checking each. save marks the subkeys as
# card stubs. every command goes to $HOME/commands, every secret answer to
# $HOME/hidden.
# shellcheck disable=SC2317 # the stubs are called by sca
gpg_edit() {
  local loopback=false line selected='' moved=0 slot i
  [[ "$*" == *"--pinentry-mode loopback"* ]] && loopback=true
  st() { echo "[GNUPG:] $*"; }
  ask() { st "$1 $2"; IFS= read -r line || exit 2; st GOT_IT; }
  st "KEY_CONSIDERED $master 0"
  while true; do
    ask GET_LINE keyedit.prompt
    echo "$line" >> "$HOME/commands"
    case "$line" in
      "key "* )
        if [ "$selected" = "${line#key }" ]; then selected=''; else selected=${line#key }; fi
        ;;
      keytocard )
        [ -f "$HOME/device/no_card" ] && { st "CARDCTRL 6"; continue; }
        ask GET_LINE cardedit.genkeys.storekeytype
        slot=$line
        echo "slot $slot <- key $selected" >> "$HOME/commands"
        if [ -f "$HOME/device/filled_$slot" ]; then
          ask GET_BOOL cardedit.genkeys.replace_key
          echo "replace $line" >> "$HOME/commands"
          [ "$line" = y ] || continue
        fi
        if [ "$loopback" = true ] && [ ! -f "$HOME/device/unprotected" ]; then
          st "INQUIRE_MAXLEN 100"
          ask GET_HIDDEN passphrase.enter
          echo "passphrase:$line" >> "$HOME/hidden"
          [ "$line" = "$(cat "$HOME/device/passphrase")" ] || { st SC_OP_FAILURE; continue; }
        fi
        if [ "$loopback" = true ]; then
          for ((i = 0; i < $(cat "$HOME/device/pin_asks"); i++)); do
            st "INQUIRE_MAXLEN 100"
            ask GET_HIDDEN passphrase.enter
            echo "pin:$line" >> "$HOME/hidden"
            [ "$line" = $'\x04' ] && { st "SC_OP_FAILURE 1"; continue 2; }
            [ "$line" = "$(cat "$HOME/device/admin_pin")" ] || { st "SC_OP_FAILURE 2"; continue 2; }
          done
        fi
        moved=1
        ;;
      save )
        sed -i '/^ssb/s/:+:/:D2760001240103040006123456780000:/' "${GNUPGHOME:-$HOME/device}/listing"
        touch "$HOME/device/saved"
        return 0
        ;;
      quit )
        if [ "$moved" = 1 ]; then
          ask GET_BOOL keyedit.save.okay
          echo "save.okay $line" >> "$HOME/commands"
        fi
        return 0
        ;;
    esac
  done
}
# shellcheck disable=SC2317
gpg() {
  echo "gpg $*" >> "$HOME/calls"
  echo "${GNUPGHOME:-} gpg $*" >> "$HOME/homes"
  env >> "$HOME/env"
  case "$*" in
    *--import* )
      [ -f "$HOME/device/term_on_import" ] && kill -TERM $$
      [ -f "$HOME/device/import_fails" ] && { echo "gpg: import failed" >&2; return 2; }
      stat -c %a "$GNUPGHOME" > "$HOME/device/import_home_mode"
      [ -f "$GNUPGHOME/scdaemon.conf" ] && cp "$GNUPGHOME/scdaemon.conf" "$HOME/device/import_scdaemon_conf"
      cp "$HOME/device/listing" "$GNUPGHOME/listing"
      ;;
    *--card-status* )
      [ -f "$HOME/device/card_status" ] || { echo "gpg: selecting card failed: No such device" >&2; return 2; }
      cat "$HOME/device/card_status"
      ;;
    *--show-keys* )
      local file="${*: -1}"
      if grep -q "two keys" "$file"; then
        printf '%s\n' "sec:u:255:22:AAAAAAAAAAAAAAAA:1700000000:::u:::cSEA:::::ed25519:::0:" "fpr:::::::::$master:" \
          "sec:u:255:22:BBBBBBBBBBBBBBBB:1700000000:::u:::cSEA:::::ed25519:::0:" "fpr:::::::::$other:"
      elif grep -q "backup of $master without subkeys" "$file"; then
        printf '%s\n' "sec:u:255:22:AAAAAAAAAAAAAAAA:1700000000:::u:::cSEA:::::ed25519:::0:" "fpr:::::::::$master:"
      elif grep -q "backup of $master" "$file"; then
        printf '%s\n' "sec:u:255:22:AAAAAAAAAAAAAAAA:1700000000:::u:::cSEA:::::ed25519:::0:" "fpr:::::::::$master:" \
          "ssb:u:255:22:3333333333333333:1700000000:1800000000:::::a:::::ed25519::" "fpr:::::::::$aut:" \
          "ssb:u:255:22:1111111111111111:1700000000:1800000000:::::s:::::ed25519::" "fpr:::::::::$sig:" \
          "ssb:u:255:18:2222222222222222:1700000000:1800000000:::::e:::::cv25519::" "fpr:::::::::$enc:"
      else
        printf '%s\n' "sec:u:255:22:BBBBBBBBBBBBBBBB:1700000000:::u:::cSEA:::::ed25519:::0:" "fpr:::::::::BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB:"
      fi
      ;;
    *--edit-key* )
      gpg_edit "$@"
      ;;
    *--list-secret-keys*--with-colons* )
      [[ "$*" == *"$other"* ]] && { [ -f "$HOME/device/other_key" ] && cat "$HOME/device/other_key"; return; }
      cat "${GNUPGHOME:-$HOME/device}/listing"
      [[ "$*" == *"$master"* ]] || { [ -f "$HOME/device/other_key" ] && cat "$HOME/device/other_key"; }
      return 0
      ;;
    *--list-secret-keys* )
      echo "ssb>  ed25519 2023-11-14 [S]"
      ;;
    *--list-keys*--with-colons* )
      [ -f "$HOME/device/public" ] && cat "$HOME/device/public"
      return 0
      ;;
    * ) return 1 ;;
  esac
}
# shellcheck disable=SC2317
gpgconf() {
  echo "gpgconf $*" >> "$HOME/calls"
  echo "${GNUPGHOME:-} gpgconf $*" >> "$HOME/homes"
  case "$*" in
    "--list-dirs homedir" ) echo "${GNUPGHOME:-$HOME/.gnupg}" ;;
    "--kill "* ) ;;
    * ) return 1 ;;
  esac
}
# shellcheck disable=SC2317
ykman() {
  echo "ykman $*" >> "$HOME/calls"
  case "$*" in
    "list --serials" ) cat "$HOME/device/serials" ;;
    *info ) echo "Firmware version: $(cat "$HOME/device/firmware")" ;;
    * ) return 1 ;;
  esac
}
# shellcheck disable=SC2317
gpg-connect-agent() {
  echo "gpg-connect-agent $*" >> "$HOME/calls"
  echo "${GNUPGHOME:-} gpg-connect-agent $*" >> "$HOME/homes"
  case "$1" in
    "scd serialno" ) echo "S SERIALNO D2760001240103040006123456780000"; echo OK; return ;;
    "learn --force" )
      [ -f "$HOME/device/learn_fails" ] && { echo "ERR 100696144 No such device <SCD>"; return 0; }
      [ -f "$HOME/device/learn_fails_once" ] && { rm "$HOME/device/learn_fails_once"; echo "ERR 100663297 General error <SCD>"; return 0; }
      touch "$HOME/device/learned"
      echo OK
      return
      ;;
  esac
  local grip=${1#KEYINFO }
  if [ -f "$HOME/device/unprotected" ]; then
    echo "S KEYINFO $grip D - - - C - - -"
  else
    echo "S KEYINFO $grip D - - - P - - -"
  fi
  echo OK
}
export -f gpg gpg_edit gpgconf ykman gpg-connect-agent

secret_opts=(--passphrase-file "$HOME/secrets/passphrase" --admin-pin-file "$HOME/secrets/admin-pin")
moves="key 2
keytocard
slot 1 <- key 2
key 2
key 3
keytocard
slot 2 <- key 3
key 3
key 1
keytocard
slot 3 <- key 1
key 1
save"

# --- unattended: the right subkey to the right slot, then save
reset_state
output="$(sca -d security_key openpgp_key to_card --device 12345678 "${secret_opts[@]}" 2>&1)"
assert_eq 0 "$?" "to_card exit code: $output"
assert_eq "$moves" "$(cat "$HOME/commands")" "the edit-key commands"
assert_eq "passphrase:$passphrase pin:$admin_pin pin:$admin_pin passphrase:$passphrase pin:$admin_pin pin:$admin_pin passphrase:$passphrase pin:$admin_pin pin:$admin_pin" \
  "$(paste -sd' ' "$HOME/hidden")" "the secret answers"
assert_file_exists "$HOME/device/saved" "to_card does not save"
[[ "$output" == *"ssb>"* ]] || fail "to_card does not show the moved keys: $output"
[[ "$output" == *"sca security_key openpgp_key touch all on"* ]] || fail "to_card does not point to openpgp_key touch: $output"
grep -q -- "--pinentry-mode loopback --edit-key $master" "$HOME/calls" || fail "to_card does not use loopback mode: $(cat "$HOME/calls")"
grep -q -- "--passphrase" "$HOME/calls" && fail "to_card passes --passphrase to gpg"
grep -q "ykman --device 12345678 info" "$HOME/calls" || fail "to_card does not check the firmware"
[ ! -e "$config_file" ] || fail "to_card creates a sca config"
grep -q "answering with the admin PIN (not logged)" "$HOME/.sca/log" || fail "to_card -d logs no dialogue"
assert_no_secrets "to_card"

# --- the card already knows the PIN, and the attributes match: no second ask
reset_state
echo 1 > "$HOME/device/pin_asks"
sed -i 's/^keyattr:1:.*/keyattr:1:22:ed25519:/; s/^keyattr:2:.*/keyattr:2:18:cv25519:/; s/^keyattr:3:.*/keyattr:3:22:ed25519:/' "$HOME/device/card_status"
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)"
assert_eq 0 "$?" "to_card with matching attributes: $output"
assert_eq 3 "$(grep -c '^pin:' "$HOME/hidden")" "PIN answers with matching attributes"

# --- a second admin PIN prompt the card can't need is not answered
reset_state
echo 2 > "$HOME/device/pin_asks"
sed -i 's/^keyattr:1:.*/keyattr:1:22:ed25519:/' "$HOME/device/card_status"
output="$(sca -d security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 after a second PIN prompt"
assert_eq "passphrase:$passphrase pin:$admin_pin pin:"$'\x04' "$(paste -sd' ' "$HOME/hidden")" "answers to a second PIN prompt"
[ ! -e "$HOME/device/saved" ] || fail "to_card saves after a second PIN prompt"
grep -qx quit "$HOME/commands" || fail "to_card does not quit after a second PIN prompt"
[[ "$output" == *"probably wrong"*"not saved"* ]] || fail "second PIN prompt message: $output"
assert_no_secrets "second PIN prompt"

# --- a wrong admin PIN is sent once, and nothing is saved
reset_state
echo 99999999 > "$HOME/device/admin_pin"
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 with a wrong PIN"
assert_eq 1 "$(grep -c '^pin:' "$HOME/hidden")" "PIN answers with a wrong PIN"
[ ! -e "$HOME/device/saved" ] || fail "to_card saves after a wrong PIN"
[[ "$output" == *"refused the admin PIN"* ]] || fail "wrong PIN message: $output"

# --- a wrong passphrase: the PIN is never sent
reset_state
echo nope > "$HOME/device/passphrase"
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 with a wrong passphrase"
assert_eq 0 "$(grep -c '^pin:' "$HOME/hidden")" "PIN answers with a wrong passphrase"
[ ! -e "$HOME/device/saved" ] || fail "to_card saves after a wrong passphrase"

# --- a failure in a later slot names the slots already written
reset_state
touch "$HOME/device/filled_3"
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 when gpg finds slot 3 filled"
grep -qx "replace n" "$HOME/commands" || fail "to_card replaces a key without --force"
grep -qx "save.okay n" "$HOME/commands" || fail "to_card does not refuse to save on quit"
[ ! -e "$HOME/device/saved" ] || fail "to_card saves after a failed slot"
[[ "$output" == *"already written: signature key encryption key."* ]] || fail "failed slot message: $output"

# --- no secret files: pinentry asks, so no loopback and no secret answers
reset_state
output="$(sca security_key openpgp_key to_card 2>&1)"
assert_eq 0 "$?" "to_card without secret files: $output"
[ ! -e "$HOME/hidden" ] || fail "to_card without secret files answers a secret prompt"
grep -q -- "--pinentry-mode" "$HOME/calls" && fail "to_card without secret files uses loopback mode"
grep -q "gpg-connect-agent" "$HOME/calls" && fail "to_card without secret files asks gpg-agent"
assert_file_exists "$HOME/device/saved" "to_card without secret files does not save"

# --- a protected key and only an admin PIN file
reset_state
output="$(sca security_key openpgp_key to_card --admin-pin-file "$HOME/secrets/admin-pin" 2>&1)" \
  && fail "to_card exits 0 with a PIN file and no passphrase file"
[[ "$output" == *"--passphrase-file"* ]] || fail "missing passphrase file message: $output"
grep -q -- "--edit-key" "$HOME/calls" && fail "to_card starts with no passphrase file"
# and a passphrase file alone, since loopback mode has no pinentry for the PIN
output="$(sca security_key openpgp_key to_card --passphrase-file "$HOME/secrets/passphrase" 2>&1)" \
  && fail "to_card exits 0 with a passphrase file and no PIN file"
[[ "$output" == *"needs --admin-pin-file too"* ]] || fail "missing PIN file message: $output"
grep -q -- "--edit-key" "$HOME/calls" && fail "to_card starts with no PIN file"
# an unprotected key needs no passphrase file
reset_state
touch "$HOME/device/unprotected"
output="$(sca security_key openpgp_key to_card --admin-pin-file "$HOME/secrets/admin-pin" 2>&1)"
assert_eq 0 "$?" "to_card, unprotected key: $output"
grep -q '^passphrase:' "$HOME/hidden" && fail "to_card sends a passphrase for an unprotected key"
assert_eq 6 "$(grep -c "^pin:$admin_pin$" "$HOME/hidden")" "PIN answers for an unprotected key"

# --- filled slots are refused without --force, replaced with it
reset_state
sed -i "s/^fpr:.*/fpr:$other::$other:/" "$HOME/device/card_status"
touch "$HOME/device/filled_1" "$HOME/device/filled_3"
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 with filled slots"
[[ "$output" == *"Signature key: $other"*"Authentication key: $other"*"--force"* ]] || fail "filled slots message: $output"
grep -q -- "--edit-key" "$HOME/calls" && fail "to_card edits with filled slots"
output="$(sca security_key openpgp_key to_card --force "${secret_opts[@]}" 2>&1)"
assert_eq 0 "$?" "to_card --force: $output"
assert_eq 2 "$(grep -cx "replace y" "$HOME/commands")" "replace answers with --force"
assert_file_exists "$HOME/device/saved" "to_card --force does not save"

# --- the backup check
reset_state
rm "$HOME/.sca/keys/openpgp/$master/master-and-subkeys.asc"
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 without a backup"
[[ "$output" == *"no backup"*"--no-backup-check"* ]] || fail "missing backup message: $output"
grep -q -- "--edit-key" "$HOME/calls" && fail "to_card edits without a backup"
sca security_key openpgp_key to_card --no-backup-check "${secret_opts[@]}" >/dev/null 2>&1 || fail "to_card --no-backup-check"
reset_state
mkdir -p "$HOME/elsewhere"
echo "backup of someone else" > "$HOME/elsewhere/master-and-subkeys.asc"
output="$(sca security_key openpgp_key to_card --backup-dir "$HOME/elsewhere" "${secret_opts[@]}" 2>&1)" \
  && fail "to_card exits 0 with another key's backup"
[[ "$output" == *"is not a backup of the key $master"* ]] || fail "wrong backup message: $output"
echo "backup of $master" > "$HOME/elsewhere/master-and-subkeys.asc"
rm "$HOME/.sca/keys/openpgp/$master/master-and-subkeys.asc"
sca security_key openpgp_key to_card --backup-dir "$HOME/elsewhere" "${secret_opts[@]}" >/dev/null 2>&1 \
  || fail "to_card --backup-dir"

# --- after a rotate: the newest master-and-subkeys-<time>.asc must hold the
# key and the subkeys being moved
reset_state
keys_dir="$HOME/.sca/keys/openpgp/$master"
echo "backup of $master" > "$keys_dir/master-and-subkeys-20260101T000000Z.asc"
echo "backup of $master without subkeys" > "$keys_dir/master-and-subkeys-20261201T000000Z.asc"
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 when the newest backup lacks the subkeys"
[[ "$output" == *"master-and-subkeys-20261201T000000Z.asc' does not hold the subkeys $sig $enc $aut"*"--no-backup-check"* ]] \
  || fail "backup without the subkeys message: $output"
grep -q -- "--edit-key" "$HOME/calls" && fail "to_card edits when the newest backup lacks the subkeys"
sca security_key openpgp_key to_card --no-backup-check "${secret_opts[@]}" >/dev/null 2>&1 \
  || fail "to_card --no-backup-check, backup without the subkeys"
reset_state
echo "backup of $master without subkeys" > "$keys_dir/master-and-subkeys.asc"
echo "backup of $master" > "$keys_dir/master-and-subkeys-20261201T000000Z.asc"
: > "$keys_dir/master-and-subkeys-20270101T000000Z.asc"
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)"
assert_eq 0 "$?" "to_card with the subkeys in master-and-subkeys-<time>.asc: $output"
grep -q -- "--show-keys --with-colons $keys_dir/master-and-subkeys-20261201T000000Z.asc" "$HOME/calls" \
  || fail "to_card does not check the newest non-empty master-and-subkeys-<time>.asc: $(grep -- --show-keys "$HOME/calls")"
# a backup of the master key alone, as before a rotate, is refused too
reset_state
echo "backup of $master without subkeys" > "$keys_dir/master-and-subkeys.asc"
assert_fails sca security_key openpgp_key to_card "${secret_opts[@]}"

# --- the card: another serial, more than one key, no ykman, no card
reset_state
output="$(sca security_key openpgp_key to_card --device 87654321 "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 for another card"
[[ "$output" == *"serial '12345678', not 87654321"* ]] || fail "serial mismatch message: $output"
grep -q -- "--edit-key" "$HOME/calls" && fail "to_card edits another card"
printf '%s\n' 12345678 87654321 > "$HOME/device/serials"
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 with two keys"
[[ "$output" == *"12345678"*"87654321"*"--device"* ]] || fail "two keys message: $output"
grep -q -- "--edit-key" "$HOME/calls" && fail "to_card edits with two keys"
sca security_key openpgp_key to_card --device 12345678 "${secret_opts[@]}" >/dev/null 2>&1 \
  || fail "to_card --device with two keys"
reset_state
export -n -f ykman
nopath="$HOME/bin-noykman"
mkdir -p "$nopath"
for tool in bash cat dirname getopt grep mkdir mktemp mv rm sed awk tail chmod paste env touch; do
  ln -sf "$(command -v "$tool")" "$nopath/$tool"
done
output="$(PATH="$nopath" sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 without ykman"
[[ "$output" == *"ykman not found"*"--device"* ]] || fail "no ykman message: $output"
output="$(PATH="$nopath" sca security_key openpgp_key to_card --device 12345678 "${secret_opts[@]}" 2>&1)"
assert_eq 0 "$?" "to_card --device without ykman: $output"
[[ "$output" == *"warning: ykman not found, so the firmware is not checked"* ]] || fail "no firmware warning: $output"
export -f ykman
reset_state
rm "$HOME/device/card_status"
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 with no card"
[[ "$output" == *"no OpenPGP card found"*"sca install --openpgp"* ]] || fail "no card message: $output"

# --- ed25519 on firmware before 5.2.3
reset_state
echo 5.1.2 > "$HOME/device/firmware"
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 on firmware 5.1.2"
[[ "$output" == *"firmware 5.1.2"*"--algo rsa4096"* ]] || fail "old firmware message: $output"
grep -q -- "--edit-key" "$HOME/calls" && fail "to_card edits on old firmware"
# rsa4096 is fine there
sed -i '/^ssb/{s/:255:22:/:4096:1:/; s/:255:18:/:4096:1:/; s/:ed25519:/::/; s/:cv25519:/::/}' "$HOME/device/listing"
sca security_key openpgp_key to_card "${secret_opts[@]}" >/dev/null 2>&1 || fail "to_card rsa4096 on firmware 5.1.2"

# --- which key: two candidates, --fingerprint, a key that doesn't fit
# another key, with two [S] subkeys
write_other_key() {
  cat > "$HOME/device/other_key" <<EOF
sec:u:255:22:BBBBBBBBBBBBBBBB:1700000000:::u:::cSEA:::+::ed25519:::0:
fpr:::::::::$other:
grp:::::::::B0B0B0B0B0B0B0B0B0B0B0B0B0B0B0B0B0B0B0B0:
ssb:u:255:22:4444444444444444:1700000000:1800000000:::::s:::+::ed25519::
fpr:::::::::4444444444444444444444444444444444444444:
grp:::::::::B1B1B1B1B1B1B1B1B1B1B1B1B1B1B1B1B1B1B1B1:
ssb:u:255:22:5555555555555555:1700000000:1800000000:::::s:::+::ed25519::
fpr:::::::::5555555555555555555555555555555555555555:
grp:::::::::B2B2B2B2B2B2B2B2B2B2B2B2B2B2B2B2B2B2B2B2:
ssb:u:255:18:6666666666666666:1700000000:1800000000:::::e:::+::cv25519::
fpr:::::::::6666666666666666666666666666666666666666:
grp:::::::::B3B3B3B3B3B3B3B3B3B3B3B3B3B3B3B3B3B3B3B3:
ssb:u:255:22:7777777777777777:1700000000:1800000000:::::a:::+::ed25519::
fpr:::::::::7777777777777777777777777777777777777777:
grp:::::::::B4B4B4B4B4B4B4B4B4B4B4B4B4B4B4B4B4B4B4B4:
EOF
}
reset_state
write_other_key
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)"
assert_eq 0 "$?" "to_card with one fitting key: $output"
grep -q -- "--edit-key $master" "$HOME/calls" || fail "to_card does not pick the fitting key"
output="$(sca security_key openpgp_key to_card --fingerprint "$other" "${secret_opts[@]}" 2>&1)" \
  && fail "to_card exits 0 for a key with two [S] subkeys"
[[ "$output" == *"the key $other needs exactly one subkey"*"2 sign"*"by hand"* ]] || fail "two [S] subkeys message: $output"
# an expired [S] subkey doesn't count, so the other key fits too
reset_state
write_other_key
sed -i 's/^ssb:u:255:22:5555/ssb:e:255:22:5555/' "$HOME/device/other_key"
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 with two fitting keys"
[[ "$output" == *"more than one key"*"--fingerprint"* ]] || fail "two keys message: $output"
[[ "$output" == *"$master"* && "$output" == *"$other"* ]] || fail "two keys are not listed: $output"
grep -q -- "--edit-key" "$HOME/calls" && fail "to_card edits with two fitting keys"
reset_state
sed -i '0,/:a:::+:/s//:a:::#:/' "$HOME/device/listing"
output="$(sca security_key openpgp_key to_card --fingerprint "$master" "${secret_opts[@]}" 2>&1)" \
  && fail "to_card exits 0 for a key whose [A] subkey is a stub"
[[ "$output" == *"0 authenticate"*"by hand"* ]] || fail "stub subkey message: $output"
grep -q -- "--edit-key" "$HOME/calls" && fail "to_card edits a key with a stub subkey"
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 with no fitting key"
[[ "$output" == *"no key in this keyring"* ]] || fail "no fitting key message: $output"

# --- gpg failing before it asks for the slot (no card daemon) quits unsaved
reset_state
touch "$HOME/device/no_card"
output="$(sca security_key openpgp_key to_card "${secret_opts[@]}" 2>&1)" && fail "to_card exits 0 when keytocard fails"
[[ "$output" == *"signature key slot failed"*"already written: none"* ]] || fail "keytocard failure message: $output"
[ ! -e "$HOME/device/saved" ] || fail "to_card saves after keytocard failed"

# --- bad secret files are refused before gpg runs
reset_state
for file in "$HOME/secrets/empty" "$HOME/secrets/two-lines" "$HOME/secrets/missing"; do
  [ -e "$HOME/secrets/empty" ] || : > "$HOME/secrets/empty"
  [ -e "$HOME/secrets/two-lines" ] || printf 'one\ntwo\n' > "$HOME/secrets/two-lines"
  assert_fails sca security_key openpgp_key to_card --admin-pin-file "$file" --passphrase-file "$HOME/secrets/passphrase"
done
assert_eq "" "$(cat "$HOME/calls")" "gpg calls with bad secret files"

################################################################################
# to_card --from-backup: the backup goes into a temporary GNUPGHOME, which is
# gone afterwards; the user's keyring and the backup are never written
user_home="$HOME/user-gnupg"
# reset_backup_state - the user's keyring holds only stubs for another card,
# so a to_card run in it would find nothing to move
reset_backup_state() {
  reset_state
  rm -rf "$user_home" "$HOME/tmp"
  mkdir -p "$user_home/private-keys-v1.d" "$HOME/tmp"
  chmod 700 "$user_home"
  sed '/^ssb/s/:+:/:D2760001240103040006876543210000:/' "$HOME/device/listing" > "$user_home/listing"
  echo "pubring" > "$user_home/pubring.kbx"
  echo "stub" > "$user_home/private-keys-v1.d/A1A1A1A1A1A1A1A1A1A1A1A1A1A1A1A1A1A1A1A1.key"
  printf '%s\n' disable-ccid pcsc-shared > "$user_home/scdaemon.conf"
  echo "backup of $master" > "$HOME/.sca/keys/openpgp/$master/subkeys.asc"
}
# snapshot - every file of the user's GNUPGHOME and the backup, with its hash
snapshot() {
  (cd "$HOME" && find user-gnupg .sca/keys -type f -exec md5sum {} + | sort)
}
# from_backup ARGS... - to_card --from-backup with the user's GNUPGHOME and a
# TMPDIR to look into afterwards
from_backup() {
  GNUPGHOME="$user_home" TMPDIR="$HOME/tmp" sca security_key openpgp_key to_card --from-backup "$@"
}
# assert_tmp_gone NAME - the temporary GNUPGHOME is deleted, its daemons stopped
assert_tmp_gone() {
  [ -z "$(ls -A "$HOME/tmp")" ] || fail "$1: the temporary GNUPGHOME is left: $(ls -A "$HOME/tmp")"
  grep -q "^$HOME/tmp/[^ ]* gpgconf --kill all$" "$HOME/homes" || fail "$1: the temporary gpg-agent is not stopped"
}

# --- the happy path, unattended
reset_backup_state
before="$(snapshot)"
output="$(GNUPGHOME="$user_home" TMPDIR="$HOME/tmp" sca -d security_key openpgp_key to_card \
  --from-backup --device 12345678 "${secret_opts[@]}" 2>&1)"
assert_eq 0 "$?" "to_card --from-backup exit code: $output"
assert_eq "$moves" "$(cat "$HOME/commands")" "the edit-key commands, --from-backup"
assert_file_exists "$HOME/device/saved" "to_card --from-backup does not save"
assert_eq "$before" "$(snapshot)" "the user's GNUPGHOME and the backup after --from-backup"
assert_tmp_gone "--from-backup"
assert_eq 700 "$(cat "$HOME/device/import_home_mode" 2>/dev/null)" "mode of the temporary GNUPGHOME"
assert_eq "$(cat "$user_home/scdaemon.conf")" "$(cat "$HOME/device/import_scdaemon_conf" 2>/dev/null)" "scdaemon.conf in the temporary GNUPGHOME"
grep -q -- "--pinentry-mode loopback --passphrase-file $HOME/secrets/passphrase --import $HOME/.sca/keys/openpgp/$master/subkeys.asc" "$HOME/calls" \
  || fail "--from-backup does not import subkeys.asc with the passphrase file: $(grep -- --import "$HOME/calls")"
# with the user's GNUPGHOME: only reads, and stopping its scdaemon
user_calls="$(awk -v home="$user_home" '$1 == home { $1 = ""; sub(/^ /, ""); print }' "$HOME/homes")"
assert_eq "gpg --batch --show-keys --with-colons $HOME/.sca/keys/openpgp/$master/subkeys.asc
gpgconf --list-dirs homedir
gpgconf --kill scdaemon" "$user_calls" "the calls with the user's GNUPGHOME"
awk '{ print $1 }' "$HOME/homes" | grep -qx 'gpg\|gpgconf\|gpg-connect-agent' && fail "--from-backup runs something without GNUPGHOME"
[[ "$output" == *"on the card 12345678"*"were not changed"*"use_card --device 12345678"* ]] || fail "--from-backup closing message: $output"
assert_no_secrets "to_card --from-backup"

# --- master-and-subkeys.asc when there is no subkeys.asc; --backup-dir
reset_backup_state
rm "$HOME/.sca/keys/openpgp/$master/subkeys.asc"
output="$(from_backup --device 12345678 "${secret_opts[@]}" 2>&1)"
assert_eq 0 "$?" "--from-backup with master-and-subkeys.asc: $output"
grep -q -- "--import $HOME/.sca/keys/openpgp/$master/master-and-subkeys.asc" "$HOME/calls" || fail "--from-backup does not fall back to master-and-subkeys.asc"
reset_backup_state
mkdir -p "$HOME/elsewhere2"
mv "$HOME/.sca/keys/openpgp/$master/subkeys.asc" "$HOME/elsewhere2/"
rm -r "$HOME/.sca/keys/openpgp/$master"
output="$(from_backup --backup-dir "$HOME/elsewhere2" --fingerprint "${master,,}" "${secret_opts[@]}" 2>&1)"
assert_eq 0 "$?" "--from-backup --backup-dir: $output"
grep -q -- "--import $HOME/elsewhere2/subkeys.asc" "$HOME/calls" || fail "--from-backup ignores --backup-dir"
# no secret files: no loopback, pinentry asks
reset_backup_state
output="$(from_backup 2>&1)"
assert_eq 0 "$?" "--from-backup without secret files: $output"
grep -q -- "--pinentry-mode" "$HOME/calls" && fail "--from-backup without secret files uses loopback mode"
assert_tmp_gone "--from-backup without secret files"

# --- after a rotate: the newest subkeys-<time>.asc, before subkeys.asc and
# the master-and-subkeys files; empty files are skipped
reset_backup_state
keys_dir="$HOME/.sca/keys/openpgp/$master"
for file in subkeys-20260101T000000Z.asc subkeys-20261201T000000Z.asc master-and-subkeys-20270101T000000Z.asc; do
  echo "backup of $master" > "$keys_dir/$file"
done
: > "$keys_dir/subkeys-20261202T000000Z.asc"
before="$(snapshot)"
output="$(from_backup --device 12345678 "${secret_opts[@]}" 2>&1)"
assert_eq 0 "$?" "--from-backup after a rotate: $output"
assert_eq "gpg --batch --pinentry-mode loopback --passphrase-file $HOME/secrets/passphrase --import $keys_dir/subkeys-20261201T000000Z.asc" \
  "$(grep -- --import "$HOME/calls")" "--from-backup imports the newest subkeys-<time>.asc"
assert_eq "$before" "$(snapshot)" "the user's GNUPGHOME and the backup after --from-backup, rotated"
assert_tmp_gone "--from-backup, rotated"
# master-and-subkeys-<time>.asc before master-and-subkeys.asc
reset_backup_state
rm "$keys_dir/subkeys.asc"
echo "backup of $master" > "$keys_dir/master-and-subkeys-20261201T000000Z.asc"
output="$(from_backup --device 12345678 "${secret_opts[@]}" 2>&1)"
assert_eq 0 "$?" "--from-backup with master-and-subkeys-<time>.asc: $output"
grep -q -- "--import $keys_dir/master-and-subkeys-20261201T000000Z.asc" "$HOME/calls" \
  || fail "--from-backup does not prefer master-and-subkeys-<time>.asc: $(grep -- --import "$HOME/calls")"
# a folder with only timestamped files is found without --fingerprint
reset_backup_state
mv "$keys_dir/subkeys.asc" "$keys_dir/subkeys-20261201T000000Z.asc"
rm "$keys_dir/master-and-subkeys.asc"
output="$(from_backup --device 12345678 "${secret_opts[@]}" 2>&1)"
assert_eq 0 "$?" "--from-backup with only subkeys-<time>.asc: $output"
grep -q -- "--import $keys_dir/subkeys-20261201T000000Z.asc" "$HOME/calls" || fail "--from-backup does not find subkeys-<time>.asc"

# --- a missing or wrong backup: an error, and nothing imported or created
for case in no-folder no-files two-folders mismatch two-keys none; do
  reset_backup_state
  args=()
  case "$case" in
    no-folder ) args=(--backup-dir "$HOME/nowhere"); expected="'$HOME/nowhere' does not exist" ;;
    no-files )
      rm "$HOME/.sca/keys/openpgp/$master/"*.asc
      args=(--fingerprint "$master"); expected="neither subkeys.asc nor master-and-subkeys.asc is in '$HOME/.sca/keys/openpgp/$master'" ;;
    two-folders )
      mkdir -p "$HOME/.sca/keys/openpgp/$other"
      echo "backup of $other" > "$HOME/.sca/keys/openpgp/$other/subkeys.asc"
      expected="more than one backup*$other*--fingerprint FPR" ;;
    mismatch ) args=(--backup-dir "$HOME/.sca/keys/openpgp/$master" --fingerprint "$other"); expected="is not a backup of the key $other" ;;
    two-keys )
      echo "two keys" > "$HOME/.sca/keys/openpgp/$master/subkeys.asc"
      expected="exactly one key, but gpg finds 2" ;;
    none )
      rm -r "$HOME/.sca/keys/openpgp/$master"
      expected="no backup*--backup-dir" ;;
  esac
  before="$(snapshot)"
  output="$(from_backup "${args[@]}" "${secret_opts[@]}" 2>&1)" && fail "--from-backup exits 0: $case"
  # shellcheck disable=SC2053 # expected is a pattern on purpose
  [[ "$output" == *$expected* ]] || fail "--from-backup, $case message: $output"
  grep -q -- "--import" "$HOME/calls" && fail "--from-backup imports: $case"
  grep -q -- "--card-status" "$HOME/calls" && fail "--from-backup reads the card: $case"
  [ -z "$(ls -A "$HOME/tmp")" ] || fail "--from-backup creates a temporary GNUPGHOME: $case"
  assert_eq "$before" "$(snapshot)" "the user's GNUPGHOME and the backup: $case"
done

# --- failures after the temporary GNUPGHOME exists still delete it
for case in import edit-key filled term; do
  reset_backup_state
  case "$case" in
    import ) touch "$HOME/device/import_fails"; expected="could not import*nothing was moved" ;;
    edit-key ) echo 99999999 > "$HOME/device/admin_pin"; expected="refused the admin PIN" ;;
    filled )
      sed -i "s/^fpr:.*/fpr:$other:::/" "$HOME/device/card_status"
      expected="already hold a key*--force" ;;
    term ) touch "$HOME/device/term_on_import"; expected='' ;;
  esac
  before="$(snapshot)"
  output="$(from_backup --device 12345678 "${secret_opts[@]}" 2>&1)" && fail "--from-backup exits 0: $case"
  # shellcheck disable=SC2053
  [[ "$output" == *$expected* ]] || fail "--from-backup, $case message: $output"
  [ ! -e "$HOME/device/saved" ] || fail "--from-backup saves: $case"
  assert_tmp_gone "--from-backup, $case"
  assert_eq "$before" "$(snapshot)" "the user's GNUPGHOME and the backup: $case"
  assert_no_secrets "--from-backup, $case"
done

# --- the to_card guards apply to --from-backup too
reset_backup_state
output="$(from_backup --device 87654321 "${secret_opts[@]}" 2>&1)" && fail "--from-backup exits 0 for another card"
[[ "$output" == *"serial '12345678', not 87654321"* ]] || fail "--from-backup serial mismatch message: $output"
assert_tmp_gone "--from-backup, another card"
reset_backup_state
printf '%s\n' 12345678 87654321 > "$HOME/device/serials"
output="$(from_backup "${secret_opts[@]}" 2>&1)" && fail "--from-backup exits 0 with two keys"
[[ "$output" == *"more than one YubiKey"*"--device"* ]] || fail "--from-backup two keys message: $output"
grep -q -- "--edit-key" "$HOME/calls" && fail "--from-backup edits with two keys"
reset_backup_state
echo 5.1.2 > "$HOME/device/firmware"
output="$(from_backup "${secret_opts[@]}" 2>&1)" && fail "--from-backup exits 0 on firmware 5.1.2"
[[ "$output" == *"firmware 5.1.2"* ]] || fail "--from-backup old firmware message: $output"
assert_tmp_gone "--from-backup, old firmware"

################################################################################
# use_card: learn the card plugged in now, and say which one it is
reset_use_card() {
  reset_state
  sed -i "s/^fpr:.*/fpr:$sig:$enc:$aut:/" "$HOME/device/card_status"
  cat > "$HOME/device/public" <<PUBLIC
pub:u:255:22:AAAAAAAAAAAAAAAA:1700000000:::u:::cSEA::::::23::0:
fpr:::::::::$master:
uid:u::::1700000000::HASH::Test User <test@example.org>::::::::::0:
sub:u:255:22:1111111111111111:1700000000:1800000000:::::s::::::23:
fpr:::::::::$sig:
sub:u:255:18:2222222222222222:1700000000:1800000000:::::e::::::23:
fpr:::::::::$enc:
sub:u:255:22:3333333333333333:1700000000:1800000000:::::a::::::23:
fpr:::::::::$aut:
PUBLIC
}
reset_use_card
output="$(sca -d security_key openpgp_key use_card --device 012345678 2>&1)"
assert_eq 0 "$?" "use_card exit code: $output"
assert_file_exists "$HOME/device/learned" "use_card does not send learn --force"
[[ "$output" == *"card 12345678 for the key $master"*"[S] $sig"*"[E] $enc"*"[A] $aut"* ]] || fail "use_card output: $output"
assert_eq "gpg-connect-agent scd serialno /bye" "$(grep -m1 gpg-connect-agent "$HOME/calls")" "use_card switches scdaemon first"
grep -q -- "--edit-key\|--import\|set-touch\|--pinentry" "$HOME/calls" && fail "use_card changes something: $(cat "$HOME/calls")"
[ ! -e "$config_file" ] || fail "use_card creates a sca config"
# without --device and one key attached: ykman asks before scdaemon does, as
# with pcsc-shared the first scdaemon command after ykman fails
reset_use_card
sca security_key openpgp_key use_card >/dev/null 2>&1 || fail "use_card without --device"
grep -q "^ykman list --serials" "$HOME/calls" || fail "use_card without --device does not list the keys"
awk '/^gpg-connect-agent/ { agent = 1 } /^ykman/ && agent { exit 1 }' "$HOME/calls" \
  || fail "use_card calls ykman after scdaemon: $(cat "$HOME/calls")"
assert_eq 1 "$(grep -c "learn --force" "$HOME/calls")" "use_card learns once when it works"
# learn --force fails once: one retry, after a fresh scd serialno
reset_use_card
touch "$HOME/device/learn_fails_once"
output="$(sca security_key openpgp_key use_card 2>&1)"
assert_eq 0 "$?" "use_card, learn fails once, exit code: $output"
assert_file_exists "$HOME/device/learned" "use_card does not retry learn --force"
assert_eq "scd serialno /bye
learn --force /bye
scd serialno /bye
learn --force /bye" "$(grep "^gpg-connect-agent \(scd\|learn\)" "$HOME/calls" | sed 's/^gpg-connect-agent //' | tail -n 4)" \
  "use_card retry order"
# --device mismatch, two keys, an empty card, keys not in the keyring, learn fails
for case in mismatch two-keys empty no-public learn; do
  reset_use_card
  args=()
  case "$case" in
    mismatch ) args=(--device 87654321); expected="serial '12345678', not 87654321" ;;
    two-keys ) printf '%s\n' 12345678 87654321 > "$HOME/device/serials"; expected="more than one YubiKey*--device" ;;
    empty ) sed -i 's/^fpr:.*/fpr::::/' "$HOME/device/card_status"; expected="holds no OpenPGP keys*--from-backup" ;;
    no-public ) rm "$HOME/device/public"; expected="import the public key*public.asc" ;;
    learn ) touch "$HOME/device/learn_fails"; expected="could not learn the card 12345678: ERR" ;;
  esac
  output="$(sca security_key openpgp_key use_card "${args[@]}" 2>&1)" && fail "use_card exits 0: $case"
  # shellcheck disable=SC2053
  [[ "$output" == *$expected* ]] || fail "use_card, $case message: $output"
  [ "$case" = learn ] || ! grep -q "learn --force" "$HOME/calls" || fail "use_card learns: $case"
  [ "$case" = learn ] && assert_eq 2 "$(grep -c "learn --force" "$HOME/calls")" "use_card tries learn --force twice"
  [ "$case" = learn ] && [[ "$output" == *"already imported"* ]] && fail "use_card without --import says it imported: $output"
  [ "$case" = two-keys ] && grep -q "^gpg-connect-agent" "$HOME/calls" && fail "use_card asks scdaemon with two keys attached"
done
assert_fails sca security_key openpgp_key use_card extra
sca security_key openpgp_key use_card -h >/dev/null 2>&1 || fail "use_card -h fails"

# --- missing gpg names sca install --openpgp
reset_state
export -n -f gpg
output="$(PATH="$nopath" sca security_key openpgp_key to_card 2>&1)" && fail "to_card exits 0 without gpg"
[[ "$output" == *"gpg not found"*"sca install --openpgp"* ]] || fail "to_card, missing gpg message: $output"
output="$(PATH="$nopath" sca security_key openpgp_key create --name A --email a@example.org 2>&1)" && fail "create exits 0 without gpg"
[[ "$output" == *"gpg not found"*"sca install --openpgp"* ]] || fail "create, missing gpg message: $output"
export -f gpg

################################################################################
# use_card --import and --fetch, with the real gpg in a throwaway GNUPGHOME.
# only --card-status and --fetch-keys are stubbed: the card from
# $HOME/device/card_status, the download from $HOME/device/fetched.asc
assert_fails sca security_key openpgp_key use_card --import "$HOME/x" --fetch
output="$(sca security_key openpgp_key use_card --import "$HOME/x" --fetch 2>&1)"
[[ "$output" == *"either --import FILE or --fetch"* ]] || fail "use_card --import --fetch message: $output"
output="$(sca security_key openpgp_key use_card --import "$HOME/no-such.asc" 2>&1)" && fail "use_card --import a missing file exits 0"
[[ "$output" == *"'$HOME/no-such.asc' is not a readable file"* ]] || fail "use_card --import a missing file: $output"
: > "$HOME/empty.asc"
output="$(sca security_key openpgp_key use_card --import "$HOME/empty.asc" 2>&1)" && fail "use_card --import an empty file exits 0"
[[ "$output" == *"'$HOME/empty.asc' is empty"* ]] || fail "use_card --import an empty file: $output"
assert_fails sca security_key openpgp_key use_card --import

if ! real_gpg="$(type -P gpg)" || ! type -P gpgconf >/dev/null; then
  echo "  skip: gpg is not installed, so use_card --import and --fetch are not tested"
else
  keys_home="$(mktemp -d "${TMPDIR:-/tmp}/sca-gnupg.XXXXXX")" || exit 2
  user_home="$(mktemp -d "${TMPDIR:-/tmp}/sca-gnupg.XXXXXX")" || exit 2
  test_cleanup+=("$keys_home" "$user_home")
  # make_key UID - a key without passphrase, with [S], [E] and [A] subkeys, in
  # keys_home; prints its fingerprint
  make_key() {
    local fpr usage
    GNUPGHOME="$keys_home" "$real_gpg" --batch --pinentry-mode loopback --passphrase '' \
      --quick-generate-key "$1" ed25519 cert never 2>/dev/null || return 1
    fpr="$(GNUPGHOME="$keys_home" "$real_gpg" --batch --with-colons -k "$1" | awk -F: '$1 == "fpr" { print $10; exit }')"
    for usage in sign auth; do
      GNUPGHOME="$keys_home" "$real_gpg" --batch --pinentry-mode loopback --passphrase '' \
        --quick-add-key "$fpr" ed25519 "$usage" 1y 2>/dev/null || return 1
    done
    GNUPGHOME="$keys_home" "$real_gpg" --batch --pinentry-mode loopback --passphrase '' \
      --quick-add-key "$fpr" cv25519 encr 1y 2>/dev/null || return 1
    printf '%s\n' "$fpr"
  }
  # card_subkey FPR CAP - the fingerprint of the key's subkey with CAP (s, e, a)
  card_subkey() {
    GNUPGHOME="$keys_home" "$real_gpg" --batch --with-colons -k "$1" | awk -F: -v cap="$2" '
      $1 == "sub" { want = ($12 == cap); next }
      $1 == "fpr" && want { print $10; exit }'
  }
  mine="$(make_key "Card Owner <owner@example.org>")" || fail "use_card --import: making the test key"
  theirs="$(make_key "Someone Else <else@example.org>")" || fail "use_card --import: making the other key"
  export_key() {
    GNUPGHOME="$keys_home" "$real_gpg" --batch --armor --pinentry-mode loopback --passphrase '' "$@" 2>/dev/null
  }
  export_key --export "$mine" > "$HOME/public.asc"
  export_key --export "$theirs" > "$HOME/theirs.asc"
  export_key --export "$mine" "$theirs" > "$HOME/both.asc"
  export_key --export-secret-keys "$mine" > "$HOME/secret.asc"
  export_key --export-secret-subkeys "$mine" > "$HOME/subkeys.asc"
  card_s="$(card_subkey "$mine" s)"
  card_e="$(card_subkey "$mine" e)"
  card_a="$(card_subkey "$mine" a)"
  export real_gpg

  # shellcheck disable=SC2317
  gpg() {
    echo "${GNUPGHOME:-} gpg $*" >> "$HOME/calls"
    case "$*" in
      *--card-status* ) cat "$HOME/device/card_status" ;;
      *--fetch-keys* )
        [ -f "$HOME/device/fetched.asc" ] || { echo "gpg: error retrieving '${*: -1}': No data" >&2; return 2; }
        "$real_gpg" --batch --import "$HOME/device/fetched.asc"
        ;;
      * ) "$real_gpg" "$@" ;;
    esac
  }
  # shellcheck disable=SC2317
  gpgconf() {
    echo "${GNUPGHOME:-} gpgconf $*" >> "$HOME/calls"
    command gpgconf "$@"
  }
  export -f gpg gpgconf
  export GNUPGHOME="$user_home"

  # reset_import [URL] - an empty keyring, the card with the subkeys of
  # $mine, and the URL on the card (as gpg escapes it)
  reset_import() {
    reset_state
    gpgconf --kill all >/dev/null 2>&1
    rm -rf "${user_home:?}"/*
    sed -i "s/^fpr:.*/fpr:$card_s:$card_e:$card_a:/" "$HOME/device/card_status"
    echo "url:${1:-}:" >> "$HOME/device/card_status"
  }
  # the keyring and the trust, to compare before and after a refusal
  keyring() {
    "$real_gpg" --batch --with-colons -k 2>/dev/null | grep -v '^tru:'
    "$real_gpg" --batch --export-ownertrust 2>/dev/null | grep -v '^#'
  }
  # temp_homes - the temporary GNUPGHOMEs a --fetch used, if they still exist
  temp_homes() {
    awk '/ gpg .*--fetch-keys/ { print $1 }' "$HOME/calls" | while read -r dir; do
      [ -n "$dir" ] && [ -e "$dir" ] && echo "$dir"
    done
  }

  # --- --import with the matching key: imported, ultimate trust, learned
  reset_import
  output="$(sca -d security_key openpgp_key use_card --device 12345678 --import "$HOME/public.asc" 2>&1)"
  assert_eq 0 "$?" "use_card --import exit code: $output"
  "$real_gpg" --batch --export-ownertrust 2>/dev/null | grep -qx "$mine:6:" \
    || fail "use_card --import does not set ultimate trust: $("$real_gpg" --batch --export-ownertrust 2>&1)"
  assert_eq 1 "$("$real_gpg" --batch --export-ownertrust 2>/dev/null | grep -vc '^#')" "use_card --import trusts one key only"
  assert_file_exists "$HOME/device/learned" "use_card --import does not learn the card"
  [[ "$output" == *"imported the public key $mine from '$HOME/public.asc'"*"ultimate"*"card 12345678 for the key $mine"*"[S] $card_s"* ]] \
    || fail "use_card --import output: $output"
  grep -q -- "--edit-key\|--card-edit\|set-touch\|--pinentry" "$HOME/calls" && fail "use_card --import changes the card or asks a secret: $(cat "$HOME/calls")"
  "$real_gpg" --batch -K 2>/dev/null | grep -q . && fail "use_card --import imports a secret key"
  grep -q "BEGIN PGP" "$HOME/.sca/log" && fail "use_card --import logs the key"
  # again: nothing changes, and the trust stays
  sca security_key openpgp_key use_card --import "$HOME/public.asc" >/dev/null 2>&1 || fail "use_card --import a second time"
  assert_eq "$mine:6:" "$("$real_gpg" --batch --export-ownertrust 2>/dev/null | grep -v '^#')" "trust after a second --import"
  # learn fails twice after --import: say the import is done, and a re-run is safe
  reset_import
  touch "$HOME/device/learn_fails"
  output="$(sca security_key openpgp_key use_card --import "$HOME/public.asc" 2>&1)" && fail "use_card --import, learn fails, exits 0"
  [[ "$output" == *"could not learn the card 12345678: ERR"*"public key $mine was already imported"*"ultimate"*"again is safe"* ]] \
    || fail "use_card --import, learn fails, message: $output"
  assert_eq 2 "$(grep -c "learn --force" "$HOME/calls")" "use_card --import tries learn --force twice"
  # without --import or --fetch the trust is never set
  reset_import
  "$real_gpg" --batch --import "$HOME/public.asc" 2>/dev/null
  sca security_key openpgp_key use_card >/dev/null 2>&1 || fail "use_card with the key imported by hand"
  "$real_gpg" --batch --export-ownertrust 2>/dev/null | grep -q "$mine" && fail "use_card without --import sets the trust"

  # --- refused files: the keyring and the trust stay as they were
  for case in theirs both secret subkeys garbage partial; do
    reset_import
    "$real_gpg" --batch --import "$HOME/theirs.asc" 2>/dev/null
    file="$HOME/$case.asc"
    case "$case" in
      theirs ) expected="does not hold the card 12345678's key(s) [S] $card_s [E] $card_e [A] $card_a as subkeys" ;;
      both ) expected="holds 2 primary keys, not one" ;;
      secret|subkeys ) expected="holds a secret key" ;;
      garbage ) echo "not a key" > "$file"; expected="holds no OpenPGP key" ;;
      # the [E] slot holds a key of someone else
      partial )
        file="$HOME/public.asc"
        sed -i "s/^fpr:.*/fpr:$card_s:$(card_subkey "$theirs" e):$card_a:/" "$HOME/device/card_status"
        expected="does not hold the card 12345678's key(s) [E]"
        ;;
    esac
    before="$(keyring)"
    output="$(sca security_key openpgp_key use_card --import "$file" 2>&1)" && fail "use_card --import $case exits 0"
    # shellcheck disable=SC2053
    [[ "$output" == *"$expected"* ]] || fail "use_card --import $case message: $output"
    assert_eq "$before" "$(keyring)" "use_card --import $case changes the keyring or the trust"
    grep -q "learn --force" "$HOME/calls" && fail "use_card --import $case learns the card"
  done

  # --- --fetch: from the card's URL, through a temporary GNUPGHOME
  reset_import 'https\x3a//example.org/key.asc'
  cp "$HOME/public.asc" "$HOME/device/fetched.asc"
  output="$(sca -d security_key openpgp_key use_card --fetch 2>&1)"
  assert_eq 0 "$?" "use_card --fetch exit code: $output"
  grep -q -- "--fetch-keys https://example.org/key.asc$" "$HOME/calls" || fail "use_card --fetch URL: $(grep fetch-keys "$HOME/calls")"
  grep " gpg .*--fetch-keys" "$HOME/calls" | grep -q "^$user_home " && fail "use_card --fetch fetches into the user's keyring"
  "$real_gpg" --batch --export-ownertrust 2>/dev/null | grep -qx "$mine:6:" || fail "use_card --fetch does not set ultimate trust"
  [[ "$output" == *"from 'https://example.org/key.asc'"* ]] || fail "use_card --fetch output: $output"
  assert_eq "" "$(temp_homes)" "use_card --fetch leaves its temporary GNUPGHOME"
  # the fetched key doesn't match the card
  reset_import 'https\x3a//example.org/key.asc'
  "$real_gpg" --batch --import "$HOME/theirs.asc" 2>/dev/null
  cp "$HOME/theirs.asc" "$HOME/device/fetched.asc"
  before="$(keyring)"
  output="$(sca security_key openpgp_key use_card --fetch 2>&1)" && fail "use_card --fetch of another key exits 0"
  [[ "$output" == *"in 'https://example.org/key.asc' does not hold the card"* ]] || fail "use_card --fetch of another key: $output"
  assert_eq "$before" "$(keyring)" "use_card --fetch of another key changes the keyring or the trust"
  assert_eq "" "$(temp_homes)" "use_card --fetch of another key leaves its temporary GNUPGHOME"
  # the fetch fails
  reset_import 'https\x3a//example.org/key.asc'
  output="$(sca security_key openpgp_key use_card --fetch 2>&1)" && fail "use_card --fetch, failed download, exits 0"
  [[ "$output" == *"could not fetch the public key from 'https://example.org/key.asc'"* ]] || fail "use_card --fetch, failed download: $output"
  assert_eq "" "$(temp_homes)" "use_card --fetch, failed download, leaves its temporary GNUPGHOME"
  "$real_gpg" --batch -k 2>/dev/null | grep -q . && fail "use_card --fetch, failed download, imports something"
  # no URL on the card
  reset_import
  output="$(sca security_key openpgp_key use_card --fetch 2>&1)" && fail "use_card --fetch without a URL exits 0"
  [[ "$output" == *"the card 12345678 has no URL"*"--import public.asc"* ]] || fail "use_card --fetch without a URL: $output"
  grep -q -- "--fetch-keys" "$HOME/calls" && fail "use_card --fetch without a URL fetches"
  gpgconf --kill all >/dev/null 2>&1
fi

[ ! -e "$config_file" ] || fail "openpgp_key creates a sca config"
test_done
