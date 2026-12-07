################################################################################
# initialize the openssl database directories and files for entity
#
# parameters
#   entity
#     the entity for which to export public documents
#     allowed values are 'ca' 'subca'
#
init_openssl_ca_db() {

  local OPTS
  OPTS=$(getopt -o h --long help -n "init openssl_ca_db" -- "$@") || error "failed parsing options. use sca init openssl_ca_db -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        init_openssl_ca_db_help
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
  log_detailed "init_openssl_ca_db: start (entity=${entity})"
  local new_certs_dir_var="${entity}_new_certs_dir" database_file_var="${entity}_database_file"
  mkdir -p "${!new_certs_dir_var}"
  touch "${!database_file_var}"
  touch "${!database_file_var}.attr"
  log_detailed "init_openssl_ca_db: finish (entity=${entity})"
}
init_openssl_ca_db_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
