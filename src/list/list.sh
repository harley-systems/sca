list() {

  local output_format='ids'
  local OPTS
  OPTS=$(getopt -o ho: --long help,output-format: -n 'sca list' -- "$@") || error "failed parsing options. use sca list -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        list_help
        return
        ;;
      -o | --output-format )
        output_format="$2"; shift; shift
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

  local list_entity=$1
  log_detailed "list: start (list_entity=${list_entity},output_format=${output_format})"
  local rc=0 list_rc=0
  case "$list_entity" in
    cas|subcas|users|hosts|services|configs)
      shift
      list_"$list_entity" "$output_format" "$@"
      rc=$?
      ;;
    all)
      shift
      echo "ca's:"
      echo
      list_cas "$output_format" "$@"
      list_rc=$?; [ $rc -eq 0 ] && rc=$list_rc
      echo
      echo "subca's:"
      echo
      list_subcas "$output_format" "$@"
      list_rc=$?; [ $rc -eq 0 ] && rc=$list_rc
      echo
      echo "users's:"
      echo
      list_users "$output_format" "$@"
      list_rc=$?; [ $rc -eq 0 ] && rc=$list_rc
      echo
      echo "hosts's:"
      echo
      list_hosts "$output_format" "$@"
      list_rc=$?; [ $rc -eq 0 ] && rc=$list_rc
      echo
      echo "services's:"
      echo
      list_services "$output_format" "$@"
      list_rc=$?; [ $rc -eq 0 ] && rc=$list_rc
      echo
      echo "configs's:"
      echo
      list_configs "$output_format" "$@"
      list_rc=$?; [ $rc -eq 0 ] && rc=$list_rc
      echo
      ;;
    *)
      read -r -d '' message <<- ____EOM
invalid value '$list_entity' for list_entity (first) argument.
supported values are 'cas', 'subcas', 'users', 'hosts', 'services',
'configs' and 'all'.
use sca list -h for help.
____EOM
      error "$message" 1
      ;;
  esac
  log_detailed "list: finish (list_entity=${list_entity},output_format=${output_format},rc=${rc})"
  return $rc


}
list_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
  }
################################################################################
# print one row per entity folder under parent_folder, as config get <entity>
# <id> prints it, without the outer quotes and with separator between the
# fields. runs config_get_<entity> in this process, never another sca. a row
# config_get_<entity> prints nothing for (no crt or csr) is skipped. returns
# non-zero if config_get_<entity> failed for any id, after printing the rest.
#
# parameters
#   entity        - 'ca' 'subca' or 'user'
#   separator     - printed between the fields, backslash escapes expanded
#   parent_folder - folder holding one folder per entity id
#   excluded_name - folder names that are not entity ids (optional, repeated)
#
list_wide() {
  local entity=$1 separator parent_folder=$3
  printf -v separator '%b' "$2"
  shift 3
  local rc=0 dir id excluded row skip
  for dir in "${parent_folder}"/*/; do
    [ -d "${dir}" ] || continue
    id=$(basename "${dir}")
    skip=false
    for excluded in "$@"; do
      [ "${id}" == "${excluded}" ] && skip=true
    done
    [ "${skip}" == true ] && continue
    row=$(config_get_"${entity}" "${id}") || rc=1
    [ -z "${row}" ] && continue
    row=${row#\"}
    row=${row%\"}
    echo "${row//\" \"/${separator}}"
  done
  return ${rc}
}
