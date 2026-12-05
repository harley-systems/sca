################################################################################
# keep TOTP accounts (two-factor codes) in the OATH application of a yubikey,
# and on a backup key: add, list, code and delete
#
# no mode reads the sca configuration. the secret, and an otpauth:// URI,
# which holds it, only ever live in a shell variable, the user's file and the
# stdin of 'ykman oath accounts add': never on an argv (sca's, ykman's or a
# tool's: the URI is parsed with bash alone), in the log, or on stdout or
# stderr.
#
# an OATH password is never handled by sca: ykman only takes it with -p (on
# argv) or asks on the terminal itself. so with a password set, sca needs a
# terminal and leaves the asking to ykman.
#
# ykman matches a NAME given to 'accounts code' and 'accounts delete' as a
# substring, but takes an exact match first. sca checks with 'accounts list'
# that NAME exists exactly before handing it over.
#
# the key stores an account with a period other than 30 s as PERIOD/ID
# ('60/issuer:name'), and ykman lists and matches it so. sca resolves a NAME
# to that stored ID, and hands ykman the stored ID.
security_key_oath() {
  local mode="$1"
  case "$mode" in
    -h | --help )
      security_key_oath_help
      return
      ;;
    add|list|code|delete )
      shift
      log_detailed "security_key_oath: start (mode=${mode})"
      security_key_oath_$mode "$@"
      ;;
    * )
      error "security_key_oath: invalid value '$mode' for the mode. supported "\
"values are 'add', 'list', 'code' and 'delete'. use sca security_key oath -h for help." 1
      ;;
  esac
}
################################################################################
# sca security_key oath add
security_key_oath_add() {
  local command="security_key_oath add"
  local device=''
  local backup_device=''
  local issuer=''
  local issuer_given=false
  local touch=false
  local secret_file=''
  local force=false
  local OPTS
  OPTS=`getopt -o hf --long help,device:,backup-device:,issuer:,touch,secret-file:,force \
    -n "sca security_key oath add" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key oath -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_oath_help
        return
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      --backup-device )
        backup_device=$2
        shift;shift
      ;;
      --issuer )
        issuer=$2
        issuer_given=true
        shift;shift
      ;;
      --touch )
        touch=true
        shift
      ;;
      --secret-file )
        secret_file=$2
        shift;shift
      ;;
      -f | --force )
        force=true
        shift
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
  [ $# -gt 1 ] && error "$command: unexpected argument '$2'. use sca security_key "\
"oath -h for help. nothing was added." 1
  local name="${1:-}"
  if [ -n "$backup_device" ]; then
    [ -n "$device" ] || \
      error "$command: --backup-device needs --device SERIAL too, so the two keys "\
"can't be mixed up. nothing was added." 1
    [ "$backup_device" != "$device" ] || \
      error "$command: --device and --backup-device both name the YubiKey "\
"$device. the backup must be another key. nothing was added." 1
  fi
  security_key_oath_need_ykman "$command"
  log_detailed "$command: started (device='$device', backup_device='$backup_device', "\
"name='$name', issuer='$issuer', touch=$touch, secret_file='$secret_file', force=$force)"

  # the secret, or a URI with it: from the file, or typed at the terminal
  local input=''
  if [ -n "$secret_file" ]; then
    { [ -f "$secret_file" ] && [ -r "$secret_file" ]; } || \
      error "$command: --secret-file '$secret_file' is not a readable file. "\
"nothing was added." 1
    # read, not cat or $(...): no process. trailing line ends are dropped
    IFS= read -r -d '' input < "$secret_file"
    while [[ "$input" == *[$'\r\n'] ]]; do input=${input%?}; done
    if [ -n "$(find "$secret_file" -prune \( -perm -g+r -o -perm -o+r \) 2>/dev/null)" ]; then
      >&2 echo "warning: '$secret_file' can be read by other users. restrict it "\
"with chmod 600, and delete it or move it offline once the account is added."
    fi
  else
    [ -t 0 ] || \
      error "$command: stdin is not a terminal to type the secret on. put the "\
"secret (base32) or the otpauth:// URI in a file, and pass --secret-file FILE. "\
"nothing was added." 1
    IFS= read -r -s -p "Enter the secret (base32) or the otpauth:// URI: " input
    echo >&2
  fi
  [ -n "$input" ] || error "$command: the secret is empty. nothing was added." 1
  [[ "$input" == *$'\n'* ]] && \
    error "$command: the secret must be a single line: the base32 secret, or "\
"one otpauth:// URI. nothing was added." 1

  # the account's settings: a URI's, then the command line's
  local secret='' algorithm=SHA1 digits=6 period=30
  local uri_name='' uri_issuer=''
  local lowered=${input,,}
  if [[ "$lowered" == otpauth://* ]]; then
    security_key_oath_parse_uri "$command" "$input"
    secret=$security_key_oath_uri_secret
    algorithm=$security_key_oath_uri_algorithm
    digits=$security_key_oath_uri_digits
    period=$security_key_oath_uri_period
    uri_name=$security_key_oath_uri_name
    uri_issuer=$security_key_oath_uri_issuer
    security_key_oath_uri_secret=''
    log_detailed "$command: read an otpauth:// URI (name='$uri_name', "\
"issuer='$uri_issuer', algorithm=$algorithm, digits=$digits, period=$period)"
  else
    secret=$input
    log_detailed "$command: read a base32 secret"
  fi
  input=''
  lowered=''
  [ -n "$name" ] || name=$uri_name
  [ $issuer_given = true ] || issuer=$uri_issuer
  [ -n "$name" ] || \
    error "$command: the account NAME is missing. give it after the options "\
"(it is only optional with an otpauth:// URI that names the account). "\
"nothing was added." 1
  security_key_oath_check_secret "$command" secret
  security_key_oath_check_text "$command" "the account name" "$name"
  security_key_oath_check_text "$command" "the issuer" "$issuer"
  local id="${issuer:+$issuer:}$name"
  security_key_oath_check_length "$command" "$id" "$period"
  # the ID the key stores and ykman lists: PERIOD/ in front unless it is 30
  local stored_id=$id
  [ "$period" != 30 ] && stored_id="$period/$id"
  log_detailed "$command: account '$id' (algorithm=$algorithm, digits=$digits, "\
"period=$period, touch=$touch)"

  # the keys, and the account on neither of them unless -f
  local serial backup_serial=''
  serial=$(security_key_ykman_select_device "$command" "$device") || exit $?
  [ -n "$backup_device" ] && \
    { backup_serial=$(security_key_openpgp_select_device "$command" "$backup_device") || exit $?; }
  local -a keys=("$serial")
  [ -n "$backup_serial" ] && keys+=("$backup_serial")
  local key
  for key in "${keys[@]}"; do
    security_key_oath_check_password "$command" "$key"
    if security_key_oath_exists "$command" "$key" "$stored_id"; then
      if [ $force = true ]; then
        log_detailed "$command: replacing '$stored_id' on '$key' (-f)"
      else
        error "$command: $(security_key_oath_key_name "$key") already has the "\
"account '$stored_id', and nothing was added. replacing it with -f loses its secret on "\
"that key for good: rerun with -f only if this is the same account, or if you "\
"no longer need the old one." 1
      fi
    fi
  done

  local -a ykman_options=(-o TOTP)
  [ -n "$issuer" ] && ykman_options+=(-i "$issuer")
  [ "$algorithm" != SHA1 ] && ykman_options+=(-a "$algorithm")
  [ "$digits" != 6 ] && ykman_options+=(-d "$digits")
  [ "$period" != 30 ] && ykman_options+=(-P "$period")
  [ $touch = true ] && ykman_options+=(-t)
  security_key_oath_write "$secret" "$serial" "$name" "${ykman_options[@]}" || \
    error "$command: adding '$id' to $(security_key_oath_key_name "$serial") "\
"failed (see ykman's message above), and nothing was added." 1
  if [ -n "$backup_serial" ]; then
    security_key_oath_write "$secret" "$backup_serial" "$name" "${ykman_options[@]}" || \
      error "$command: adding '$id' to the backup YubiKey $backup_serial failed. "\
"the YubiKey $serial already has the account: once the problem is fixed, rerun "\
"the same command with -f, which writes the account to both keys again." 1
  fi
  secret=''

  local touch_text='no touch is needed for a code'
  [ $touch = true ] && touch_text='a touch is needed for every code'
  if [ -n "$backup_serial" ]; then
    [ $touch = true ] && \
      >&2 echo "comparing the two keys' codes: touch each key when it blinks."
    security_key_oath_compare "$command" "$serial" "$backup_serial" "$stored_id" "$period"
    cat <<EOF
added the TOTP account '$id' to the YubiKey $serial and the backup YubiKey
$backup_serial ($touch_text). both keys give the same code.
EOF
  else
    cat <<EOF
added the TOTP account '$id' to $(security_key_oath_key_name "$serial") ($touch_text).
there is no backup: add the same secret to a second key with --backup-device
(and -f, now that this key has it), or losing this key locks you out.
EOF
  fi
  cat <<EOF
the secret can't be read back from a key: keep its source (the QR code, a
screenshot of it, the file) offline, or destroy it once the backup is done.
EOF
  log_detailed "$command: finished (serial=$serial, backup_serial='$backup_serial')"
}
################################################################################
# sca security_key oath list
security_key_oath_list() {
  local command="security_key_oath list"
  local device=''
  local OPTS
  OPTS=`getopt -o h --long help,device: -n "sca security_key oath list" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key oath -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_oath_help
        return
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
"oath -h for help." 1
  security_key_oath_need_ykman "$command"
  log_detailed "$command: started (device='$device')"
  local serial
  serial=$(security_key_ykman_select_device "$command" "$device") || exit $?
  security_key_oath_check_password "$command" "$serial"
  security_key_oath_read_accounts "$command" "$serial"
  local accounts=$security_key_oath_accounts
  local key_name
  key_name=$(security_key_oath_key_name "$serial")
  local count=0
  [ -n "$accounts" ] && count=$(printf '%s\n' "$accounts" | wc -l | tr -d ' ')
  log_detailed "$command: $count account(s)"
  if [ "$count" -eq 0 ]; then
    echo "no OATH accounts on $key_name."
  else
    echo "$count OATH account(s) on $key_name:"
    local account
    while IFS= read -r account; do
      printf '  %s\n' "$account"
    done <<< "$accounts"
  fi
  log_detailed "$command: finished"
}
################################################################################
# sca security_key oath code
security_key_oath_code() {
  local command="security_key_oath code"
  local device=''
  local OPTS
  OPTS=`getopt -o h --long help,device: -n "sca security_key oath code" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key oath -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_oath_help
        return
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
  [ $# -gt 1 ] && error "$command: unexpected argument '$2'. use sca security_key "\
"oath -h for help." 1
  local name="${1:-}"
  security_key_oath_need_ykman "$command"
  log_detailed "$command: started (device='$device', name='$name')"
  local serial
  serial=$(security_key_ykman_select_device "$command" "$device") || exit $?
  security_key_oath_check_password "$command" "$serial"
  local -a ykman_device=()
  [ -n "$serial" ] && ykman_device=(--device "$serial")
  if [ -z "$name" ]; then
    # accounts that need a touch are shown as ykman shows them, untouched
    ykman "${ykman_device[@]}" oath accounts code || \
      error "$command: 'ykman oath accounts code' failed on "\
"$(security_key_oath_key_name "$serial") (see its message above)." 1
  else
    security_key_oath_resolve "$command" "$serial" "$name" || \
      error "$command: $(security_key_oath_key_name "$serial") has no account "\
"named exactly '$name'. list them with sca security_key oath "\
"list$(security_key_oath_device_arg "$serial")." 1
    local code
    code=$(security_key_oath_read_code "$command" "$serial" "$security_key_oath_id") || exit $?
    printf '%s  %s\n' "$name" "$code"
  fi
  log_detailed "$command: finished"
}
################################################################################
# sca security_key oath delete
security_key_oath_delete() {
  local command="security_key_oath delete"
  local device=''
  local force=false
  local OPTS
  OPTS=`getopt -o hf --long help,device:,force -n "sca security_key oath delete" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key oath -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_oath_help
        return
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      -f | --force )
        force=true
        shift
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
  [ $# -eq 0 ] && error "$command: the account NAME to delete is missing: give "\
"it as sca security_key oath list shows it. nothing was deleted." 1
  [ $# -gt 1 ] && error "$command: unexpected argument '$2'. use sca security_key "\
"oath -h for help. nothing was deleted." 1
  local name="$1"
  if [ $force = false ] && [ ! -t 0 ]; then
    error "$command: stdin is not a terminal to confirm the deletion on. "\
"nothing was deleted; rerun with -f to delete without a terminal." 1
  fi
  security_key_oath_need_ykman "$command"
  log_detailed "$command: started (device='$device', name='$name', force=$force)"
  local serial
  serial=$(security_key_ykman_select_device "$command" "$device") || exit $?
  local key_name
  key_name=$(security_key_oath_key_name "$serial")
  security_key_oath_check_password "$command" "$serial"
  security_key_oath_resolve "$command" "$serial" "$name" || \
    error "$command: $key_name has no account named exactly '$name'. list them "\
"with sca security_key oath list$(security_key_oath_device_arg "$serial"). "\
"nothing was deleted." 1
  name=$security_key_oath_id
  {
    echo "the account '$name' on $key_name: once it is deleted, this key gives no"
    echo "more codes for it. a backup key that has it keeps working."
  } >&2
  if [ $force = false ]; then
    local answer=''
    read -r -p "delete it? [y/N] " answer
    case "$answer" in
      y|Y|yes|YES|Yes ) ;;
      * ) error "$command: not confirmed. nothing was deleted." 1 ;;
    esac
  fi
  local -a ykman_device=()
  [ -n "$serial" ] && ykman_device=(--device "$serial")
  log_detailed "$command: ykman ${ykman_device[*]} oath accounts delete -f '$name'"
  ykman "${ykman_device[@]}" oath accounts delete -f -- "$name" >/dev/null || \
    error "$command: 'ykman oath accounts delete' failed on $key_name (see its "\
"message above). nothing was deleted." 1
  echo "deleted the account '$name' from $key_name. its codes stop working on this"
  echo "key only: a backup key that has it still gives them."
  log_detailed "$command: finished"
}
################################################################################
# parses an otpauth://totp/ URI with bash alone (no tool sees it: it holds the
# secret), and sets
#   security_key_oath_uri_secret    - the secret parameter, percent-decoded
#   security_key_oath_uri_name      - the account name from the label
#   security_key_oath_uri_issuer    - the issuer parameter, else the label's
#   security_key_oath_uri_algorithm - SHA1, SHA256 or SHA512
#   security_key_oath_uri_digits    - 6, 7 or 8
#   security_key_oath_uri_period    - the period in seconds
# or exits. messages never quote the URI or the secret. unknown parameters
# (image, ...) are ignored.
#
# parameters
#   command - the command name the messages start with
#   uri     - the URI
security_key_oath_parse_uri() {
  local command="$1" rest="$2"
  rest=${rest#*://}
  local type=${rest%%/*}
  type=${type,,}
  case "$type" in
    totp ) ;;
    hotp )
      error "$command: the otpauth:// URI is for an HOTP (counter) account. sca "\
"only adds TOTP accounts: an HOTP counter on a key and its backup drift apart. "\
"nothing was added." 1
      ;;
    * )
      error "$command: the otpauth:// URI is not for a TOTP account (it must "\
"start with otpauth://totp/). nothing was added." 1
      ;;
  esac
  [[ "$rest" == */* ]] || \
    error "$command: the otpauth:// URI has no label (otpauth://totp/LABEL?...). "\
"nothing was added." 1
  rest=${rest#*/}
  rest=${rest%%#*}
  local label=${rest%%\?*} query=''
  [[ "$rest" == *\?* ]] && query=${rest#*\?}
  security_key_oath_decode "$command" label "the label"
  local name=$label label_issuer=''
  if [[ "$label" == *:* ]]; then
    label_issuer=${label%%:*}
    name=${label#*:}
    # the spec allows spaces after the colon
    while [[ "$name" == ' '* ]]; do name=${name# }; done
  fi
  local secret='' issuer='' issuer_set=false algorithm=SHA1 digits=6 period=30
  local param key value
  while [ -n "$query" ]; do
    param=${query%%&*}
    if [[ "$query" == *'&'* ]]; then query=${query#*&}; else query=''; fi
    [ -n "$param" ] || continue
    key=${param%%=*}
    value=''
    [[ "$param" == *=* ]] && value=${param#*=}
    case "${key,,}" in
      secret )
        security_key_oath_decode "$command" value "the secret"
        secret=$value
        ;;
      issuer )
        security_key_oath_decode "$command" value "the issuer"
        issuer=$value
        issuer_set=true
        ;;
      algorithm )
        value=${value^^}
        case "$value" in
          SHA1|SHA256|SHA512 ) algorithm=$value ;;
          * ) error "$command: the otpauth:// URI's algorithm must be SHA1, SHA256 "\
"or SHA512. nothing was added." 1 ;;
        esac
        ;;
      digits )
        case "$value" in
          6|7|8 ) digits=$value ;;
          * ) error "$command: the otpauth:// URI's digits must be 6, 7 or 8. "\
"nothing was added." 1 ;;
        esac
        ;;
      period )
        [[ "$value" =~ ^[0-9]+$ ]] && [ "${#value}" -le 5 ] && [ "$((10#$value))" -gt 0 ] || \
          error "$command: the otpauth:// URI's period must be a positive number "\
"of seconds. nothing was added." 1
        period=$((10#$value))
        ;;
    esac
  done
  [ -n "$secret" ] || \
    error "$command: the otpauth:// URI has no secret parameter. nothing was added." 1
  [ $issuer_set = true ] || issuer=$label_issuer
  security_key_oath_uri_secret=$secret
  security_key_oath_uri_name=$name
  security_key_oath_uri_issuer=$issuer
  security_key_oath_uri_algorithm=$algorithm
  security_key_oath_uri_digits=$digits
  security_key_oath_uri_period=$period
}
################################################################################
# percent-decodes the variable named, in place, with the printf builtin. exits
# on a malformed escape or an encoded control character, which printf would
# drop or keep. the value is never quoted
#
# parameters
#   command  - the command name the messages start with
#   variable - the name of the variable
#   what     - what it is, for the message
security_key_oath_decode() {
  local __value=${!2}
  local __rest=${__value//%[0-9A-Fa-f][0-9A-Fa-f]/}
  [[ "$__rest" == *%* ]] && \
    error "$1: $3 in the otpauth:// URI has a '%' that is not followed by "\
"two hex digits. nothing was added." 1
  [[ "$__value" =~ %([01][0-9A-Fa-f]|7[Ff]) ]] && \
    error "$1: $3 in the otpauth:// URI holds a control character. nothing was added." 1
  __value=${__value//\\/\\\\}
  __value=${__value//%/\\x}
  printf -v "$2" '%b' "$__value"
}
################################################################################
# normalises the secret in the variable named (no spaces, upper case, no '='
# padding) and exits unless it is base32 of at least 80 bits. the secret is
# never quoted
#
# parameters
#   command  - the command name the messages start with
#   variable - the name of the variable holding the secret
security_key_oath_check_secret() {
  local __secret=${!2}
  __secret=${__secret//[[:space:]]/}
  __secret=${__secret^^}
  while [[ "$__secret" == *= ]]; do __secret=${__secret%=}; done
  [[ "$__secret" =~ ^[A-Z2-7]+$ ]] || \
    error "$1: the secret is not base32 (the letters A to Z and the digits 2 to "\
"7), nor an otpauth:// URI. nothing was added." 1
  [ "${#__secret}" -ge 16 ] || \
    error "$1: the secret is too short: base32 secrets have at least 16 "\
"characters (80 bits). check that it was copied whole. nothing was added." 1
  printf -v "$2" '%s' "$__secret"
}
################################################################################
# exits if a name or issuer holds a control character
#
# parameters
#   command - the command name the messages start with
#   what    - what it is, for the message
#   text    - the value
security_key_oath_check_text() {
  [[ "$3" == *[[:cntrl:]]* ]] && \
    error "$1: $2 holds a control character. nothing was added." 1
  return 0
}
################################################################################
# exits if the credential ID, [PERIOD/][ISSUER:]NAME as the key stores it, is
# longer than the 64 bytes OATH allows
#
# parameters
#   command - the command name the messages start with
#   id      - [ISSUER:]NAME
#   period  - the period, a prefix when it isn't 30
security_key_oath_check_length() {
  local command="$1" id="$2" period="$3"
  [ "$period" != 30 ] && id="$period/$id"
  local LC_ALL=C
  [ "${#id}" -le 64 ] || \
    error "$command: '$2' is ${#id} bytes long$([ "$period" != 30 ] && \
printf ' with its period prefix (%s/)' "$period"), and a YubiKey takes at most "\
"64. shorten the name, or the issuer (--issuer). nothing was added." 1
}
################################################################################
# exits unless the OATH application can be used without sca handling a
# password: none is set, ykman remembers it, or stdin is a terminal for ykman
# to ask on
#
# parameters
#   command - the command name the messages start with
#   serial  - the yubikey's serial, or empty for the only key
security_key_oath_check_password() {
  local command="$1" serial="$2"
  local -a ykman_device=()
  [ -n "$serial" ] && ykman_device=(--device "$serial")
  local key_name
  key_name=$(security_key_oath_key_name "$serial")
  local info
  info=$(ykman "${ykman_device[@]}" oath info </dev/null 2>&1) || \
    error "$command: 'ykman ${ykman_device[*]} oath info' failed: "\
"$(printf '%s\n' "$info" | awk 'NF' | tail -n 1). check that the OATH "\
"application of $key_name is enabled (ykman ${ykman_device[*]} info)." 1
  local line
  line=$(printf '%s\n' "$info" | grep -i 'password protection' | head -n 1)
  log_detailed "$command: '$serial' oath info: '$line'"
  case "${line,,}" in
    *disabled* ) return 0 ;;
    *enabled* ) ;;
    * )
      error "$command: could not tell from 'ykman ${ykman_device[*]} oath info' "\
"whether $key_name has an OATH password (ykman $(ykman --version 2>/dev/null | \
head -n 1)). check the ykman version (sca install --yubikey-support)." 1
      ;;
  esac
  if printf '%s\n' "$info" | grep -qi 'remembered'; then
    log_detailed "$command: ykman remembers the OATH password of '$serial'"
    return 0
  fi
  [ -t 0 ] || \
    error "$command: the OATH application of $key_name is protected by a "\
"password, and stdin is not a terminal for ykman to ask for it on. sca never "\
"takes the password itself (ykman would only accept it on its command line). "\
"run this at a terminal. nothing was changed." 1
  >&2 echo "the OATH application of $key_name is protected by a password: ykman"\
" asks for it itself, possibly more than once."
}
################################################################################
# sets security_key_oath_accounts to the accounts on a key, one stored ID,
# [PERIOD/][issuer:]name, per line, as 'ykman oath accounts list' prints them,
# or exits
#
# parameters
#   command - the command name the messages start with
#   serial  - the yubikey's serial, or empty for the only key
security_key_oath_read_accounts() {
  local command="$1" serial="$2"
  local -a ykman_device=()
  [ -n "$serial" ] && ykman_device=(--device "$serial")
  # stderr is left alone: it is where ykman asks for a password
  security_key_oath_accounts=$(ykman "${ykman_device[@]}" oath accounts list) || \
    error "$command: 'ykman ${ykman_device[*]} oath accounts list' failed on "\
"$(security_key_oath_key_name "$serial") (see its message above). nothing was changed." 1
  security_key_oath_accounts=$(printf '%s\n' "$security_key_oath_accounts" | tr -d '\r' | awk 'NF')
}
################################################################################
# returns 0 if a key has an account whose stored ID is exactly id
#
# parameters
#   command - the command name the messages start with
#   serial  - the yubikey's serial, or empty for the only key
#   id      - [PERIOD/][issuer:]name, as the key stores it
security_key_oath_exists() {
  security_key_oath_read_accounts "$1" "$2"
  [ -n "$security_key_oath_accounts" ] && \
    printf '%s\n' "$security_key_oath_accounts" | grep -qxF -- "$3"
}
################################################################################
# sets security_key_oath_id to the stored ID of the account a user names: the
# name itself if the key lists it exactly, else the one PERIOD/name it lists.
# returns 1 if there is none, and exits if there are several (the same name
# with different periods): then the user names one as list shows it
#
# parameters
#   command - the command name the messages start with
#   serial  - the yubikey's serial, or empty for the only key
#   name    - [PERIOD/][issuer:]name
security_key_oath_resolve() {
  local command="$1" serial="$2" name="$3"
  security_key_oath_id=''
  security_key_oath_read_accounts "$command" "$serial"
  local account
  local -a hits=()
  while IFS= read -r account; do
    if [ "$account" = "$name" ]; then
      security_key_oath_id=$account
      return 0
    fi
    [[ "$account" =~ ^[0-9]+/(.*)$ ]] && [ "${BASH_REMATCH[1]}" = "$name" ] && \
      hits+=("$account")
  done <<< "$security_key_oath_accounts"
  [ ${#hits[@]} -eq 0 ] && return 1
  [ ${#hits[@]} -eq 1 ] || \
    error "$command: $(security_key_oath_key_name "$serial") has ${#hits[@]} "\
"accounts named '$name', with different periods: ${hits[*]}. give the one you "\
"mean as sca security_key oath list shows it." 1
  security_key_oath_id=${hits[0]}
  log_detailed "$command: '$name' is stored as '$security_key_oath_id'"
}
################################################################################
# prints the current code of an account, named exactly, or exits
#
# parameters
#   command - the command name the messages start with
#   serial  - the yubikey's serial, or empty for the only key
#   id      - [PERIOD/][issuer:]name as the key stores it, which exists on it
security_key_oath_read_code() {
  local command="$1" serial="$2" id="$3"
  local -a ykman_device=()
  [ -n "$serial" ] && ykman_device=(--device "$serial")
  local code
  # stderr is left alone: ykman asks for a password or a touch there
  code=$(ykman "${ykman_device[@]}" oath accounts code -s -- "$id") || \
    error "$command: 'ykman ${ykman_device[*]} oath accounts code' failed for "\
"'$id' (see its message above). if more than one account matched, ykman did "\
"not take the exact name: check the ykman version (sca install --yubikey-support)." 1
  code=$(printf '%s\n' "$code" | tr -d '\r' | awk 'NF { last = $NF } END { print last }')
  [[ "$code" =~ ^[0-9]{6,8}$ ]] || \
    error "$command: 'ykman ${ykman_device[*]} oath accounts code -s' printed "\
"no code for '$id' (ykman $(ykman --version 2>/dev/null | head -n 1))." 1
  printf '%s\n' "$code"
}
################################################################################
# writes an account to a key: the secret goes to ykman's stdin, answering its
# prompt. -f is always passed, since sca has already checked the account:
# without it ykman would read its confirmation from stdin too. on failure,
# prints ykman's output with the secret replaced
#
# parameters
#   secret    - the base32 secret
#   serial    - the yubikey's serial, or empty for the only key
#   name      - the account name
#   option... - ykman's options for the account (-o TOTP, -i, -a, -d, -P, -t)
security_key_oath_write() {
  local secret="$1" serial="$2" name="$3"
  shift 3
  local -a ykman_device=()
  [ -n "$serial" ] && ykman_device=(--device "$serial")
  log_detailed "security_key_oath_write: ykman ${ykman_device[*]} oath accounts "\
"add $* -f '$name', the secret on stdin"
  local output
  if ! output=$(printf '%s\n' "$secret" | \
      ykman "${ykman_device[@]}" oath accounts add "$@" -f -- "$name" 2>&1); then
    printf '%s\n' "${output//"$secret"/<secret>}" >&2
    return 1
  fi
}
################################################################################
# exits unless a key and its backup give the same code for an account. two
# reads may straddle the end of a period: a mismatch is read again once, in
# the next period
#
# parameters
#   command       - the command name the messages start with
#   serial        - the primary key's serial
#   backup_serial - the backup key's serial
#   id            - [PERIOD/][issuer:]name, as the keys store it
#   period        - the account's period, in seconds
security_key_oath_compare() {
  local command="$1" serial="$2" backup_serial="$3" id="$4" period="$5"
  local code backup_code try
  for try in 1 2; do
    code=$(security_key_oath_read_code "$command" "$serial" "$id") || exit $?
    backup_code=$(security_key_oath_read_code "$command" "$backup_serial" "$id") || exit $?
    log_detailed "$command: codes, try $try: '$serial' $code, '$backup_serial' $backup_code"
    [ "$code" = "$backup_code" ] && return 0
    [ $try = 2 ] && break
    sleep $(( period - $(date +%s) % period ))
  done
  error "$command: the YubiKey $serial and the backup YubiKey $backup_serial give "\
"different codes for '$id' ($code and $backup_code), twice, so they hold "\
"different secrets or settings for it. rerun with -f to write the account to "\
"both keys again." 1
}
################################################################################
# prints "the YubiKey SERIAL", or "the YubiKey" for a key without a serial
#
# parameters
#   serial - the yubikey's serial, or empty
security_key_oath_key_name() {
  if [ -n "$1" ]; then printf 'the YubiKey %s\n' "$1"; else echo 'the YubiKey'; fi
}
################################################################################
# prints " --device SERIAL", or nothing for a key without a serial
#
# parameters
#   serial - the yubikey's serial, or empty
security_key_oath_device_arg() {
  [ -n "$1" ] && printf ' --device %s' "$1"
  return 0
}
################################################################################
# exits unless ykman is found
#
# parameters
#   command - the command name the messages start with
security_key_oath_need_ykman() {
  command -v ykman >/dev/null 2>&1 || \
    error "$1: ykman not found. install it with sca install --yubikey-support." 1
}
security_key_oath_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
