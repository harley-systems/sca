#!/bin/bash
# security_key verify signs with the mechanism that fits the entity's key
# algorithm: RSA-PKCS for rsa, ECDSA-SHA256 for ec-p256 and ECDSA-SHA384 for
# ec-p384. an algorithm a yubikey can't hold is refused before the pin is
# asked for or the key is touched.
#
# the tools it calls are stubbed as exported shell functions, as in
# test_exit_status.sh.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# one yubikey in reader 0
opensc-tool() {
  if [ "$1" = "--info" ]; then
    echo "OpenSC 0.23.0 [gcc  12.2.0]"
    return 0
  fi
  [ "$1" = "--list-readers" ] || return 1
  printf 'Nr.  Card  Features  Name\n'
  printf '0    Yes             Yubico YubiKey OTP+FIDO+CCID 00 00\n'
}
ykman() {
  echo "Serial number: 5414483"
}
# records the mechanism in $HOME/mechanism, and signs by writing a non-empty
# file to the -o argument
pkcs11-tool() {
  : > "$HOME/mechanism"
  while [ $# -gt 0 ]; do
    [ "$1" = "--mechanism" ] && printf '%s' "$2" > "$HOME/mechanism"
    [ "$1" = "-o" ] && printf 'signature' > "$2"
    shift
  done
  return 0
}
export -f opensc-tool ykman pkcs11-tool

config="$HOME/.sca/config/sca.config"
sca config create all >/dev/null 2>&1 || fail "config create all"
# a module file where the config says it is, so verify needs no real ykcs11
echo "ykcs11_module=${HOME}/libykcs11.so" >> "${config}"
touch "$HOME/libykcs11.so"

# set_algo ENTITY ALGO - set ENTITY's algorithm in the config; an empty ALGO
# removes the line, as in a config from before *_algo
set_algo() {
  sed -i "/^export $1_algo_default=/d" "${config}"
  [ -n "$2" ] && echo "export $1_algo_default=$2" >> "${config}"
}

# verify_mechanism ENTITY - run verify on ENTITY, which must succeed, and print
# the mechanism it signed with
verify_mechanism() {
  rm -f "$HOME/mechanism"
  sca security_key verify "$1" <<< 123456 > "$HOME/verify.out" 2>&1 \
    || fail "verify $1 failed: $(cat "$HOME/verify.out")"
  grep -q "SUCCESS:" "$HOME/verify.out" \
    || fail "verify $1 has no SUCCESS: line: $(cat "$HOME/verify.out")"
  cat "$HOME/mechanism" 2>/dev/null
}

# the defaults: ec-p384 for the ca and sub-ca, ec-p256 for the user
assert_eq ECDSA-SHA384 "$(verify_mechanism ca)" "mechanism for the default ca"
assert_eq ECDSA-SHA384 "$(verify_mechanism subca)" "mechanism for the default sub-ca"
assert_eq ECDSA-SHA256 "$(verify_mechanism user)" "mechanism for the default user"

set_algo subca rsa
assert_eq RSA-PKCS "$(verify_mechanism subca)" "mechanism for rsa"
set_algo subca ''
assert_eq RSA-PKCS "$(verify_mechanism subca)" "mechanism for a config without subca_algo"
set_algo subca EC-P256
assert_eq ECDSA-SHA256 "$(verify_mechanism subca)" "mechanism for ec-p256"
set_algo subca ec-p384
assert_eq ECDSA-SHA384 "$(verify_mechanism subca)" "mechanism for ec-p384"

# a key a yubikey can't hold is refused, without signing
set_algo subca ed25519
rm -f "$HOME/mechanism"
output=$(sca security_key verify subca <<< 123456 2>&1)
status=$?
assert_eq 1 "${status}" "exit status of verify on an ed25519 sub-ca"
[[ "$output" == *"key algorithm is 'ed25519'"* ]] \
  || fail "verify on an ed25519 sub-ca does not name the algorithm: $output"
[ -e "$HOME/mechanism" ] && fail "verify on an ed25519 sub-ca called pkcs11-tool"

test_done
