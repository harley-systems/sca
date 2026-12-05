#!/bin/bash
################################################################################
# on a real yubikey: sca security_key fido2_git setup --local sets up a
# throwaway repository so that git signs a commit with the resident
# ssh:sca-hwtest key, without a touch, and git verify-commit and git log
# --show-signature report a good signature for the email given to setup.
#
# it restores the key as fido2_ssh_restore_sign.sh does, and skips (exit 77)
# exactly where that test skips: without ssh-keygen or OpenSSH 8.2 in the test
# image, without a FIDO2 PIN or enough PIN retries, or without the ssh:sca-hwtest
# credential, which only the optional step in CONTRIBUTING.md ("Optional: a
# FIDO2 SSH credential for the FIDO2 tests") can make, because it takes a
# touch; without it the skip is the expected result. it never
# creates, deletes or resets FIDO2 credentials and never changes the FIDO2 PIN.
#
#   yubikey-fixture run tests/hw/fido2_git.sh "$(git rev-parse HEAD)" 4

# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

application=sca-hwtest
email=hwtest@example.org

# --- what this needs, before the PIN is ever used
command -v ssh-keygen >/dev/null 2>&1 || \
  skip "ssh-keygen is not in the test image: rerun tools/yubikey-touch/broker/install.sh" \
    "from a checkout whose broker/Dockerfile installs openssh-client"
command -v git >/dev/null 2>&1 || \
  skip "git is not in the test image: rerun tools/yubikey-touch/broker/install.sh"
openssh="$(ssh -V 2>&1 | head -n 1)"
echo "openssh: ${openssh}"
echo "git: $(git --version)"
version="$(printf '%s\n' "${openssh}" | sed -n 's/^OpenSSH_\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')"
[ -n "${version}" ] || fail "could not read the OpenSSH version from 'ssh -V'"
[ "$(printf '%s\n' 8.2 "${version}" | sort -V | head -n 1)" = 8.2 ] || \
  skip "OpenSSH ${version} is older than 8.2 and has no FIDO2 keys"

# a FIDO2 lockout takes a reset, and a reset takes a touch: never be the test
# that spends the last retries
fido_info="$(yk fido info 2>&1)" || fail "ykman fido info: ${fido_info}"
! printf '%s\n' "${fido_info}" | grep -qiE 'PIN.*not set' || \
  skip "no FIDO2 PIN is set (optional setup, see CONTRIBUTING.md#optional-a-fido2-ssh-credential-for-the-fido2-tests)"
retries() {
  yk fido info 2>/dev/null | sed -n 's/.*PIN.*[^0-9]\([0-9][0-9]*\) attempt.*/\1/p' | head -n 1
}
retries_before="$(retries)"
[ -n "${retries_before}" ] || fail "no 'N attempt(s) remaining' for the PIN in ykman fido info"
[ "${retries_before}" -ge 4 ] || \
  skip "only ${retries_before} FIDO2 PIN retries are left (at least 4 needed): check the PIN" \
    "by hand before a lockout, which needs a touch to reset"
check_retries() {
  local retries_after
  retries_after="$(retries)"
  [ "${retries_after:-0}" -ge "${retries_before}" ] || \
    fail "the FIDO2 PIN retries went from ${retries_before} to ${retries_after}: fido2_pin in" \
      "tests/hw/lib.sh is not the test key's PIN"
}

# --- sca, with its own HOME and git config, and a work folder for the PIN
# file, the askpass script, the restored key and the repository
umask 077
build_sca
work="$(exec_dir fido2-git)" || exit 1
trap 'rm -rf "${work}"' EXIT
export HOME="${work}/home"
mkdir -p "${HOME}"
export GIT_CONFIG_GLOBAL="${work}/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
unset SSH_AUTH_SOCK

printf '%s\n' "${fido2_pin}" > "${work}/pin"
cat > "${work}/askpass" <<EOF
#!/bin/bash
case "\$1" in
  *PIN* ) cat "${work}/pin" ;;
  * ) echo ;;
esac
EOF
chmod 700 "${work}/askpass"

# --- is the credential there? (the PIN, no touch)
creds="$(timeout 30 ykman --device "${YUBIKEY_FIXTURE_SERIAL}" fido credentials list \
  <"${work}/pin" 2>&1)"
rc=$?
check_retries
[ ${rc} -ne 124 ] || fail "ykman waited for the PIN on a terminal"
[ ${rc} -eq 0 ] || fail "ykman fido credentials list exited ${rc}: ${creds}"
printf '%s\n' "${creds}" | awk -v rp="ssh:${application}" \
  '{ for (i = 1; i <= NF; i++) if ($i == rp) found = 1 } END { exit !found }' || \
  skip "no ssh:${application} credential on the test key (optional; creating one needs a touch," \
    "see CONTRIBUTING.md#touch-is-never-tested)"

# --- restore, and a copy of the key with the user-presence flag cleared
echo "== sca security_key fido2_ssh restore"
restored="${work}/restored"
out="$(SSH_ASKPASS="${work}/askpass" SSH_ASKPASS_REQUIRE=force \
  timeout 60 bash "${SCA_BUILD}/build/sca.sh" security_key fido2_ssh restore \
  --output-dir "${restored}" </dev/null 2>&1)"
rc=$?
echo "${out}"
check_retries
[ ${rc} -ne 124 ] || skip "restore waited for a touch on this firmware"
[ ${rc} -eq 0 ] || fail "restore exited ${rc}"
key="$(find "${restored}" -maxdepth 1 -name "id_*_sk_rk_${application}" 2>/dev/null | head -n 1)"
[ -n "${key}" ] && [ -f "${key}.pub" ] || fail "restore wrote no id_*_sk_rk_${application} and .pub"
signing_key="${work}/sign/key"
mkdir -p "${work}/sign"
read -r key_application flags < <(sk_flags "${key}" "${signing_key}") || true
[ -n "${flags:-}" ] || fail "could not read the flags of ${key##*/}"
[ "${key_application}" = "ssh:${application}" ] || \
  fail "${key##*/} is for ${key_application}, not ssh:${application}"
(( flags & 0x01 )) || cp "${key}" "${signing_key}"
[ -f "${signing_key}" ] || fail "the copy without the user-presence flag was not written"
cp "${key}.pub" "${signing_key}.pub"

# --- setup, in a throwaway repository
repo="${work}/repo"
git init -q "${repo}" || fail "git init"
cd "${repo}" || fail "cd ${repo}"
git config user.name hwtest
git config user.email "${email}"
echo "== sca security_key fido2_git setup --local"
out="$(sca security_key fido2_git setup --local --key "${signing_key}.pub" --email "${email}" 2>&1)"
rc=$?
echo "${out}"
[ ${rc} -eq 0 ] || fail "fido2_git setup exited ${rc}"
[ "$(git config --local gpg.format)" = ssh ] || fail "gpg.format is not ssh"
[ "$(git config --local user.signingkey)" = "${signing_key}.pub" ] || fail "user.signingkey is not the .pub"
[ "$(git config --local commit.gpgsign)" = true ] || fail "commit.gpgsign is not true"
signers="$(git config --local gpg.ssh.allowedSignersFile)"
grep -qF "${email} $(cut -d' ' -f1,2 "${key}.pub")" "${signers}" || \
  fail "${signers} has no line for ${email} and the key"
[ ! -s "${GIT_CONFIG_GLOBAL}" ] || fail "setup --local wrote the global git config"

# --- a signed commit, with no touch
echo "== git commit"
timeout 30 git commit -q --allow-empty -m "sca fido2_git hardware test" </dev/null
rc=$?
check_retries
[ ${rc} -ne 124 ] || fail "signing the commit waited for a touch, with the user-presence flag cleared"
[ ${rc} -eq 0 ] || fail "git commit exited ${rc}"
git cat-file commit HEAD | grep -q -- '-----BEGIN SSH SIGNATURE-----' || \
  fail "the commit has no SSH signature"

echo "== git verify-commit"
git verify-commit HEAD || fail "git verify-commit does not accept the signature"
echo "== git log --show-signature -1"
log="$(git log --show-signature -1 2>&1)"
echo "${log}"
[[ "${log}" == *"Good \"git\" signature for ${email}"* ]] || \
  fail "git log --show-signature does not report a good signature for ${email}"

echo "PASS (OpenSSH ${version}, $(git --version), restored flags ${flags})"
