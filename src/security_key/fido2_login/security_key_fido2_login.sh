################################################################################
# sudo with a touch of the YubiKey, through pam_u2f
#
# register runs pamu2fcfg, which talks to the key and asks for its FIDO2 PIN
# itself: sca never reads, passes or logs that PIN. pamu2fcfg's stdin and
# stderr stay on the terminal, and only its stdout, the credential line, is
# read. the line is added to ~/.config/Yubico/u2f_keys, pam_u2f's default
# mapping file. anyone who can write that file can sudo as the user, so a
# symlinked one, or one owned by someone else, is refused.
#
# pamu2fcfg makes a new key handle on every run, so its output can't tell that
# a key is registered already. sca keeps its own record of the keys it
# registered, by serial, in ~/.sca/fido2_login/registered.
#
# enable and disable add and remove one sca block in /etc/pam.d/sudo, a
# 'sufficient' pam_u2f line: with no key, or a wrong one, sudo asks for the
# password as before. the file is backed up first, and changed with sudo.
#
# SCA_FIDO2_LOGIN_ROOT (empty by default) is a test hook: the tests point it
# at a fake root holding /etc/pam.d and the pam module folders.
security_key_fido2_login() {
  local mode="$1"
  case "$mode" in
    -h | --help )
      security_key_fido2_login_help
      return
      ;;
    register|status|enable|disable )
      shift
      log_detailed "security_key_fido2_login: start (mode=${mode})"
      security_key_fido2_login_"$mode" "$@"
      ;;
    * )
      error "security_key_fido2_login: invalid value '$mode' for the mode. "\
"supported values are 'register', 'status', 'enable' and 'disable'. use sca "\
"security_key fido2_login -h for help." 1
      ;;
  esac
}
################################################################################
# the comment line and the pam line enable sudo adds. disable matches on them:
# never change them.
security_key_fido2_login_marker='# added by sca security_key fido2_login enable sudo'
security_key_fido2_login_pam_line='auth       sufficient   pam_u2f.so cue'
################################################################################
# sca security_key fido2_login register
security_key_fido2_login_register() {
  local command="security_key_fido2_login register"
  local backup=false
  local pin=false
  local OPTS
  OPTS=`getopt -o h --long help,backup,pin \
    -n "sca security_key fido2_login register" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key fido2_login -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_fido2_login_help
        return
      ;;
      --backup )
        backup=true
        shift
      ;;
      --pin )
        pin=true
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
  [ $# -gt 0 ] && error "$command: unexpected argument '$1'. use sca security_key "\
"fido2_login -h for help." 1
  local user
  user=$(id -un)
  local keys_file
  keys_file=$(security_key_fido2_login_keys_file)
  log_detailed "$command: started (backup=$backup, pin=$pin, user='$user', "\
"keys_file='$keys_file')"
  command -v pamu2fcfg >/dev/null 2>&1 || \
    error "$command: pamu2fcfg not found. on Ubuntu/Debian and Fedora sca "\
"install --fido2 installs it. nothing was changed." 1
  command -v ykman >/dev/null 2>&1 || \
    error "$command: ykman not found. on Ubuntu/Debian sca install --fido2 "\
"installs it. nothing was changed." 1
  security_key_fido2_login_check_keys_file "$command"
  security_key_fido2_login_warn_xdg
  if [ $pin = true ] && [ ! -t 0 ]; then
    error "$command: with --pin, pamu2fcfg asks for the FIDO2 PIN, but stdin "\
"is not a terminal. nothing was changed." 1
  fi

  # pamu2fcfg can't choose a key: exactly one must be attached
  local attached
  attached=$(ykman list --serials </dev/null 2>/dev/null | awk 'NF' | wc -l | tr -d ' ')
  [ "$attached" -gt 1 ] && \
    error "$command: $attached YubiKeys are attached, and pamu2fcfg can't "\
"choose one: leave only the one to register plugged in. nothing was changed." 1
  local serial
  serial=$(security_key_ykman_select_device "$command" '') || exit $?
  local key_name='the YubiKey'
  local -a device=()
  if [ -n "$serial" ]; then
    key_name="the YubiKey $serial"
    device=(--device "$serial")
  fi
  log_detailed "$command: acting on the yubikey with serial '$serial'"

  local handles count
  handles=$(security_key_fido2_login_handles "$keys_file" "$user")
  count=0
  [ -n "$handles" ] && count=$(printf '%s\n' "$handles" | wc -l | tr -d ' ')
  log_detailed "$command: $count credential(s) for '$user'"
  if [ -n "$serial" ]; then
    local known
    known=$(security_key_fido2_login_records "$user" "$handles" | \
      awk -v s="$serial" '$1 == s { print $3; exit }')
    [ -n "$known" ] && \
      error "$command: $key_name is registered for $user already (key handle "\
"$known...). to register it again, remove that credential from $keys_file "\
"first. nothing was changed." 1
  else
    echo "$key_name has no serial: sca can't tell whether it is registered already." >&2
  fi
  if [ "$count" -gt 0 ] && [ $backup = false ]; then
    error "$command: $user already has $count key(s) registered in "\
"$keys_file; add another one with --backup. nothing was changed." 1
  fi
  if [ "$count" -eq 0 ] && [ $backup = true ]; then
    error "$command: $user has no key registered in $keys_file yet, so there "\
"is nothing to back up: register the first one without --backup. nothing was "\
"changed." 1
  fi

  # pamu2fcfg may ask for the FIDO2 PIN: never when a try could block it
  security_key_fido2_init_read_info "$command" "${device[@]}"
  # shellcheck disable=SC2154 # set by security_key_fido2_init_read_info
  local state=$security_key_fido2_pin_state
  # shellcheck disable=SC2154 # set by security_key_fido2_init_read_info
  log_detailed "$command: pin state '$state', retries '$security_key_fido2_pin_retries'"
  if [ "$state" = not_set ]; then
    [ $pin = true ] && \
      error "$command: --pin needs a FIDO2 PIN, and none is set on $key_name. "\
"set one with sca security_key fido2_init. nothing was changed." 1
  else
    security_key_fido2_init_check_tries "$command" "$state" \
      "$security_key_fido2_pin_retries" "$key_name"
  fi

  local -a args=()
  if [ $backup = true ]; then
    args+=(-n)
  else
    args+=(-u "$user")
  fi
  [ $pin = true ] && args+=(-N)
  log_detailed "$command: pamu2fcfg ${args[*]}"
  echo "registering $key_name for $user: touch it when it blinks." >&2
  local output status=0
  # only stdout is read: the PIN prompt and the errors go to the terminal
  output=$(pamu2fcfg "${args[@]}") || status=$?
  local credential
  credential=$(security_key_fido2_login_credential "$user" "$output")
  if [ $status -ne 0 ] || [ -z "$credential" ]; then
    local last
    last=$(printf '%s\n' "$output" | awk 'NF' | tail -n 1 | tr -d '[:cntrl:]')
    log_detailed "$command: pamu2fcfg failed (status $status): '$last'"
    if [ $status -ne 0 ]; then
      error "$command: pamu2fcfg failed (exit status $status; its message is "\
"above). nothing was changed." 1
    fi
    error "$command: pamu2fcfg printed no credential: ${last:-no output}. "\
"nothing was changed." 1
  fi
  local handle=${credential%%,*}
  log_detailed "$command: new credential ${handle:0:16}..."

  security_key_fido2_login_write "$command" "$keys_file" "$user" "$credential"
  if [ -n "$serial" ]; then
    security_key_fido2_login_record "$user" "$serial" "${handle:0:16}" \
      "$(security_key_fido2_login_handles "$keys_file" "$user")"
  fi
  count=$((count + 1))
  echo "registered $key_name for $user in $keys_file: $count key(s) now."
  if [ $backup = false ]; then
    echo "register a backup key with: sca security_key fido2_login register --backup"
  fi
  echo "then let sudo use them with: sca security_key fido2_login enable sudo"
  log_detailed "$command: finished"
}
################################################################################
# sca security_key fido2_login status
security_key_fido2_login_status() {
  local command="security_key_fido2_login status"
  local OPTS
  OPTS=`getopt -o h --long help -n "sca security_key fido2_login status" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key fido2_login -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_fido2_login_help
        return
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
"fido2_login -h for help." 1
  local user
  user=$(id -un)
  local keys_file
  keys_file=$(security_key_fido2_login_keys_file)
  log_detailed "$command: started (user='$user', keys_file='$keys_file')"
  security_key_fido2_login_warn_xdg
  echo "mapping file: $keys_file"
  local problem
  problem=$(security_key_fido2_login_keys_file_problem)
  [ -n "$problem" ] && echo "  warning: $problem"
  local creds count=0
  creds=$(security_key_fido2_login_credentials "$keys_file" "$user")
  [ -n "$creds" ] && count=$(printf '%s\n' "$creds" | wc -l | tr -d ' ')
  if [ "$count" -eq 0 ]; then
    echo "no key registered for $user. register one with: sca security_key fido2_login register"
  else
    echo "$count key(s) registered for $user:"
    local records handle options serial
    records=$(security_key_fido2_login_records "$user" "$(printf '%s\n' "$creds" | cut -d, -f1)")
    while IFS=, read -r handle _ _ options; do
      serial=$(printf '%s\n' "$records" | \
        awk -v h="${handle:0:16}" '$3 == h { print $1; exit }')
      printf '  %s...  %s%s\n' "${handle:0:16}" "${options:--}" \
        "${serial:+  YubiKey $serial}"
    done <<< "$creds"
  fi

  local pam_file
  pam_file=$(security_key_fido2_login_pam_file sudo)
  if [ ! -f "$pam_file" ]; then
    echo "sudo: no $pam_file"
  elif security_key_fido2_login_has_block "$pam_file"; then
    echo "sudo: uses pam_u2f (sca's line in $pam_file); the password still works"
  else
    local other
    other=$(security_key_fido2_login_u2f_lines "$pam_file")
    if [ -n "$other" ]; then
      echo "sudo: uses pam_u2f, with a line sca didn't add, in $pam_file:"
      printf '  %s\n' "$other"
    else
      echo "sudo: does not use pam_u2f. turn it on with: sca security_key fido2_login enable sudo"
    fi
  fi
  local module
  module=$(security_key_fido2_login_module)
  if [ -n "$module" ]; then
    echo "pam_u2f.so: $module"
  else
    echo "pam_u2f.so: not installed (sca install --fido2)"
  fi
  if command -v pamu2fcfg >/dev/null 2>&1; then
    echo "pamu2fcfg: $(command -v pamu2fcfg)"
  else
    echo "pamu2fcfg: not installed (sca install --fido2)"
  fi
  log_detailed "$command: finished"
}
################################################################################
# prints one line, for sca security_key info, saying whether sudo takes a
# touch of a key. it only reads: no key, PIN, touch or sudo, and no stderr.
#
# parameters
#   serial - the yubikey serial, or empty
security_key_fido2_login_summary() {
  local serial="$1"
  local prefix="sudo with a touch:"
  local see="see: sca security_key fido2_login status"
  local install="install pam_u2f with: sca install --fido2, then"
  local problem
  problem=$(security_key_fido2_login_keys_file_problem 2>/dev/null)
  if [ -n "$problem" ]; then
    echo "$prefix warning: $problem. $see"
    return 0
  fi
  if [ -z "$serial" ]; then
    echo "$prefix sca can't tell for a key with no serial. $see"
    return 0
  fi
  local user
  user=$(id -un)
  local handles
  handles=$(security_key_fido2_login_handles \
    "$(security_key_fido2_login_keys_file)" "$user" 2>/dev/null)
  local registered=false
  [ -n "$handles" ] && \
    security_key_fido2_login_records "$user" "$handles" 2>/dev/null | \
      awk -v s="$serial" '$1 == s { found = 1 } END { exit !found }' && \
    registered=true
  local module
  module=$(security_key_fido2_login_module)
  if [ $registered = true ]; then
    local pam_file
    pam_file=$(security_key_fido2_login_pam_file sudo)
    if [ -f "$pam_file" ]; then
      if security_key_fido2_login_has_block "$pam_file" 2>/dev/null; then
        echo "$prefix on for this key"
        return 0
      fi
      if [ -n "$(security_key_fido2_login_u2f_lines "$pam_file" 2>/dev/null)" ]; then
        echo "$prefix registered; sudo has a pam_u2f line sca didn't add. $see"
        return 0
      fi
    fi
    local first=''
    [ -z "$module" ] && first="$install "
    echo "$prefix registered, not on. ${first}turn it on with: sca security_key fido2_login enable sudo"
    return 0
  fi
  if [ -z "$module" ] || ! command -v pamu2fcfg >/dev/null 2>&1; then
    echo "$prefix off. $install set it up with: sca security_key fido2_login register"
    return 0
  fi
  local backup=''
  [ -n "$handles" ] && backup=' --backup'
  echo "$prefix off. set it up with: sca security_key fido2_login register$backup"
}
################################################################################
# sca security_key fido2_login enable sudo
security_key_fido2_login_enable() {
  local command="security_key_fido2_login enable"
  local force=false
  security_key_fido2_login_edit_options "$command" "$@" || return 0
  local service=$security_key_fido2_login_service
  force=$security_key_fido2_login_force
  local user
  user=$(id -un)
  local keys_file
  keys_file=$(security_key_fido2_login_keys_file)
  local pam_file
  pam_file=$(security_key_fido2_login_pam_file "$service")
  log_detailed "$command: started (service='$service', force=$force, "\
"user='$user', pam_file='$pam_file')"
  security_key_fido2_login_check_keys_file "$command"
  local as_user=''
  [ -n "${SUDO_USER:-}" ] && as_user=" run sca as $SUDO_USER, without sudo: it "\
"runs sudo itself to change $pam_file."
  [ -n "$(security_key_fido2_login_handles "$keys_file" "$user")" ] || \
    error "$command: no key is registered for $user in $keys_file, so pam_u2f "\
"would have nothing to check. register one first with sca security_key "\
"fido2_login register. nothing was changed.$as_user" 1
  [ -f "$pam_file" ] || \
    error "$command: $pam_file not found: sca knows no other place sudo's PAM "\
"rules are kept. nothing was changed." 1
  [ -n "$(security_key_fido2_login_module)" ] || \
    error "$command: pam_u2f.so is not installed, and a PAM line naming a "\
"missing module can break sudo. install it first (sca install --fido2). "\
"nothing was changed." 1
  if security_key_fido2_login_has_block "$pam_file"; then
    echo "$pam_file already has sca's pam_u2f line: nothing to do."
    return 0
  fi
  local other
  other=$(security_key_fido2_login_u2f_lines "$pam_file")
  [ -n "$other" ] && \
    error "$command: $pam_file already has a pam_u2f line that sca didn't add:"\
"$(printf '\n  %s' "$other")
sca leaves it alone. nothing was changed." 1

  local content
  content=$(security_key_fido2_login_read "$pam_file")
  content=${content%x}
  local new
  new=$(printf '%s' "$content" | awk -v marker="$security_key_fido2_login_marker" \
      -v line="$security_key_fido2_login_pam_line" '
    !done && !/^[[:space:]]*#/ && \
      (/^[[:space:]]*-?auth[[:space:]]/ || /^[[:space:]]*@include[[:space:]]+common-auth([[:space:]]|$)/) {
      print marker
      print line
      done = 1
    }
    { print }'; echo x)
  new=$(security_key_fido2_login_same_end "$content" "${new%x}")
  new=${new%x}
  [ "$new" != "$content" ] || \
    error "$command: $pam_file has no auth rule sca knows where to put "\
"pam_u2f before (an 'auth' line or '@include common-auth'). add it by hand: "\
"see 'sudo with a touch' in docs/yubikey.md. nothing was changed." 1
  security_key_fido2_login_apply "$command" "$pam_file" "$content" "$new" "$force"
  echo "with the key plugged in, sudo now asks for a touch. without it, or after "\
"a timeout, it asks for the password as before."
  log_detailed "$command: finished"
}
################################################################################
# sca security_key fido2_login disable sudo
security_key_fido2_login_disable() {
  local command="security_key_fido2_login disable"
  local force=false
  security_key_fido2_login_edit_options "$command" "$@" || return 0
  local service=$security_key_fido2_login_service
  force=$security_key_fido2_login_force
  local pam_file
  pam_file=$(security_key_fido2_login_pam_file "$service")
  log_detailed "$command: started (service='$service', force=$force, "\
"pam_file='$pam_file')"
  [ -f "$pam_file" ] || \
    error "$command: $pam_file not found. nothing was changed." 1
  if ! security_key_fido2_login_has_block "$pam_file"; then
    local other
    other=$(security_key_fido2_login_u2f_lines "$pam_file")
    if [ -z "$other" ]; then
      echo "$pam_file has no pam_u2f line: nothing to do."
      return 0
    fi
    error "$command: $pam_file has no pam_u2f line in the form sca added it, "\
"so sca changes nothing. remove this line by hand (sudoedit $pam_file), with "\
"a root shell open while you test:"\
"$(printf '\n  %s' "$other")" 1
  fi
  local content
  content=$(security_key_fido2_login_read "$pam_file")
  content=${content%x}
  local new
  new=$(printf '%s' "$content" | awk -v marker="$security_key_fido2_login_marker" \
      -v line="$security_key_fido2_login_pam_line" '
    held { held = 0; if ($0 == line && !done) { done = 1; next } print marker }
    $0 == marker && !done { held = 1; next }
    { print }
    END { if (held) print marker }'; echo x)
  new=$(security_key_fido2_login_same_end "$content" "${new%x}")
  new=${new%x}
  security_key_fido2_login_apply "$command" "$pam_file" "$content" "$new" "$force"
  echo "sudo asks for the password only, as before."
  log_detailed "$command: finished"
}
################################################################################
# parses the options of enable and disable into
#   security_key_fido2_login_service - sudo
#   security_key_fido2_login_force   - true with -f
# returns 1 after printing the help for -h. exits on a bad argument, and when
# a question would need a terminal that isn't there.
#
# parameters
#   command - the command name the messages start with
#   args... - the arguments
security_key_fido2_login_edit_options() {
  local command="$1"
  shift
  security_key_fido2_login_force=false
  security_key_fido2_login_service=''
  local OPTS
  OPTS=`getopt -o hf --long help,force -n "sca $command" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key fido2_login -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_fido2_login_help
        return 1
      ;;
      -f | --force )
        security_key_fido2_login_force=true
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
  [ $# -eq 0 ] && error "$command: the service is missing: only 'sudo' is "\
"supported. use sca security_key fido2_login -h for help." 1
  [ $# -gt 1 ] && error "$command: unexpected argument '$2'. use sca "\
"security_key fido2_login -h for help." 1
  [ "$1" = sudo ] || \
    error "$command: '$1' is not supported: only 'sudo' is. for the login "\
"screen and the console, see 'sudo with a touch' in docs/yubikey.md, which "\
"says how to add the line by hand. nothing was changed." 1
  security_key_fido2_login_service=$1
  if [ $security_key_fido2_login_force = false ] && [ ! -t 0 ]; then
    error "$command: stdin is not a terminal to confirm the change on. "\
"nothing was changed; rerun with -f to change it without a terminal." 1
  fi
  return 0
}
################################################################################
# shows the change to a PAM file, asks for it unless forced, then backs the
# file up and writes the new content, with sudo unless already root. exits
# when not confirmed or when a copy fails.
#
# parameters
#   command  - the command name the messages start with
#   pam_file - the file to change
#   content  - its content now, as security_key_fido2_login_read returns it
#   new      - its new content
#   force    - true to change it without asking
security_key_fido2_login_apply() {
  local command="$1" pam_file="$2" content="$3" new="$4" force="$5"
  local old_file new_file
  old_file=$(mktemp) || error "$command: can't create a temporary file. nothing was changed." 1
  new_file=$(mktemp) || { rm -f "$old_file"; error "$command: can't create a temporary file. nothing was changed." 1; }
  trap 'rm -f "$old_file" "$new_file"' EXIT
  printf '%s' "$content" > "$old_file"
  printf '%s' "$new" > "$new_file"
  echo "the change to $pam_file:"
  diff -u -L "$pam_file" -L "$pam_file (new)" "$old_file" "$new_file"
  if [ "$force" = false ]; then
    local answer=''
    read -r -p "apply it? [y/N] " answer
    case "$answer" in
      y|Y|yes|YES|Yes ) ;;
      * ) error "$command: not confirmed. nothing was changed." 1 ;;
    esac
  fi
  local backup_file
  backup_file="$pam_file.sca-backup-$(date -u +%Y%m%dT%H%M%SZ)"
  local base=$backup_file n=1
  while [ -e "$backup_file" ]; do
    n=$((n + 1))
    backup_file="$base-$n"
  done
  local -a as_root=()
  [ "$(id -u)" -eq 0 ] || as_root=(sudo)
  log_detailed "$command: ${as_root[*]} cp -p $pam_file $backup_file"
  "${as_root[@]}" cp -p "$pam_file" "$backup_file" || \
    error "$command: could not back up $pam_file to $backup_file. nothing was "\
"changed." 1
  log_detailed "$command: ${as_root[*]} cp $new_file $pam_file"
  # cp onto the file keeps its owner and mode
  "${as_root[@]}" cp "$new_file" "$pam_file" || \
    error "$command: could not write $pam_file. its backup is $backup_file: "\
"compare the two, and copy the backup back with sudo cp if they differ." 1
  rm -f "$old_file" "$new_file"
  trap - EXIT
  echo "changed $pam_file. the old one is $backup_file: delete it once sudo works."
}
################################################################################
# prints a file's content followed by x, so that $(...) keeps its trailing
# newlines; the caller removes the x
security_key_fido2_login_read() {
  cat "$1"
  printf x
}
################################################################################
# prints new, without its last newline when content (the original file)
# doesn't end with one, followed by x, as security_key_fido2_login_read does.
# awk ends every line with one: this keeps the file's end as it was.
#
# parameters
#   content - the original content
#   new     - the content awk printed
security_key_fido2_login_same_end() {
  local content="$1" new="$2"
  if [ -n "$content" ] && [ "${content: -1}" != $'\n' ]; then
    new=${new%$'\n'}
  fi
  printf '%sx' "$new"
}
################################################################################
# returns 0 when the PAM file has sca's block: the marker, then the pam line
security_key_fido2_login_has_block() {
  awk -v marker="$security_key_fido2_login_marker" \
      -v line="$security_key_fido2_login_pam_line" '
    prev == marker && $0 == line { found = 1 }
    { prev = $0 }
    END { exit !found }' "$1"
}
################################################################################
# prints the lines of a PAM file, other than comments, that name pam_u2f
security_key_fido2_login_u2f_lines() {
  awk '!/^[[:space:]]*#/ && /pam_u2f/' "$1"
}
################################################################################
# prints the PAM file of a service, under SCA_FIDO2_LOGIN_ROOT
security_key_fido2_login_pam_file() {
  printf '%s\n' "${SCA_FIDO2_LOGIN_ROOT}/etc/pam.d/$1"
}
################################################################################
# prints the path of pam_u2f.so, under SCA_FIDO2_LOGIN_ROOT, or nothing when
# it isn't in a security folder of /lib, /usr/lib, /lib64, /usr/lib64 or one
# of their subfolders (lib/x86_64-linux-gnu/security on Debian)
security_key_fido2_login_module() {
  local dir file
  for dir in /lib /usr/lib /lib64 /usr/lib64; do
    for file in "${SCA_FIDO2_LOGIN_ROOT}$dir/security/pam_u2f.so" \
        "${SCA_FIDO2_LOGIN_ROOT}$dir"/*/security/pam_u2f.so; do
      if [ -f "$file" ]; then
        printf '%s\n' "$file"
        return 0
      fi
    done
  done
}
################################################################################
# prints pam_u2f's default mapping file. sudo usually drops XDG_CONFIG_HOME
# from the environment pam_u2f sees, so that is not followed.
security_key_fido2_login_keys_file() {
  printf '%s\n' "$HOME/.config/Yubico/u2f_keys"
}
################################################################################
# warns, on stderr, when XDG_CONFIG_HOME points somewhere else than ~/.config
security_key_fido2_login_warn_xdg() {
  if [ -n "${XDG_CONFIG_HOME:-}" ] && [ "${XDG_CONFIG_HOME%/}" != "$HOME/.config" ]; then
    echo "warning: XDG_CONFIG_HOME is $XDG_CONFIG_HOME, but sca uses "\
"$(security_key_fido2_login_keys_file): sudo usually drops XDG_CONFIG_HOME, so "\
"pam_u2f looks there." >&2
  fi
  return 0
}
################################################################################
# prints why the mapping file, or its folder, can't be trusted: a symlink, or
# owned by another user. prints nothing when they are fine or absent.
security_key_fido2_login_keys_file_problem() {
  local file
  file=$(security_key_fido2_login_keys_file)
  local path
  for path in "${file%/*}" "$file"; do
    if [ -L "$path" ]; then
      echo "$path is a symlink"
      return 0
    fi
    if [ -e "$path" ] && [ ! -O "$path" ]; then
      echo "$path is not owned by $(id -un)"
      return 0
    fi
  done
}
################################################################################
# exits when the mapping file, or its folder, can't be trusted: whoever can
# write it can sudo as the user
security_key_fido2_login_check_keys_file() {
  local command="$1"
  local problem
  problem=$(security_key_fido2_login_keys_file_problem)
  [ -n "$problem" ] && \
    error "$command: $problem. pam_u2f trusts that file to say which keys can "\
"log in as you, so sca won't use it: replace it with a plain file (or folder) "\
"of your own. nothing was changed." 1
  return 0
}
################################################################################
# prints the credentials of a user in a mapping file, one per line, from its
# first line for that user: user:CRED[:CRED...], each CRED being
# KEY_HANDLE,PUBLIC_KEY[,TYPE,OPTIONS]
#
# parameters
#   file - the mapping file
#   user - the user name
security_key_fido2_login_credentials() {
  [ -f "$1" ] || return 0
  awk -F: -v u="$2" '$1 == u { for (i = 2; i <= NF; i++) if ($i != "") print $i; exit }' "$1"
}
################################################################################
# prints the key handles of a user's credentials, one per line
security_key_fido2_login_handles() {
  security_key_fido2_login_credentials "$1" "$2" | cut -d, -f1
}
################################################################################
# prints sca's records for a user, '<serial> <user> <short key handle>', that
# are not stale: their key handle starts one of handles
#
# parameters
#   user    - the user name
#   handles - the user's key handles, one per line
security_key_fido2_login_records() {
  local file="$HOME/.sca/fido2_login/registered"
  [ -f "$file" ] || return 0
  # key handles are base64: no spaces
  # shellcheck disable=SC2086 # split into one handle per word
  awk -v u="$1" -v hs="$(printf '%s ' $2)" '
    BEGIN { n = split(hs, h, " ") }
    $2 == u && $3 != "" { for (i = 1; i <= n; i++) if (index(h[i], $3) == 1) { print; next } }
  ' "$file"
}
################################################################################
# records that a key was registered for a user, and drops the user's stale
# records
#
# parameters
#   user    - the user name
#   serial  - the key's serial
#   handle  - the start of the new key handle
#   handles - the user's key handles now, one per line
security_key_fido2_login_record() {
  local user="$1" serial="$2" handle="$3" handles="$4"
  local folder="$HOME/.sca/fido2_login"
  local file="$folder/registered"
  local kept=''
  [ -f "$file" ] && kept=$(awk -v u="$user" '$2 != u' "$file")
  local mine
  mine=$(security_key_fido2_login_records "$user" "$handles")
  (
    umask 077
    mkdir -p "$folder" && \
    { [ -n "$kept" ] && printf '%s\n' "$kept"
      [ -n "$mine" ] && printf '%s\n' "$mine"
      printf '%s %s %s\n' "$serial" "$user" "$handle"; } > "$file.new" && \
    mv "$file.new" "$file"
  ) || echo "warning: could not record the key in $file: a second register of it won't be caught." >&2
}
################################################################################
# prints the credential in pamu2fcfg's output (user:CRED, or :CRED with -n),
# without the user and the colon, or nothing when it has none
#
# parameters
#   user   - the user name
#   output - pamu2fcfg's stdout
security_key_fido2_login_credential() {
  local user="$1" output="$2"
  local line
  line=$(printf '%s\n' "$output" | tr -d '\r' | awk 'NF' | tail -n 1)
  if [[ "$line" == "$user:"* ]]; then
    line=${line#"$user:"}
  else
    line=${line#:}
  fi
  [[ "$line" =~ ^[A-Za-z0-9+/=_*-]+,[A-Za-z0-9+/=_-]+(,[A-Za-z0-9+/=_-]*)*$ ]] || return 0
  printf '%s\n' "$line"
}
################################################################################
# adds a credential to a user's line in the mapping file, or a new line for
# the user, through a temporary file in the same folder. every other line is
# kept as it was.
#
# parameters
#   command    - the command name the messages start with
#   file       - the mapping file
#   user       - the user name
#   credential - KEY_HANDLE,PUBLIC_KEY,...
security_key_fido2_login_write() {
  local command="$1" file="$2" user="$3" credential="$4"
  local folder=${file%/*}
  local old='' tmp
  [ -f "$file" ] && old=$(security_key_fido2_login_read "$file")
  old=${old%x}
  local new
  if [ -n "$(security_key_fido2_login_handles "$file" "$user")" ]; then
    new=$(printf '%s' "$old" | awk -F: -v u="$user" -v c="$credential" '
      !done && $1 == u { sub(/:*$/, ""); $0 = $0 ":" c; done = 1 }
      { print }'; echo x)
    new=$(security_key_fido2_login_same_end "$old" "${new%x}")
    new=${new%x}
  else
    new=$old
    [ -n "$new" ] && [ "${new: -1}" != $'\n' ] && new+=$'\n'
    new+="$user:$credential"$'\n'
  fi
  tmp=$(
    umask 077
    mkdir -p "$folder" && mktemp "$folder/u2f_keys.XXXXXX"
  ) || error "$command: could not create $folder or a file in it. nothing "\
"was changed." 1
  if ! { printf '%s' "$new" > "$tmp" && chmod 600 "$tmp" && mv "$tmp" "$file"; }; then
    rm -f "$tmp"
    error "$command: could not write $file. nothing was changed." 1
  fi
}
security_key_fido2_login_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
