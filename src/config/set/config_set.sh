################################################################################
# persist a configuration value to the config file
#
# parameters
#   var_name - the variable name (without _default suffix)
#   value    - the value to set
#
config_set_persist() {
  local var_name="$1"
  local value="$2"
  # config_set_temporarily sets values for this run only
  [ "${config_set_no_persist:-false}" = true ] && return 0
  if [ -n "$config_file" ] && [ -f "$config_file" ]; then
    # quoted for sourcing and escaped for sed, so the value is saved as given
    local line="export ${var_name}_default=$(printf %q "${value}")"
    if grep -q "^export ${var_name}_default=" "$config_file"; then
      sed -i "s/^export ${var_name}_default=.*/$(common_sed_escape_for_substitute "${line}")/" "$config_file"
    else
      # a config written by an older sca may lack the setting, so add it
      printf '%s\n' "${line}" >> "$config_file"
    fi
    log_detailed "config_set_persist: updated ${var_name}_default=${value} in ${config_file}"
  fi
}

################################################################################
# refuse a key algorithm, key size or security key setting that would make the
# entity's key impossible (or too weak) to create, before anything is exported
# or saved
#
# parameters
#   entity - the entity being set
#   key    - the setting name (without the entity prefix)
#   value  - the new value
#
config_set_check_key_algo() {
  local entity="$1"
  local key="$2"
  local value="$3"
  local algo use_security_key
  algo=$(common_key_algo_of "$entity")
  use_security_key=$(eval echo \$${entity}_use_security_key)
  case "$key" in
    algo ) algo="$value" ;;
    use_security_key ) use_security_key="$value" ;;
    bits )
      # checked whatever the algo is: bits saved for an ec entity are used if
      # it is switched to rsa later
      common_key_algo_check_bits "$entity" "$value"
      return
    ;;
    * ) return ;;
  esac
  common_key_algo_check "$entity" "$algo" "$use_security_key"
}

################################################################################
# refuse a yubikey pin or touch policy that yubico-piv-tool would refuse when
# the key is uploaded, before anything is exported or saved
#
# parameters
#   entity - the entity being set
#   key    - the setting name (without the entity prefix)
#   value  - the new value
#
config_set_check_yubikey_policy() {
  local entity="$1"
  local key="$2"
  local value="$3"
  local allowed
  case "$key" in
    yubikey_pin_policy|yubikey_touch_policy )
      allowed=$(common_yubikey_policy_check "$key" "$value") || \
        error "unsupported ${key//_/ } '${value}' for ${entity}. allowed values are "\
"${allowed}." 1
    ;;
  esac
}

################################################################################
# refuse a ca domain that doesn't start with '.', before anything is exported
# or saved. the domain is a suffix appended to the ca name (full_domain is
# name + domain), so 'acme.com' for ca 'acme' would give acmeacme.com. an
# empty domain is allowed, for a ca whose name is already its domain
#
# parameters
#   key   - the setting name (without the entity prefix)
#   value - the new value
#
config_set_check_domain() {
  local key="$1"
  local value="$2"
  [ "$key" = domain ] || return 0
  [ -z "$value" ] && return 0
  [[ $value == .* ]] && return 0
  if [[ $value == "${name}".* ]]; then
    error "domain is a suffix appended to the ca name '${name}'; for ${value} use: "\
"sca config set ca domain ${value#"$name"}" 1
  fi
  error "domain is a suffix appended to the ca name '${name}'; to get ${name}.${value} use: "\
"sca config set ca domain .${value}" 1
}

################################################################################
# print the ca domain that issued certificates will use, after a change to the
# ca name or domain. silent when the ca is only switched for this run
#
config_set_ca_print_domain() {
  [ "${config_set_no_persist:-false}" = true ] && return 0
  echo "ca domain: ${name}${domain} (name '${name}' + suffix '${domain}')"
  if [ -n "$domain" ] && [[ $domain != .* ]]; then
    echo "domain is a suffix appended to the ca name; to change it use: sca config set ca domain .<suffix>"
  fi
}

################################################################################
# set a configuration setting value
#
# parameters
#   setting_name
#     name of the configuration parameter to set
#     allowed values are 'ca' 'subca' 'user' 'host' 'service'
#
config_set() {

  local OPTS
  OPTS=$(getopt -o h --long help -n 'config set' -- "$@") || error "failed parsing options. use sca config set -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "${1}" in
      -h | --help )
        config_set_help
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

  setting_name="${1}"
  shift
  log_detailed "config_set: start (setting_name=${setting_name}, info=$@)"
  case "$setting_name" in
    ca|subca|user|host|service)
      log_detailed "config_set: parameters $@"
      config_set_"$setting_name" "$@"
      ;;
    *)
    read -r -d '' message <<- ____EOM
invalid value '$setting_name' for setting_name (first) argument.
supported values are 'ca' 'subca' 'user' 'host' 'service'.
____EOM
    error "$message" 1
    ;;
  esac
  log_detailed "config_set: finish (setting_name=${setting_name})"
}
config_set_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
################################################################################
# set an entity's values for this run only, without saving them to the config
# file, for commands that act on another entity id for a moment. if the command
# then fails, the config file still holds the user's own entity
#
# parameters
#   same as config_set
#
config_set_temporarily() {
  local config_set_no_persist=true
  config_set "$@"
}
################################################################################
# set an entity's id and name fields from the positional form of config set
# (config set ca <name> <caps_name>, config set subca|user <id> <name>
# <surname> <given_name> <initials>), for ca, subca and user. the key-value
# id form (config set ca name <name>, config set subca subca <id>, config set
# user user <id>) comes here too, with the id only.
#
# on the same id (or none), a field not given keeps its current value. on a
# new id, the current entity's names are never kept: a field given (even as
# '') is used as given, and the others are read from the new id's own
# certificate or csr. without either, it stops with an error before anything
# is exported or saved.
#
# callers that switch to another id only to find its files (display) set
# config_set_missing_names=empty: missing fields are then cleared instead.
# config_set_command names the command in the error (default 'config set').
#
# parameters
#   entity - 'ca' 'subca' or 'user'
#   the positional values
#
config_set_positional() {
  local entity=$1
  shift
  local id_var
  local -a field_vars field_labels
  case "$entity" in
    ca)
      id_var=name
      field_vars=(caps_name)
      field_labels=(caps_name)
      ;;
    subca|user)
      id_var=$entity
      field_vars=("${entity}_name" "${entity}_surname" "${entity}_given_name" "${entity}_initials")
      field_labels=(name surname given_name initials)
      ;;
  esac
  local new_id="${1:-${!id_var}}"
  local -a values=() missing=()
  local i
  if [ "$new_id" = "${!id_var}" ]; then
    for i in "${!field_vars[@]}"; do
      local position=$((i + 2))
      local current_var="${field_vars[$i]}"
      values[i]="${!position:-${!current_var}}"
    done
  else
    for i in "${!field_vars[@]}"; do
      if [ $# -gt $((i + 1)) ]; then
        local position=$((i + 2))
        values[i]="${!position}"
      else
        missing+=("$i")
      fi
    done
    if [ ${#missing[@]} -gt 0 ]; then
      local -a own=()
      if [ "${config_set_missing_names:-error}" != empty ]; then
        # find the new id's files, without exporting any name field yet
        export "$id_var"="$new_id"
        config resolve
        mapfile -d '' -t own < <(config_get_own_values "$entity")
        if [ ${#own[@]} -eq 0 ]; then
          local command="${config_set_command:-config set}"
          local missing_labels='' label
          for i in "${missing[@]}"; do
            missing_labels+="${missing_labels:+ }${field_labels[$i]}"
          done
          local syntax=''
          for label in "${field_labels[@]}"; do
            syntax+=" <${label}>"
          done
          error "${command}: no name given for new ${entity} '${new_id}' (missing: ${missing_labels}). use: sca ${command} ${entity} ${new_id}${syntax} (see sca ${command} -h)" 1
        fi
      fi
      for i in "${missing[@]}"; do
        values[i]="${own[$i]:-}"
      done
    fi
  fi
  export "$id_var"="$new_id"
  config_set_persist "$id_var" "$new_id"
  for i in "${!field_vars[@]}"; do
    export "${field_vars[$i]}"="${values[$i]}"
    config_set_persist "${field_vars[$i]}" "${values[$i]}"
  done
  log_detailed "config_set_positional: ${entity} ${id_var}:${new_id} ${field_vars[*]}:${values[*]@Q}"
}
################################################################################
# set a ca configuration settings
#
# parameters
#   key value - set a specific ca setting (e.g., security_key_id "XX-XX-XX")
#   OR positional: ca_name caps_name (legacy)
#
config_set_ca() {
  # Check if first arg looks like a setting name (contains underscore or known setting)
  local known_settings="name caps_name domain bits algo use_security_key security_key_type security_key_id pkcs11_id yubikey_slot yubikey_pin_policy yubikey_touch_policy"
  # the ca domain is shown when the ca name or domain changes
  local print_domain=true
  if [[ " $known_settings " == *" $1 "* ]]; then
    # key-value mode: config set ca <key> <value>
    local key="$1"
    local value="$2"
    [ "$key" = name ] || [ "$key" = domain ] || print_domain=false
    config_set_check_key_algo ca "$key" "$value"
    config_set_check_yubikey_policy ca "$key" "$value"
    config_set_check_domain "$key" "$value"
    if [ "$key" = "name" ]; then
      # a new ca never keeps the previous one's caps_name
      config_set_positional ca "$value"
    elif [ "$key" = "caps_name" ] || [ "$key" = "domain" ]; then
      # These are global settings without ca_ prefix
      export "$key"="$value"
      config_set_persist "$key" "$value"
      # config resolve falls back to the default for an empty domain, so the
      # default this run loaded must match the one just saved
      if [ "$key" = domain ] && [ "${config_set_no_persist:-false}" != true ]; then
        export domain_default="$value"
      fi
    else
      # CA-specific settings with ca_ prefix
      export "ca_$key"="$value"
      config_set_persist "ca_$key" "$value"
    fi
    log_detailed "config_set_ca: set ${key}=${value}"
  else
    # legacy positional mode: config set ca <name> <caps_name>
    config_set_positional ca "$@"
  fi
  config resolve
  [ "$print_domain" = true ] && config_set_ca_print_domain
  return 0
}
################################################################################
# set a subca configuration settings
#
# parameters
#   key value - set a specific subca setting
#   OR positional: subca subca_name subca_surname subca_given_name subca_initials (legacy)
#
config_set_subca() {
  local known_settings="subca name surname given_name initials bits algo use_security_key security_key_type security_key_id pkcs11_id yubikey_slot yubikey_pin_policy yubikey_touch_policy"
  if [[ " $known_settings " == *" $1 "* ]]; then
    # key-value mode
    local key="$1"
    local value="$2"
    config_set_check_key_algo subca "$key" "$value"
    config_set_check_yubikey_policy subca "$key" "$value"
    if [ "$key" = "subca" ]; then
      # a new subca never keeps the previous one's names
      config_set_positional subca "$value"
    else
      export "subca_$key"="$value"
      config_set_persist "subca_$key" "$value"
    fi
    log_detailed "config_set_subca: set ${key}=${value}"
  else
    # legacy positional mode
    config_set_positional subca "$@"
  fi
  config resolve
}
################################################################################
# set a user configuration settings
#
# parameters
#   key value - set a specific user setting
#   OR positional: user user_name user_surname user_given_name user_initials (legacy)
#
config_set_user() {
  local known_settings="user name surname given_name initials bits algo use_security_key security_key_type security_key_id pkcs11_id yubikey_slot yubikey_pin_policy yubikey_touch_policy"
  if [[ " $known_settings " == *" $1 "* ]]; then
    # key-value mode
    local key="$1"
    local value="$2"
    config_set_check_key_algo user "$key" "$value"
    config_set_check_yubikey_policy user "$key" "$value"
    if [ "$key" = "user" ]; then
      # a new user never keeps the previous one's names
      config_set_positional user "$value"
    else
      export "user_$key"="$value"
      config_set_persist "user_$key" "$value"
    fi
    log_detailed "config_set_user: set ${key}=${value}"
  else
    # legacy positional mode
    config_set_positional user "$@"
  fi
  config resolve
}
################################################################################
# set a host configuration settings
#
# parameters
#   key value - set a specific host setting
#   OR positional: host (legacy)
#
config_set_host() {
  local known_settings="host bits algo use_security_key security_key_type security_key_id pkcs11_id yubikey_slot yubikey_pin_policy yubikey_touch_policy"
  if [[ " $known_settings " == *" $1 "* ]]; then
    # key-value mode
    local key="$1"
    local value="$2"
    config_set_check_key_algo host "$key" "$value"
    config_set_check_yubikey_policy host "$key" "$value"
    if [ "$key" = "host" ]; then
      export host="$value"
      config_set_persist "host" "$value"
    else
      export "host_$key"="$value"
      config_set_persist "host_$key" "$value"
    fi
    log_detailed "config_set_host: set ${key}=${value}"
  else
    # legacy positional mode
    export host="${1:-$host}"
    log_detailed "config_set_host: host:$1"
    config_set_persist "host" "$host"
  fi
  config resolve
}
################################################################################
# set a service configuration settings
#
# parameters
#   key value - set a specific service setting
#   OR positional: service (legacy)
#
config_set_service() {
  local known_settings="service bits algo use_security_key security_key_type security_key_id pkcs11_id yubikey_slot yubikey_pin_policy yubikey_touch_policy"
  if [[ " $known_settings " == *" $1 "* ]]; then
    # key-value mode
    local key="$1"
    local value="$2"
    config_set_check_key_algo service "$key" "$value"
    config_set_check_yubikey_policy service "$key" "$value"
    if [ "$key" = "service" ]; then
      export service="$value"
      config_set_persist "service" "$value"
    else
      export "service_$key"="$value"
      config_set_persist "service_$key" "$value"
    fi
    log_detailed "config_set_service: set ${key}=${value}"
  else
    # legacy positional mode
    export service="${1:-$service}"
    log_detailed "config_set_service: service:$1"
    config_set_persist "service" "$service"
  fi
  config resolve
}
