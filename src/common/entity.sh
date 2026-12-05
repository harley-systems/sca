################################################################################
# stop with an error unless the entity argument of a command is one it accepts
#
# called right after a command reads its options, before the entity reaches
# eval, a file, the config or a security key, so a missing or mistyped entity
# gets the same message from every command.
#
# parameters
#   command - the command as the user types it, e.g. "create key"
#   entity  - the entity argument as given, possibly empty
#   allowed - the entities the command accepts. optional: defaults to
#             'ca' 'subca' 'user' 'host' and 'service'
#
common_require_entity() {
  local command="$1"
  local entity="$2"
  shift 2
  local -a allowed=("$@")
  [ ${#allowed[@]} -gt 0 ] || allowed=(ca subca user host service)
  local help="use sca ${command} -h for help."
  if [ -z "$entity" ]; then
    error "sca ${command}: entity is required."$'\n'"${help}" 1
  fi
  local a
  for a in "${allowed[@]}"; do
    [ "$entity" = "$a" ] && return 0
  done
  # 'a', 'b' and 'c'
  local list="" i last=$(( ${#allowed[@]} - 1 ))
  for i in "${!allowed[@]}"; do
    if [ "$i" -eq 0 ]; then
      list="'${allowed[$i]}'"
    elif [ "$i" -eq "$last" ]; then
      list+=" and '${allowed[$i]}'"
    else
      list+=", '${allowed[$i]}'"
    fi
  done
  error "sca ${command}: invalid entity '${entity}'. supported values are ${list}."$'\n'"${help}" 1
}
