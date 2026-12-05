#!/bin/bash
################################################################################
# helpers for tests/hw/*.sh, the hardware tests the fixture broker runs
#
# a test runs inside the broker's test container (tools/yubikey-touch/broker/),
# which sees one test key; YUBIKEY_FIXTURE_SLOT and YUBIKEY_FIXTURE_SERIAL name
# it. these tests may reset the key: never run them against a key you use.
# they never need a touch: the touch fixture is optional. make check-hw runs
# them all (tests/hw/run-all.sh), in the order of tests/hw/suite.
#
# a test exits 0 when it passes, 1 when it fails (fail), and 77 when it can't
# run on this key or image and says why (skip, the automake convention).
# probe.sh is the one script that checks nothing: it only reports the key's
# state and the image's tool versions, and always exits 0.

set -u

if [ -z "${YUBIKEY_FIXTURE_SERIAL:-}" ] || [ -z "${YUBIKEY_FIXTURE_SLOT:-}" ]; then
  echo "error: run this through the fixture broker (yubikey-fixture run ...)" >&2
  exit 2
fi

# the default PIV management key, PIN and PUK after a reset
mgmt_key="010203040506070801020304050607080102030405060708"
pin="123456"
# the FIDO2 PIN of the test key (tests/hw/fido2_ssh_preflight.sh sets it when
# none is set). never put it on a command line or in the output
# shellcheck disable=SC2034 # used by the tests that source this file
fido2_pin="123456"

# ykman, always aimed at the test key
yk() {
  ykman --device "${YUBIKEY_FIXTURE_SERIAL}" "$@"
}

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

skip() {
  echo "SKIP: $*"
  exit 77
}

# /src is read-only and /tmp is a noexec tmpfs, so anything a test runs (sca's
# build, shims, askpass scripts) goes in a folder under /state, which is per
# run and deleted by the broker afterwards.
#
# exec_dir NAME - make a new folder (mode 700) under /state and print it.
# fail can't stop the test from inside $(...), so call it as
#   dir="$(exec_dir NAME)" || exit 1
exec_dir() {
  mktemp -d "/state/${1}.XXXXXX" || fail "making a folder under /state"
}

# build_sca - copy the checkout to an exec_dir, build sca there, and set
# SCA_BUILD to the copy: the script is ${SCA_BUILD}/build/sca.sh, which sca()
# runs. call it directly, not in $(...), so SCA_BUILD and fail reach the test
build_sca() {
  local out
  SCA_BUILD="$(exec_dir sca)" || exit 1
  cp -r "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/." "${SCA_BUILD}" || fail "copying the checkout"
  out="$(make -C "${SCA_BUILD}" 2>&1)" || { echo "${out}" >&2; fail "building sca"; }
}

# sca, as built by build_sca
sca() {
  bash "${SCA_BUILD}/build/sca.sh" "$@"
}

# reset PIV and make a 9c key that needs the PIN once and never a touch:
# nothing in these tests can touch the key
make_key() {
  yk piv reset -f >/dev/null || fail "piv reset"
  yk piv keys generate -m "${mgmt_key}" -a ECCP256 --pin-policy once --touch-policy never \
    9c /tmp/pub.pem >/dev/null || fail "generating the 9c key"
}

# sign with the 9c key: a self-signed certificate, written to /tmp/cert.pem
sign() {
  yk piv certificates generate -m "${mgmt_key}" -P "${pin}" -s CN=fixture-sign-test 9c /tmp/pub.pem \
    && yk piv certificates export 9c /tmp/cert.pem
}

# sk_flags KEY [COPY] - for a FIDO2 private key file (openssh-key-v1,
# unencrypted), print its application and its flags byte. with COPY, and the
# user-presence flag set, also write a copy of KEY with that flag cleared, which
# signs without a touch. ssh-keygen -K writes every restored key with the flag
# set (sk-usbhid.c: "flags = 0x01; /* XXX handle options? */"), and nothing in
# these tests can touch the key.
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

# sig_flags SIG - print the type and the flags byte of an sk signature (an
# SSHSIG file): the blob's last string is the signature, which is its type,
# the signature itself, then the flags (uint8) and the counter (uint32).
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
