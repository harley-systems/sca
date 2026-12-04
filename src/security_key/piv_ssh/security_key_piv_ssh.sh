################################################################################
# SSH with the PIV key of an sca entity (the user by default, slot 9a): print
# its SSH public key, read from the card, and load the card into ssh-agent
# through the ykcs11 PKCS#11 module.
#
# the PIN is only ever read from the entity's PIN file by an askpass helper
# ssh-add runs, or typed on the terminal: it is never on a command line or in
# the log.
security_key_piv_ssh() {
  local mode="$1"
  case "$mode" in
    -h | --help )
      security_key_piv_ssh_help
      return
      ;;
    setup|public_key )
      shift
      log_detailed "security_key_piv_ssh: start (mode=${mode})"
      security_key_piv_ssh_$mode "$@"
      ;;
    * )
      error "security_key_piv_ssh: invalid value '$mode' for the mode. supported "\
"values are 'setup' and 'public_key'. use sca security_key piv_ssh -h for help." 1
      ;;
  esac
}
################################################################################
# sca security_key piv_ssh public_key
security_key_piv_ssh_public_key() {
  local device=''
  local output=''
  local OPTS
  OPTS=`getopt -o ho: --long help,device:,output: -n "sca security_key piv_ssh public_key" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key piv_ssh -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_piv_ssh_help
        return
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      -o | --output )
        output=$2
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
  local entity
  entity=$(security_key_piv_ssh_entity public_key "$@") || exit $?
  security_key_piv_ssh_need_tools public_key ykman ssh-keygen
  log_detailed "security_key_piv_ssh_public_key: started (entity=$entity, device='$device', output='$output')"
  [ -n "$output" ] && [ -e "$output" ] && \
    error "security_key_piv_ssh public_key: '$output' already exists and is "\
"never overwritten. choose another file with -o FILE." 1
  local serial slot
  serial=$(security_key_openpgp_select_device "security_key_piv_ssh public_key" "$device") || exit $?
  slot=$(security_key_piv_ssh_slot "$entity") || exit $?
  log_detailed "security_key_piv_ssh_public_key: serial=$serial slot=$slot"

  local work_folder
  work_folder=$(mktemp -d) || error "security_key_piv_ssh public_key: could not "\
"create a temporary folder." 1
  local tmp=''
  trap 'rm -rf "$work_folder" ${tmp:+"$tmp"}' EXIT
  # ykman reads the public key from the slot's metadata (firmware 5.3 and
  # newer), or else from the slot's certificate
  if ! ykman --device "$serial" piv keys export "$slot" "$work_folder/key.pem" \
      > /dev/null 2> "$work_folder/ykman.err" || [ ! -s "$work_folder/key.pem" ]; then
    log_detailed "security_key_piv_ssh_public_key: ykman: $(cat "$work_folder/ykman.err")"
    error "security_key_piv_ssh public_key: slot $slot of the YubiKey $serial holds "\
"no key, or its public key could not be read ('ykman --device $serial piv keys "\
"export $slot -'). put the $entity key on it first (sca create key $entity), or "\
"choose another card with --device SERIAL. a YubiKey older than firmware 5.3 "\
"also needs a certificate in the slot (sca security_key upload $entity crt)." 1
  fi
  local key
  if ! key=$(ssh-keygen -i -m PKCS8 -f "$work_folder/key.pem" 2> "$work_folder/ssh-keygen.err") \
      || [ -z "$key" ]; then
    log_detailed "security_key_piv_ssh_public_key: ssh-keygen: $(cat "$work_folder/ssh-keygen.err")"
    local key_type
    key_type=$(ykman --device "$serial" piv keys info "$slot" 2>/dev/null | \
      sed -n 's/^Algorithm:[[:space:]]*//p' | head -n 1)
    error "security_key_piv_ssh public_key: ssh-keygen can not convert the "\
"${key_type:-unknown} key in slot $slot of the YubiKey $serial to an SSH key. "\
"RSA and ECC P-256/P-384 keys are supported; Ed25519 and X25519 PIV keys are not." 1
  fi
  key="$key piv:$serial:$slot"
  if [ -z "$output" ]; then
    printf '%s\n' "$key"
  else
    tmp=$(mktemp "$(dirname "$output")/.sca-piv-ssh.XXXXXX") || \
      error "security_key_piv_ssh public_key: could not create a temporary "\
"file next to '$output'." 1
    printf '%s\n' "$key" > "$tmp" || \
      error "security_key_piv_ssh public_key: could not write '$tmp'." 1
    chmod 644 "$tmp"
    # -n: a file that appeared meanwhile is still not overwritten
    if ! mv -n "$tmp" "$output" || [ -e "$tmp" ]; then
      error "security_key_piv_ssh public_key: could not write '$output'." 1
    fi
    >&2 echo "the SSH public key was written to '$output'. add it to the server's ~/.ssh/authorized_keys."
  fi
  rm -rf "$work_folder"
  trap - EXIT
  log_detailed "security_key_piv_ssh_public_key: finished (output='$output')"
}
################################################################################
# sca security_key piv_ssh setup
security_key_piv_ssh_setup() {
  local device=''
  local agent=false
  local dry_run=false
  local OPTS
  OPTS=`getopt -o hn --long help,device:,agent,dry-run -n "sca security_key piv_ssh setup" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key piv_ssh -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_piv_ssh_help
        return
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      --agent )
        agent=true
        shift
      ;;
      -n | --dry-run )
        dry_run=true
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
  local entity
  entity=$(security_key_piv_ssh_entity setup "$@") || exit $?
  if [ $agent = true ]; then
    security_key_piv_ssh_need_tools setup ykman ssh-add
  else
    security_key_piv_ssh_need_tools setup ykman
  fi
  log_detailed "security_key_piv_ssh_setup: started (entity=$entity, device='$device', agent=$agent, dry_run=$dry_run)"
  local serial slot module
  serial=$(security_key_openpgp_select_device "security_key_piv_ssh setup" "$device") || exit $?
  slot=$(security_key_piv_ssh_slot "$entity") || exit $?
  module=$(security_key_ykcs11_module) || exit $?
  log_detailed "security_key_piv_ssh_setup: serial=$serial slot=$slot module='$module'"

  if [ $agent = false ]; then
    cat <<____EOM
the $entity key is in slot $slot of the YubiKey $serial. to have ssh use the
card directly, add this to ~/.ssh/config (sca does not edit it):

  Host *
      PKCS11Provider $module

ssh then offers every key on every attached YubiKey, and asks for the PIN on
each connection. loading the card into ssh-agent once is the recommended way:

  sca security_key piv_ssh setup --agent${device:+ --device $device} $entity

get the public key for the server with
'sca security_key piv_ssh public_key${device:+ --device $device} $entity'.
____EOM
    log_detailed "security_key_piv_ssh_setup: finished (agent=false)"
    return 0
  fi

  # ssh-add -s logs in to every token the module shows, so with a second
  # YubiKey attached the PIN would be tried on it too and cost it a retry
  local count
  count=$(ykman list --serials 2>/dev/null | awk 'NF' | wc -l)
  [ "$count" -gt 1 ] && \
    error "security_key_piv_ssh setup: --agent needs exactly one YubiKey "\
"attached, and $count are. ssh-add would try the PIN on every one of them, "\
"using up a retry on the others. unplug all but $serial and rerun." 1

  # the PIN file whatever the entity's PIN policy: ssh-add -s always logs in,
  # so get_yubikey_pin_file_parameter, which is gated on the policy, would
  # leave the user prompted for a PIN sca has
  local pin_file_name="${entity}_yubikey_pin_file"
  local pin_file="${!pin_file_name}"
  [ -s "$pin_file" ] || pin_file=''
  if [ -n "$pin_file" ]; then
    log_detailed "security_key_piv_ssh_setup: the PIN is read from $pin_file"
  elif [ ! -t 0 ]; then
    error "security_key_piv_ssh setup: there is no PIN file for '$entity' "\
"(${!pin_file_name}), and no terminal for ssh-add to ask for the PIN on. "\
"run this from a terminal, or put the PIN in that file. the agent and the card "\
"were not touched." 1
  fi

  security_key_piv_ssh_warn_other_slots "$serial" "$slot"

  if [ $dry_run = true ]; then
    echo "would run ssh-add -s $module"
    log_detailed "security_key_piv_ssh_setup: finished (dry_run=true)"
    return 0
  fi

  if [ -z "${SSH_AUTH_SOCK:-}" ]; then
    error "security_key_piv_ssh setup: no ssh-agent is running (SSH_AUTH_SOCK is "\
"not set). start one with 'eval \"\$(ssh-agent)\"' and rerun." 1
  fi
  ssh-add -l > /dev/null 2>&1
  [ $? -eq 2 ] && \
    error "security_key_piv_ssh setup: could not reach ssh-agent at "\
"'$SSH_AUTH_SOCK'. start one with 'eval \"\$(ssh-agent)\"' and rerun." 1

  local work_folder=''
  if [ -n "$pin_file" ]; then
    # ssh-add reads the PIN from the terminal, never from stdin. an askpass
    # helper hands it the PIN file's content instead; only the file's path is
    # ever in the environment.
    work_folder=$(mktemp -d) || error "security_key_piv_ssh setup: could not "\
"create a temporary folder." 1
    trap "rm -rf '$work_folder'" EXIT
    printf '#!/bin/sh\nexit 0\n' > "$work_folder/probe"
    printf '#!/bin/sh\nexec cat "$SCA_PIV_SSH_PIN_FILE"\n' > "$work_folder/askpass"
    chmod 700 "$work_folder/probe" "$work_folder/askpass"
    "$work_folder/probe" 2> /dev/null || error "security_key_piv_ssh setup: can "\
"not run programs from the temporary folder $work_folder, which ssh-add needs to "\
"be handed the PIN. set TMPDIR to a folder that allows it." 1
  fi
  # no touch prompt: ssh-add -s only logs in, a touch is needed when ssh signs
  log_verbose "ssh-add -s $module"
  local rc=0
  if [ -n "$pin_file" ]; then
    SCA_PIV_SSH_PIN_FILE="$pin_file" SSH_ASKPASS="$work_folder/askpass" \
      SSH_ASKPASS_REQUIRE=force ssh-add -s "$module" < /dev/null || rc=$?
  else
    ssh-add -s "$module" || rc=$?
  fi
  if [ -n "$work_folder" ]; then
    rm -rf "$work_folder"
    trap - EXIT
  fi
  # never retried: a wrong PIN would use up another try
  [ $rc -eq 0 ] || \
    error "security_key_piv_ssh setup: 'ssh-add -s $module' failed. the likely "\
"causes are: a wrong PIN (one try was used: check ${pin_file:-the PIN} and "\
"'ykman --device $serial piv info' for the tries left); the module is already "\
"loaded in this agent (remove it with 'ssh-add -e $module' and rerun); or "\
"ssh-agent does not allow the module, since by default it only loads modules "\
"under /usr/lib*/* and /usr/local/lib*/* (start it with -P naming the module's "\
"folder, e.g. on macOS with Homebrew)." 1
  cat <<____EOM
the YubiKey $serial is loaded in ssh-agent. 'ssh-add -L' lists its keys; the
$entity key is the one in slot $slot. ssh uses the agent with no extra
configuration. unplugging the card, or restarting the agent, drops it: rerun
this command then.
____EOM
  log_detailed "security_key_piv_ssh_setup: finished (agent=true)"
}
################################################################################
# prints the entity a mode acts on: the one argument left after the options,
# or user. anything else exits with an error.
#
# parameters
#   mode - setup or public_key, for the message
#   args - what is left of the command line
security_key_piv_ssh_entity() {
  local mode="$1"
  shift
  [ $# -gt 1 ] && error "security_key_piv_ssh $mode: unexpected argument '$2'. "\
"use sca security_key piv_ssh -h for help." 1
  local entity="${1:-user}"
  case "$entity" in
    ca|subca|user|host|service ) echo "$entity" ;;
    * )
      error "security_key_piv_ssh $mode: invalid value '$entity' for the entity. "\
"supported values are 'ca', 'subca', 'user', 'host' and 'service'. use sca "\
"security_key piv_ssh -h for help." 1
      ;;
  esac
}
################################################################################
# prints the PIV slot of the entity's key, from its ykcs11 PKCS#11 id
#
# parameters
#   entity - ca, subca, user, host or service
security_key_piv_ssh_slot() {
  local entity="$1"
  local pkcs11_id_name="${entity}_pkcs11_id"
  local slot
  slot=$(map_pkcs11_id_to_yubikey_slot_id "${!pkcs11_id_name}") || exit $?
  [ -n "$slot" ] && [ "$slot" != 0 ] || \
    error "security_key_piv_ssh: '$entity' has no PIV slot: ${pkcs11_id_name} "\
"is '${!pkcs11_id_name}'. set it with sca config set." 1
  echo "$slot"
}
################################################################################
# exits with what to do when one of the tools is missing
#
# parameters
#   mode  - setup or public_key, for the message
#   tool... - the commands the mode runs
security_key_piv_ssh_need_tools() {
  local mode="$1"
  shift
  local tool
  for tool in "$@"; do
    command -v "$tool" >/dev/null 2>&1 && continue
    error "security_key_piv_ssh $mode: $tool not found. install the YubiKey "\
"tools with sca install --yubikey-support." 1
  done
}
################################################################################
# warns that ssh-agent will hold every key on the card, not only the entity's,
# and names the other slots that hold one
#
# parameters
#   serial - the card
#   slot   - the entity's slot
security_key_piv_ssh_warn_other_slots() {
  local serial="$1"
  local slot="$2"
  # ykman piv info has a "Slot 9C (SIGNATURE):" line for every slot with a
  # certificate. the slots of the sca entities are asked about one by one as
  # well (ykman piv keys info, firmware 5.3 and newer), so that a CA or SubCA
  # key with no certificate is named too.
  local found entity entity_slot
  found=$(ykman --device "$serial" piv info 2>/dev/null | \
    sed -n 's/^Slot \([0-9A-Fa-f][0-9A-Fa-f]\).*/\1/p')
  for entity in ca subca user host service; do
    entity_slot=$(security_key_piv_ssh_slot "$entity" 2>/dev/null) || continue
    [ "$entity_slot" = "$slot" ] && continue
    printf '%s\n' "$found" | grep -qixF -- "$entity_slot" && continue
    ykman --device "$serial" piv keys info "$entity_slot" > /dev/null 2>&1 && \
      found+=$'\n'"$entity_slot"
  done
  local others
  others=$(printf '%s\n' "$found" | tr 'A-F' 'a-f' | awk 'NF' | sort -u | \
    grep -vxF -- "$(printf '%s' "$slot" | tr 'A-F' 'a-f')" | \
    awk '{ printf "%s%s", sep, $1; sep=", " }')
  log_detailed "security_key_piv_ssh_warn_other_slots: other slots='$others'"
  [ -z "$others" ] && return 0
  >&2 cat <<____EOM
warning: ssh-agent loads every key on the card, so the keys in slots $others
of the YubiKey $serial can be used through the agent too, not only the one in
slot $slot. if one of them is the CA or SubCA key, anything that can reach the
agent can have it sign arbitrary data. never forward this agent (keep
ForwardAgent no). only a touch policy of 'always' on those slots prevents it.
____EOM
}
security_key_piv_ssh_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
