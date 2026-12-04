security_key_upload() {
  local force=false
  local device=''
  local OPTS
  OPTS=$(getopt -o hf --long help,force,device: -n "sca security_key upload" -- "$@") || error "failed parsing options. use sca security_key upload -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_upload_help
        return
      ;;
      -f | --force )
        force=true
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
  local entity=$1
  local document=$2
  shift; shift
  log_detailed "security_key_upload: start (entity:'${entity}', document:'${document}')"
  local allowed_values=(ca subca user service host)
  [[ ! " ${allowed_values[@]} " =~ " ${entity} " ]] && \
    error "security_key_upload: invalid value supplied for entity. use sca "\
"security_key upload -h for help." 1

  # the key is waited for once, and then named on every yubico-piv-tool call:
  # left to itself, yubico-piv-tool uses the first reader it finds, which with
  # more than one key attached need not be the one just waited for.
  local device_option=()
  [ -n "$device" ] && device_option=(--device "$device")
  local reader_slot_number
  reader_slot_number=$(security_key_wait_for "${device_option[@]}" "$entity") || exit $?
  local reader_name
  reader_name=$(security_key_reader_name "$reader_slot_number") || exit $?

  local entity_security_key_type=$(eval echo \$${entity}_security_key_type)
  log_detailed "security_key_upload: the key is in reader '${reader_slot_number}' ('${reader_name}'). "
  log_detailed "security_key_upload: the entity security_key_type '${entity_security_key_type}'. "

  # the slot is available for upload, so go ahead and do it
  case "$entity_security_key_type" in
    yubikey )
      local entity_pkcs11_id=$(eval echo \$${entity}_pkcs11_id)
      local entity_yubikey_slot=$(map_pkcs11_id_to_yubikey_slot_id $entity_pkcs11_id)
      local entity_management_key_file=$(eval echo \$${entity}_yubikey_key_file)
      local entity_management_key=$(cat "$entity_management_key_file")
      log_detailed "security_key_upload: the configured entity pkcs11 id '${entity_pkcs11_id}'. "
      log_detailed "security_key_upload: mapped yubikey slot id '${entity_yubikey_slot}'."
      log_detailed "security_key_upload: the management key file '${entity_management_key_file}'."
      # a management key from the file goes to yubico-piv-tool on stdin; with
      # none, yubico-piv-tool prompts for it on the terminal
      [ -n "${entity_management_key}" ] && \
        security_key_require_stdin_input security_key_upload
      # left unexpanded until eval, as the reader name has spaces in it
      local reader_option=''
      [ -n "$reader_name" ] && reader_option=' --reader "${reader_name}"'
      local command_result=0
      local command_output=""
      case "$document" in
        crt )
          # does the destination slot already hold a certificate? decided on a
          # certificate actually coming back, not on an error string:
          # yubico-piv-tool reports "Failed fetching certificate." on STDERR, so
          # grepping its stdout for that never matched, every slot looked
          # occupied, and upload could not succeed without --force.
          # capturing stderr also keeps that message off the terminal, where it
          # appeared on every upload into an empty slot.
          yubico_piv_tool_command='yubico-piv-tool'"${reader_option}"' -a "read-certificate" \
            -s $entity_yubikey_slot'
          log_verbose "security_key_upload: running command ${yubico_piv_tool_command}"
          local slot_read_output=$(eval "${yubico_piv_tool_command}" 2>&1)
          local entity_security_key_slot_occupied=false
          printf '%s\n' "$slot_read_output" | grep -q "BEGIN CERTIFICATE" && \
            entity_security_key_slot_occupied=true
          log_detailed "security_key_upload: slot '${entity_yubikey_slot}' occupied:'${entity_security_key_slot_occupied}', read output:'${slot_read_output}'."
          if [ "$entity_security_key_slot_occupied" = true ]; then
            log_detailed "security_key_upload: certificate found in the slot."
            # slot contains a certificate
            if [ $force = true ]; then
              log_detailed "security_key_upload: due to force flag, deleting the existing certificate."
              yubico_piv_tool_command='yubico-piv-tool'"${reader_option}"' -a delete-certificate -s "$entity_yubikey_slot"'
              run_yubico_piv_tool_command "${yubico_piv_tool_command}" "${entity_management_key}"
            else
              error "security_key_upload: destination slot '$entity_yubikey_slot' already contains a "\
"certificate. please, check the configuration to see if the yubikey slot for "\
"entity $entity has been properly configured. to replace it, re-run this "\
"command with --force. to remove it by hand: yubico-piv-tool -k "\
"<management-key> -a delete-certificate -s $entity_yubikey_slot" 1
            fi
          else
            log_detailed "security_key_upload: certificate not found in the slot."
          fi
          local entity_crt_file=$(eval echo \$${entity}_crt_file)
          log_detailed "security_key_upload: uploading the certificate ${entity_crt_file} to yubikey."
          yubico_piv_tool_command='yubico-piv-tool'"${reader_option}"' -a import-certificate -s "$entity_yubikey_slot" -i "${entity_crt_file}"'
          run_yubico_piv_tool_command "${yubico_piv_tool_command}" "${entity_management_key}"
          security_key_upload_pkcs11_hint "$entity_yubikey_slot" "$entity_pkcs11_id"
        ;;
        key )
          local entity_yubikey_pin_policy=$(eval echo \$${entity}_yubikey_pin_policy)
          local entity_yubikey_touch_policy=$(eval echo \$${entity}_yubikey_touch_policy)
          local entity_key_file=$(eval echo \$${entity}_key_file)
          log_detailed "security_key_upload: the entity's configured yubikey pin policy is '${entity_yubikey_pin_policy}'."
          log_detailed "security_key_upload: the entity's configured yubikey touch policy is '${entity_yubikey_touch_policy}'."
          # TODO: i did not investigate enough to find a way so far to check if a key is already present at
          # the entity_yubikey_slot. maybe it is possibly to determine by it's usage trial
          # in case it exists, we should err unless force is applied
          log_detailed "security_key_upload: uploading the key '${entity_key_file}' to yubikey."
          yubico_piv_tool_command='yubico-piv-tool'"${reader_option}"' --pin-policy="${entity_yubikey_pin_policy}" --touch-policy="${entity_yubikey_touch_policy}" -a import-key -s "${entity_yubikey_slot}" -i "${entity_key_file}"'
          run_yubico_piv_tool_command "${yubico_piv_tool_command}" "${entity_management_key}"
        ;;
        * )
          error "security_key_upload: unknown document $document. supported "\
"values for document are crt and key. use sca security_key upload "\
"-h for help." 1
        ;;
      esac
    ;;
    pkcs11 )
      # TODO: implement for pkcs11
      :
    ;;
    * )
      error "create_crt: cann't upload to yubikey - unsupported entity hw key " \
"type: '$entity_security_key_type' configured for the entity '$entity'." 1
    ;;
  esac
  log_detailed "security_key_upload: finished (entity:'${entity}')"
}
################################################################################
# once a slot holds its certificate, its key is usable through PKCS#11 (TLS
# client auth, ssh). print, on stderr, the module and the URI to give a tool,
# so nobody has to compose them by hand. the URI never carries a PIN or a
# pin-source: the tool asks for the PIN. the upload has already succeeded, so a
# missing ykcs11 module only changes the hint, never the exit status.
#
# parameters
#   slot      - the yubikey slot the certificate went into, such as 9a
#   pkcs11_id - the entity's pkcs11 id, such as 01
security_key_upload_pkcs11_hint() {
  local slot="$1"
  local pkcs11_id="$2"
  local module
  module=$(security_key_ykcs11_module 2>/dev/null)
  [ -n "$module" ] || module="not found. set ykcs11_module in "\
"${config_file:-~/.sca/config/sca.config} to the ykcs11 path"
  >&2 cat <<____EOM
the certificate is in slot $slot. to use its key through PKCS#11:
  module: $module
  key:    pkcs11:id=%${pkcs11_id};type=private
____EOM
}
security_key_upload_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}

run_yubico_piv_tool_command() {
  local cmd=$1
  local key=$2

  # the input file is given with -i, so that stdin is free for the management
  # key: it goes there with --stdin-input (see
  # security_key_require_stdin_input), never on the command line. with no key
  # in the file, a bare -k makes yubico-piv-tool prompt for it on the terminal.
  if [ ! "${key}" == "" ]; then
    log_detailed "run_yubico_piv_tool_command: entity management key is set, so it goes on stdin"
    cmd="2>&1 ${yubico_piv_tool_command} --stdin-input -k"
    log_verbose "run_yubico_piv_tool_command: running command ${cmd}"
    command_output=$(eval "${cmd}" <<< "${key}")
  else
    cmd="2>&1 ${yubico_piv_tool_command} -k"
    log_verbose "run_yubico_piv_tool_command: running command ${cmd}"
    command_output=$(eval "${cmd}")
  fi
  command_result="$?"
  log_detailed "run_yubico_piv_tool_command: the command output was: '${command_output}'."
  if [ ! "${command_result}" == "0" ] || [[ "${command_output}" == *"Failed"* ]]; then
    error "run_yubico_piv_tool_command: error '${command_result}' while running the yubico-piv-tool command - output ${command_output}." ${command_result}
  fi
}
