#!/bin/bash
# OpenPGP on the test key, following docs/gpg-yubikey.md: set up the card
# (section 2), make a key and move its subkeys to the card with sca (3, option
# B), extend the expiry of the subkeys on the card with sca (7, "Rotate or
# extend subkeys"), set the touch policies to off (4), then sign, encrypt, sign git commits
# and tags (5.2 to 5.4) and use the [A] key for SSH through gpg-agent (5.5).
# then load a backup card from the backup files with to_card --from-backup and
# switch gpg to it with use_card (6). then, as for a lost card, replace the
# subkeys with rotate and load them onto a new card and a backup card (7,
# "Lost or stolen card"). last, set up gpg on a new machine (a fresh
# GNUPGHOME) with use_card --import, and sign with the card there (5.1).
# there is one test key, so an OpenPGP reset stands in for each other card,
# which then has the same serial.
# the scdaemon config comes from sca install's own install_scdaemon_config.
#
# only the OpenPGP applet is used: this script runs 'yk openpgp ...', gpg,
# git, ssh-* and the sca commands below, and never 'yk piv', 'yk config'
# (USB interfaces, serial visibility), fido or otp. nothing here may touch
# the key, so no touch policy but off is ever set. the OpenPGP applet is
# reset on exit, pass or fail.
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

# throwaway test secrets; never printed. the applet is reset on exit.
default_admin_pin="12345678"
user_pin="246813"
admin_pin="13572468"
passphrase="sca-hw-test-passphrase"
name="SCA Hardware Test"
email="sca-hw-test@example.com"

# /tmp is a noexec tmpfs, and make runs scripts/build-help.sh and gpg-agent
# the pinentry stub from this folder
work="$(mktemp -d /state/openpgp.XXXXXX)" || fail "setup: no folder in /state"
export HOME="${work}/home"
export GNUPGHOME="${HOME}/.gnupg"
mkdir -m 700 "${HOME}"

cleanup() {
  local rc=$?
  # what the stub was asked for (prompts only, never the answers)
  [ "${rc}" != 0 ] && [ -f "${work}/pinentry.log" ] && sed 's/^/pinentry: /' "${work}/pinentry.log" >&2
  gpgconf --kill all >/dev/null 2>&1
  if ! yk openpgp reset -f >/dev/null 2>&1; then
    echo "FAIL: cleanup: could not reset the OpenPGP applet" >&2
    rc=1
  fi
  rm -rf "${work}"
  exit "${rc}"
}
trap cleanup EXIT

# runs a command with its output in ${work}/out, or fails with the step's
# name and that output. only the command's first two words are named: the
# rest may hold a PIN.
run() {
  local step="$1"
  shift
  "$@" >"${work}/out" 2>&1 || { cat "${work}/out" >&2; fail "${step}: '$1 ${2:-}' failed"; }
}

# the card is shared, but ykman and scdaemon still get in each other's way
ykpgp() {
  gpgconf --kill scdaemon >/dev/null 2>&1
  yk openpgp "$@"
}

echo "== versions"
for tool in gpg gpg-agent gpgconf git ssh-add ssh-keygen; do
  command -v "${tool}" >/dev/null \
    || fail "setup: the test image has no ${tool}; rebuild it with tools/yubikey-touch/broker/install.sh"
done
info="$(yk info)" || fail "versions: ykman info"
printf '%s\n' "${info}" | grep -E '^(Device type|Firmware version):'
gpg --version | head -n 1
ykman --version
git --version
ssh -V 2>&1
(. /etc/os-release && echo "${PRETTY_NAME}")
firmware="$(printf '%s\n' "${info}" | awk -F': *' '/^Firmware version/ { print $2; exit }')"
[[ "${firmware}" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+) ]] || fail "versions: no firmware version in ykman info"
[ $(( BASH_REMATCH[1] * 10000 + BASH_REMATCH[2] * 100 + BASH_REMATCH[3] )) -ge 50203 ] \
  || fail "versions: firmware ${firmware} has no ed25519/cv25519; this test needs 5.2.3 or later"

echo "== sca and the scdaemon config of sca install --openpgp --configure-scdaemon"
# the container drops all capabilities, so root can't keep /src's owners
cp -r /src "${work}/sca" || fail "setup: copying /src"
make -s -C "${work}/sca" >"${work}/out" 2>&1 || { cat "${work}/out" >&2; fail "setup: building sca"; }
sca() {
  bash "${work}/sca/build/sca.sh" "$@"
}
(
  log_detailed() { :; }
  dry_run=false
  # shellcheck source=src/install/install.sh
  . /src/src/install/install.sh
  install_scdaemon_config true false online
) >"${work}/out" 2>&1 || { cat "${work}/out" >&2; fail "install: install_scdaemon_config"; }
for line in disable-ccid pcsc-shared; do
  grep -qx "${line}" "${GNUPGHOME}/scdaemon.conf" || fail "install: scdaemon.conf has no ${line}"
done

# gpg-agent asks this stub for the user PIN; anything else (the admin PIN, a
# passphrase) is refused, so a mistake fails fast instead of using up retries.
# the user and admin PIN prompts are both "PIN"; only the description differs.
cat >"${work}/pinentry" <<STUB
#!/bin/bash
prompt=''
desc=''
echo "OK stub pinentry"
while IFS= read -r line; do
  case "\${line}" in
    "SETPROMPT "* ) prompt="\${line#SETPROMPT }"; echo OK ;;
    "SETDESC "* ) desc="\${line#SETDESC }"; echo OK ;;
    GETPIN )
      echo "GETPIN \${prompt} | \${desc}" >>"${work}/pinentry.log"
      if [[ "\${prompt}" =~ ^PIN:?\$ ]] && ! [[ "\${desc}" =~ Admin|Reset|PUK ]]; then
        printf 'D %s\nOK\n' "${user_pin}"
      else
        echo "ERR 83886179 Operation cancelled <Pinentry>"
      fi
      ;;
    RESET ) prompt=''; desc=''; echo OK ;;
    BYE ) echo OK; exit 0 ;;
    * ) echo OK ;;
  esac
done
STUB
chmod 700 "${work}/pinentry"
echo "pinentry-program ${work}/pinentry" >"${GNUPGHOME}/gpg-agent.conf"

echo "== 1. card setup (section 2)"
run "card setup" yk openpgp reset -f
run "card setup" ykpgp access set-retries 5 5 5 -a "${default_admin_pin}" -f
run "card setup" ykpgp access change-pin -P 123456 -n "${user_pin}"
run "card setup" ykpgp access change-admin-pin -a "${default_admin_pin}" -n "${admin_pin}"
pgp_info="$(ykpgp info)" || fail "card setup: ykman openpgp info"
[ "$(printf '%s\n' "${pgp_info}" | grep -Ec '^ *(PIN|Admin PIN) tries remaining: *5 *$')" = 2 ] \
  || { printf '%s\n' "${pgp_info}" >&2; fail "card setup: the PIN and admin PIN retries are not 5"; }

echo "== 2. keys with sca (section 3, option B)"
(umask 077
 printf '%s\n' "${passphrase}" >"${HOME}/passphrase"
 printf '%s\n' "${admin_pin}" >"${HOME}/admin-pin")
run "keys" sca security_key openpgp_key create --name "${name}" --email "${email}" \
  --passphrase-file "${HOME}/passphrase"
fpr="$(gpg --batch --with-colons -K | awk -F: '$1 == "fpr" { print $10; exit }')"
[ ${#fpr} = 40 ] || fail "keys: no key in the keyring after openpgp_key create"
for file in master-and-subkeys.asc subkeys.asc public.asc revoke.asc; do
  [ "$(stat -c %a "${HOME}/.sca/keys/openpgp/${fpr}/${file}" 2>/dev/null)" = 600 ] \
    || fail "keys: backup ${file} is missing or not mode 600"
done
run "keys" sca security_key openpgp_key to_card --device "${YUBIKEY_FIXTURE_SERIAL}" \
  --passphrase-file "${HOME}/passphrase" --admin-pin-file "${HOME}/admin-pin"

echo "== 3. the subkeys are on the card (section 3.4)"
# <capability> <fingerprint> <card serial> per subkey
subkeys="$(gpg --batch --with-colons -K "${fpr}" | awk -F: '
  $1 == "ssb" { cap = $12; serial = $15; want = 1; next }
  $1 == "fpr" && want { print cap, $10, serial; want = 0 }')"
card_fpr="$(gpg --batch --card-status --with-colons | awk -F: '$1 == "fpr" { print $2 ":" $3 ":" $4; exit }')"
for cap in s e a; do
  read -r _ sub serial <<<"$(printf '%s\n' "${subkeys}" | awk -v cap="${cap}" '$1 == cap')"
  [ -n "${sub:-}" ] || fail "check: no [${cap^^}] subkey in gpg -K"
  case "${serial:-}" in
    "" | "+" | "#" ) fail "check: the [${cap^^}] subkey is not a card stub" ;;
  esac
  declare "fpr_${cap}=${sub}"
done
# shellcheck disable=SC2154 # fpr_s, fpr_e, fpr_a are set by declare above
[ "${card_fpr}" = "${fpr_s}:${fpr_e}:${fpr_a}" ] \
  || fail "check: the card holds ${card_fpr}, not the subkeys ${fpr_s}:${fpr_e}:${fpr_a}"
[ "$(gpg --batch -K "${fpr}" | grep -c '^ssb>')" = 3 ] || fail "check: gpg -K does not show three ssb>"

echo "== 3b. extend the subkeys on the card (Rotate or extend subkeys)"
# the master key is still on disk, the subkeys are card stubs: extend needs
# only the master key, and the card is not used
run "extend" sca security_key openpgp_key extend --expire 3y --passphrase-file "${HOME}/passphrase"
want=$(( $(date -u +%s) + 3 * 365 * 86400 ))
gpg --batch --with-colons -k "${fpr}" | awk -F: -v want="${want}" '
  $1 == "sub" { n++; d = $7 - want; if ($7 == "" || d > 172800 || d < -172800) bad++ }
  END { exit (n != 3 || bad) }' || fail "extend: the subkeys do not expire in 3 years"
[ "$(gpg --batch -K "${fpr}" | grep -c '^ssb>')" = 3 ] || fail "extend: the subkeys are no longer card stubs"
ls "${HOME}/.sca/keys/openpgp/${fpr}"/public-*.asc >/dev/null 2>&1 || fail "extend: no public-*.asc in the backup"

echo "== 4. touch policies, off only (section 4)"
for key in sig dec aut; do
  run "touch" ykpgp keys set-touch "${key}" off -a "${admin_pin}" -f
done
pgp_info="$(ykpgp info)" || fail "touch: ykman openpgp info"
# ykman 5.x prints a block per key: "Signature key:", then "  Fingerprint:"
# and "  Touch policy: Off". the encryption key is "Decryption key".
off_keys="$(printf '%s\n' "${pgp_info}" | awk '
  /^ *[A-Z][a-z]* key:/ { key = $1; next }
  /^ *Touch policy: *Off *$/ && key ~ /^(Signature|Decryption|Authentication)$/ { print key; key = "" }' | sort | tr '\n' ' ')"
[ "${off_keys}" = "Authentication Decryption Signature " ] \
  || { printf '%s\n' "${pgp_info}" >&2; fail "touch: ykman openpgp info does not show Off for all three keys"; }

echo "== 5. daily use (sections 5.1 to 5.4)"
printf '%s:6:\n' "${fpr}" | gpg --batch --import-ownertrust 2>/dev/null || fail "daily use: --import-ownertrust"
echo "a file to sign and encrypt" >"${work}/file"
run "sign" gpg --batch --yes --armor --detach-sign -u "${fpr}" -o "${work}/file.asc" "${work}/file"
gpg --batch --status-fd 1 --verify "${work}/file.asc" "${work}/file" 2>/dev/null | grep -q "VALIDSIG ${fpr_s} " \
  || fail "sign: the signature does not verify with the [S] subkey"
run "encrypt" gpg --batch --yes -e -r "${email}" -o "${work}/file.gpg" "${work}/file"
run "decrypt" gpg --batch --yes -o "${work}/file.out" -d "${work}/file.gpg"
cmp -s "${work}/file" "${work}/file.out" || fail "decrypt: the decrypted file differs"

mkdir "${work}/repo"
cd "${work}/repo" || fail "git: no temp repo"
run "git" git init -q
git config user.name "${name}"
git config user.email "${email}"
run "git" sca security_key openpgp_git setup --local
run "git" git commit -q --allow-empty -m test
git cat-file commit HEAD | grep -q '^gpgsig ' || fail "git: the commit is not signed"
run "git" git verify-commit HEAD
# no -s: tag.gpgSign, which setup set, must sign it
run "git" git tag -m v1 v1
run "git" git verify-tag v1
sca security_key openpgp_git public_key 2>/dev/null | grep -q -- '-----BEGIN PGP PUBLIC KEY BLOCK-----' \
  || fail "git: openpgp_git public_key printed no public key"
cd "${work}" || fail "git: cd"

echo "== 6. SSH through gpg-agent (section 5.5)"
run "ssh" sca security_key openpgp_ssh setup --shell-rc "${HOME}/.bashrc"
# shellcheck source=/dev/null
. "${HOME}/.bashrc" >/dev/null 2>&1
[ "${SSH_AUTH_SOCK:-}" = "$(gpgconf --list-dirs agent-ssh-socket)" ] || fail "ssh: the shell lines did not set SSH_AUTH_SOCK"
ssh_key="$(sca security_key openpgp_ssh public_key 2>/dev/null | awk '{ print $1, $2 }')"
[ -n "${ssh_key}" ] || fail "ssh: openpgp_ssh public_key printed no key"
ssh-add -L 2>/dev/null | awk '{ print $1, $2 }' | grep -qxF "${ssh_key}" \
  || { ssh-add -L >&2; fail "ssh: ssh-add -L does not list the card's [A] key"; }
echo "${ssh_key}" >"${work}/id.pub"
echo "${email} ${ssh_key}" >"${work}/allowed_signers"
run "ssh" ssh-keygen -Y sign -f "${work}/id.pub" -n file "${work}/file"
ssh-keygen -Y verify -f "${work}/allowed_signers" -I "${email}" -n file -s "${work}/file.sig" \
  <"${work}/file" >/dev/null 2>&1 || fail "ssh: the agent's signature does not verify with the [A] key"

echo "== 7. a backup card from the backup files (section 6)"
# the user's keyring and the backup, file by file. gpg-agent may rewrite
# random_seed, and lock files come and go
snapshot() {
  (cd "${GNUPGHOME}" && find . -type f ! -name random_seed ! -name '.#lk*' -exec sha256sum {} + | sort)
  (cd "${HOME}/.sca/keys/openpgp" && find . -type f -exec sha256sum {} + | sort)
}
(umask 077; printf '%s\n' "${user_pin}" >"${HOME}/user-pin")
run "backup card" ykpgp reset -f
run "backup card" sca security_key openpgp_init --device "${YUBIKEY_FIXTURE_SERIAL}" \
  --user-pin-file "${HOME}/user-pin" --admin-pin-file "${HOME}/admin-pin"
[ -z "$(gpg --batch --card-status --with-colons 2>/dev/null | awk -F: '$1 == "fpr" { print $2 $3 $4 }')" ] \
  || fail "backup card: the card still holds keys after the reset"
before="$(snapshot)"
run "backup card" sca security_key openpgp_key to_card --from-backup --device "${YUBIKEY_FIXTURE_SERIAL}" \
  --passphrase-file "${HOME}/passphrase" --admin-pin-file "${HOME}/admin-pin"
grep -q "were not changed" "${work}/out" \
  || { cat "${work}/out" >&2; fail "backup card: to_card --from-backup said nothing about the keyring"; }
[ "$(snapshot)" = "${before}" ] || fail "backup card: to_card --from-backup changed the keyring or the backup files"
card_fpr="$(gpg --batch --card-status --with-colons | awk -F: '$1 == "fpr" { print $2 ":" $3 ":" $4; exit }')"
[ "${card_fpr}" = "${fpr_s}:${fpr_e}:${fpr_a}" ] \
  || fail "backup card: the card holds ${card_fpr}, not the subkeys ${fpr_s}:${fpr_e}:${fpr_a}"
run "backup card" sca security_key openpgp_key use_card --device "${YUBIKEY_FIXTURE_SERIAL}"
grep -q "card ${YUBIKEY_FIXTURE_SERIAL} for the key ${fpr}" "${work}/out" \
  || { cat "${work}/out" >&2; fail "backup card: use_card does not name the card and the key"; }
run "backup card sign" gpg --batch --yes --armor --detach-sign -u "${fpr}" -o "${work}/file2.asc" "${work}/file"
# VALIDSIG <signing subkey> ... <primary key>
gpg --batch --status-fd 1 --verify "${work}/file2.asc" "${work}/file" 2>/dev/null | grep -q "VALIDSIG ${fpr_s} .* ${fpr}$" \
  || fail "backup card sign: the signature does not verify under ${fpr}"
run "backup card encrypt" gpg --batch --yes -e -r "${email}" -o "${work}/file2.gpg" "${work}/file"
run "backup card decrypt" gpg --batch --yes -o "${work}/file2.out" -d "${work}/file2.gpg"
cmp -s "${work}/file" "${work}/file2.out" || fail "backup card decrypt: the decrypted file differs"

echo "== 8. a lost card: rotate the subkeys, then a new card and a backup card (section 7)"
run "rotate" sca security_key openpgp_key rotate --reason compromised --yes \
  --passphrase-file "${HOME}/passphrase"
# <capability> <fingerprint> per subkey that isn't revoked
valid_subkeys="$(gpg --batch --with-colons -k "${fpr}" | awk -F: '
  $1 == "sub" { cap = $12; want = ($2 !~ /r/); next }
  $1 == "fpr" && want { print cap, $10; want = 0 }')"
[ "$(gpg --batch --with-colons -k "${fpr}" | awk -F: '$1 == "sub" && $2 ~ /r/' | wc -l)" = 3 ] \
  || fail "rotate: the three old subkeys are not revoked"
# new_subkey CAP - the fingerprint of the only valid subkey with CAP, or fails
new_subkey() {
  local sub
  sub="$(printf '%s\n' "${valid_subkeys}" | awk -v cap="$1" '$1 == cap { print $2 }')"
  [ "$(printf '%s\n' "${sub}" | grep -c .)" = 1 ] || fail "rotate: not exactly one new [${1^^}] subkey"
  printf '%s\n' "${sub}"
}
new_s="$(new_subkey s)" || exit 1
new_e="$(new_subkey e)" || exit 1
new_a="$(new_subkey a)" || exit 1
[ "${new_s}" != "${fpr_s}" ] || fail "rotate: the [S] subkey is the old one"
# the new card: moved from the keyring, checked against master-and-subkeys-<time>.asc
run "new card" ykpgp reset -f
run "new card" sca security_key openpgp_init --device "${YUBIKEY_FIXTURE_SERIAL}" \
  --user-pin-file "${HOME}/user-pin" --admin-pin-file "${HOME}/admin-pin"
run "new card" sca security_key openpgp_key to_card --device "${YUBIKEY_FIXTURE_SERIAL}" \
  --passphrase-file "${HOME}/passphrase" --admin-pin-file "${HOME}/admin-pin"
card_fpr="$(gpg --batch --card-status --with-colons | awk -F: '$1 == "fpr" { print $2 ":" $3 ":" $4; exit }')"
[ "${card_fpr}" = "${new_s}:${new_e}:${new_a}" ] \
  || fail "new card: the card holds ${card_fpr}, not the new subkeys ${new_s}:${new_e}:${new_a}"
run "new card sign" gpg --batch --yes --armor --detach-sign -u "${fpr}" -o "${work}/file3.asc" "${work}/file"
gpg --batch --status-fd 1 --verify "${work}/file3.asc" "${work}/file" 2>/dev/null | grep -q "VALIDSIG ${new_s} .* ${fpr}$" \
  || fail "new card sign: the signature does not verify with the new [S] subkey"
# the backup card, from the newest subkeys-<time>.asc
run "backup card, rotated" ykpgp reset -f
run "backup card, rotated" sca security_key openpgp_init --device "${YUBIKEY_FIXTURE_SERIAL}" \
  --user-pin-file "${HOME}/user-pin" --admin-pin-file "${HOME}/admin-pin"
before="$(snapshot)"
run "backup card, rotated" sca security_key openpgp_key to_card --from-backup --device "${YUBIKEY_FIXTURE_SERIAL}" \
  --passphrase-file "${HOME}/passphrase" --admin-pin-file "${HOME}/admin-pin"
grep -q "subkeys-[0-9]*T[0-9]*Z.asc" "${work}/out" \
  || { cat "${work}/out" >&2; fail "backup card, rotated: to_card --from-backup did not load subkeys-<time>.asc"; }
[ "$(snapshot)" = "${before}" ] || fail "backup card, rotated: to_card --from-backup changed the keyring or the backup files"
card_fpr="$(gpg --batch --card-status --with-colons | awk -F: '$1 == "fpr" { print $2 ":" $3 ":" $4; exit }')"
[ "${card_fpr}" = "${new_s}:${new_e}:${new_a}" ] \
  || fail "backup card, rotated: the card holds ${card_fpr}, not the new subkeys ${new_s}:${new_e}:${new_a}"
run "backup card, rotated" sca security_key openpgp_key use_card --device "${YUBIKEY_FIXTURE_SERIAL}"
run "backup card, rotated sign" gpg --batch --yes --armor --detach-sign -u "${fpr}" -o "${work}/file4.asc" "${work}/file"
gpg --batch --status-fd 1 --verify "${work}/file4.asc" "${work}/file" 2>/dev/null | grep -q "VALIDSIG ${new_s} .* ${fpr}$" \
  || fail "backup card, rotated sign: the signature does not verify with the new [S] subkey"

echo "== 9. a new machine: use_card --import public.asc (section 5.1)"
run "new machine" gpg --batch --yes --armor -o "${work}/public-new.asc" --export "${fpr}"
gpgconf --kill all >/dev/null 2>&1
# a fresh GnuPG home with only the reader and pinentry settings
export GNUPGHOME="${HOME}/.gnupg-new"
mkdir -m 700 "${GNUPGHOME}"
cp "${HOME}/.gnupg/scdaemon.conf" "${HOME}/.gnupg/gpg-agent.conf" "${GNUPGHOME}/"
# without --device: ykman sees the one key, and with pcsc-shared its call
# must not leave scdaemon unable to learn the card (#452)
run "new machine" sca security_key openpgp_key use_card --import "${work}/public-new.asc"
grep -q "imported the public key ${fpr} .*ultimate" "${work}/out" \
  || { cat "${work}/out" >&2; fail "new machine: use_card --import does not say it imported and trusted ${fpr}"; }
gpg --batch --export-ownertrust | grep -qx "${fpr}:6:" || fail "new machine: ${fpr} is not ultimately trusted"
# the card's subkeys are stubs (ssb>), and no secret came along
[ "$(gpg --batch --with-colons -K "${fpr}" | awk -F: '$1 == "ssb" && $15 != "" && $15 != "+"' | wc -l)" -ge 3 ] \
  || fail "new machine: the card's subkeys are not stubs after use_card --import"
gpg --batch --with-colons -K | awk -F: '($1 == "sec" || $1 == "ssb") && $15 == "+"' | grep -q . \
  && fail "new machine: a secret key is on disk"
run "new machine sign" gpg --batch --yes --armor --detach-sign -u "${fpr}" -o "${work}/file5.asc" "${work}/file"
verify="$(gpg --batch --status-fd 1 --verify "${work}/file5.asc" "${work}/file" 2>/dev/null)"
printf '%s\n' "${verify}" | grep -q "VALIDSIG ${new_s} .* ${fpr}$" \
  || fail "new machine sign: the signature does not verify with the new [S] subkey"
printf '%s\n' "${verify}" | grep -q "TRUST_ULTIMATE" \
  || fail "new machine sign: gpg does not trust the signature ultimately"

echo "PASS"
