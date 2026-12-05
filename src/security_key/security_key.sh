################################################################################
# manage hardware tokens
security_key() {
  # Check for help flag - don't use getopt since sub-commands have their own options
  case "$1" in
    -h | --help )
      security_key_help
      return
      ;;
  esac

  local security_key_command=$1
  shift
  log_detailed "security_key: start (security_key_command=${security_key_command})"
  local rc=0
  case "$security_key_command" in
    change_pin|fido2_credentials|fido2_git|fido2_init|fido2_login|fido2_reset|fido2_ssh|get_crt|id|info|init|oath|openpgp_change_pin|openpgp_git|openpgp_init|openpgp_key|openpgp_reset|openpgp_ssh|openpgp_unblock_pin|otp_chalresp|piv_ssh|reset|unblock_pin|upload|verify|wait_for )
      security_key_"$security_key_command" "$@"
      rc=$?
      ;;
    *)
      read -r -d '' message <<- ____EOM
invalid value '$security_key_command' for security_key_command (first) argument.
supported values are 'change_pin', 'fido2_credentials', 'fido2_git', 'fido2_init',
'fido2_login', 'fido2_reset', 'fido2_ssh', 'get_crt', 'id', 'info', 'init', 'oath',
'openpgp_change_pin', 'openpgp_git', 'openpgp_init', 'openpgp_key', 'openpgp_reset',
'openpgp_ssh', 'openpgp_unblock_pin', 'otp_chalresp', 'piv_ssh', 'reset', 'unblock_pin',
'upload', 'verify', and 'wait_for'.
use sca security_key -h for help.
____EOM
      error "$message" 1
      ;;
  esac

  log_detailed "security_key: finished (security_key_command=${security_key_command}, rc=${rc})"
  return $rc
}
security_key_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
###############################################################################
# for given yubikey slot id, the function will return it's corresponding
# pkcs11 slot number
#
# parameters
#   yubikey_slot_id       - single byte hex number
#                            "9a", "9c", "9d", "9e", "82",
#                            "83", "84", "85", "86", "87", "88",
#                            "89", "8a", "8b", "8c", "8d", "8e",
#                            "8f", "90", "91", "92", "93", "94",
#                            "95", "f9")
# 9a is for PIV Authentication
# 9c is for Digital Signature (PIN always checked)
# 9d is for Key Management
# 9e is for Card Authentication (PIN never checked)
# 82-95 is for Retired Key Management
# f9 is for Attestation
# mapping between pkcs slot number and yubico slot number
# 0  - ??
# 1  - 9e
# 2  - 9c
# 3  - ??
# ----------- from 4 and above, yubikey slot is derived from id as: 0x81 + id
# 4  - 82
# 5  - 83
# ...
# 23 - 95
# 24 - f9 ??
map_yubikey_slot_id_to_pkcs11_slot_number () {
  local yubikey_slot_id=$1
  local pkcs11_slot_number=0
  case "$yubikey_slot_id" in
    "9a" | "9A" )
      pkcs11_slot_number="00"
    ;;
    "9c" | "9C" )
      pkcs11_slot_number="02"
    ;;
    "9d" | "9D" )
      pkcs11_slot_number="03"
    ;;
    "9e" | "9E" )
      pkcs11_slot_number="01"
    ;;
    "82" )
      pkcs11_slot_number="04"
    ;;
    "83" )
      pkcs11_slot_number="05"
    ;;
    "84" )
      pkcs11_slot_number="06"
    ;;
    "85" )
      pkcs11_slot_number="07"
    ;;
    "86" )
      pkcs11_slot_number="08"
    ;;
    "87" )
      pkcs11_slot_number="09"
    ;;
    "88" )
      pkcs11_slot_number="10"
    ;;
    "89" )
      pkcs11_slot_number="11"
    ;;
    "8a" | "8A" )
      pkcs11_slot_number="12"
    ;;
    "8b" | "8B" )
      pkcs11_slot_number="13"
    ;;
    "8c" | "8C" )
      pkcs11_slot_number="14"
    ;;
    "8d" | "8D" )
      pkcs11_slot_number="15"
    ;;
    "8e" | "8E" )
      pkcs11_slot_number="16"
    ;;
    "8f" | "8F" )
      pkcs11_slot_number="17"
    ;;
    "90" )
      pkcs11_slot_number="18"
    ;;
    "91" )
      pkcs11_slot_number="19"
    ;;
    "92" )
      pkcs11_slot_number="20"
    ;;
    "93" )
      pkcs11_slot_number="21"
    ;;
    "94" )
      pkcs11_slot_number="22"
    ;;
    "95" )
      pkcs11_slot_number="23"
    ;;
    "f9" | "F9" )
      pkcs11_slot_number="24"
    ;;
    * )
      error "map_yubikey_slot_id_to_pkcs11_slot_number: unknown yubikey slot number $yubikey_slot_number." 1
    ;;
  esac
  echo $pkcs11_slot_number
}
map_pkcs11_id_to_yubikey_slot_id () {
  # Maps ykcs11 PKCS#11 IDs to YubiKey PIV slot IDs
  local pkcs11_slot_number=$1
  local yubikey_slot_id=0
  case "$pkcs11_slot_number" in
    "01" )
      yubikey_slot_id="9a"  # PIV Authentication
    ;;
    "02" )
      yubikey_slot_id="9c"  # Digital Signature
    ;;
    "03" )
      yubikey_slot_id="9d"  # Key Management
    ;;
    "04" )
      yubikey_slot_id="9e"  # Card Authentication
    ;;
    "05" )
      yubikey_slot_id="82"  # Retired Key 1
    ;;
    "06" )
      yubikey_slot_id="83"  # Retired Key 2
    ;;
    "07" )
      yubikey_slot_id="84"  # Retired Key 3
    ;;
    "08" )
      yubikey_slot_id="85"  # Retired Key 4
    ;;
    "09" )
      yubikey_slot_id="86"  # Retired Key 5
    ;;
    "0a" )
      yubikey_slot_id="87"  # Retired Key 6
    ;;
    "0b" )
      yubikey_slot_id="88"  # Retired Key 7
    ;;
    "0c" )
      yubikey_slot_id="89"  # Retired Key 8
    ;;
    "0d" )
      yubikey_slot_id="8a"  # Retired Key 9
    ;;
    "0e" )
      yubikey_slot_id="8b"  # Retired Key 10
    ;;
    "0f" )
      yubikey_slot_id="8c"  # Retired Key 11
    ;;
    "10" )
      yubikey_slot_id="8d"  # Retired Key 12
    ;;
    "11" )
      yubikey_slot_id="8e"  # Retired Key 13
    ;;
    "12" )
      yubikey_slot_id="8f"  # Retired Key 14
    ;;
    "13" )
      yubikey_slot_id="90"  # Retired Key 15
    ;;
    "14" )
      yubikey_slot_id="91"  # Retired Key 16
    ;;
    "15" )
      yubikey_slot_id="92"  # Retired Key 17
    ;;
    "16" )
      yubikey_slot_id="93"  # Retired Key 18
    ;;
    "17" )
      yubikey_slot_id="94"  # Retired Key 19
    ;;
    "18" )
      yubikey_slot_id="95"  # Retired Key 20
    ;;
    "19" )
      yubikey_slot_id="f9"  # PIV Attestation
    ;;
    "24" )
      yubikey_slot_id="F9"
    ;;
    * )
      error "map_pkcs11_slot_number_to_yubikey_slot_id: unknown pkcs11 slot number $pkcs11_slot_number." 1
    ;;
  esac
  echo $yubikey_slot_id
}
################################################################################
#
get_yubikey_pin_parameter() {
  local entity="$1"
  local pin=""
  local entity_yubikey_pin_policy=$(eval echo \$${entity}_yubikey_pin_policy)
  # if pin policy requires PIN, read it from file and return the raw PIN
  if [ "$entity_yubikey_pin_policy" = "always" ] || [ "$entity_yubikey_pin_policy" = "once" ]; then
    local entity_pin_file=$(eval echo \$${entity}_yubikey_pin_file)
    if [ -f "$entity_pin_file" ]; then
      pin=$(cat "${entity_pin_file}")
    fi
  fi
  echo "$pin"
}
# the path of the PIN file, for a pin-source= attribute in a PKCS#11 URI.
# the PIN itself must never go in the URI: a URI is a command-line argument,
# so the PIN would be readable in ps for as long as the call runs.
# not gated on the pin policy, unlike get_yubikey_pin_parameter: the policy
# decides whether the card checks the PIN, but ykcs11 wants a C_Login before
# any private key operation either way. with pin policy never (the user, host
# and service default) and no pin-source, openssl would prompt for a PIN sca
# has, or fail with no terminal to prompt on.
get_yubikey_pin_file_parameter() {
  local entity="$1"
  local pin_file=""
  local entity_pin_file=$(eval echo \$${entity}_yubikey_pin_file)
  # -s, not -f: an empty PIN file means "no PIN" by the convention security
  # key verify already follows. Pointing pin-source at it would make openssl
  # log in with an empty PIN and fail, where returning nothing leaves openssl
  # to prompt as it did before pin-source was used here.
  [ -s "$entity_pin_file" ] && pin_file="$entity_pin_file"
  echo "$pin_file"
}
################################################################################
# the management key, pin and puk are never put on a yubico-piv-tool command
# line, where any local user could read them with ps. they go on stdin, which
# yubico-piv-tool reads with --stdin-input (since 1.4.3): one value per line,
# in the order the action asks for them, printing each prompt's name (never
# the value) on stdout.
#
# --stdin-input is a hidden option: --help leaves it out, --full-help lists it.
# without it a value missing from the command line would be prompted for on
# the terminal, so the commands that need it stop before touching anything.
#
# parameters
#   caller - the name of the calling function, for the error message
security_key_require_stdin_input() {
  local caller="$1"
  local full_help
  full_help=$(yubico-piv-tool --full-help 2>/dev/null)
  if [[ "$full_help" != *--stdin-input* ]]; then
    error "$caller: this yubico-piv-tool has no --stdin-input option, which sca "\
"needs to give it the management key, pin and puk without putting them on the "\
"command line. install yubico-piv-tool 1.4.3 or newer. nothing was changed on "\
"the security key." 1
  fi
}
################################################################################
# prints exactly count random decimal digits, with no newline, for a new pin or
# puk. bytes are read from /dev/urandom with od (coreutils, busybox and BSD all
# take these flags), and each digit is a byte below 250 taken mod 10: bytes
# 250-255 are thrown away, so every digit is equally likely. the digits are
# only ever kept in shell variables and printed by builtins, never put on a
# command line.
#
# on failure (od missing, /dev/urandom unreadable, nothing read) prints nothing
# and returns 1, leaving the error message to the caller.
#
# parameters
#   count - the number of digits
security_key_random_digits() {
  local count="$1"
  local digits='' bytes byte read_any
  while [ ${#digits} -lt "$count" ]; do
    bytes=$(od -An -v -tu1 -N $((2 * count)) /dev/urandom 2>/dev/null) || return 1
    read_any=false
    for byte in $bytes; do
      read_any=true
      [ "$byte" -lt 250 ] && digits+=$((byte % 10))
    done
    # a read that gives nothing would loop forever
    [ $read_any = true ] || return 1
  done
  printf '%s' "${digits:0:count}"
}
################################################################################
# prints exactly count random uppercase hex characters, with no newline, for a
# new management key. count must be even. read from /dev/urandom with od, as in
# security_key_random_digits, and like it prints nothing and returns 1 on
# failure.
#
# parameters
#   count - the number of hex characters
security_key_random_hex() {
  local count="$1"
  local hex='' bytes byte
  bytes=$(od -An -v -tu1 -N $((count / 2)) /dev/urandom 2>/dev/null) || return 1
  for byte in $bytes; do
    printf -v byte '%02X' "$byte"
    hex+=$byte
  done
  [ ${#hex} -eq "$count" ] || return 1
  printf '%s' "$hex"
}
################################################################################
# pkcs11-tool is given the pin as --pin env:NAME, so that the pin itself is not
# on its command line. an OpenSC that does not know env: would send the text
# 'env:NAME' as the pin and spend one of its retries, so the version is checked
# first and an unknown version is refused as well.
#
# parameters
#   caller - the name of the calling function, for the error message
security_key_require_pkcs11_tool_pin_env() {
  local caller="$1"
  # pkcs11-tool reads --pin env:NAME through util_get_pin in
  # src/tools/util.c, which first appears in the OpenSC 0.15.0 tag (it is not
  # in 0.14.0).
  local -r min_opensc_version=0.15.0
  local opensc_version
  opensc_version=$(opensc-tool --info 2>/dev/null | \
    sed -n 's/^OpenSC \([0-9][0-9]*\.[0-9][0-9.]*\).*/\1/p' | head -n 1)
  log_detailed "$caller: OpenSC version '$opensc_version'"
  local -a have need
  IFS=. read -r -a have <<< "$opensc_version"
  IFS=. read -r -a need <<< "$min_opensc_version"
  local i new_enough=true
  [ -z "$opensc_version" ] && new_enough=false
  for i in 0 1 2; do
    [ $new_enough = true ] || break
    (( 10#${have[i]:-0} > 10#${need[i]} )) && break
    (( 10#${have[i]:-0} < 10#${need[i]} )) && new_enough=false
  done
  if [ $new_enough = false ]; then
    error "$caller: OpenSC ${min_opensc_version} or newer is needed to give "\
"pkcs11-tool the pin without putting it on the command line, and 'opensc-tool "\
"--info' reports '${opensc_version:-no version}'. install a newer OpenSC. the "\
"pin was not tried on the security key." 1
  fi
}
################################################################################
# prints the path of the ykcs11 PKCS#11 module, the one that exposes every PIV
# slot of a yubikey. the configured ykcs11_module wins; if that file is
# missing, this host's library folders are searched before giving up.
security_key_ykcs11_module() {
  local configured_ykcs11_module="${ykcs11_module:-$ykcs11_module_default}"
  if [ -f "$configured_ykcs11_module" ]; then
    echo "$configured_ykcs11_module"
    return 0
  fi
  log_detailed "security_key_ykcs11_module: ykcs11 module not found at configured path '$configured_ykcs11_module', searching common locations"
  local found
  if found="$(find_pkcs11_library libykcs11.so)"; then
    echo "$found"
    return 0
  fi
  error "ykcs11 module not found at '$configured_ykcs11_module' or in common locations. Install the YubiKey PKCS#11 module (ykcs11, part of yubico-piv-tool) and set ykcs11_module in ${config_file:-~/.sca/config/sca.config} to its full path." 1
}
warn_yubikey_touch_expected() {
  local entity=$1
  local entity_yubikey_touch_policy=$(eval echo \$${entity}_yubikey_touch_policy)
    log_detailed "yubikey touch policiy for entity ${entity} is set to ${entity_yubikey_touch_policy}."
  # echo joins its arguments with a space, so the fragment must not end in one
  # too -- that is where the stray double space in this prompt came from.
  [ "$entity_yubikey_touch_policy" = "always" ] && echo "Please, touch the key to" \
    "confirm usage of the $entity key."
}
################################################################################
# prints which PIV values are still the factory defaults, one per line: pin,
# puk, management key. ykman piv info warns for each one that is, reading it
# from the key's metadata (firmware 5.3 and later), which spends no retries;
# without the metadata it can't tell, and nothing is printed.
#
# parameters
#   piv_info - the output of 'ykman piv info'
security_key_piv_defaults() {
  grep -qixF 'WARNING: Using default PIN!' <<< "$1" && echo pin
  grep -qixF 'WARNING: Using default PUK!' <<< "$1" && echo puk
  grep -qixF 'WARNING: Using default Management key!' <<< "$1" && echo 'management key'
  return 0
}
################################################################################
# the readers that hold a card, one per line: "<opensc reader number><TAB><name>"
#
# the reader NAME is carried alongside the number, not discarded: it is the only
# handle that ties an opensc reader to a particular key. the Name column offset
# is taken from the header row rather than assumed, because the Features column
# between them is usually empty but not always.
#
# parameters
#   reader_filter - optional regex the reader name has to match
security_key_list_readers() {
  local reader_filter="${1:-.}"
  local readers_output=$(opensc-tool --list-readers 2>&1)
  log_detailed "security_key_list_readers: opensc readers:'${readers_output}'"
  printf '%s\n' "$readers_output" | awk -v want="$reader_filter" '
    /^Nr\./ { namecol = index($0, "Name"); next }
    namecol && /^[0-9]+[[:space:]]+Yes/ {
      name = substr($0, namecol)
      sub(/[[:space:]]+$/, "", name)
      if (name ~ want) printf "%s\t%s\n", $1, name
    }'
}
################################################################################
# the name of the reader with the given opensc reader number, in the form
# yubico-piv-tool --reader takes. prints nothing for an empty reader number.
#
# yubico-piv-tool connects to the first reader whose name CONTAINS the one it is
# given. where one attached reader's name is part of another's (macOS names a
# second key "... CCID 01" next to a first key's "... CCID"), it cannot be told
# apart, and that is refused rather than left to act on whichever comes first.
#
# parameters
#   reader_slot_number - opensc reader number, as printed by security_key id
security_key_reader_name() {
  local reader_slot_number="$1"
  [ -z "$reader_slot_number" ] && return 0
  local readers=$(security_key_list_readers)
  local reader_name=$(printf '%s\n' "$readers" | \
    awk -F'\t' -v nr="$reader_slot_number" '$1 == nr { print $2; exit }')
  [ -z "$reader_name" ] && \
    error "security_key_reader_name: no card found in reader '$reader_slot_number'." 1
  local wanted=$(printf '%s' "$reader_name" | tr '[:upper:]' '[:lower:]')
  local reader_number other_name
  while IFS=$'\t' read -r reader_number other_name; do
    [ -z "$reader_number" ] || [ "$reader_number" = "$reader_slot_number" ] && continue
    other_name=$(printf '%s' "$other_name" | tr '[:upper:]' '[:lower:]')
    if [[ "$other_name" == *"$wanted"* ]]; then
      error "security_key_reader_name: the reader '$reader_name' can not be "\
"told apart from another attached reader whose name contains it, so "\
"yubico-piv-tool could act on either key. attach only the key you want to "\
"use." 1
    fi
  done <<< "$readers"
  log_detailed "security_key_reader_name: reader '$reader_slot_number' is '$reader_name'"
  echo "$reader_name"
}
################################################################################
# selects the yubikey a command that does not wait for a key acts on, and prints
# "<serial><TAB><reader name>" for it.
#
# with no device asked for, behaviour with a single key is what it always was:
# no key found prints nothing, leaving the tool to report it; one key is that
# key; more than one is refused with the attached serials listed, rather than
# letting the tool act on whichever it finds first.
#
# parameters
#   device - the serial asked for with --device, or empty
security_key_select_device() {
  local device="$1"
  local ids=$(security_key_id --security-key-type yubikey)
  local attached=$(printf '%s\n' "$ids" | awk '$2 != "-" && $2 != ""')
  local serials=$(printf '%s\n' "$attached" | awk 'NF { printf "%s%s", sep, $1; sep=", " }')
  log_detailed "security_key_select_device: device:'$device' attached:'$serials'"
  local selected=''
  if [ -z "$device" ]; then
    local count=$(printf '%s\n' "$attached" | awk 'NF' | wc -l)
    [ "$count" -eq 0 ] && return 0
    if [ "$count" -gt 1 ]; then
      error "more than one security key is attached (serials: $serials). "\
"choose one with --device SERIAL." 1
    fi
    selected="$attached"
  else
    selected=$(printf '%s\n' "$attached" | awk -v want="$device" '$1 == want { print; exit }')
    if [ -z "$selected" ]; then
      error "no security key with serial '$device' is attached "\
"(attached: ${serials:-none})." 1
    fi
  fi
  local serial="${selected%% *}"
  local reader_slot_number="${selected##* }"
  local reader_name
  reader_name=$(security_key_reader_name "$reader_slot_number") || exit $?
  printf '%s\t%s\n' "$serial" "$reader_name"
}
################################################################################
# selects the key an 'openssl -engine pkcs11' call signs with for an entity,
# and prints "<pkcs11 module path><TAB><pkcs11 uri>" for it. the uri has no pin
# attribute: the caller appends its own pin-source.
#
# a pkcs11 uri with an id alone signs with the first token that holds that id,
# which with two yubikeys attached need not be the entity's: the stored pin then
# goes to the wrong key and spends its retries. so a yubikey is signed with
# through ykcs11, which labels each token "YubiKey PIV #<serial>", and the uri
# names the token of the key chosen:
#   - with device, the key with that serial (it must be attached);
#   - else the key security_key_wait_for finds for the entity: the one with
#     its security_key_id, or the only key attached.
# both refuse more than one key with nothing chosen, before any pin is used.
# any other security key type is signed with through opensc, by id alone.
#
# parameters
#   entity - the entity whose key signs
#   device - the serial asked for with --device, or empty
security_key_signing_key() {
  local entity="$1"
  local device="$2"
  local entity_security_key_type=$(eval echo \$${entity}_security_key_type)
  local entity_pkcs11_id=$(eval echo \${${entity}_pkcs11_id})
  local device_option=()
  [ -n "$device" ] && device_option=(--device "$device")
  log_detailed "security_key_signing_key: entity:'$entity' type:'$entity_security_key_type' device:'$device'"
  # ykcs11 for a yubikey, opensc otherwise; a missing configured module is
  # searched for, and named in the error when it is found nowhere
  local module_setting
  module_setting=$(signing_pkcs11_module_setting "$entity")
  resolve_pkcs11_library "$module_setting"
  local module="${!module_setting}"
  if [ "$entity_security_key_type" != "yubikey" ]; then
    security_key_wait_for "${device_option[@]}" "$entity" >/dev/null || exit $?
    printf '%s\tpkcs11:id=%%%s;type=private\n' "$module" "$entity_pkcs11_id"
    return 0
  fi
  local serial
  if [ -n "$device" ]; then
    local selected
    selected=$(security_key_select_device "$device") || exit $?
    serial="${selected%%$'\t'*}"
  else
    local reader
    reader=$(security_key_wait_for "$entity") || exit $?
    serial=$(security_key_id --security-key-type yubikey | \
      awk -v nr="$reader" '$2 == nr { print $1; exit }')
  fi
  local token=''
  if [[ "$serial" =~ ^[0-9]+$ ]]; then
    token="token=YubiKey%20PIV%20%23${serial};"
  else
    # with no ykman, security_key_id reads the opensc serial, which is not what
    # ykcs11 labels the token with. with one key attached there is nothing to
    # choose between, so the token is left out, as it always was.
    local count=$(security_key_id --security-key-type yubikey | \
      awk '$2 != "-" && NF' | wc -l)
    [ "$count" -eq 1 ] || \
      error "security_key_signing_key: the key '${serial:-$device}' has no "\
"YubiKey hardware serial to select it by, and more than one key is attached. "\
"check that ykman is installed." 1
    log_detailed "security_key_signing_key: no hardware serial for the key "\
"('$serial'), and it is the only one attached: the token is not named"
  fi
  log_detailed "security_key_signing_key: module:'$module' serial:'$serial'"
  printf '%s\tpkcs11:%sid=%%%s;type=private\n' "$module" "$token" "$entity_pkcs11_id"
}
################################################################################
# returns 0 when the security key with the given serial is attached now, and 1
# otherwise. the attached keys are listed once: unlike security_key_wait_for,
# this never prompts for a key or waits for one.
#
# parameters
#   entity - the entity whose security_key_type the keys are listed with
#   serial - the serial to look for, matched exactly
security_key_attached() {
  local entity="$1"
  local serial="$2"
  [ -z "$serial" ] && return 1
  local entity_security_key_type=$(eval echo \$${entity}_security_key_type)
  local type_option=()
  [ -n "$entity_security_key_type" ] && \
    type_option=(--security-key-type "$entity_security_key_type")
  local ids=$(security_key_id "${type_option[@]}")
  log_detailed "security_key_attached: entity:'$entity' serial:'$serial' attached:'$ids'"
  printf '%s\n' "$ids" | awk -v want="$serial" '$1 == want { found = 1 } END { exit !found }'
}
################################################################################
# exits, naming the first missing one, unless all the given tools are found.
# shared by the security_key openpgp_* commands.
#
# parameters
#   command - the command name the messages start with, e.g.
#             security_key_openpgp_ssh
#   tool... - gpg, gpgconf, git, ykman, ...
security_key_openpgp_need_tools() {
  local command="$1"
  shift
  local tool
  for tool in "$@"; do
    command -v "$tool" >/dev/null 2>&1 && continue
    if [ "$tool" = git ]; then
      error "$command: git not found. install git (e.g. "\
"sudo apt install git)." 1
    fi
    error "$command: $tool not found. install the OpenPGP "\
"packages with sca install --openpgp." 1
  done
}
################################################################################
# reads gpg's current OpenPGP card into security_key_openpgp_card_status
# (gpg --card-status --with-colons), or exits with what to do.
# shared by the security_key openpgp_* commands.
#
# parameters
#   command - the command name the message starts with, e.g.
#             security_key_openpgp_ssh
#   mode    - the mode (setup, public_key), or empty for a command without one
security_key_openpgp_read_card() {
  local command="$1"
  local mode="$2"
  security_key_openpgp_card_status=$(gpg --batch --card-status --with-colons 2>/dev/null) || \
    error "$command${mode:+ $mode}: no OpenPGP card found. plug in "\
"the YubiKey, check that pcscd or scdaemon can reach it ('gpg --card-status'), "\
"and that the OpenPGP packages are installed (sca install --openpgp)." 1
}
################################################################################
# selects the yubikey an OpenPGP command acts on with ykman alone, and prints
# its serial. it follows security_key_select_device, but doesn't need the
# opensc and PIV tools, which an OpenPGP-only setup may not have: no key found
# is an error, more than one without --device is refused with the serials
# listed, and --device must name an attached key.
#
# parameters
#   command - the command name the messages start with
#   device  - the serial asked for with --device, or empty
security_key_openpgp_select_device() {
  local command="$1"
  local device="$2"
  local attached
  attached=$(ykman list --serials </dev/null 2>/dev/null | awk 'NF { print $1 }')
  local serials=$(printf '%s\n' "$attached" | awk 'NF { printf "%s%s", sep, $1; sep=", " }')
  log_detailed "security_key_openpgp_select_device: device:'$device' attached:'$serials'"
  local count=$(printf '%s\n' "$attached" | awk 'NF' | wc -l)
  [ "$count" -eq 0 ] && \
    error "$command: no YubiKey found ('ykman list --serials' lists none). "\
"plug one in and retry." 1
  if [ -z "$device" ]; then
    if [ "$count" -gt 1 ]; then
      error "$command: more than one security key is attached (serials: "\
"$serials). choose one with --device SERIAL." 1
    fi
    printf '%s\n' "$attached"
    return 0
  fi
  printf '%s\n' "$attached" | grep -qxF -- "$device" || \
    error "$command: no security key with serial '$device' is attached "\
"(attached: $serials)." 1
  printf '%s\n' "$device"
}
################################################################################
# prints the serial of the yubikey to act on, picked with
# security_key_openpgp_select_device. one exception: when no key has a serial
# ('ykman list --serials' lists none), no --device is given and 'ykman list'
# shows exactly one device, prints nothing, and ykman is run without --device.
# Security Key series keys, which are FIDO-only, often have no serial.
#
# parameters
#   command - the command name the messages start with
#   device  - the serial asked for with --device, or empty
security_key_ykman_select_device() {
  local command="$1"
  local device="$2"
  if [ -z "$device" ] && [ -z "$(ykman list --serials </dev/null 2>/dev/null | awk 'NF')" ]; then
    local devices
    devices=$(ykman list </dev/null 2>/dev/null | awk 'NF' | wc -l | tr -d ' ')
    log_detailed "security_key_ykman_select_device: no serials, devices=$devices"
    [ "$devices" -eq 1 ] && return 0
    [ "$devices" -gt 1 ] && \
      error "$command: $devices YubiKeys without a serial are "\
"plugged in, and none can be chosen with --device. leave exactly one plugged "\
"in." 1
  fi
  security_key_openpgp_select_device "$command" "$device"
}
################################################################################
# reads a PIN into the variable named, from a file or the terminal.
# shared by the security_key openpgp_* commands that set PINs, and by
# change_pin for the PIV PIN.
#
# parameters
#   command  - the command name the messages start with
#   variable - the name of the variable to set
#   label    - what the PIN is, for prompts and messages
#   option   - the option that names its file, for messages
#   file     - the file to read it from, or empty to ask for it
#   confirm  - true to have it typed twice
security_key_openpgp_get_pin() {
  local command="$1" variable="$2" label="$3" option="$4" file="$5" confirm="$6"
  local value='' again=''
  if [ -n "$file" ]; then
    { [ -r "$file" ] && [ ! -d "$file" ]; } || \
      error "$command: can't read the $label from '$file' ($option). nothing "\
"was changed." 1
    # read, not cat or $(...): no process, and only one newline is stripped
    IFS= read -r -d '' value < "$file"
    value=${value%$'\n'}
  else
    [ -t 0 ] || \
      error "$command: the $label is needed, but $option was not given and "\
"stdin is not a terminal to ask for it. nothing was changed." 1
    IFS= read -r -s -p "Enter the $label: " value
    echo >&2
    if [ "$confirm" = true ]; then
      IFS= read -r -s -p "Repeat the $label: " again
      echo >&2
      [ "$value" = "$again" ] || \
        error "$command: the two entries of the $label don't match. nothing "\
"was changed." 1
    fi
  fi
  printf -v "$variable" '%s' "$value"
}
################################################################################
# exits unless a PIN is one line of min to 127 bytes
#
# parameters
#   command - the command name the messages start with
#   label   - what the PIN is, for the message
#   value   - the PIN
#   min     - its minimum length
security_key_openpgp_check_pin() {
  local command="$1" label="$2" value="$3" min="$4"
  [[ "$value" == *$'\n'* ]] && \
    error "$command: the $label must be a single line. nothing was changed." 1
  # the card counts bytes
  local LC_ALL=C
  if [ ${#value} -lt "$min" ] || [ ${#value} -gt 127 ]; then
    error "$command: the $label must be $min to 127 characters long. nothing "\
"was changed." 1
  fi
}
################################################################################
# reads gpg's current card, and switches to the one with the given serial if it
# is another one. returns 1 if it is still another one, with that card's serial
# in security_key_openpgp_current_serial for the caller's message.
#
# parameters
#   command - the command name the messages start with
#   serial  - the yubikey serial, as ykman lists it
security_key_openpgp_select_card() {
  local command="$1"
  local serial=$((10#$2))
  security_key_openpgp_read_card "$command"
  security_key_openpgp_current_serial=$(security_key_openpgp_card_serial)
  log_detailed "security_key_openpgp_select_card: gpg's card is "\
"'$security_key_openpgp_current_serial', wanted '$serial'"
  [ "$security_key_openpgp_current_serial" = "$serial" ] && return 0
  command -v gpg-connect-agent >/dev/null 2>&1 || return 1
  # the application ID: D27600012401, the OpenPGP version (the current card's
  # first), 0006 for Yubico, the serial in BCD and 0000. SWITCHCARD is GnuPG
  # 2.3 and later, SERIALNO --demand the fallback for 2.2. the AID field is
  # looked up by name, as a reader name could hold a colon.
  local current_version
  current_version=$(printf '%s\n' "$security_key_openpgp_card_status" | \
    awk -F: '$1 == "Reader" { for (i = 2; i < NF; i++) if ($i == "AID") { print substr($(i + 1), 13, 4); exit } }')
  local version aid
  for version in $current_version 0304 0303 0201; do
    aid=$(printf 'D27600012401%s0006%08d0000' "$version" "$serial")
    log_detailed "security_key_openpgp_select_card: switching to '$aid'"
    gpg-connect-agent "SCD SWITCHCARD $aid" "SCD SERIALNO --demand=$aid" /bye >/dev/null 2>&1
    security_key_openpgp_read_card "$command"
    security_key_openpgp_current_serial=$(security_key_openpgp_card_serial)
    [ "$security_key_openpgp_current_serial" = "$serial" ] && return 0
  done
  return 1
}
################################################################################
# prints the serial of the card in security_key_openpgp_card_status, without
# leading zeros, as ykman lists it
security_key_openpgp_card_serial() {
  local serial
  serial=$(printf '%s\n' "$security_key_openpgp_card_status" | awk -F: '$1 == "serial" { print $2; exit }')
  if [[ "$serial" =~ ^[0-9]{1,8}$ ]]; then
    echo $((10#$serial))
  else
    printf '%s\n' "$serial"
  fi
}
################################################################################
# prints the PIN retry counters of the card in security_key_openpgp_card_status:
# "<user PIN> <reset code> <admin PIN>"
security_key_openpgp_counters() {
  printf '%s\n' "$security_key_openpgp_card_status" | \
    awk -F: '$1 == "pinretry" { print $2, $3, $4; exit }'
}
################################################################################
# judges the output of a gpg PIN dialog (--change-pin, or --card-edit with
# unblock) run with --status-fd 1. returns 0 when gpg reports success, 2 when
# the card rejected the current PIN, and 1 otherwise, with gpg's messages in
# security_key_openpgp_gpg_message. success is judged from the status lines,
# as gpg exits 0 whatever the outcome. logs the status lines, which name no
# PIN, and nothing else.
#
# parameters
#   command - the command name the log line starts with
#   rc      - gpg's exit code
#   output  - gpg's stdout and stderr
security_key_openpgp_gpg_pin_result() {
  local command="$1" rc="$2" output="$3"
  security_key_openpgp_gpg_message=''
  log_detailed "$command: rc=$rc, status:"\
"'$(printf '%s\n' "$output" | grep -E '^\[GNUPG:\] (SC_OP_|BAD_PASSPHRASE)' | tr '\n' ' ')'"
  if [ "$rc" = 0 ] && printf '%s\n' "$output" | grep -q '^\[GNUPG:\] SC_OP_SUCCESS' && \
      ! printf '%s\n' "$output" | grep -q '^\[GNUPG:\] SC_OP_FAILURE'; then
    return 0
  fi
  security_key_openpgp_gpg_message=$(printf '%s\n' "$output" | \
    awk '/^gpg: / { sub(/^gpg: /, ""); printf "%s%s", sep, $0; sep = "; " }')
  printf '%s\n' "$output" | grep -qE '^\[GNUPG:\] (SC_OP_FAILURE 2|BAD_PASSPHRASE)' && return 2
  return 1
}
