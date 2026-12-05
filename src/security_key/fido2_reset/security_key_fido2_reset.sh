################################################################################
# asks to reset the FIDO2 application of the given key, and exits unless it is
# confirmed. at a terminal the serial must be typed (the word reset for a key
# without a serial), with or without --yes. without a terminal, --yes is the
# confirmation.
#
# parameters
#   serial - the serial of the key to be reset, or empty when it has none
#   yes    - true when --yes was given
security_key_fido2_reset_confirm() {
  local serial="$1"
  local yes="$2"
  if [ -t 0 ]; then
    local answer='' expected="$serial" what="the serial ($serial)"
    if [ -z "$serial" ]; then
      expected=reset
      what="'reset'"
    fi
    read -r -p "type $what to reset its FIDO2 application: " answer
    [ "$answer" = "$expected" ] || \
      error "security_key_fido2_reset: $what was not typed. nothing was changed." 1
  elif [ "$yes" = true ]; then
    log_detailed "security_key_fido2_reset: stdin is not a terminal and --yes was given"
  else
    error "security_key_fido2_reset: stdin is not a terminal to confirm the "\
"reset on. nothing was changed; rerun with --yes to reset without a terminal." 1
  fi
}
################################################################################
# sca security_key fido2_reset
#
# resets the FIDO2 application of a yubikey with ykman fido reset, which
# deletes every passkey and FIDO2 SSH key made on it and its FIDO2 PIN, then
# prints the steps to set it up again. no PIN is needed, read or logged. PIV,
# OpenPGP and OTP are not touched.
#
# the key accepts a reset only within seconds of being plugged in, and with a
# touch. ykman asks for the re-plug, waits for the key and sends the reset in
# time, so sca hands it the terminal rather than waiting for the key itself.
# ykman resets over USB only with one YubiKey connected: sca refuses before
# asking, rather than have ykman fail once the serial was typed.
security_key_fido2_reset() {
  local command=security_key_fido2_reset
  local yes=false
  local device=''
  local OPTS
  OPTS=$(getopt -o hy --long help,yes,device: -n "sca security_key fido2_reset" -- "$@") || \
    error "failed parsing options. use sca security_key fido2_reset -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_fido2_reset_help
        return
      ;;
      -y | --yes )
        yes=true
        shift
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      -- )
        shift
        break
      ;;
      * )
        break
      ;;
    esac
  done
  [ $# -gt 0 ] && error "$command: unexpected argument '$1'. use sca security_key "\
"fido2_reset -h for help. nothing was changed." 1
  command -v ykman >/dev/null 2>&1 || \
    error "$command: ykman not found. on Ubuntu/Debian sca install --fido2 "\
"installs it." 1
  log_detailed "$command: started (yes=$yes, device='$device')"
  local serial
  serial=$(security_key_ykman_select_device $command "$device") || \
    error "nothing was changed." 1
  local ykman_device=() key_name='the YubiKey'
  if [ -n "$serial" ]; then
    ykman_device=(--device "$serial")
    key_name="the YubiKey $serial"
  fi
  log_detailed "$command: acting on the yubikey with serial '$serial'"

  local devices
  devices=$(ykman list </dev/null 2>/dev/null | awk 'NF' | wc -l | tr -d ' ')
  if [ "$devices" -gt 1 ]; then
    local serials
    serials=$(ykman list --serials </dev/null 2>/dev/null | \
      awk 'NF { printf "%s%s", sep, $1; sep=", " }')
    error "$command: $devices YubiKeys are attached (serials: ${serials:-none}), "\
"and ykman resets FIDO2 only with one YubiKey connected. unplug the other "\
"YubiKeys and retry. nothing was changed." 1
  fi

  # what will be lost, read before anything changes. a failed read doesn't
  # block the reset, which is what recovers a key in a bad state
  local fido_info
  fido_info=$(ykman "${ykman_device[@]}" fido info 2>&1) || \
    fido_info="could not read the FIDO2 state ('ykman fido info'): $fido_info"
  local ssh_keys=() f
  local nullglob_was
  nullglob_was=$(shopt -p nullglob)
  shopt -s nullglob
  for f in "$HOME"/.ssh/id_*_sk*; do
    [[ "$f" == *.pub ]] || ssh_keys+=("$f")
  done
  $nullglob_was
  log_detailed "$command: ssh key files: ${ssh_keys[*]}"
  {
    echo "this resets the FIDO2 application of $key_name: it deletes every passkey"
    echo "and every resident and non-resident FIDO2 SSH key made on it, and its FIDO2"
    echo "PIN. websites and servers that know those keys must be set up again."
    printf '%s\n' "$fido_info" | sed 's/^/  /'
    echo "the FIDO2 SSH key files in ~/.ssh possibly made on it (FIDO2 keys can't be"
    echo "matched to a serial), which stop working if they were:"
    if [ ${#ssh_keys[@]} -eq 0 ]; then
      echo "  none found"
    else
      printf '  %s\n' "${ssh_keys[@]}"
    fi
    echo "the PIV application (the sca keys and certificates), OpenPGP and OTP are not"
    echo "touched. this is not 'ykman piv reset', which would delete the sca keys."
  } >&2
  security_key_fido2_reset_confirm "$serial" "$yes"

  echo "when ykman asks, unplug the key and plug it back in (or lift it off the" >&2
  echo "NFC reader and put it back), then touch it while it blinks: the reset must" >&2
  echo "be confirmed within a few seconds of plugging it in." >&2
  log_detailed "$command: ykman ${ykman_device[*]} fido reset --force"
  # ykman's prompts are shown as they come, and kept for the error message.
  # not tee /dev/stderr: reopening stderr would truncate it when it is a file
  local reset_output reset_result line
  reset_output=$(set -o pipefail; ykman "${ykman_device[@]}" fido reset --force 2>&1 | \
    while IFS= read -r line || [ -n "$line" ]; do
      printf '%s\n' "$line" >&2
      printf '%s\n' "$line"
    done)
  reset_result=$?
  log_detailed "$command: ykman fido reset exited $reset_result: $reset_output"
  if [ $reset_result != 0 ]; then
    local message
    message=$(printf '%s\n' "$reset_output" | sed -e 's/^Error: //' -e 's/\.$//' | \
      awk 'NF' | tail -n 1)
    error "$command: ykman could not reset the FIDO2 application of $key_name: "\
"${message:-no output}. nothing was changed." 1
  fi

  echo "the FIDO2 application of $key_name is reset: no passkeys, no FIDO2 SSH keys"
  echo "and no FIDO2 PIN are on it."
  echo "next:"
  echo "  sca security_key fido2_init${serial:+ --device $serial}"
  echo "    to set a FIDO2 PIN"
  echo "  sca security_key fido2_ssh create"
  echo "    for a new FIDO2 SSH key, then replace the old public key on the servers"
  echo "  sca security_key fido2_git"
  echo "    to set up Git signing again, if it signed with a FIDO2 SSH key"
  echo "  register the key again on the websites that used it as a passkey"
  log_detailed "$command: finished (serial=$serial)"
}
security_key_fido2_reset_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
