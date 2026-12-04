#!/bin/bash
# security_key_random_digits and security_key_random_hex make the pin, puk and
# management key that init and unblock_pin set on the key. every value must
# have its exact length and charset, and every digit -- the first one too --
# must be uniform: the old hexdump '%u' generator made a pin start with '1'
# 43% of the time.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"
# shellcheck source=src/security_key/security_key.sh
. "$(dirname "$0")/../src/security_key/security_key.sh"

# --- length and charset; the digits are counted for the frequency checks
digit_counts=(0 0 0 0 0 0 0 0 0 0)
first_counts=(0 0 0 0 0 0 0 0 0 0)
pins=5000
bad=0
for ((n = 0; n < pins; n++)); do
  value=$(security_key_random_digits 6)
  if [[ ! "$value" =~ ^[0-9]{6}$ ]]; then
    bad=$((bad + 1))
    continue
  fi
  first_counts[${value:0:1}]=$((first_counts[${value:0:1}] + 1))
  for ((i = 0; i < 6; i++)); do
    digit_counts[${value:i:1}]=$((digit_counts[${value:i:1}] + 1))
  done
done
assert_eq 0 "$bad" "pins that are not 6 digits"
bad=0
for ((n = 0; n < 1000; n++)); do
  [[ "$(security_key_random_digits 8)" =~ ^[0-9]{8}$ ]] || bad=$((bad + 1))
done
assert_eq 0 "$bad" "puks that are not 8 digits"
bad=0
for ((n = 0; n < 300; n++)); do
  [[ "$(security_key_random_hex 48)" =~ ^[0-9A-F]{48}$ ]] || bad=$((bad + 1))
done
assert_eq 0 "$bad" "management keys that are not 48 uppercase hex characters"

# --- uniformity: every digit is 7-13% of the total (expected 10%). over 30 000
# digits that is ~25 standard deviations, and over 5 000 first digits ~7, so
# neither can fail by chance.
# check_uniform NAME TOTAL COUNT...
check_uniform() {
  local name=$1 total=$2 d=0 count
  shift 2
  for count in "$@"; do
    if [ $((count * 100)) -lt $((total * 7)) ] || [ $((count * 100)) -gt $((total * 13)) ]; then
      fail "$name: digit $d is $count of $total, not within 7-13%"
    fi
    d=$((d + 1))
  done
}
check_uniform "all digits" $((pins * 6)) "${digit_counts[@]}"
check_uniform "first digit" "$pins" "${first_counts[@]}"

# --- od fails: nothing is printed, the helper fails and does not hang. the
# helpers run in a child bash so that timeout can stop them.
export -f security_key_random_digits security_key_random_hex
od() { return 1; }
export -f od
for helper in "security_key_random_digits 6" "security_key_random_hex 48"; do
  output=$(timeout 10 bash -c "$helper")
  assert_eq 1 "$?" "$helper fails when od fails"
  assert_eq "" "$output" "$helper prints nothing when od fails"
done
# od prints nothing (an empty /dev/urandom): no endless loop
od() { return 0; }
export -f od
for helper in "security_key_random_digits 6" "security_key_random_hex 48"; do
  output=$(timeout 10 bash -c "$helper")
  assert_eq 1 "$?" "$helper fails when od reads nothing"
  assert_eq "" "$output" "$helper prints nothing when od reads nothing"
done
unset -f od

test_done
