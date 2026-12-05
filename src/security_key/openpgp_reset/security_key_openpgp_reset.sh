################################################################################
# asks to reset the OpenPGP applet of the key with the given serial, and exits
# unless it is confirmed. at a terminal the serial must be typed, with or
# without --yes. without a terminal, --yes is the confirmation.
#
# parameters
#   serial - the serial of the key to be reset
#   yes    - true when --yes was given
security_key_openpgp_reset_confirm() {
  local serial="$1"
  local yes="$2"
  if [ -t 0 ]; then
    local answer=''
    read -r -p "type the serial ($serial) to reset its OpenPGP applet: " answer
    [ "$answer" = "$serial" ] || \
      error "security_key_openpgp_reset: the serial was not typed. nothing was changed." 1
  elif [ "$yes" = true ]; then
    log_detailed "security_key_openpgp_reset: stdin is not a terminal and --yes was given"
  else
    error "security_key_openpgp_reset: stdin is not a terminal to confirm the "\
"reset on. nothing was changed; rerun with --yes to reset without a terminal." 1
  fi
}
################################################################################
# prints the backup folders under ~/.sca/keys/openpgp that to_card
# --from-backup can load (subkeys.asc or master-and-subkeys.asc) and that hold
# one of the given fingerprints, primary key or subkey, one per line. only
# reads: gpg --show-keys imports nothing.
#
# parameters
#   fpr... - the fingerprints read from the card, upper case
security_key_openpgp_reset_find_backups() {
  local root="$HOME/.sca/keys/openpgp" d file fprs
  [ $# -gt 0 ] || return 0
  for d in "$root"/*/; do
    d=${d%/}
    [ -s "$d/subkeys.asc" ] || [ -s "$d/master-and-subkeys.asc" ] || continue
    fprs=''
    for file in public.asc subkeys.asc master-and-subkeys.asc; do
      [ -s "$d/$file" ] || continue
      fprs+=$(gpg --batch --show-keys --with-colons "$d/$file" 2>/dev/null | \
        awk -F: '$1 == "fpr" { print toupper($10) }')
      fprs+=$'\n'
    done
    log_detailed "security_key_openpgp_reset_find_backups: '$d' holds ${fprs//$'\n'/ }"
    printf '%s\n' "$fprs" | grep -qxF "$(printf '%s\n' "$@")" && printf '%s\n' "$d"
  done
}
################################################################################
# sca security_key openpgp_reset
#
# resets the OpenPGP applet of a yubikey with ykman openpgp reset, which
# deletes its keys and puts its PINs, reset code, retry counters and touch
# policies back to the factory defaults, then prints the steps to set it up
# again. no PIN is needed, read or logged. PIV, FIDO2 and OTP are not touched.
security_key_openpgp_reset() {
  local command=security_key_openpgp_reset
  local yes=false
  local device=''
  local OPTS
  OPTS=$(getopt -o hy --long help,yes,device: -n "sca security_key openpgp_reset" -- "$@") || \
    error "failed parsing options. use sca security_key openpgp_reset -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_openpgp_reset_help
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
"openpgp_reset -h for help. nothing was changed." 1
  security_key_openpgp_need_tools $command ykman gpg gpgconf
  log_detailed "$command: started (yes=$yes, device='$device')"
  local serial
  serial=$(security_key_openpgp_select_device $command "$device") || \
    error "nothing was changed." 1
  log_detailed "$command: acting on the yubikey with serial '$serial'"

  # what will be lost, read before anything changes. the gpg read comes first:
  # ykman can't reach the card while scdaemon holds it. neither read blocks the
  # reset, which is keyed on the serial alone
  local card_fpr
  card_fpr=$(
    security_key_openpgp_select_card $command "$serial" >/dev/null 2>&1 || exit 1
    printf '%s\n' "$security_key_openpgp_card_status" | \
      awk -F: '$1 == "fpr" { print toupper($2) ":" toupper($3) ":" toupper($4); exit }'
  ) || card_fpr=''
  local fpr_read=false sig_fpr='' enc_fpr='' aut_fpr=''
  if [ -n "$card_fpr" ]; then
    fpr_read=true
    IFS=: read -r sig_fpr enc_fpr aut_fpr <<< "$card_fpr"
  fi
  log_detailed "$command: card fingerprints read=$fpr_read: '$card_fpr'"
  gpgconf --kill scdaemon >/dev/null 2>&1
  local openpgp_info
  openpgp_info=$(ykman --device "$serial" openpgp info 2>&1) || \
    openpgp_info="could not read the OpenPGP contents: $openpgp_info"
  # the touch policies other than off, "<key> <policy>" per line, to set again
  local policies touch_set=''
  if policies=$(security_key_openpgp_key_touch_policies "$serial" 2>/dev/null); then
    touch_set=$(printf '%s\n' "$policies" | awk 'NF == 2 && $2 != "off"')
  fi
  log_detailed "$command: touch policies other than off: '${touch_set//$'\n'/; }'"
  {
    echo "this resets the OpenPGP applet of the YubiKey $serial: it deletes every"
    echo "OpenPGP key on it, and puts the PINs, reset code, retry counters and touch"
    echo "policies back to their factory defaults."
    printf '%s\n' "$openpgp_info" | sed 's/^/  /'
    if [ $fpr_read = true ]; then
      echo "the keys on it:"
      echo "  signature key:      ${sig_fpr:-(empty)}"
      echo "  encryption key:     ${enc_fpr:-(empty)}"
      echo "  authentication key: ${aut_fpr:-(empty)}"
    else
      echo "the fingerprints of the keys on it could not be read (gpg --card-status)."
    fi
    echo "the PIV, FIDO2 and OTP applications are not touched. this is not"
    echo "'ykman piv reset', which would delete the sca keys and certificates."
  } >&2
  security_key_openpgp_reset_confirm "$serial" "$yes"

  gpgconf --kill scdaemon >/dev/null 2>&1
  local reset_output
  reset_output=$(ykman --device "$serial" openpgp reset --force 2>&1)
  local reset_result=$?
  log_detailed "$command: ykman openpgp reset exited $reset_result: $reset_output"
  [ $reset_result != 0 ] && \
    error "$command: ykman could not reset the OpenPGP applet of the YubiKey "\
"$serial: ${reset_output:-no output}." 1
  # gpg would otherwise go on with what it read of the card before
  gpgconf --kill scdaemon >/dev/null 2>&1
  echo "the OpenPGP applet of the YubiKey $serial is reset to its factory PINs (user PIN 123456, admin PIN 12345678)."

  echo "next:"
  echo "  sca security_key openpgp_init --device $serial"
  if [ $fpr_read = true ] && [ -z "$sig_fpr$enc_fpr$aut_fpr" ]; then
    log_detailed "$command: finished (serial=$serial, the card held no keys)"
    return 0
  fi
  local wanted=() f
  for f in "$sig_fpr" "$enc_fpr" "$aut_fpr"; do
    [ -n "$f" ] && wanted+=("$f")
  done
  local backups=()
  mapfile -t backups < <(security_key_openpgp_reset_find_backups "${wanted[@]}")
  if [ ${#backups[@]} -ne 0 ]; then
    [ ${#backups[@]} -gt 1 ] && echo "  then one of:"
    local b
    for b in "${backups[@]}"; do
      echo "  sca security_key openpgp_key to_card --from-backup --fingerprint ${b##*/} --device $serial"
      echo "    (backup: $b)"
    done
  else
    echo "no backup of these keys was found under ~/.sca/keys/openpgp: keys generated"
    echo "on the card are lost. with a backup elsewhere:"
    echo "  sca security_key openpgp_key to_card --from-backup --backup-dir DIR --device $serial"
  fi
  echo "  sca security_key openpgp_key use_card --device $serial"
  if [ -n "$touch_set" ]; then
    echo "the touch policies were set before the reset; set them again:"
    local k p
    while read -r k p; do
      case "$p" in
        on|cached )
          echo "  sca security_key openpgp_key touch --device $serial $k $p" ;;
        * )
          echo "  ykman --device $serial openpgp keys set-touch $k $p" ;;
      esac
    done <<< "$touch_set"
  fi
  log_detailed "$command: finished (serial=$serial, backups=${backups[*]})"
}
security_key_openpgp_reset_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
