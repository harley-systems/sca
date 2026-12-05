#!/bin/bash
################################################################################
# report the test key's state and the test image's OS and tool versions; no
# check, no pass or fail. make check-hw runs it first (tests/hw/suite) and
# always prints its output, so every hardware run's log starts with the key's
# state.
#
# it prints labelled sections, '== <name>', in this order: versions, ykman
# info, ykman piv info, ykman openpgp info, ykman otp info, ykman fido info,
# fido credentials, gpg card-status, and counters. a section that can't run
# prints '(not run: <why>)' and the probe goes on. it always exits 0.
#
# it changes nothing on the key: it never resets, generates, imports, deletes
# or sets anything, and never presents a PIV PIN, PUK, management key or
# OpenPGP PIN. the only credential it presents is the FIDO2 PIN, to list the
# FIDO2 credentials, fed on stdin from a mode-600 file (never on a command
# line or in the output), and only when at least 4 retries are left. the
# counters section reads the PIN retry counters at the start and at the end
# and warns when one changed.
#
#   yubikey-fixture run tests/hw/probe.sh "$(git rev-parse origin/main)" 4
#
# the broker can't pass arguments to a test: to see one section, cut it out
# of the output (sed -n '/^== ykman openpgp info$/,/^== /p').
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

umask 077
work="$(exec_dir probe 2>/dev/null)" || work=""
[ -z "${work}" ] || trap 'gpgconf --kill all >/dev/null 2>&1; rm -rf "${work}"' EXIT

# ykman on the test key, with a time limit (ykman, not yk: timeout can't run
# a shell function)
ykt() {
  timeout 30 ykman --device "${YUBIKEY_FIXTURE_SERIAL}" "$@"
}

# section NAME CMD... - print '== NAME', then CMD's output, or why it didn't run
section() {
  local name="$1" out rc
  shift
  echo "== ${name}"
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "(not run: $1 is not in the test image)"
    return
  fi
  out="$("$@" 2>&1)"
  rc=$?
  [ -z "${out}" ] || printf '%s\n' "${out}"
  case "${rc}" in
    0) ;;
    124) echo "(not run: timed out after 30 s)" ;;
    *) echo "(not run: exited ${rc})" ;;
  esac
}

# --- counters: PIN retries, as key=value lines; ? when unreadable

# value TEXT LABEL - the first number after 'LABEL:' in TEXT ("3/3" is 3)
value() {
  printf '%s\n' "$1" | awk -v label="$2" '
    index($0, label ":") == 1 {
      v = substr($0, length(label) + 2)
      if (match(v, /[0-9]+/)) { print substr(v, RSTART, RLENGTH); exit }
    }'
}

fido_retries() {
  printf '%s\n' "$1" | sed -n 's/.*PIN.*[^0-9]\([0-9][0-9]*\) attempt.*/\1/p' | head -n 1
}

# counters - print the counters, one key=value per line
counters() {
  local piv pgp fido v
  piv="$(ykt piv info 2>/dev/null)"
  pgp="$(ykt openpgp info 2>/dev/null)"
  fido="$(ykt fido info 2>/dev/null)"
  v="$(value "${piv}" "PIN tries remaining")"; echo "piv_pin_tries=${v:-?}"
  v="$(value "${piv}" "PUK tries remaining")"; echo "piv_puk_tries=${v:-?}"
  v="$(value "${pgp}" "PIN tries remaining")"; echo "openpgp_pin_tries=${v:-?}"
  v="$(value "${pgp}" "Reset code tries remaining")"; echo "openpgp_reset_code_tries=${v:-?}"
  v="$(value "${pgp}" "Admin PIN tries remaining")"; echo "openpgp_admin_pin_tries=${v:-?}"
  v="$(fido_retries "${fido}")"; echo "fido_pin_retries=${v:-?}"
}

counters_start="$(counters)"

# --- versions
echo "== versions"
os="$( (. /etc/os-release && echo "${PRETTY_NAME}") 2>/dev/null)"
echo "os: ${os:-unknown}"
for cmd in "ykman --version" "gpg --version" "ssh -V" "openssl version"; do
  read -ra words <<<"${cmd}"
  if command -v "${words[0]}" >/dev/null 2>&1; then
    "${words[@]}" 2>&1 | head -n 1
  else
    echo "${words[0]}: not installed"
  fi
done
for pkg in yubikey-manager gnupg scdaemon openssh-client openssl opensc ykcs11 pcscd \
    libengine-pkcs11-openssl pkcs11-provider; do
  # a removed package keeps a line, with no version: only 'installed' counts
  dpkg-query -W -f '${db:Status-Status} ${Package} ${Version}\n' "${pkg}" 2>/dev/null \
    | sed -n 's/^installed //p' | grep . || echo "${pkg}: not installed"
done

# --- ykman
section "ykman info" ykt info
section "ykman piv info" ykt piv info
section "ykman openpgp info" ykt openpgp info
section "ykman otp info" ykt otp info
section "ykman fido info" ykt fido info

# --- fido credentials: needs the FIDO2 PIN (fido2_pin in tests/hw/lib.sh). a
# lockout takes a reset, and a reset takes a touch: never spend the last tries
fido_credentials=""
echo "== fido credentials"
fido_info="$(ykt fido info 2>&1)"
fido_before="$(fido_retries "${fido_info}")"
if [ -z "${work}" ]; then
  echo "(not run: no folder under /state for the PIN file)"
elif printf '%s\n' "${fido_info}" | grep -qiE 'PIN.*not set'; then
  echo "(not run: no FIDO2 PIN is set)"
elif [ -z "${fido_before}" ]; then
  echo "(not run: no 'N attempt(s) remaining' for the PIN in ykman fido info)"
elif [ "${fido_before}" -lt 4 ]; then
  echo "(not run: only ${fido_before} FIDO2 PIN retries are left, at least 4 needed)"
else
  printf '%s\n' "${fido2_pin}" > "${work}/pin"
  # without --pin, ykman reads the PIN from stdin when there is no terminal;
  # its prompt goes to stderr, shown only when the listing fails
  creds="$(ykt fido credentials list <"${work}/pin" 2>"${work}/creds.err")"
  rc=$?
  rm -f "${work}/pin"
  if [ "${rc}" -eq 0 ]; then
    [ -z "${creds}" ] || printf '%s\n' "${creds}"
    # ykman 5 prints a header line, older ones don't
    fido_credentials="$(printf '%s\n' "${creds}" | grep -v '^Credential ID' | grep -c .)"
    echo "credentials: ${fido_credentials}"
  elif [ "${rc}" -eq 124 ]; then
    echo "(not run: ykman waited for the PIN on a terminal)"
  else
    # the prompt has no newline: drop it, keep ykman's message
    sed 's/^Enter your PIN: //' "${work}/creds.err"
    echo "(not run: ykman fido credentials list exited ${rc})"
  fi
fi

# --- gpg, in a home of its own. scdaemon reaches the key through the
# container's pcscd, sharing it; it is killed afterwards so it doesn't hold the
# card for ykman or the next test
echo "== gpg card-status"
if ! command -v gpg >/dev/null 2>&1; then
  echo "(not run: gpg is not in the test image)"
elif [ -z "${work}" ]; then
  echo "(not run: no folder under /state for a gpg home)"
else
  export GNUPGHOME="${work}/gnupg"
  mkdir -m 700 "${GNUPGHOME}"
  printf 'disable-ccid\npcsc-shared\n' > "${GNUPGHOME}/scdaemon.conf"
  out="$(timeout 30 gpg --batch --card-status --with-colons 2>&1)"
  rc=$?
  [ -z "${out}" ] || printf '%s\n' "${out}"
  [ "${rc}" -eq 0 ] || echo "(not run: gpg --card-status exited ${rc})"
  gpgconf --kill all >/dev/null 2>&1
fi

# --- counters, at the start and now
echo "== counters"
counters_end="$(counters)"
[ -z "${fido_credentials}" ] || counters_end+=$'\n'"fido_credentials=${fido_credentials}"
echo "at start:"
printf '%s\n' "${counters_start}"
echo "at end:"
printf '%s\n' "${counters_end}"
while IFS='=' read -r key before; do
  after="$(sed -n "s/^${key}=//p" <<<"${counters_end}")"
  [ "${before}" != "${after}" ] || continue
  if [ "${key}" = fido_pin_retries ] && [ "${after}" = 8 ] && [ -n "${fido_credentials}" ]; then
    echo "note: ${key} went from ${before} to 8: the right FIDO2 PIN resets it"
  else
    echo "WARNING: ${key} changed from ${before} to ${after}"
  fi
done <<<"${counters_start}"

exit 0
