################################################################################
# Inspect the generated entity certificate signing request
#
# parameters
#   entity
#     the entity for which to export public documents
#     allowed values are 'subca' 'user' 'host' and 'service'
#
display_csr() {
  local OPTS
  OPTS=$(getopt -o h --long help -n "display csr" -- "$@") || error "failed parsing options. use sca display csr -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        display_csr_help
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

  local entity=$1
  local entity_id=$2
  common_require_entity "display csr" "$entity"
  local -a old_entity=()
  # switch to entity_id only to find its files: clear the name fields not
  # given rather than stop for them (see config_set_positional)
  local config_set_missing_names=empty
  log_detailed "display_csr: start (entity=${entity}, entity_id=${entity_id})"


  local current_entity_id=$(get_current_entity_id $entity)
  log_detailed "display_csr: current_entity_id $current_entity_id"
  if [[ ! -z "$entity_id" ]] && [[ "$entity_id" != "$current_entity_id" ]]; then
    mapfile -d '' -t old_entity < <(config_get_values "$entity")
    log_detailed "display_csr: old_entity saved ${old_entity[*]@Q}"
    log_detailed "display_csr: temporarily setting configuration for ${entity} to ${entity_id}"
    config_set_temporarily "$entity" "$entity_id"
  fi

  local entity_csr_file=$(eval echo \${${entity}_csr_file})
  if ! [ -f "$entity_csr_file" ]; then
    # create csr works on the current entity only: the hint would make the
    # request of another one when entity_id named a different entity
    local create_hint=" create it with: sca create csr ${entity}"
    [ ${#old_entity[@]} -gt 0 ] && create_hint=""
    error "display csr: certificate signing request not found: "\
"${entity_csr_file}.${create_hint}" 1
  fi
  local openssl_command="openssl req -in $(printf '%q' "$entity_csr_file") -text"

  log_verbose "$openssl_command"
  run_openssl_command "$openssl_command" || openssl_command_error \
    "display csr: could not read the certificate signing request ${entity_csr_file}."

  if [ ${#old_entity[@]} -gt 0 ]; then
    log_detailed "display_csr: setting entity back for ${entity} to ${old_entity[*]@Q}"
    config_set_temporarily "${entity}" "${old_entity[@]}"
  fi

  log_detailed "display_csr: finish (entity=${entity}, entity_id=${entity_id}, old_entity_id=$old_entity_id))"
}
display_csr_help() {
    cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
