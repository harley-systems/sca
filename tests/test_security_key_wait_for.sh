#!/bin/bash
# security_key wait_for: with no one to insert a key it must give up and fail,
# not wait forever; with the right key attached it must return at once.
#
# the reader tools are stubbed as exported shell functions, as in
# test_security_key_init.sh. STUB_SERIAL is the serial of the key in reader 0;
# empty means no card at all, '-' a card whose serial can not be read.
# STUB_SERIALS, when set, lists one serial per reader instead (reader 0, 1, ...).
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

opensc-tool() {
  [ "$1" = "--list-readers" ] || return 1
  printf 'Nr.  Card  Features  Name\n'
  if [ -n "${STUB_SERIALS:-}" ]; then
    local n=0 _
    for _ in $STUB_SERIALS; do
      printf '%s    Yes             Yubico YubiKey OTP+FIDO+CCID %02d 00\n' "$n" "$n"
      n=$((n + 1))
    done
  elif [ -n "${STUB_SERIAL:-}" ]; then
    printf '0    Yes             Yubico YubiKey OTP+FIDO+CCID 00 00\n'
  else
    printf '0    No              Yubico YubiKey OTP+FIDO+CCID 00 00\n'
  fi
}
ykman() {
  if [ -n "${STUB_SERIALS:-}" ]; then
    # ykman --reader NAME info: the serial of the reader whose name ends in NN 00
    local -a serials
    read -r -a serials <<< "$STUB_SERIALS"
    local reader_name=$2 n
    n=${reader_name% 00}
    n=${n##* }
    echo "Serial number: ${serials[10#$n]}"
    return
  fi
  [ "${STUB_SERIAL:-}" = "-" ] && return 1
  echo "Serial number: ${STUB_SERIAL}"
}
export -f opensc-tool ykman
unset security_key_wait_timeout

sca config create all >/dev/null 2>&1 || fail "config create all"
# the default config sets no serial, so one is configured for subca here
right_serial=5414483
sca config set subca security_key_id "$right_serial" >/dev/null 2>&1 || \
  fail "config set subca security_key_id"

# run_wait ARGS... - run wait_for with stdin closed; sets status, out, err and
# elapsed (whole seconds)
run_wait() {
  local start=$SECONDS
  out=$(sca security_key wait_for "$@" </dev/null 2>"$HOME/err")
  status=$?
  elapsed=$((SECONDS - start))
  err=$(cat "$HOME/err")
}

# assert_within LOW HIGH MESSAGE - elapsed is between LOW and HIGH seconds
assert_within() {
  if [ "$elapsed" -lt "$1" ] || [ "$elapsed" -gt "$2" ]; then
    fail "$3: took ${elapsed}s, expected $1-$2s"
  fi
}

assert_contains() {
  [[ "$1" == *"$2"* ]] || fail "$3: '$2' not in '$1'"
}

# --- no key, --timeout 2: fails within the limit, says what to do, no stdout
export STUB_SERIAL=''
run_wait --timeout 2 subca
[ "$status" -ne 0 ] || fail "no key, --timeout 2: expected failure"
assert_within 2 4 "no key, --timeout 2"
assert_eq '' "$out" "no key: nothing on stdout"
assert_contains "$err" "'subca'" "no key: names the entity"
assert_contains "$err" "serial $right_serial" "no key: names the awaited serial"
assert_contains "$err" "attached: none" "no key: says none was attached"
assert_contains "$err" "--device SERIAL" "no key: points to --device"
assert_contains "$err" "subca_use_security_key=false" "no key: points to use_security_key"

# --- no key, nothing set, stdin not a terminal: the 10 second default
run_wait subca
[ "$status" -ne 0 ] || fail "no key, default: expected failure"
assert_within 10 12 "no key, default limit"
assert_contains "$err" "within 10 s" "no key, default: names the limit"

# --- security_key_wait_timeout is honoured, and --timeout wins over it
security_key_wait_timeout=1 run_wait subca
[ "$status" -ne 0 ] || fail "security_key_wait_timeout=1: expected failure"
assert_within 1 3 "security_key_wait_timeout=1"
security_key_wait_timeout=30 run_wait --timeout 1 subca
[ "$status" -ne 0 ] || fail "--timeout over the variable: expected failure"
assert_within 1 3 "--timeout wins over security_key_wait_timeout"

# --- a key with another serial times out, and is named as attached
export STUB_SERIAL=12345678
run_wait --timeout 1 subca
[ "$status" -ne 0 ] || fail "wrong serial: expected failure"
assert_within 1 3 "wrong serial"
assert_contains "$err" "attached: 12345678." "wrong serial: names the attached serial"
assert_contains "$err" "sca config set subca security_key_id" "wrong serial: timeout points to config set"
assert_contains "$err" "detected insertion of a security key with serial 12345678," \
  "wrong serial: the insertion message names the attached serial"
assert_contains "$err" "($right_serial)" "wrong serial: the insertion message names the configured serial"

# --- --device names the awaited serial in the message
run_wait --timeout 1 --device 87654321 subca
assert_contains "$err" "serial 87654321" "--device: names the asked-for serial"
assert_contains "$err" "asked for with --device (87654321)" "--device: the insertion message names it"
[[ "$err" == *"use an attached key from now on"* ]] && \
  fail "--device: timeout points to config set: '$err'"

# --- a card whose serial can not be read is mentioned
export STUB_SERIAL=-
run_wait --timeout 1 subca
[ "$status" -ne 0 ] || fail "unreadable card: expected failure"
assert_contains "$err" "could not be read)" "unreadable card: mentioned in the error"

# --- the right key returns at once, with and without a limit
export STUB_SERIAL=$right_serial
run_wait subca
assert_eq 0 "$status" "right serial: exit status"
assert_eq 0 "$out" "right serial: reader number"
assert_within 0 1 "right serial, no limit set"
run_wait --timeout 2 subca
assert_eq 0 "$status" "right serial, --timeout 2: exit status"
assert_eq 0 "$out" "right serial, --timeout 2: reader number"
assert_within 0 1 "right serial, --timeout 2"
security_key_wait_timeout=0 run_wait subca
assert_eq 0 "$status" "right serial, security_key_wait_timeout=0: exit status"

# --- invalid values fail at once
for value in abc -1 1.5 ''; do
  run_wait --timeout "$value" subca
  assert_eq 1 "$status" "--timeout '$value': exit status"
  assert_within 0 1 "--timeout '$value': fails at once"
  assert_contains "$err" "--timeout" "--timeout '$value': names the option"
done
security_key_wait_timeout=abc run_wait subca
assert_eq 1 "$status" "security_key_wait_timeout=abc: exit status"
assert_contains "$err" "security_key_wait_timeout" "security_key_wait_timeout=abc: names the variable"

# --- the configured serial is matched exactly, never as a prefix: with keys
# 12345678 and 1234567 attached (in either order), 1234567 picks its own reader
export STUB_SERIAL=''
export subca_security_key_id=1234567
export STUB_SERIALS="12345678 1234567"
run_wait --timeout 2 subca
assert_eq 0 "$status" "1234567 of two: exit status"
assert_eq 1 "$out" "1234567 of two: the reader of 1234567, not of 12345678"
assert_within 0 1 "1234567 of two: returns at once"
[[ "$err" == *"different than the one configured"* ]] && \
  fail "1234567 of two: warned of a different serial"
export STUB_SERIALS="1234567 12345678"
run_wait --timeout 2 subca
assert_eq 0 "$status" "1234567 of two, reversed: exit status"
assert_eq 0 "$out" "1234567 of two, reversed: the reader of 1234567"

# --- a shorter configured serial matches neither key, and times out
export STUB_SERIALS="12345678 1234567"
export subca_security_key_id=1234
run_wait --timeout 1 subca
[ "$status" -ne 0 ] || fail "1234 of two: expected failure"
assert_eq '' "$out" "1234 of two: nothing on stdout"
assert_within 1 3 "1234 of two"
assert_contains "$err" "attached: 12345678, 1234567." "1234 of two: names both serials"

# --- a longer configured serial does not match a shorter one either
export STUB_SERIALS="1234567"
export subca_security_key_id=12345678
run_wait --timeout 1 subca
[ "$status" -ne 0 ] || fail "12345678 vs 1234567: expected failure"
assert_eq '' "$out" "12345678 vs 1234567: nothing on stdout"

# --- with no serial configured, the only key attached is used, and two are
# refused. the conventions put the default in place of an empty value, so the
# empty one is set at the end of sca.conventions.
cp "$HOME/.sca/config/sca.conventions" "$HOME/sca.conventions.saved"
echo "export subca_security_key_id=" >> "$HOME/.sca/config/sca.conventions"
unset subca_security_key_id
export STUB_SERIALS="12345678"
run_wait --timeout 1 subca
assert_eq 0 "$status" "none configured, one key: exit status"
assert_eq 0 "$out" "none configured, one key: its reader"
export STUB_SERIALS="12345678 1234567"
run_wait --timeout 1 subca
[ "$status" -ne 0 ] || fail "none configured, two keys: expected failure"
assert_contains "$err" "more than one security key" "none configured, two keys: refused"
assert_contains "$err" "sca config set subca security_key_id SERIAL" "none configured, two keys: points to config set"
cp "$HOME/sca.conventions.saved" "$HOME/.sca/config/sca.conventions"

# --- a configured id that is not a serial fails at once and says how to fix it
for value in abc 12-34x 4C-35-1D; do
  subca_security_key_id=$value run_wait --timeout 5 subca
  assert_eq 1 "$status" "yubikey id '$value': exit status"
  assert_eq '' "$out" "yubikey id '$value': nothing on stdout"
  assert_within 0 1 "yubikey id '$value': fails at once"
  assert_contains "$err" "'subca_security_key_id' is '$value'" "yubikey id '$value': names the setting"
  assert_contains "$err" "sca config set subca security_key_id" "yubikey id '$value': points to config set"
  assert_contains "$err" "--device SERIAL" "yubikey id '$value': points to --device"
done
# --device is not checked: it is matched exactly as given
subca_security_key_id=abc run_wait --timeout 1 --device 12345678 subca
assert_eq 0 "$status" "--device with a bad configured id: exit status"
assert_eq 0 "$out" "--device with a bad configured id: the reader asked for"

# --- other cards (no type, as service has by default) take the opensc hex form
service_security_key_id=12-34x run_wait --timeout 5 service
assert_eq 1 "$status" "service id '12-34x': exit status"
assert_within 0 1 "service id '12-34x': fails at once"
assert_contains "$err" "'service_security_key_id' is '12-34x'" "service id '12-34x': names the setting"
service_security_key_id=4C-35-1D-D2-5B-DE run_wait --timeout 1 service
assert_within 1 3 "service id '4C-35-1D-D2-5B-DE': accepted and waited on"
assert_contains "$err" "serial 4C-35-1D-D2-5B-DE" "service id '4C-35-1D-D2-5B-DE': waited for"
unset STUB_SERIALS

# --- a caller stops when wait_for gives up, rather than signing on with an
# empty reader number: create crt with a key-backed subca and no key attached
export STUB_SERIAL=''
# subca is on a yubikey, so create crt signs through the ykcs11 module
echo "export ykcs11_module=$HOME/stub-module.so" >> "$HOME/.sca/config/sca.config"
touch "$HOME/stub-module.so"
openssl() {
  [[ " $* " == *" -engine "* ]] && echo "openssl signed" >&2
  command openssl "$@"
}
export -f openssl
start=$SECONDS
err=$(security_key_wait_timeout=1 sca create crt service </dev/null 2>&1 >/dev/null)
status=$?
elapsed=$((SECONDS - start))
[ "$status" -ne 0 ] || fail "create crt, no key: expected failure"
assert_within 1 3 "create crt, no key"
assert_contains "$err" "no security key for 'subca'" "create crt, no key: wait_for's error"
[[ "$err" == *"openssl signed"* ]] && fail "create crt, no key: ran on past wait_for"

test_done
