################################################################################
# print security document to standard output in human readable form
#
# parameters
#   document_type
#     the type of security document you want to create
#     allowed values are:
#         'key'
#           private key
#         'csr'
#           certificate signature request
#         'crt'
#           x509 certificate in pkcs8 form in a pem file
#         'pub'
#           public key in pkcs8 form in a pem file
#         'pub_ssh'
#           public key in format suitable for OpenSSH.
#   entity
#     the entity for which to display the document
#     allowed valuethe simple certificate authority is a shell script that
#     addresses this challenges are 'ca' 'user' 'host' and 'service'
#
display() {

  # Check for help flag - don't use getopt since sub-commands have their own options
  case "$1" in
    -h | --help )
      display_help
      return
      ;;
  esac

  local document_type=$1
  local entity=$2
  local entity_id=$3

  # entity and entity_id are unparsed here: for p12 they can be -p <password>
  log_detailed "display: start (document_type=${document_type})"

  local rc=0
  case "$document_type" in
    csr|crt|p12)
      shift
      display_"$document_type" "$@"
      rc=$?
    ;;
    key|pub|pub_ssh)
      local OPTS
      OPTS=$(getopt -o h --long help -n "display $document_type" -- "$@") || error "failed parsing options. use sca display $document_type -h for help." 1
      eval set -- "$OPTS"
      while true; do
        case "$1" in
          -h | --help )
            display_generic_help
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
      common_require_entity "display $document_type" "$entity"
      log_detailed "display: entity=${entity}, entity_id=${entity_id}"
      local current_entity_id=$(get_current_entity_id $entity)
      local -a old_entity=()
      # switch to entity_id only to find its files: clear the name fields not
      # given rather than stop for them (see config_set_positional)
      local config_set_missing_names=empty
      if ! [ -z "$entity_id" ] && [[ "$entity_id" != "$current_entity_id" ]]; then
        mapfile -d '' -t old_entity < <(config_get_values "$entity")
        log_detailed "display: old_entity saved ${old_entity[*]@Q}"
        log_detailed "display: temporarily setting configuration for ${entity} to ${entity_id}"
        config_set_temporarily "$entity" "$entity_id"
      fi
      local entity_document_file=$(eval echo \$${entity}_${document_type}_file)
      if [ ! -f "${entity_document_file}" ]; then
        if [ "$document_type" = "key" ]; then
          error "the security document is not available." 1
        else
          local entity_use_security_key=$(eval echo \$${entity}_use_security_key)
          local entity_pub_file=$(eval echo \$${entity}_pub_file)
          local no_ssh_form_reason=""
          if [ $entity_use_security_key = false ]; then
            # a public key that has no ssh form gets the reason, not the
            # generic message
            if [ "$document_type" = "pub_ssh" ] && [ -f "$entity_pub_file" ]; then
              no_ssh_form_reason=$(create_pub_ssh_no_ssh_form_reason "$entity_pub_file")
            fi
            [ -n "$no_ssh_form_reason" ] || error "the security document is not available." 1
          else
            # create pub_ssh and in turn pub and crt files in file system
            if [ "$document_type" = "pub" ]; then
              create_pub $entity
            else
              create_pub_ssh $entity
              if [ ! -f "${entity_document_file}" ]; then
                no_ssh_form_reason=$(create_pub_ssh_no_ssh_form_reason "$entity_pub_file")
                [ -n "$no_ssh_form_reason" ] || no_ssh_form_reason="this system's "\
"ssh-keygen can't convert the key in '$entity_pub_file'"
              fi
            fi
          fi
          if [ -n "$no_ssh_form_reason" ]; then
            error "display pub_ssh: no OpenSSH public key for ${entity}: ${no_ssh_form_reason}" 1
          fi
        fi
      fi
      cat $entity_document_file
      rc=$?
      if [ ${#old_entity[@]} -gt 0 ]; then
        log_detailed "display: setting entity back for ${entity} to ${old_entity[*]@Q}"
        config_set_temporarily "${entity}" "${old_entity[@]}"
      fi
    ;;
    *)
      read -r -d '' message <<- ____EOM
invalid value '$document_type' for document_type (first) argument.
supported values are 'key' 'csr' 'crt' 'pub' 'pub_ssh' 'p12'.
use sca display -h for help.
____EOM
      error "$message" 1
    ;;
  esac


  log_detailed "display: finish (document_type=${document_type}, rc=${rc})"
  return $rc

}
display_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
display_generic_help() {
  cat <<'SCA_HELP'

@@@GENERIC HELP@@@

SCA_HELP
}
