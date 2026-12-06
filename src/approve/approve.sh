################################################################################
# approve csr for entity and issue crt pub and pub_ssh
#
# parameters
#   entity
#     the entity for which to export public documents
#     allowed values are 'subca' 'host' 'service' 'user'
#   entity_id
#     the id of the entity to approve
#   sign_by_entity
#     the entity to use for signing on the certificate: 'ca' or 'subca'.
#     optional. specified under option -s or --sign-by .
#     if not set, default resolves to subca unless entity is 'subca'. in that
#     case the default value for sign_by_entity parameter is 'ca'.
#   device
#     the serial of the security key the sign_by_entity's key is on, in place
#     of the one configured for it. optional. specified under option --device .
#   days
#     the days the certificate is valid for, in place of crt_validity_days.
#     optional. specified under option --days .
#
approve() {

  # read the options
  local force=false
  local sign_by_entity
  local device=''
  local -a days_value=()
  local OPTS
  OPTS=$(getopt -o hfs: --long help,force,sign-by:,device:,days: -n 'approve' -- "$@") || error "failed parsing options. use sca approve -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        approve_help
        return
        ;;
      -f | --force )
        force=true
        shift
        ;;
      -s | --sign-by)
        sign_by_entity=$2
        shift;shift
        ;;
      --device )
        device=$2
        shift;shift
        ;;
      --days )
        days_value=("$2")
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

  # read the parameters
  local entity=$1
  local entity_id=$2
  common_require_entity approve "$entity"

  if [ -z "$sign_by_entity" ]; then
    # if not provided with sign by entity, resolve it automatically according
    # to some default logic:
    [[ $entity == subca ]] && sign_by_entity=ca || sign_by_entity=subca
  fi
  # check the signer before anything is switched or created: only the ca and
  # the subca keys can sign
  case "$sign_by_entity" in
    ca|subca) ;;
    *)
      error "invalid value '${sign_by_entity}' for --sign-by. supported values are 'ca' and 'subca'." 1
      ;;
  esac
  # --days and crt_validity_days, before the config is switched: create crt
  # checks them too, but exiting from there would leave it switched
  common_crt_days approve "$entity" "${days_value[@]}" > /dev/null || exit $?
  # before the config is switched: create crt checks again, but exiting from
  # there would leave the config switched to the other entity
  [[ $entity == ca ]] || check_signing_clock "approve" "$sign_by_entity"
  log_detailed "approve: start (entity=${entity}, entity_id=${entity_id}, sign_by_entity=${sign_by_entity}, device=${device})"

  # in case entity id and possibly other info was passed, we want to
  # save the current entity information and temporarily configure
  # the default for the eneiety to the provided entity info

  shift

  case $entity in
    ca)
      current_entity_value=$name
      ;;
    subca|user|service|host)
      current_entity_value=$(eval echo \$$entity)
      ;;
  esac
  local current_entity_id=$(get_current_entity_id $entity)
  local -a old_entity=()
  # name this command in config set's errors
  local config_set_command=approve
  if [[ ! -z $entity_id ]] && [[ "$entity_id" != "$current_entity_id" ]]; then
    log_detailed "approve: temporarily switching entity"
    mapfile -d '' -t old_entity < <(config_get_values "${entity}")
    log_detailed "approve: old_entity saved ${old_entity[*]@Q}"
    log_detailed "approve: temporarily setting configuration for ${entity} to ${*@Q}"
    config_set_temporarily "$entity" "$@"
  fi

  # ca's are self approved. exit without doing anything.
  if [[ $entity == ca ]]; then
    [ ${#old_entity[@]} -gt 0 ] && config_set_temporarily "${entity}" "${old_entity[@]}"
    log_detailed "approve: finish (entity=${entity})"
    return 0
  fi

  case "$sign_by_entity" in
    ca)
      export OPENSSL_CONF="${sca_conf_folder}ca.ini"
      ;;
    subca)
      export OPENSSL_CONF="${sca_conf_folder}subca.ini"
      ;;
  esac

  local use_force=''
  [ $force = true ] && use_force='--force'
  local device_option=()
  [ -n "$device" ] && device_option=(--device "$device")
  local days_option=()
  [ ${#days_value[@]} -gt 0 ] && days_option=(--days "${days_value[0]}")
  create crt_pub_ssh $use_force "${device_option[@]}" "${days_option[@]}" $entity $sign_by_entity
  export_ crt_pub_ssh $entity

  # now we want to restore the original current entity info
  if [ ${#old_entity[@]} -gt 0 ]; then
    log_detailed "approve: setting entity back for ${entity} to ${old_entity[*]@Q}"
    config_set_temporarily "${entity}" "${old_entity[@]}"
  fi


  log_detailed "approve: finish (entity=${entity})"
}
approve_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
get_current_entity_id() {
  local entity="$1"
  local current_entity_id=''
  case $entity in
    ca)
      current_entity_id="$name"
      ;;
    subca|user|service|host)
      current_entity_id=$(eval echo \$$entity)
      ;;
    * )
      error "get_current_entity_id: unknown entity type." 1
  esac
  echo "$current_entity_id"
}
get_default_entity_id() {
  local entity="$1"
  local current_default_entity_id=''
  case $entity in
    ca)
      current_default_entity_id="$name_default"
      ;;
    subca|user|service|host)
      current_default_entity_id=$(eval echo \$${entity}_default)
      ;;
    * )
      error "get_default_entity_id: unknown entity type." 1
  esac
  echo "$current_default_entity_id"
}
