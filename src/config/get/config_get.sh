################################################################################
# get a configuration setting value
#
# parameters
#   setting_name
#     name of the configuration parameter to set
#     allowed values are 'ca' 'subca' 'user' 'host' 'service' 'domain'
#
config_get() {

  local OPTS
  OPTS=$(getopt -o h --long help -n 'config get' -- "$@") || error "failed parsing options. use sca config get -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        config_get_help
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

  [ $# -eq 0 ] && error "config get: the setting is missing: give one of 'ca' 'subca' 'user' 'host' 'service' 'domain' (see sca config get -h)" 1
  setting_name=$1
  log_detailed "config_get: start (setting_name=${setting_name}, info=$@, config_file=$config_file)"
  case "$setting_name" in
    ca|subca|user|host|service)
      shift
      config_get_"$setting_name" "$@"
      ;;
    domain)
      shift
      config_get_domain "$@"
      ;;
    *)
    read -r -d '' message <<- ____EOM
invalid value '$setting_name' for setting_name (first) argument.
supported values are 'ca' 'subca' 'user' 'host' 'service' 'domain'.
____EOM
    error "$message" 1
    ;;
  esac
  log_detailed "config_get: finish (setting_name=${setting_name}, info=$@, config_file=$config_file))"
}
################################################################################
# print the current positional values of `config set <entity>`, NUL-separated,
# for callers that save and restore them (mapfile -d '' -t arr < <(...))
#
# parameters
#   entity - 'ca' 'subca' 'user' 'host' or 'service'
#
config_get_values() {
  case "$1" in
    ca)      printf '%s\0' "$name" "$caps_name" ;;
    subca)   printf '%s\0' "$subca" "$subca_name" "$subca_surname" "$subca_given_name" "$subca_initials" ;;
    user)    printf '%s\0' "$user" "$user_name" "$user_surname" "$user_given_name" "$user_initials" ;;
    host)    printf '%s\0' "$host" ;;
    service) printf '%s\0' "$service" ;;
  esac
}
################################################################################
# print the name fields of the current entity's own certificate (or, without
# one, its csr), NUL-separated, in config_get_values order without the id:
# caps_name for ca; name surname given_name initials for subca and user.
# reads the files on disk only, never a security key, and never switches the
# entity (config_set calls it while switching). prints nothing when the entity
# has neither file.
#
# parameters
#   entity - 'ca' 'subca' or 'user'
#
config_get_own_values() {
  local entity=$1
  local subject
  subject=$(config_get_own_subject "${entity}")
  [ -z "${subject}" ] && return
  case "${entity}" in
    ca)
      printf '%s\0' "$(config_get_dn_field organizationName <<< "${subject}")"
      ;;
    subca|user)
      printf '%s\0' \
        "$(config_get_dn_field name <<< "${subject}")" \
        "$(config_get_dn_field surname <<< "${subject}")" \
        "$(config_get_dn_field givenName <<< "${subject}")" \
        "$(config_get_dn_field initials <<< "${subject}")"
      ;;
  esac
}
################################################################################
# print the subject of the current entity's own certificate (or, without one,
# its csr) one RDN per line, '    longName = value', in a format pinned here
# rather than left to the local openssl's default. reads the files on disk
# only, never a security key. prints nothing when the entity has neither.
#
# parameters
#   entity - 'ca' 'subca' 'user' 'host' or 'service'
#
config_get_own_subject() {
  local entity=$1
  local crt_file csr_file
  crt_file=$(eval echo "\${${entity}_crt_file}")
  csr_file=$(eval echo "\${${entity}_csr_file}")
  if [ -f "${crt_file}" ]; then
    openssl x509 -in "${crt_file}" -noout -subject -nameopt multiline,-esc_msb,utf8 2>/dev/null
  elif [ -f "${csr_file}" ]; then
    openssl req -in "${csr_file}" -noout -subject -nameopt multiline,-esc_msb,utf8 2>/dev/null
  fi
}
################################################################################
# print the subject of another entity's certificate (or, without one, its
# csr) as config_get_own_subject does. reads the files on disk only, never a
# security key, so a lookup never waits for one. prints nothing when the
# entity has neither.
#
# parameters
#   entity    - 'ca' 'subca' 'user' 'host' or 'service'
#   entity_id - id of the entity
#
config_get_subject() {
  local entity=$1 entity_id=$2
  # switch to entity_id in a subshell, only to find its files: the switch
  # can't leak, and the name fields not known are cleared rather than asked
  # for (see config_set_positional)
  (
    local config_set_missing_names=empty
    config_set_temporarily "${entity}" "${entity_id}"
    config_get_own_subject "${entity}"
  )
}
################################################################################
# print the value of one field of a subject read on stdin, one RDN per line
# (as config_get_subject prints it). the field name must match exactly, with
# or without spaces around '='. prints nothing when the field is missing.
#
# parameters
#   field - long name of the field, e.g. 'name' 'surname' 'givenName'
#
config_get_dn_field() {
  local field=$1
  sed -n "s/^[[:space:]]*${field}[[:space:]]*=[[:space:]]*//p" | head -n 1 \
    | sed 's/[[:space:]]*$//'
}
config_get_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
################################################################################
# get a ca configuration settings
#
# returns string in form:
#
#   "<ca_name>" "<caps_name>"
#
# where:
#   ca_name
#     name of the ca
#   caps_name
#     the name of the ca as it will appear in texts - for example name with
#     capitalized first letters.
#
config_get_ca() {
  local ca_id=$1

  log_detailed "config_get_ca: start (ca_id=${ca_id})"

  if [[ -z "$ca_id" ]] || [[ "$ca_id" == "$name" ]]; then
    echo "\"$name\" \"$caps_name\""
  else
    local ca_subject=$(config_get_subject ca "${ca_id}")
    [ -z "${ca_subject}" ] && return
    local ca_name=$(config_get_dn_field emailAddress <<< "${ca_subject}" | cut -f 2 -d '@' | cut -f 1 -d '.')
    [ -z "${ca_name}" ] && return
    local ca_caps_name=$(config_get_dn_field organizationName <<< "${ca_subject}")
    echo "\"${ca_name}\" \"${ca_caps_name}\""
  fi

  log_detailed "config_get_ca: finished (ca_id=${ca_id})"

}
################################################################################
# get a subca configuration settings
#
# returns string in form:
#
#   "<subca>" "<subca_name>" "<subca_surname>" "<subca_given_name>" "<subca_initials>"
#
# where:
#   subca
#     id of the subca
#   subca_name
#     name of the subca
#   subca_surname
#     surname of the subca
#   subca_given_name
#     given name of the subca
#   subca_initials
#     initials of the subca
#
config_get_subca() {
  local subca_id=$1

  log_detailed "config_get_subca: start (subca_id=${subca_id})"

  if [ -z "$subca_id" ] || [ "$subca_id" == "$subca" ]; then
    echo "\"$subca\" \"$subca_name\" \"$subca_surname\" \"$subca_given_name\" \"$subca_initials\""
  else
    local subca_subject=$(config_get_subject subca "${subca_id}")
    [ -z "${subca_subject}" ] && return
    local the_subca_name=$(config_get_dn_field name <<< "${subca_subject}")
    local the_subca_surname=$(config_get_dn_field surname <<< "${subca_subject}")
    local the_subca_given_name=$(config_get_dn_field givenName <<< "${subca_subject}")
    local the_subca_initials=$(config_get_dn_field initials <<< "${subca_subject}")
    local the_subca=$subca_id
    echo "\"$the_subca\" \"$the_subca_name\" \"$the_subca_surname\" \"$the_subca_given_name\" \"$the_subca_initials\""
  fi


  log_detailed "config_get_subca: finished (subca_id=${subca_id})"

}
################################################################################
# get a user configuration settings
#
# returns string in form:
#
#   "<user>" "<user_name>" "<user_surname>" "<user_given_name>" "<user_initials>"
#
# where:
#   user
#     id of the user
#   user_name
#     name of the user
#   user_surname
#     surname of the user
#   user_given_name
#     given name of the user
#   user_initials
#     initials of the user
#
config_get_user() {
  local user_id=$1

  log_detailed "config_get_user: start (user_id=${user_id})"

  if [ -z "$user_id" ] || [ "$user_id" == "$user" ]; then
    echo "\"$user\" \"$user_name\" \"$user_surname\" \"$user_given_name\" \"$user_initials\""
  else
    local user_subject=$(config_get_subject user "${user_id}")
    [ -z "${user_subject}" ] && return
    local the_user_name=$(config_get_dn_field name <<< "${user_subject}")
    local the_user_surname=$(config_get_dn_field surname <<< "${user_subject}")
    local the_user_given_name=$(config_get_dn_field givenName <<< "${user_subject}")
    local the_user_initials=$(config_get_dn_field initials <<< "${user_subject}")
    local the_user=$user_id
    echo "\"$the_user\" \"$the_user_name\" \"$the_user_surname\" \"$the_user_given_name\" \"$the_user_initials\""
  fi

  log_detailed "config_get_user: finidhed (user_id=${user_id})"
}
################################################################################
# get a host configuration settings
#
# returns string in form:
#
#   "<host_name>"
#
# where:
#   host_name
#     name of the host
#
config_get_host() {
  local host_id=$1

  log_detailed "config_get_host: start (host_id=${host_id})"

  if [ -z "$host_id" ] || [ "$host_id" == "$host" ]; then
    echo "\"$host\""
  else
    local host_subject=$(config_get_subject host "${host_id}")
    [ -z "${host_subject}" ] && return
    local host_name=$(config_get_dn_field name <<< "${host_subject}")
    echo "\"$host_name\""
  fi

  log_detailed "config_get_host: finished (host_id=${host_id})"
}
################################################################################
# get a user configuration settings
#
# returns string in form:
#
#   "<service_name>"
#
# where:
#   service_name
#     name of the service
#
config_get_service() {
  local service_id=$1

  log_detailed "config_get_service: start (service_id=${service_id})"

  if [ -z "$service_id" ] || [ "$service_id" == "$service" ]; then
    echo "\"$service\""
  else
    local service_subject=$(config_get_subject service "${service_id}")
    [ -z "${service_subject}" ] && return
    local service_name=$(config_get_dn_field name <<< "${service_subject}")
    echo "\"$service_name\""
  fi

  log_detailed "config_get_service: finished (service_id=${service_id})"
}
################################################################################
# get the full domain of the current ca, the one that goes into certificates
#
# returns string in form:
#
#   <name><domain>
#
# for example 'example.com'. unlike the entity settings it is printed
# unquoted: it is a single dns name, so it can be used directly as
# $(sca config get domain). built from name and domain, as the openssl
# config builds its own full_domain.
#
config_get_domain() {
  [ $# -gt 0 ] && error "config get domain: takes no entity_id, got '$1'" 1

  log_detailed "config_get_domain: start"

  echo "${name}${domain}"

  log_detailed "config_get_domain: finished"
}
