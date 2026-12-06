################################################################################
# create certificate signed by an authoritive entity by approving relevant csr
#
# parameters
#   entity
#       the entity for which to create the certificate
#       allowed values are 'ca' 'subca' 'user' 'host' and 'service'
#   sign_by_entity
#       the entity to use to sign the issued certificate
#       allowed values are 'ca' and 'subca'
#     default value - 'ca' for the ca and the subca, 'subca' for the others
#
# options
#   --device SERIAL
#     the security key the sign_by_entity's key is on, in place of the one
#     configured in its security_key_id
#   --days N
#     the days the certificate is valid for. wins over crt_validity_days for
#     a user, host or service, and over the template's default_days for a ca
#     or a subca
#
create_crt() {
  local force=false
  local device=''
  local -a days_option=()
  local OPTS
  OPTS=$(getopt -o hf --long help,force,device:,days: -n 'create crt' -- "$@") || error "failed parsing options. use sca create crt -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        create_crt_help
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
      --days )
        days_option=("$2")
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
  local entity="$1"
  # check the entity before it reaches eval, a file or a security key
  common_require_entity "create crt" "$entity"

  # resolve sign_by_entity
  local sign_by_entity="${2:-none}"
  if [ "${sign_by_entity}" == "none" ]; then
    if [ "$entity" == "ca" ] || [ "$entity" == "subca" ]; then
      # if not specified, and the entity is either ca or subca, than use ca as sign_by_entity default
      sign_by_entity="ca"
    else
      # if not specified, and the entity is user, host or service, than use subca as sign_by_entity default
      sign_by_entity="subca"
    fi
  fi
  # check the signer before it reaches eval, a file or a security key: only
  # the ca and the subca keys can sign
  case "$sign_by_entity" in
    ca|subca) ;;
    *) error "invalid value '${sign_by_entity}' for sign_by_entity. supported values are 'ca' and 'subca'." 1 ;;
  esac
  # before any file, key or pin is touched. empty for a ca or a subca with no
  # --days: the template's default_days decides
  local days
  days=$(common_crt_days "create crt" "$entity" "${days_option[@]}") || exit $?
  local days_parameter=""
  [ -n "$days" ] && days_parameter="-days $days"
  log_detailed "create_crt: start (entity='${entity}', "\
"sign_by_entity='${sign_by_entity}', force='$force', device='$device', days='$days')"
  local selfsign=""
  [[ "$entity" == "$sign_by_entity" ]] && selfsign="-selfsign"
  export OPENSSL_CONF="${sca_conf_folder}${sign_by_entity}.ini"
  local sign_by_entity_key_file=$(eval echo \$${sign_by_entity}_key_file)
  local sign_by_entity_use_security_key=$(eval echo \$${sign_by_entity}_use_security_key)
  local entity_csr_file=$(eval echo \${${entity}_csr_file})
  local entity_crt_file=$(eval echo \${${entity}_crt_file})
  local entity_extensions="${entity}_with_san_ext"
  local openssl_command=""
  local entity_pin=""
  # openssl writes the new certificate here; it replaces entity_crt_file only
  # once signing has succeeded, so a failed signing leaves the old one alone
  local new_crt_file="${entity_crt_file}.new"
  local backup_old=false

  # check if the certificate file already exists in the file system
  if [ -f "$entity_crt_file" ]; then
    if [ $force = false ]; then
      error "create_crt: the certificate file ($entity_crt_file) for entity "\
"'$entity' already exists in the file-system. use --force if you want to "\
"generate a new certificate" 1
    else
      # backed up after signing, not now
      backup_old=true
    fi
  fi
  # before any key is waited for or a pin asked: a clock behind the signer's
  # newest certificate or crl would backdate this one
  check_signing_clock "create crt" "$sign_by_entity"
  # a configured security key wins over a key file. the file used to win
  # whenever it existed, which silently reduced use_security_key=true to a
  # no-op and signed with a copy of a key that is meant to be unexportable.
  if [ "$sign_by_entity_use_security_key" = true ] && [ -f "$sign_by_entity_key_file" ]; then
    (>&2 echo "warning: '$sign_by_entity' is configured to use a security key, but a "\
"private key file for it also exists at $sign_by_entity_key_file - the security key will be "\
"used. that file is a copy of a key meant to never leave the token, so "\
"consider removing it.")
  fi
  if [ -f "$sign_by_entity_key_file" ] && [ "$sign_by_entity_use_security_key" != true ]; then
    log_detailed "create_crt: signing with the key file $sign_by_entity_key_file"
    # if so, use it to issue signed certificate
    openssl_command="openssl ca \
      -name $sign_by_entity \
      -batch \
      -create_serial \
      -in $(printf '%q' "$entity_csr_file") \
      -out $(printf '%q' "$new_crt_file") \
      -extensions $entity_extensions \
      -keyfile $(printf '%q' "$sign_by_entity_key_file") \
      -preserveDN \
      $days_parameter \
      $selfsign "
  else
    # check if the signing entity (sign_by_entity) is configured to be stored in hw device
    if [ $sign_by_entity_use_security_key = true ]; then
      log_detailed "create_crt: signing with the security key configured for '$sign_by_entity'"
      # the key --device names, else the one configured for the signer. this
      # stops before any pin is used when the key can't be chosen.
      local signing_key
      signing_key=$(security_key_signing_key "$sign_by_entity" "$device") || exit $?
      local entity_pin=$(get_yubikey_pin_parameter $sign_by_entity)
      # pin-source hands openssl a file to read the PIN from; pin-value would
      # put the PIN itself on the command line, where ps can read it.
      local entity_pin_file=$(get_yubikey_pin_file_parameter $sign_by_entity)
      local pin_uri_fragment=""
      [ -n "$entity_pin_file" ] && pin_uri_fragment=";pin-source=file:${entity_pin_file}"
      local pkcs11_keyfile="${signing_key#*$'\t'}${pin_uri_fragment}"
      # Set PKCS11_MODULE_PATH so the engine can find the PKCS#11 module
      # when loaded on demand via -engine pkcs11 (engine is no longer
      # auto-loaded from the OpenSSL config to avoid an EVP regression).
      export PKCS11_MODULE_PATH="${signing_key%%$'\t'*}"
      warn_yubikey_touch_expected $sign_by_entity
      openssl_command="openssl ca \
        -name $sign_by_entity \
        -batch \
        -create_serial \
        -in $(printf '%q' "$entity_csr_file") \
        -out $(printf '%q' "$new_crt_file") \
        -extensions $entity_extensions \
        -engine pkcs11 \
        -keyform engine \
        -keyfile $(printf '%q' "$pkcs11_keyfile") \
        -preserveDN $days_parameter $selfsign"
    else
      error "create_crt: Unable to find key file $sign_by_entity_key_file for"\
"$sign_by_entity entity " 1
    fi
  fi

# pkcs url for slot with private key stored
# encoded
# pkcs11:model=PKCS%2315%20emulated;manufacturer=piv_II;serial=f6907938c58b8aeb;token=PIV%20Card%20Holder%20pin%20%28PIV_II%29;id=%01;object=PIV%20AUTH%20pubkey;type=public
# decoded
# pkcs11:model=PKCS#15 emulated;manufacturer=piv_II;serial=f6907938c58b8aeb;token=PIV Card Holder pin (PIV_II);id=;object=PIV AUTH pubkey;type=public

  # TODO: bundle all certificates - useful for serivces like https
  # cat ${service_crt_file} \
  #     ${user_crt_file} \
  #     ${ca_crt_file} \
  #   > ${service_key_file_prefix}bundle-crt.pem

  # clears a leftover of a killed run. not created before this point, so the
  # errors above need no cleanup
  rm -f "$new_crt_file"
  log_verbose "$openssl_command"
  # openssl can exit 0 without writing a certificate: never swap in an empty one
  if ! run_openssl_command "$openssl_command" "$entity_pin" || [ ! -s "$new_crt_file" ]; then
    rm -f "$new_crt_file"
    openssl_command_error "create_crt: error while running the openssl command."
  fi
  if { [ $backup_old = true ] && ! mv "$entity_crt_file" "$entity_crt_file.$RANDOM.bak"; } || \
      ! mv -f "$new_crt_file" "$entity_crt_file"; then
    rm -f "$new_crt_file"
    error "create_crt: could not replace $entity_crt_file with the new certificate" 1
  fi
  # apple devices refuse a tls server certificate valid for more than 825
  # days. still valid 825 days from now means valid for more than that
  case "$entity" in
    service|host)
      if openssl x509 -checkend $((825*86400)) -noout -in "$entity_crt_file" >/dev/null 2>&1; then
        (>&2 echo "note: this certificate is valid for more than 825 days; "\
"Apple devices refuse TLS server certificates valid that long. use --days or "\
"crt_validity_days.")
      fi
      ;;
  esac

  local entity_use_security_key=$(eval echo \$${entity}_use_security_key)
  if [ $entity_use_security_key = true ]; then
    local use_force=''
    [ $force = true ] && use_force='--force'
    if [ -n "$selfsign" ]; then
      # the entity's key has just signed, so it is attached. --device names
      # the signer's key, which here is the entity's own.
      local upload_device_option=()
      [ -n "$device" ] && upload_device_option=(--device "$device")
      security_key_upload $use_force "${upload_device_option[@]}" $entity crt
    else
      # the entity's key is usually on another machine: the sub-ca holder signs
      # a user's request while the user keeps their key. so the certificate is
      # uploaded only when the entity's configured key is attached now, and is
      # never waited for. with no key configured, the only key attached is most
      # likely the signer's, so nothing is uploaded either.
      local entity_security_key_id=$(eval echo \$${entity}_security_key_id)
      if [ -z "$entity_security_key_id" ]; then
        (>&2 echo "note: no security key serial is configured for $entity, so "\
"the certificate was not uploaded. on the machine with that key, run: sca "\
"security_key upload $entity crt")
      elif security_key_attached "$entity" "$entity_security_key_id"; then
        # user, host and service settings are per entity type, not per
        # person: the key attached may be the signer's own, with its own key
        # in the slot. a certificate for another key is not uploaded.
        local mismatch_reason
        if mismatch_reason=$(security_key_upload_crt_mismatch "$entity" \
            "$entity_security_key_id"); then
          (>&2 echo "note: $entity's security key (serial "\
"$entity_security_key_id) $mismatch_reason, so the certificate was not "\
"uploaded. check the security_key_id and the pkcs11_id configured for "\
"$entity: the certificate goes only into the slot that holds its key.")
        else
          security_key_upload $use_force $entity crt
        fi
      else
        (>&2 echo "note: $entity's security key (serial $entity_security_key_id) "\
"is not attached, so the certificate was not uploaded. on the machine with "\
"that key, run: sca security_key upload $entity crt")
      fi
    fi
  fi

  # Also create pub and pub_ssh files from the certificate
  local use_force=''
  [ $force = true ] && use_force='--force'
  create_pub $use_force $entity
  create_pub_ssh $use_force $entity

  log_detailed "create_crt: finish (entity='${entity}', "\
"sign_by_entity='${sign_by_entity}', force='$force', device='$device')"
}

create_crt_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
