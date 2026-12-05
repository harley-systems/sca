################################################################################
# generating the entity private key ${<entity>_key_file}
#
# parameters
#   entity
#     the entity for which to export public documents
#     allowed values are 'ca' 'subca' 'user' 'host' and 'service'
#
# options
#   --format pkcs1|pkcs8
#     the private key file format. when not given, the key is written in
#     openssl's default format (pkcs8 on openssl 3.x, pkcs1 on 1.1.x).
#   --device SERIAL
#     the security key the key is uploaded to, in place of the one configured
#     in the entity's security_key_id
#
create_key() {
  local force=false
  local format=""
  local device=''
  local OPTS
  OPTS=$(getopt -o hf --long help,force,format:,device: -n 'create key' -- "$@") || error "failed parsing options. use sca create key -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        create_key_help
        return
      ;;
      -f | --force )
        force=true;
        shift
      ;;
      --format )
        format=$2
        shift 2
      ;;
      --device )
        device=$2
        shift 2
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
  common_require_entity "create key" "$entity"
  log_detailed "create_key: start (entity='${entity}', force='${force}', format='${format}', device='${device}')"
  case "${format}" in
    ""|pkcs1|pkcs8 ) ;;
    * )
      error "create_key: unsupported key format '${format}'. allowed values are 'pkcs1' and 'pkcs8'." 1
    ;;
  esac
  local entity_use_security_key=$(eval echo \$${entity}_use_security_key)
  local entity_security_key_type=$(eval echo \$${entity}_security_key_type)
  # check the key algorithm before changing anything, so a refused algorithm
  # leaves no folder, backup or key behind
  local entity_algo
  entity_algo=$(common_key_algo_normalize "$(common_key_algo_of "${entity}")")
  common_key_algo_check "${entity}" "${entity_algo}" "${entity_use_security_key}"
  if [ "${format}" == "pkcs1" ] && [ "${entity_algo}" != "rsa" ]; then
    error "create_key: pkcs1 is an RSA-only format; '${entity_algo}' keys can be "\
"written only as pkcs8." 1
  fi
  # the key is uploaded to the yubikey with the management key that
  # 'sca security_key init' writes. check for it before changing anything, so
  # a missing init leaves no key, backup or credential files behind.
  if [ "$entity_use_security_key" = true ] && [ "${entity_security_key_type}" == "yubikey" ]; then
    local entity_yubikey_key_file=$(eval echo \$${entity}_yubikey_key_file)
    log_detailed "create_key: entity yubikey key file is ${entity_yubikey_key_file}."
    [ -f "${entity_yubikey_key_file}" ] || \
      error "create_key: no YubiKey credentials for '${entity}'. run 'sca security_key "\
"init ${entity}' first (see sca security_key init --help)." 1
  fi
  # the private folder holds the key and the security key credentials, so it is
  # kept to its owner, as 'sca security_key init' does.
  local entity_private_folder=$(eval echo \$${entity}_private_folder)
  [ -z "$entity_private_folder" ] && \
    error "create_key: no private folder is configured for '$entity'." 1
  mkdir -p "$entity_private_folder" && chmod 700 "$entity_private_folder" || \
    error "create_key: could not create the private folder '$entity_private_folder'." 1
  local entity_key_file=$(eval echo \$${entity}_key_file)
  local entity_bits=$(eval echo \$${entity}_bits)
  local key_backup=""
  # check if the key file exists
  if [ -f "$entity_key_file" ]; then
    if [ $force = true ]; then
      key_backup="${entity_key_file}.$RANDOM.bak"
      mv "${entity_key_file}" "${key_backup}"
    else
      error "create_key: key file ${entity_key_file} for entity ${entity} already exist. "\
"use with care --force to overwrite if that's what you really need." 1
    fi
  fi
  # if the entity is ca/subca
  if [ "${entity}" == "ca" ] || [ "${entity}" == "subca" ]; then
    # check if the newcerts folder exists
    local entity_new_certs_dir=$(eval echo \$${entity}_new_certs_dir)
    log_detailed "create_key:  newcerts folder is '${entity_new_certs_dir}'."
    if [ -d "${entity_new_certs_dir}" ]; then
      if [ $force = true ]; then
        # the folder holds a copy of every certificate the entity issued, needed
        # to revoke them: it is moved aside, never deleted. an empty one is left
        # as it is.
        if [ -n "$(ls -A "${entity_new_certs_dir}")" ]; then
          local timestamp
          timestamp=$(date -u +%Y%m%dT%H%M%SZ)
          local new_certs_backup="${entity_new_certs_dir}.${timestamp}.bak"
          local n=1
          while [ -e "${new_certs_backup}" ]; do
            new_certs_backup="${entity_new_certs_dir}.${timestamp}.${n}.bak"
            n=$((n + 1))
          done
          log_detailed "create_key: moving old newcerts folder ${entity_new_certs_dir} to ${new_certs_backup}."
          mv "${entity_new_certs_dir}" "${new_certs_backup}" || \
            error "create_key: could not move the newcerts folder '${entity_new_certs_dir}' "\
"aside to '${new_certs_backup}'." 1
          (>&2 echo "note: the certificates ${entity} issued were in ${entity_new_certs_dir}; "\
"they are kept in ${new_certs_backup}, needed to revoke them.")
        fi
      else
        error "create_key: newcerts folder ${entity_new_certs_dir} exists. please check the "\
"folder. if not needed, add --force flag parameter to move it aside." 1
      fi
    fi
    log_detailed "creating the newcerts directory for the entity"
    mkdir -p "${entity_new_certs_dir}"

    # check if the database file exists
    local entity_database_file=$(eval echo \$${entity}_database_file)
    log_detailed "create_key:  database file is '${entity_database_file}'."
    if [ -d "${entity_database_file}" ]; then
      if [ $force = true ]; then
        log_detailed "create_key: removing old database file ${entity_database_file}."
        rm "${entity_database_file}"
      else
        error "create_key: database file ${entity_database_file} exists. plesae check the "\
"file. if not needed, add --force flag parameter to remove it." 1
      fi
    fi
    log_detailed "creating the database file for the entity"
    touch "${entity_database_file}"
    echo "unique_subject = no" > "${entity_database_file}.attr"

    # TODO: continue initializing and handing existing ca/subca files and folders below

  fi
  # the shipped bits are not a choice the user made, so they don't warn
  if [ "${entity_algo}" != "rsa" ] && [ -n "${entity_bits}" ] \
    && [ "${entity_bits}" != "${common_key_algo_shipped_bits}" ]; then
    >&2 echo "warning: ${entity}_bits (${entity_bits}) is ignored: ${entity_algo} keys have a fixed size."
  fi
  local openssl_command="$redirect_err $(common_key_algo_genkey_command "${entity_algo}" "${entity_key_file}" "${entity_bits}")"
  log_verbose "$openssl_command"
  # generate the key for the entity. openssl's output goes through
  # $redirect_err only, never into the error message. a failed 2>> redirect
  # (an unwritable log file) fails the eval without running openssl.
  if ! eval "$openssl_command" || [ ! -s "${entity_key_file}" ]; then
    rm -f "${entity_key_file}"
    local kept=""
    [ -n "${key_backup}" ] && kept=" the previous key is kept in ${key_backup}."
    error "create_key: could not generate the ${entity_algo} key for '${entity}' in "\
"${entity_key_file}: openssl failed or wrote no key; run with -d to log its output "\
"to ${log_file}.${kept}" 1
  fi
  create_key_convert_format "${entity_key_file}" "${format}"

  if [ $entity_use_security_key = true ]; then

#    local should_upload_to_security_key=false
    # we assume that the configured default entity id is the owner of the key
    # this sca shall manage.
#    log_detailed "create_key: default_entity_id='$default_entity_id', current_entity_id='$current_entity_id'"
#    if [ "$entity" == "ca" ] || [ "$entity" == "subca" ]; then
#      local default_entity_id=$(get_default_entity_id ${entity})
#      local current_entity_id=$(get_current_entity_id ${entity})
#      [ "$default_entity_id" = "$current_entity_id" ] && should_upload_to_security_key=true
#    fi

    # TODO: implement additional checks if we need to upload the key into yubikey
    # example 2: sign_by_entity = ca, entity = subca
    #   this is a subca held by the same person that has the ca key
    # example 3: sign_by_entity = subca, entity = user
    #   this is a user held by the same person that has the subca key
    # example 4: sign_by_entity = subca, entity = service/host
    #   this is a host or a service and we are running on the machine with the
    #   hw key module, so upload it

#    if [ $should_upload_to_security_key = true ]; then
#      local use_force=''
#      [ $force = true ] && use_force=' --force '
#      security_key_upload $use_force $entity key
#    fi

    local use_force=''
    [ $force = true ] && use_force=' --force '
    local device_option=()
    [ -n "$device" ] && device_option=(--device "$device")
    security_key_upload $use_force "${device_option[@]}" $entity key
    # the pkcs11 type's upload is a no-op, so only a yubikey has the key now
    if [ "${entity_security_key_type}" == "yubikey" ]; then
      (>&2 echo "note: the private key is also in ${entity_key_file}. back it up "\
"offline, then delete it: sca uses the copy on the security key.")
    fi

  fi
  # datefudge is available for install in universe (not in main restricted),
  # so skipping it for now. uncomment the line if you got it to even more reduce
  # chance of hacking by randomizing the create date of the certificate.

  # in case the entity is ca - so we are generating a Root CA certificate
  # add additional security by using randomizing the certificate creation date.
  #
  # datefudge "2014-01-01 UTC" \
  #openssl req -new -sha256 -x509 -set_serial 1 -days 1000000 \
  #  -config ${ca_csr_ini_file} \
  #  -key ${ca_key_file} \
  #  -out ${ca_crt_file}
  log_detailed "create_key: finish (entity='${entity}', force='${force}')"
}

################################################################################
# convert the private key file to the requested format, if it isn't already
#
# genrsa writes pkcs8 on openssl 3.x and pkcs1 on 1.1.x, and 'genrsa -traditional'
# only exists on 3.x. so instead of passing version specific flags, check the
# pem header of the generated key and convert only when needed.
#
# parameters
#   key_file
#     the private key file to convert in place
#   format
#     'pkcs1', 'pkcs8', or empty to keep the key as generated
#
create_key_convert_format() {
  local key_file=$1
  local format=$2
  local wanted_header openssl_command
  case "${format}" in
    pkcs1 )
      wanted_header="-----BEGIN RSA PRIVATE KEY-----"
      # openssl 3.x 'rsa' writes pkcs1 only with -traditional; 1.1.x never gets
      # here because its genrsa already wrote pkcs1
      openssl_command="openssl rsa -traditional"
    ;;
    pkcs8 )
      wanted_header="-----BEGIN PRIVATE KEY-----"
      # 'pkey' writes unencrypted pkcs8 on both openssl 1.1.x and 3.x
      openssl_command="openssl pkey"
    ;;
    * )
      return
    ;;
  esac
  if [ "$(head -n 1 "${key_file}")" == "${wanted_header}" ]; then
    log_detailed "create_key_convert_format: key '${key_file}' is already ${format}."
    return
  fi
  local tmp_key_file="${key_file}.tmp.$$"
  openssl_command="$redirect_err ${openssl_command} -in \"\${key_file}\" -out \"\${tmp_key_file}\""
  log_verbose "$openssl_command"
  if ! eval "$openssl_command" || [ "$(head -n 1 "${tmp_key_file}")" != "${wanted_header}" ]; then
    rm -f "${tmp_key_file}"
    error "create_key: failed converting key '${key_file}' to ${format}." 1
  fi
  mv "${tmp_key_file}" "${key_file}"
}

create_key_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
