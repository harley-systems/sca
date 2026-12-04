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
#
create_crt() {
  local force=false
  local device=''
  local OPTS
  OPTS=$(getopt -o hf --long help,force,device: -n 'create crt' -- "$@") || error "failed parsing options. use sca create crt -h for help." 1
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
  # check the arguments before they reach eval, a file or a security key:
  # only these entities exist, and only the ca and the subca keys can sign
  case "$entity" in
    ca|subca|user|host|service) ;;
    *) error "invalid value '${entity}' for entity. supported values are 'ca' 'subca' 'user' 'host' 'service'." 1 ;;
  esac
  case "$sign_by_entity" in
    ca|subca) ;;
    *) error "invalid value '${sign_by_entity}' for sign_by_entity. supported values are 'ca' and 'subca'." 1 ;;
  esac
  log_detailed "create_crt: start (entity='${entity}', "\
"sign_by_entity='${sign_by_entity}', force='$force', device='$device')"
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
  if [ -f $entity_crt_file ]; then
    if [ $force = false ]; then
      error "create_crt: the certificate file ($entity_crt_file) for entity "\
"'$entity' already exists in the file-system. use --force if you want to "\
"generate a new certificate" 1
    else
      # backed up after signing, not now
      backup_old=true
    fi
  fi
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
      -in $entity_csr_file \
      -out $new_crt_file \
      -extensions $entity_extensions \
      -keyfile $sign_by_entity_key_file \
      -preserveDN \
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
        -in ${entity_csr_file} \
        -out ${new_crt_file} \
        -extensions $entity_extensions \
        -engine pkcs11 \
        -keyform engine \
        -keyfile \"${pkcs11_keyfile}\" \
        -preserveDN $selfsign"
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



  # in following cases it makes sense to upload intermediately upon signing crt:

  # example 1: sign_by_entity = ca, entity = ca
  #   this is the configured default ca it makes sense to upload it
  # local should_upload_to_security_key=false
  # local entity_use_security_key=$(eval echo \$${entity}_use_security_key)
  # if [ $entity_use_security_key = true ] && [ "$sign_by_entity" == "ca" ] && \
  #     [ "$entity" == "ca" ]; then
  #   local default_ca_id=$(get_default_entity_id ca)
  #   local current_ca_id=$(get_current_entity_id ca)
  #   # we assume that the configured default entity id is the owner of the key
  #   # this sca shall manage.
  #   log_detailed "create_crt: default_ca_id='$default_ca_id', current_ca_id='$current_ca_id'"
  #   [ "$default_ca_id" == "$current_entity_id" ] && should_upload_to_security_key=true
  # fi

  # TODO: implement additional checks if we need to upload the crt into yubikey
  # example 2: sign_by_entity = ca, entity = subca
  #   this is a subca held by the same person that has the ca key
  # example 3: sign_by_entity = subca, entity = user
  #   this is a user held by the same person that has the subca key
  # example 4: sign_by_entity = subca, entity = service/host
  #   this is a host or a service and we are running on the machine with the
  #   hw key module, so upload it
  # TODO: also, update craete_key accordinglycccccc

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

  # if [ $should_upload_to_security_key = true ]; then
  #   local use_force=''
  #   [ $force = true ] && use_force=' --force '
  #   security_key_upload $use_force $entity crt
  # fi
  local entity_use_security_key=$(eval echo \$${entity}_use_security_key)
  if [ $entity_use_security_key = true ]; then
    local use_force=''
    [ $force = true ] && use_force='--force'
    # --device names the signer's key. it is the entity's own key too only
    # when the certificate is self-signed; otherwise the entity's configured
    # key gets the certificate.
    local upload_device_option=()
    [ -n "$selfsign" ] && [ -n "$device" ] && upload_device_option=(--device "$device")
    security_key_upload $use_force "${upload_device_option[@]}" $entity crt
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
