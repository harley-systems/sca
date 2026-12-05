################################################################################
# list the FIDO2 credentials on a yubikey (passkeys and resident SSH keys), or
# delete one
#
# the FIDO2 PIN is read with read -s or from a file, never from argv, and
# reaches ykman fido credentials on its stdin, written by the printf builtin.
# it is never logged or printed. the preflight of fido2_init runs first: with
# no PIN set, a blocked one, or one try left, no PIN is read or tried.
#
# ykman 5's --csv output is the only one with the full credential IDs, so
# ykman 4 is refused. sca resolves a delete's ID prefix itself, and hands
# ykman the one full ID it matched.
#
# RP IDs, user names and display names come from websites: their control
# characters are removed before they are printed, and an RP ID only names a
# ~/.ssh file when it is ssh: followed by letters, digits, '.', '_' and '-'.
security_key_fido2_credentials() {
  local mode="$1"
  case "$mode" in
    -h | --help )
      security_key_fido2_credentials_help
      return
      ;;
    list|delete )
      shift
      log_detailed "security_key_fido2_credentials: start (mode=${mode})"
      security_key_fido2_credentials_$mode "$@"
      ;;
    * )
      error "security_key_fido2_credentials: invalid value '$mode' for the mode. "\
"supported values are 'list' and 'delete'. use sca security_key "\
"fido2_credentials -h for help." 1
      ;;
  esac
}
################################################################################
# sca security_key fido2_credentials list
security_key_fido2_credentials_list() {
  local command="security_key_fido2_credentials list"
  local device=''
  local pin_file=''
  local OPTS
  OPTS=`getopt -o h --long help,device:,pin-file: \
    -n "sca security_key fido2_credentials list" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key fido2_credentials -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_fido2_credentials_help
        return
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      --pin-file )
        pin_file=$2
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
"fido2_credentials -h for help." 1
  log_detailed "$command: started (device='$device', pin_file='$pin_file')"
  security_key_fido2_credentials_preflight "$command" "$device" "$pin_file"
  security_key_fido2_credentials_read "$command"
  local creds=$security_key_fido2_credentials_records
  local count=0
  [ -n "$creds" ] && count=$(printf '%s\n' "$creds" | wc -l | tr -d ' ')
  log_detailed "$command: $count credential(s)"
  local key_name=$security_key_fido2_credentials_key_name
  local remaining
  remaining=$(printf '%s\n' "$security_key_fido2_info" | \
    sed -n 's/^[[:space:]]*Credential storage remaining:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1)
  if [ "$count" -eq 0 ]; then
    echo "no passkeys or resident SSH keys on $key_name."
  else
    echo "$count passkey(s) and resident SSH key(s) on $key_name:"
    echo
    local id short rp user display file width
    width=$(printf '%s\n' "$creds" | awk -F$'\037' '{ if (length($3) > w) w = length($3) } END { print w + 0 }')
    while IFS=$'\037' read -r id short rp user display; do
      [ -n "$display" ] && [ "$display" != "$user" ] && user="$user ($display)"
      printf '  %s  %-*s  %s\n' "$short" "$width" "$rp" "${user:--}"
      file=$(security_key_fido2_credentials_ssh_file "$rp")
      [ -n "$file" ] && printf '  %*s  key file: %s (matched by name)\n' "${#short}" '' "$file"
    done <<< "$creds"
  fi
  [ -n "$remaining" ] && echo "room for $remaining more on the key."
  if [ "$count" -gt 0 ]; then
    echo
    echo "delete one with: sca security_key fido2_credentials delete"\
"$(security_key_fido2_credentials_device_arg) ID"
  fi
  log_detailed "$command: finished"
}
################################################################################
# sca security_key fido2_credentials delete
security_key_fido2_credentials_delete() {
  local command="security_key_fido2_credentials delete"
  local device=''
  local pin_file=''
  local force=false
  local OPTS
  OPTS=`getopt -o hf --long help,device:,pin-file:,force \
    -n "sca security_key fido2_credentials delete" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key fido2_credentials -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_fido2_credentials_help
        return
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      --pin-file )
        pin_file=$2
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
  [ $# -eq 0 ] && error "$command: the credential ID to delete is missing: give "\
"the start of it, as 'sca security_key fido2_credentials list' shows it. "\
"nothing was deleted." 1
  [ $# -gt 1 ] && error "$command: unexpected argument '$2'. use sca security_key "\
"fido2_credentials -h for help. nothing was deleted." 1
  # ykman lists a shortened ID as abcd1234...
  local prefix=$1
  while [[ "$prefix" == *. ]]; do prefix=${prefix%.}; done
  [[ "$prefix" =~ ^[0-9A-Fa-f]+$ ]] || \
    error "$command: '$1' is not a credential ID: give the start of one, in hex, "\
"as 'sca security_key fido2_credentials list' shows it. nothing was deleted." 1
  prefix=$(printf '%s' "$prefix" | tr 'A-F' 'a-f')
  if [ $force = false ] && [ ! -t 0 ]; then
    error "$command: stdin is not a terminal to confirm the deletion on. "\
"nothing was deleted; rerun with -f to delete without a terminal." 1
  fi
  log_detailed "$command: started (device='$device', pin_file='$pin_file', "\
"force=$force, prefix='$prefix')"
  security_key_fido2_credentials_preflight "$command" "$device" "$pin_file"
  security_key_fido2_credentials_read "$command"
  local key_name=$security_key_fido2_credentials_key_name
  local matches count
  matches=$(printf '%s\n' "$security_key_fido2_credentials_records" | \
    awk -F$'\037' -v p="$prefix" 'NF && index($1, p) == 1')
  count=0
  [ -n "$matches" ] && count=$(printf '%s\n' "$matches" | wc -l | tr -d ' ')
  log_detailed "$command: $count credential(s) match"
  [ "$count" -eq 0 ] && \
    error "$command: no credential ID on $key_name starts with '$prefix'. list "\
"them with sca security_key fido2_credentials list"\
"$(security_key_fido2_credentials_device_arg). nothing was deleted." 1
  if [ "$count" -gt 1 ]; then
    error "$command: $count credentials on $key_name start with '$prefix':"\
"$(printf '%s\n' "$matches" | awk -F$'\037' '{ printf "\n  %s  %s", $1, $3 }')
give more of the ID. nothing was deleted." 1
  fi
  local id short rp user display
  IFS=$'\037' read -r id short rp user display <<< "$matches"
  [ -n "$display" ] && [ "$display" != "$user" ] && user="$user ($display)"
  local file
  file=$(security_key_fido2_credentials_ssh_file "$rp")
  {
    echo "the credential on $key_name:"
    echo "  $id"
    echo "  $rp  ${user:--}"
    if [[ "$rp" == ssh:* ]]; then
      echo "it is a resident SSH key. once it is deleted, these stop working: remove"
      echo "them (sca deletes no file)"
      if [ -n "$file" ]; then
        echo "  $file (matched by name)"
      else
        echo "  its key file in ~/.ssh, if you kept one"
      fi
      echo "  its lines in the servers' authorized_keys"
    else
      echo "it is a passkey. once it is deleted, logging in to $rp with it stops working."
    fi
  } >&2
  if [ $force = false ]; then
    local answer=''
    read -r -p "delete it? [y/N] " answer
    case "$answer" in
      y|Y|yes|YES|Yes ) ;;
      * ) error "$command: not confirmed. nothing was deleted." 1 ;;
    esac
  fi
  log_detailed "$command: ykman ${security_key_fido2_credentials_ykman_device[*]} "\
"fido credentials delete --force $id, the PIN on stdin"
  local ykman_output
  ykman_output=$(printf '%s\n' "$security_key_fido2_credentials_pin" | \
    ykman "${security_key_fido2_credentials_ykman_device[@]}" fido credentials delete \
      --force "$id" 2>&1) || \
    security_key_fido2_credentials_fail "$command" delete "$ykman_output"
  echo "deleted the credential $short ($rp) from $key_name."
  if [[ "$rp" == ssh:* ]]; then
    echo "remove ${file:-its key file in ~/.ssh} and its lines in the servers' authorized_keys."
  fi
  log_detailed "$command: finished"
}
################################################################################
# the checks before any 'ykman fido credentials' call, then the PIN. each
# refusal exits before the PIN is read. sets
#   security_key_fido2_credentials_ykman_device - --device SERIAL, or nothing
#   security_key_fido2_credentials_key_name     - "the YubiKey SERIAL"
#   security_key_fido2_credentials_serial       - the serial, or empty
#   security_key_fido2_credentials_pin          - the FIDO2 PIN
#   security_key_fido2_info                     - the output of 'ykman fido info'
#
# parameters
#   command  - the command name the messages start with
#   device   - the serial asked for with --device, or empty
#   pin_file - the file to read the PIN from, or empty to ask for it
security_key_fido2_credentials_preflight() {
  local command="$1" device="$2" pin_file="$3"
  command -v ykman >/dev/null 2>&1 || \
    error "$command: ykman not found. on Ubuntu/Debian sca install --fido2 "\
"installs it." 1
  local serial
  serial=$(security_key_ykman_select_device "$command" "$device") || exit $?
  # a Security Key series key often has no serial: then it is the only key,
  # and ykman finds it without --device
  security_key_fido2_credentials_serial=$serial
  security_key_fido2_credentials_ykman_device=()
  security_key_fido2_credentials_key_name='the YubiKey'
  if [ -n "$serial" ]; then
    security_key_fido2_credentials_ykman_device=(--device "$serial")
    security_key_fido2_credentials_key_name="the YubiKey $serial"
  fi
  local key_name=$security_key_fido2_credentials_key_name
  log_detailed "$command: acting on the yubikey with serial '$serial'"

  security_key_fido2_init_read_info "$command" "${security_key_fido2_credentials_ykman_device[@]}"
  local state=$security_key_fido2_pin_state
  log_detailed "$command: pin state '$state', retries '$security_key_fido2_pin_retries'"
  [ "$state" = not_set ] && \
    error "$command: no FIDO2 PIN is set on $key_name, so it holds no passkeys "\
"or resident SSH keys. set one with sca security_key fido2_init"\
"$(security_key_fido2_credentials_device_arg). nothing was changed." 1
  security_key_fido2_init_check_tries "$command" "$state" \
    "$security_key_fido2_pin_retries" "$key_name"

  # ykman 4 lists no credential IDs, and its delete matches names too
  ykman fido credentials list --help </dev/null 2>&1 | grep -q -- '--csv' || \
    error "$command: this ykman ($(ykman --version 2>/dev/null | head -n 1)) "\
"can't list the credential IDs: it needs ykman 5 or newer (sca install "\
"--fido2). nothing was changed." 1

  security_key_openpgp_get_pin "$command" security_key_fido2_credentials_pin \
    "FIDO2 PIN" --pin-file "$pin_file" false
  # an impossible one would cost a try
  security_key_fido2_init_check_pin "$command" "FIDO2 PIN" \
    "$security_key_fido2_credentials_pin" 4
}
################################################################################
# runs 'ykman fido credentials list --csv' with the PIN on its stdin, and sets
# security_key_fido2_credentials_records to its credentials, one per line, as
# security_key_fido2_credentials_parse prints them, with the short ID as the
# second field. exits when ykman fails or prints no CSV.
#
# parameters
#   command - the command name the messages start with
security_key_fido2_credentials_read() {
  local command="$1"
  log_detailed "$command: ykman ${security_key_fido2_credentials_ykman_device[*]} "\
"fido credentials list --csv, the PIN on stdin"
  local output records
  output=$(printf '%s\n' "$security_key_fido2_credentials_pin" | \
    ykman "${security_key_fido2_credentials_ykman_device[@]}" fido credentials list --csv 2>&1) || \
    security_key_fido2_credentials_fail "$command" list "$output"
  records=$(security_key_fido2_credentials_parse "$output") || \
    error "$command: ykman fido credentials list printed no credential list: "\
"$(printf '%s\n' "$output" | tr -d '\r' | awk 'NF' | tail -n 1 | tr -d '[:cntrl:]'). "\
"nothing was changed." 1
  security_key_fido2_credentials_records=$(printf '%s\n' "$records" | security_key_fido2_credentials_short_ids)
}
################################################################################
# parses the output of 'ykman fido credentials list --csv' (ykman 5): a header
# row naming the columns (credential_id, rp_id, user_name, user_display_name,
# user_id), then one row per credential, with \r\n line ends. prints one line
# per credential, its fields separated by \037 (unit separator: a control
# character, so in no field, and not a tab, which read merges when a field is
# empty):
#   <credential ID, lower case hex> <RP ID> <user name> <display name>
# with the control characters (and so the separator and line breaks) removed
# from every field. rows whose ID is not hex are dropped. returns 1 when there
# is no header row, one with credential_id and rp_id columns. lines before it
# (warnings) are ignored.
#
# plain POSIX awk: mawk and BSD awk have no FPAT.
#
# parameters
#   csv - the output of ykman
security_key_fido2_credentials_parse() {
  printf '%s\n' "$1" | awk '
    # split the CSV record s into f[1..n]; quoted fields may hold commas,
    # line breaks and doubled quotes. returns n
    function split_csv(s, f,    n, i, c, field, quoted) {
      n = 0; field = ""; quoted = 0
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (quoted) {
          if (c == "\"") {
            if (substr(s, i + 1, 1) == "\"") { field = field "\""; i++ }
            else quoted = 0
          } else field = field c
        } else if (c == "\"") quoted = 1
        else if (c == ",") { f[++n] = field; field = "" }
        else field = field c
      }
      f[++n] = field
      return n
    }
    function clean(s) {
      gsub(/[[:cntrl:]]/, "", s)
      return s
    }
    # the number of quotes in s
    function quotes(s,    t) {
      t = s
      return gsub(/"/, "", t)
    }
    {
      sub(/\r$/, "")
      # a quoted field with a line break spans lines: join them first
      if (pending != "") { line = pending "\n" $0 } else line = $0
      if (quotes(line) % 2) { pending = line; next }
      pending = ""
      if (!header) {
        n = split_csv(line, h)
        id_col = rp_col = user_col = display_col = 0
        for (j = 1; j <= n; j++) {
          if (h[j] == "credential_id") id_col = j
          else if (h[j] == "rp_id") rp_col = j
          else if (h[j] == "user_name") user_col = j
          else if (h[j] == "user_display_name" || h[j] == "display_name") display_col = j
        }
        if (id_col && rp_col) header = 1
        next
      }
      if (line == "") next
      split("", f)
      n = split_csv(line, f)
      id = tolower(clean(f[id_col]))
      if (id !~ /^[0-9a-f]+$/) next
      printf "%s\037%s\037%s\037%s\n", id, clean(f[rp_col]), \
        (user_col ? clean(f[user_col]) : ""), (display_col ? clean(f[display_col]) : "")
    }
    END { exit !header }'
}
################################################################################
# reads security_key_fido2_credentials_parse lines on stdin, and prints them
# with a short ID inserted as the second field: the shortest start of the ID,
# at least 8 characters, that no other listed ID starts with
security_key_fido2_credentials_short_ids() {
  awk -F$'\037' -v OFS=$'\037' '
    NF { n++; line[n] = $0; id[n] = $1 }
    END {
      for (i = 1; i <= n; i++) {
        len = 8
        for (j = 1; j <= n; j++) {
          if (j == i) continue
          while (len < length(id[i]) && substr(id[j], 1, len) == substr(id[i], 1, len)) len++
        }
        rest = substr(line[i], length(id[i]) + 2)
        print id[i], substr(id[i], 1, len), rest
      }
    }'
}
################################################################################
# prints the ~/.ssh key file that fido2_ssh create or ssh-keygen -K writes for
# a resident SSH key with this RP ID (id_ecdsa_sk_rk_APP, id_ed25519_sk_rk_APP;
# without _APP for a bare ssh:), when one exists. nothing for any other RP ID:
# it comes from the key, and only one of letters, digits, '.', '_' and '-' is
# ever made into a path.
#
# parameters
#   rp - the RP ID
security_key_fido2_credentials_ssh_file() {
  local rp="$1"
  [[ "$rp" =~ ^ssh:[A-Za-z0-9._-]*$ ]] || return 0
  local app=${rp#ssh:} suffix='' type file
  [ -n "$app" ] && suffix="_$app"
  for type in ecdsa ed25519; do
    file="$HOME/.ssh/id_${type}_sk_rk${suffix}"
    if [ -f "$file" ]; then
      printf '%s\n' "$file"
      return 0
    fi
  done
}
################################################################################
# prints " --device SERIAL" for the key in use, or nothing
security_key_fido2_credentials_device_arg() {
  [ -n "${security_key_fido2_credentials_serial:-}" ] && \
    printf ' --device %s' "$security_key_fido2_credentials_serial"
  return 0
}
################################################################################
# exits with a clear message for a failed 'ykman fido credentials' call
#
# parameters
#   command - the command name the messages start with
#   action  - list or delete
#   output  - ykman's stdout and stderr, which never hold the PIN
security_key_fido2_credentials_fail() {
  local command="$1" action="$2" output="$3"
  local key_name=$security_key_fido2_credentials_key_name
  local message
  message=$(printf '%s\n' "$output" | tr -d '\r' | \
    sed -e 's/^\(Enter [^:]*: \)*//' -e 's/^Error: //' | awk 'NF' | tail -n 1 | \
    tr -d '[:cntrl:]')
  log_detailed "$command: ykman fido credentials $action failed: '$message'"
  if printf '%s\n' "$output" | grep -qiE 'wrong pin|PIN_INVALID'; then
    security_key_fido2_init_read_info "$command" "${security_key_fido2_credentials_ykman_device[@]}"
    error "$command: the YubiKey rejected the FIDO2 PIN "\
"(${security_key_fido2_pin_retries:-unknown} tries left). nothing was changed." 1
  fi
  if printf '%s\n' "$output" | grep -qiE 'currently blocked|re-insert|PIN_AUTH_BLOCKED'; then
    security_key_fido2_init_power_cycle "$command" "$key_name"
  fi
  if printf '%s\n' "$output" | grep -qiE 'PIN is blocked|PIN_BLOCKED'; then
    security_key_fido2_init_blocked "$command" "$key_name"
  fi
  error "$command: ykman could not $action the FIDO2 credentials of $key_name: "\
"${message:-no output}. nothing was changed." 1
}
security_key_fido2_credentials_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
