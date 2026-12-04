#!/bin/bash
################################################################################
# on a real yubikey: sca security_key fido2_ssh restore gets the resident
# ssh:sca-hwtest key back with the real ssh-keygen -K, and the restored key
# signs a message, without a touch, that ssh-keygen -Y verify accepts.
#
# it needs a credential nothing here can make, because creating one takes a
# touch: the one-time step in CONTRIBUTING.md ("YubiKey tests through the
# fixture broker"). it asks the key for it first, with ykman fido credentials
# list (the PIN, but no touch), and skips (exit 77) when it is missing, as it
# does without ssh-keygen in the test image. once the credential is there, any
# restore failure is a failure. it never creates, deletes or resets FIDO2
# credentials and never changes the FIDO2 PIN.
#
#   yubikey-fixture run tests/hw/fido2_ssh_restore_sign.sh "$(git rev-parse HEAD)" 4

# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

application=sca-hwtest

# --- what this needs, before the PIN is ever used
command -v ssh-keygen >/dev/null 2>&1 || \
  skip "ssh-keygen is not in the test image: rerun tools/yubikey-touch/broker/install.sh" \
    "from a checkout whose broker/Dockerfile installs openssh-client"
openssh="$(ssh -V 2>&1 | head -n 1)"
echo "openssh: ${openssh}"
version="$(printf '%s\n' "${openssh}" | sed -n 's/^OpenSSH_\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')"
[ -n "${version}" ] || fail "could not read the OpenSSH version from 'ssh -V'"
[ "$(printf '%s\n' 8.2 "${version}" | sort -V | head -n 1)" = 8.2 ] || \
  skip "OpenSSH ${version} is older than 8.2 and has no FIDO2 keys"

# a FIDO2 lockout takes a reset, and a reset takes a touch: never be the test
# that spends the last retries
fido_info="$(yk fido info 2>&1)" || fail "ykman fido info: ${fido_info}"
echo "== ykman fido info"
echo "${fido_info}"
! printf '%s\n' "${fido_info}" | grep -qiE 'PIN.*not set' || \
  skip "no FIDO2 PIN is set: run the one-time step in CONTRIBUTING.md"
retries() {
  yk fido info 2>/dev/null | sed -n 's/.*PIN.*[^0-9]\([0-9][0-9]*\) attempt.*/\1/p' | head -n 1
}
retries_before="$(retries)"
[ -n "${retries_before}" ] || fail "no 'N attempt(s) remaining' for the PIN in ykman fido info"
[ "${retries_before}" -ge 4 ] || \
  skip "only ${retries_before} FIDO2 PIN retries are left (at least 4 needed): check the PIN" \
    "by hand before a lockout, which needs a touch to reset"
# after every use of the PIN: a right PIN puts the counter back to 8, so it may
# go up but never down
check_retries() {
  local retries_after
  retries_after="$(retries)"
  [ "${retries_after:-0}" -ge "${retries_before}" ] || \
    fail "the FIDO2 PIN retries went from ${retries_before} to ${retries_after}: fido2_pin in" \
      "tests/hw/lib.sh is not the test key's PIN"
}

# --- sca, with its own HOME, and a work folder for the PIN file, the askpass
# script and the restored keys, removed as soon as the test ends
umask 077
build_sca
work="$(exec_dir fido2-sign)" || exit 1
trap 'rm -rf "${work}"' EXIT
export HOME="${work}/home"
mkdir -p "${HOME}"
unset SSH_AUTH_SOCK
sca config create all >/dev/null 2>&1 || fail "config create all"

# ssh-keygen -K asks for the FIDO2 PIN, then a passphrase (twice) per key. an
# askpass script answers: the PIN from a file only it reads, never on a
# command line or in the output, and an empty passphrase to anything else
printf '%s\n' "${fido2_pin}" > "${work}/pin"
cat > "${work}/askpass" <<EOF
#!/bin/bash
case "\$1" in
  *PIN* ) cat "${work}/pin" ;;
  * ) echo ;;
esac
EOF
chmod 700 "${work}/askpass"

# --- is the credential there? ask the key, rather than read ssh-keygen's
# failure, whose wording changes between OpenSSH versions. without --pin,
# ykman prompts for the PIN with getpass, which reads stdin when there is no
# terminal: the PIN comes from the file, never on a command line, and is not
# echoed. ykman, not yk: timeout can't run a shell function
echo "== ykman fido credentials list"
creds="$(timeout 30 ykman --device "${YUBIKEY_FIXTURE_SERIAL}" fido credentials list \
  <"${work}/pin" 2>&1)"
rc=$?
echo "${creds}"
check_retries
[ ${rc} -ne 124 ] || fail "ykman waited for the PIN on a terminal"
[ ${rc} -eq 0 ] || fail "ykman fido credentials list exited ${rc}"
# a whole field, so ssh:sca-hwtest2 is not ssh:sca-hwtest
printf '%s\n' "${creds}" | awk -v rp="ssh:${application}" \
  '{ for (i = 1; i <= NF; i++) if ($i == rp) found = 1 } END { exit !found }' || \
  skip "no ssh:${application} credential on the test key: run the one-time step in CONTRIBUTING.md"

# --- restore
echo "== sca security_key fido2_ssh restore"
restored="${work}/restored"
out="$(SSH_ASKPASS="${work}/askpass" SSH_ASKPASS_REQUIRE=force \
  timeout 60 bash "${SCA_BUILD}/build/sca.sh" security_key fido2_ssh restore \
  --output-dir "${restored}" </dev/null 2>&1)"
rc=$?
echo "${out}"
check_retries
[ ${rc} -ne 124 ] || skip "restore waited for a touch on this firmware"
# the credential is on the key, so ssh-keygen's message above is the bug
[ ${rc} -eq 0 ] || fail "restore exited ${rc}"
key="$(find "${restored}" -maxdepth 1 -name "id_*_sk_rk_${application}" 2>/dev/null | head -n 1)"
[ -n "${key}" ] || fail "restore wrote no id_*_sk_rk_${application}"
echo "restored: ${key##*/}"
[ -f "${key}.pub" ] || fail "restore wrote ${key##*/} but no ${key##*/}.pub"
grep -q "ssh:${application}" "${key}.pub" || fail "${key##*/}.pub does not mention ssh:${application}"
derived="$(ssh-keygen -y -f "${key}" </dev/null)" || fail "ssh-keygen -y could not read ${key##*/}"
[ "$(echo "${derived}" | cut -d' ' -f1,2)" = "$(cut -d' ' -f1,2 "${key}.pub")" ] || \
  fail "${key##*/}.pub is not the public key of ${key##*/}"

# --- the touch flag. ssh-keygen -K writes every restored key with the
# user-presence flag set (sk-usbhid.c: "flags = 0x01; /* XXX handle
# options? */"), so the restored file as it is would wait for a touch to sign.
# a copy with the flag cleared signs without one; the restored file is never
# changed. prints the application and the flags byte, and writes the copy
# when a third argument is given and the flag is set.
sk_flags() {
  python3 - "$@" <<'PY'
import base64
import os
import sys

def text(data, pos):
    n = int.from_bytes(data[pos:pos + 4], "big")
    return data[pos + 4:pos + 4 + n], pos + 4 + n

pem = open(sys.argv[1]).read().split("-----")[2]
data = base64.b64decode("".join(pem.split()))
magic = b"openssh-key-v1\0"
if not data.startswith(magic):
    sys.exit("not an openssh-key-v1 private key")
pos = len(magic)
cipher, pos = text(data, pos)
if cipher != b"none":
    sys.exit("the private key is encrypted (cipher %s)" % cipher.decode())
_, pos = text(data, pos)                      # kdfname
_, pos = text(data, pos)                      # kdfoptions
if int.from_bytes(data[pos:pos + 4], "big") != 1:
    sys.exit("expected one key")
pos += 4
_, pos = text(data, pos)                      # the public key
end = pos + 4 + int.from_bytes(data[pos:pos + 4], "big")
pos += 4 + 8                                  # the private section, after check1 and check2
keytype, pos = text(data, pos)
if keytype == b"sk-ssh-ed25519@openssh.com":
    _, pos = text(data, pos)                  # the ed25519 public key
elif keytype == b"sk-ecdsa-sha2-nistp256@openssh.com":
    _, pos = text(data, pos)                  # the curve
    _, pos = text(data, pos)                  # the ecdsa public point
else:
    sys.exit("not a FIDO2 key: %s" % keytype.decode(errors="replace"))
application, pos = text(data, pos)
if pos >= end:
    sys.exit("the private section ends before the flags")
flags = data[pos]
print("%s 0x%02x" % (application.decode(errors="replace"), flags))
if len(sys.argv) > 2 and flags & 0x01:
    copy = bytearray(data)
    copy[pos] = flags & ~0x01
    body = base64.b64encode(bytes(copy)).decode()
    out = "-----BEGIN OPENSSH PRIVATE KEY-----\n"
    out += "".join(body[i:i + 70] + "\n" for i in range(0, len(body), 70))
    out += "-----END OPENSSH PRIVATE KEY-----\n"
    fd = os.open(sys.argv[2], os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(out)
PY
}
signing_key="${work}/sign/key"
mkdir -p "${work}/sign"
read -r key_application flags < <(sk_flags "${key}" "${signing_key}") || true
[ -n "${flags:-}" ] || fail "could not read the flags of ${key##*/}"
echo "restored key: application ${key_application}, flags ${flags}"
[ "${key_application}" = "ssh:${application}" ] || \
  fail "${key##*/} is for ${key_application}, not ssh:${application}"
if (( flags & 0x01 )); then
  echo "the user-presence flag is set: signing with a copy that has it cleared, to work"
  echo "around ssh-keygen -K, which does not restore no-touch-required"
  [ -f "${signing_key}" ] || fail "the copy without the user-presence flag was not written"
  [ "$(sk_flags "${signing_key}" | cut -d' ' -f2)" = "$(printf '0x%02x' $(( flags & ~0x01 )))" ] || \
    fail "the copy still has the user-presence flag"
else
  cp "${key}" "${signing_key}"
fi
cp "${key}.pub" "${signing_key}.pub"

# --- sign and verify, with no touch
echo "== ssh-keygen -Y sign"
echo "sca fido2 hardware test $(date -u +%FT%TZ)" > "${work}/sign/msg"
timeout 30 ssh-keygen -Y sign -f "${signing_key}" -n "${application}" "${work}/sign/msg" </dev/null
rc=$?
[ ${rc} -ne 124 ] || fail "signing waited for a touch, with the user-presence flag cleared"
[ ${rc} -eq 0 ] || fail "ssh-keygen -Y sign exited ${rc}"
[ -s "${work}/sign/msg.sig" ] || fail "ssh-keygen -Y sign wrote no signature"

echo "== ssh-keygen -Y verify"
# allowed_signers has no no-touch-required option, and -Y verify never checks
# user presence: the signature's own flags are checked below
echo "hwtest $(cut -d' ' -f1,2 "${key}.pub")" > "${work}/sign/allowed_signers"
ssh-keygen -Y verify -f "${work}/sign/allowed_signers" -I hwtest -n "${application}" \
  -s "${work}/sign/msg.sig" < "${work}/sign/msg" || \
  fail "the signature does not verify against the restored public key"

# the flags byte of an sk signature: the SSHSIG blob's last string is the
# signature, which is its type, the signature itself, then the flags (uint8)
# and the counter (uint32). prints the type and the flags byte.
sig_flags() {
  python3 - "$@" <<'PY'
import base64
import sys

def text(data, pos):
    n = int.from_bytes(data[pos:pos + 4], "big")
    return data[pos + 4:pos + 4 + n], pos + 4 + n

pem = open(sys.argv[1]).read().split("-----")[2]
data = base64.b64decode("".join(pem.split()))
if not data.startswith(b"SSHSIG"):
    sys.exit("not an SSHSIG signature")
pos = 6 + 4                                   # the magic and the version
for _ in range(4):                            # the public key, namespace, reserved, hash
    _, pos = text(data, pos)
sig, _ = text(data, pos)
sigtype, pos = text(sig, 0)
_, pos = text(sig, pos)                       # the signature itself
if pos + 5 != len(sig):
    sys.exit("%s is not a FIDO2 signature" % sigtype.decode(errors="replace"))
print("%s 0x%02x" % (sigtype.decode(errors="replace"), sig[pos]))
PY
}
read -r sig_type sig_flags_byte < <(sig_flags "${work}/sign/msg.sig") || true
[ -n "${sig_flags_byte:-}" ] || fail "could not read the flags of the signature"
echo "signature: ${sig_type}, flags ${sig_flags_byte}"
(( (sig_flags_byte & 0x01) == 0 )) || \
  fail "the signature claims user presence, but nobody touched the key"

echo "changed" >> "${work}/sign/msg"
! ssh-keygen -Y verify -f "${work}/sign/allowed_signers" -I hwtest -n "${application}" \
  -s "${work}/sign/msg.sig" < "${work}/sign/msg" >/dev/null 2>&1 || \
  fail "the signature verifies for a changed message"

echo "PASS (OpenSSH ${version}, restored flags ${flags})"
