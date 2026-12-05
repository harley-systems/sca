################################################################################
# placeholder identity, shared by 'sca create csr' and 'sca request'
#
# sca config create writes these values as the defaults of a fresh config
# (src/config/create/default_sca_config.sh). they are no one's identity, and a
# certificate signed with them names an organisation and a person that do not
# exist, so no csr is created while an entity's identity still holds one.
#
# they are kept here, not read from the config file, because the config file
# is what the user edits. tests/test_placeholder_identity.sh checks that the
# two lists match.
# shellcheck disable=SC2034 # read through ${!placeholder} below
common_placeholder_name=example
common_placeholder_caps_name="Example Org"
common_placeholder_subca=example-subca
common_placeholder_subca_name=Example
common_placeholder_subca_surname=Subca
common_placeholder_subca_given_name=Example
common_placeholder_subca_initials=X.X.
common_placeholder_user=example-user
common_placeholder_user_name=Example
common_placeholder_user_surname=User
common_placeholder_user_given_name=Example
common_placeholder_user_initials=X.X.

################################################################################
# stop with an error when the identity a csr of the entity is made from still
# holds a placeholder of a fresh config
#
# every entity's distinguished name carries the ca's organisation (caps_name)
# and an e-mail address in its domain (name); a subca's and a user's also carry
# their own id and names.
#
# parameters
#   entity - 'ca' 'subca' 'user' 'host' or 'service'
#
common_placeholder_check() {
  local entity="$1"
  local var field placeholder
  local -a vars=(name caps_name)
  case "$entity" in
    subca|user )
      vars+=("$entity" "${entity}_name" "${entity}_surname" \
        "${entity}_given_name" "${entity}_initials")
    ;;
  esac
  for var in "${vars[@]}"; do
    placeholder="common_placeholder_${var}"
    [ "${!var}" = "${!placeholder}" ] || continue
    case "$var" in
      name|caps_name )
        error "the ca still has the placeholder ${var} '${!var}', which "\
"the ${entity} certificate would carry. set it first: sca config set ca "\
"<name> \"<Organisation>\" (and its domain with sca config set ca domain "\
"<.tld>)" 1
      ;;
      "$entity" )
        field=id
      ;;
      * )
        field=${var#"${entity}"_}
      ;;
    esac
    error "the ${entity} still has the placeholder ${field} '${!var}'. set it "\
"first: sca config set ${entity} <${entity}> <name> <surname> <given_name> "\
"<initials>" 1
  done
}
