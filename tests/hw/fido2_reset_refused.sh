#!/bin/bash
################################################################################
# on a real yubikey: sca security_key fido2_reset without a terminal and
# without --yes refuses, with nothing changed, after showing the key's serial
# and its real 'ykman fido info'. it NEVER resets FIDO2: --yes is never given,
# and ykman is wrapped in a shim that refuses 'fido reset', so a reset that
# went through anyway would fail here instead of deleting the ssh:sca-hwtest
# credential. a real reset needs a re-plug and a touch, and is not tested.
#
#   yubikey-fixture run tests/hw/fido2_reset_refused.sh "$(git rev-parse HEAD)" 4

# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

serial="${YUBIKEY_FIXTURE_SERIAL}"
echo "ykman: $(ykman --version 2>&1 | head -n 1)"
real_ykman="$(command -v ykman)" || fail "ykman not found"

build_sca
work="$(exec_dir fido2_reset)" || exit 1
export HOME="${work}/home"
mkdir -p "${HOME}/.ssh" "${work}/bin"
touch "${HOME}/.ssh/id_ed25519_sk" "${HOME}/.ssh/id_ed25519_sk.pub"

# the ykman shim: argv to a log, then the real ykman, but never a fido reset
cat > "${work}/bin/ykman" <<EOF
#!/bin/bash
printf '%s\n' "\$*" >> "${work}/argv.log"
case " \$* " in
  *" fido reset "* ) echo "the test shim refuses fido reset" >&2; exit 99 ;;
esac
exec "${real_ykman}" "\$@"
EOF
chmod 700 "${work}/bin/ykman"
export PATH="${work}/bin:${PATH}"
[ "$(command -v ykman)" = "${work}/bin/ykman" ] || fail "the ykman shim is not first on PATH"

before="$(yk fido info 2>&1)" || fail "ykman fido info: ${before}"
echo "before: ${before//$'\n'/; }"

output="$(sca security_key fido2_reset --device "${serial}" 2>&1 </dev/null)"
rc=$?
echo "${output}"
[ "${rc}" = 1 ] || fail "fido2_reset without --yes exited ${rc}, not 1"
[[ "${output}" == *"nothing was changed; rerun with --yes"* ]] || fail "no refusal message"
[[ "${output}" == *"FIDO2 application of the YubiKey ${serial}"* ]] || fail "the serial is not shown"
while IFS= read -r line; do
  [ -n "${line}" ] || continue
  [[ "${output}" == *"  ${line}"* ]] || fail "the warning lacks the fido info line '${line}'"
done <<< "${before}"
[[ "${output}" == *"  ${HOME}/.ssh/id_ed25519_sk"$'\n'* ]] || fail "the ~/.ssh key file is not listed"
grep -q 'fido reset' "${work}/argv.log" && fail "ykman fido reset was called: $(cat "${work}/argv.log")"

after="$(yk fido info 2>&1)" || fail "ykman fido info after: ${after}"
[ "${after}" = "${before}" ] || fail "ykman fido info changed: '${before}' -> '${after}'"
echo "ok: refused without --yes, the key's FIDO2 state unchanged"
echo "all checks passed"
