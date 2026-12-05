################################################################################
# yubikey pin and touch policy helpers, shared by 'sca config set' and
# 'sca security_key upload'
#
# the values are the ones yubico-piv-tool accepts on import-key
# (--pin-policy, --touch-policy). they are listed here only.

################################################################################
# check a yubikey pin or touch policy value
#
# parameters
#   setting - yubikey_pin_policy or yubikey_touch_policy
#   value   - the value to check
#
# returns 0 when the value is one yubico-piv-tool accepts on import-key;
# otherwise prints the allowed values ("'never', 'once' and 'always'") and
# returns 1
common_yubikey_policy_check() {
  local setting="$1"
  local value="$2"
  local allowed
  case "$setting" in
    yubikey_pin_policy ) allowed=(never once always) ;;
    yubikey_touch_policy ) allowed=(never always cached) ;;
    * ) return 0 ;;
  esac
  local v
  for v in "${allowed[@]}"; do
    [ "$value" = "$v" ] && return 0
  done
  printf "'%s', '%s' and '%s'" "${allowed[@]}"
  return 1
}
