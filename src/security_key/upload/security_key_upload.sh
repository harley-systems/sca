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

  # a pin or touch policy that yubico-piv-tool would refuse on import-key (a
  # hand edit, or an older sca) is named before the key is waited for
  if [ "$document" = key ] && \
    [ "$(eval echo \$${entity}_security_key_type)" = yubikey ]; then
    local policy_setting policy_value allowed
    for policy_setting in yubikey_pin_policy yubikey_touch_policy; do
      policy_value=$(eval echo \$${entity}_${policy_setting})
      allowed=$(common_yubikey_policy_check "$policy_setting" "$policy_value") || \
        error "security_key_upload: ${entity}_${policy_setting} is '${policy_value}' in "\
"sca.config; allowed values are ${allowed}. fix it with: sca config set "\
"${entity} ${policy_setting} <value>" 1
    done
  fi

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
      # the serial of the key written to, for ykman: the slot's metadata says
      # whether it holds a key, and which. read before anything is changed.
      local serial="$device"
      [ -z "$serial" ] && serial=$(security_key_id --security-key-type yubikey | \
        awk -v nr="$reader_slot_number" '$2 == nr { print $1; exit }')
      log_detailed "security_key_upload: the key's serial '${serial}'."
      case "$document" in
        crt )
          local entity_crt_file=$(eval echo \$${entity}_crt_file)
          # only a certificate for the slot's own key goes in. --force replaces
          # a certificate for that key, never installs one for another key.
          local crt_check_reason
          crt_check_reason=$(security_key_upload_crt_check "$serial" \
            "$entity_yubikey_slot" "$entity_crt_file")
          case $? in
            1 )
              error "security_key_upload: slot $entity_yubikey_slot of the "\
"security key $serial holds no private key, so the certificate can't go "\
"there. upload the key first: sca security_key upload $entity key" 1
            ;;
            3 )
              error "security_key_upload: the certificate $entity_crt_file is "\
"not for the key in slot $entity_yubikey_slot of the security key $serial: "\
"their public keys differ. check the security_key_id and the pkcs11_id "\
"configured for entity $entity. --force does not help: it replaces a "\
"certificate for the same key only." 1
            ;;
            2 )
              security_key_upload_cannot_check "$entity_yubikey_slot" \
                "${serial:-$reader_name}" "$crt_check_reason"
            ;;
          esac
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
          # import-key replaces the key in the slot for good: a key there is
          # replaced only with --force
          local slot_key
          slot_key=$(security_key_slot_public_key "$serial" "$entity_yubikey_slot")
          case $? in
            0 )
              local slot_algorithm=${slot_key%%$'\n'*}
              if [ $force = true ]; then
                log_detailed "security_key_upload: due to force flag, replacing the key in the slot."
              else
                error "security_key_upload: slot $entity_yubikey_slot of the "\
"security key $serial already holds a private key ($slot_algorithm). "\
"check the security_key_id and the pkcs11_id configured for entity $entity. "\
"to replace it, re-run this command with --force: the key now in the slot is "\
"then lost for good, which can't be undone." 1
              fi
            ;;
            2 )
              security_key_upload_cannot_check "$entity_yubikey_slot" \
                "${serial:-$reader_name}" "$slot_key"
            ;;
          esac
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
################################################################################
# what a yubikey PIV slot holds, read from its metadata with ykman (firmware
# 5.3 and later). no PIN or management key is needed, and none is given.
# returns
#   0 - the slot holds a key: prints its algorithm (e.g. ECCP256) on the first
#       line, then its public key (PEM)
#   1 - the slot holds no key
#   2 - the slot can't be checked: prints why
#
# parameters
#   serial - the key's serial, as ykman --device takes it
#   slot   - the yubikey slot, such as 9c
security_key_slot_public_key() {
  local serial="$1"
  local slot="$2"
  if ! command -v ykman >/dev/null 2>&1; then
    echo "ykman not found"
    return 2
  fi
  if ! [[ "$serial" =~ ^[0-9]+$ ]]; then
    echo "no YubiKey serial to name it by"
    return 2
  fi
  local info
  info=$(ykman --device "$serial" piv keys info "$slot" 2>&1)
  local info_status=$?
  log_detailed "security_key_slot_public_key: ykman piv keys info $slot: status '$info_status', output '$info'"
  if [ $info_status -ne 0 ]; then
    if [[ "$info" == *"No key stored"* ]]; then
      return 1
    fi
    # e.g. firmware before 5.3, which has no slot metadata
    echo "ykman: $(printf '%s\n' "$info" | grep . | tail -n 1)"
    return 2
  fi
  local algorithm=$(printf '%s\n' "$info" | \
    awk -F': *' '$1 == "Algorithm" { print $2; exit }')
  local pem
  pem=$(ykman --device "$serial" piv keys export "$slot" - 2>&1)
  if [ $? -ne 0 ] || [[ "$pem" != *"BEGIN PUBLIC KEY"* ]]; then
    log_detailed "security_key_slot_public_key: ykman piv keys export $slot: '$pem'"
    echo "ykman could not export the slot's public key"
    return 2
  fi
  printf '%s\n%s\n' "${algorithm:-unknown algorithm}" "$pem"
}
################################################################################
# whether a certificate is for the key in a yubikey PIV slot. the public keys
# are compared in DER, so that only the key counts, not how it is written.
# returns
#   0 - the certificate is for the slot's key
#   1 - the slot holds no key
#   2 - it can't be checked: prints why
#   3 - the slot holds another key
#
# parameters
#   serial   - the key's serial
#   slot     - the yubikey slot, such as 9a
#   crt_file - the certificate
security_key_upload_crt_check() {
  local serial="$1"
  local slot="$2"
  local crt_file="$3"
  local slot_key
  slot_key=$(security_key_slot_public_key "$serial" "$slot")
  case $? in
    0 ) ;;
    1 ) return 1 ;;
    * ) printf '%s\n' "$slot_key"; return 2 ;;
  esac
  local slot_pem=${slot_key#*$'\n'}
  local slot_der crt_der
  slot_der=$(set -o pipefail; printf '%s\n' "$slot_pem" | \
    openssl pkey -pubin -outform DER 2>/dev/null | sha256sum) || {
    echo "the slot's public key could not be read"
    return 2
  }
  crt_der=$(set -o pipefail; openssl x509 -in "$crt_file" -pubkey -noout 2>/dev/null | \
    openssl pkey -pubin -outform DER 2>/dev/null | sha256sum) || {
    echo "the public key of $crt_file could not be read"
    return 2
  }
  log_detailed "security_key_upload_crt_check: slot $slot key '${slot_der%% *}', certificate key '${crt_der%% *}'"
  [ "$slot_der" = "$crt_der" ] || return 3
}
################################################################################
# for create crt, which uploads a certificate only when it can (#303): prints
# why the entity's certificate can't go into the slot of the key with the
# given serial, and returns 0, when the slot holds no key or another key.
# returns 1, silently, otherwise: when the slot can't be checked,
# security_key_upload says so, once.
#
# parameters
#   entity - the entity whose certificate is uploaded
#   serial - the serial of the entity's key
security_key_upload_crt_mismatch() {
  local entity="$1"
  local serial="$2"
  local entity_security_key_type=$(eval echo \$${entity}_security_key_type)
  [ "$entity_security_key_type" = "yubikey" ] || return 1
  local entity_pkcs11_id=$(eval echo \$${entity}_pkcs11_id)
  local slot=$(map_pkcs11_id_to_yubikey_slot_id $entity_pkcs11_id)
  local entity_crt_file=$(eval echo \$${entity}_crt_file)
  security_key_upload_crt_check "$serial" "$slot" "$entity_crt_file" >/dev/null
  case $? in
    1 ) echo "holds no key in slot $slot" ;;
    3 ) echo "holds a different key in slot $slot" ;;
    * ) return 1 ;;
  esac
}
################################################################################
# the one warning when a slot's content can't be checked: the upload then goes
# on as it did before the check existed, so older keys still work.
#
# parameters
#   slot   - the yubikey slot, such as 9c
#   key    - the key's serial, or its reader's name
#   reason - why it can't be checked
security_key_upload_cannot_check() {
  (>&2 echo "warning: could not check what slot $1 of the key $2 holds ($3); "\
"uploading anyway.")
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
