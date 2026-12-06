################################################################################
# create certificate signed by an authoritive entity by approving relevant csr
#
# parameters
#   entity
#       the entity for which to create the certificate
#       allowed values are 'ca' 'user' 'host' and 'service'
#   sign_by_entity
#       the entity to use to sign the issued certificate
#       allowed values are 'ca' and 'subca'
#     default value - 'subca'
#
# options
#   --device SERIAL
#     passed on to create crt: the security key the sign_by_entity's key is on
#   --days N
#     passed on to create crt: the days the certificate is valid for
#
create_crt_pub_ssh() {
  local force=false
  local device=''
  local -a days_option=()
  local OPTS
  OPTS=$(getopt -o hf --long help,force,device:,days: -n 'create crt_pub_ssh' -- "$@") || error "failed parsing options. use sca create crt_pub_ssh -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        create_crt_pub_ssh_help
        return
      ;;
      -f | --force )
        force=true;
        shift
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      --days )
        days_option=(--days "$2")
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
  common_require_entity "create crt_pub_ssh" "$entity"
  local sign_by_entity=${2:-subca}
  log_detailed "create_crt_pub_ssh: start (entity='${entity}', sign_by_entity='${sign_by_entity}', force='${force}', device='${device}')"
  local use_force=''
  [ $force = true ] && use_force=' --force '
  local device_option=()
  [ -n "$device" ] && device_option=(--device "$device")
  create crt $use_force "${device_option[@]}" "${days_option[@]}" ${entity} ${sign_by_entity}
  # the certificate was just written to disk; the entity's key may not be
  # attached (it is not uploaded then), so it is not read from there
  local crt=$(display_crt --from-disk ${entity})
  log_detailed "${crt}"
  log_detailed "create_crt_pub_ssh: finish (entity='${entity}', sign_by_entity='${sign_by_entity}', force='${force}')"
}
create_crt_pub_ssh_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
