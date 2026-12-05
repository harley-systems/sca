################################################################################
# key algorithm helpers, shared by 'sca create key' and 'sca config set'
#
# the algorithm of an entity's key is its <entity>_algo setting. the accepted
# values are:
#   rsa (or empty)                 - rsa at <entity>_bits
#   ec-p256, ec-p384               - ec on the nist curve p-256 or p-384
#   ed25519                        - ed25519
#   ml-dsa-44, ml-dsa-65, ml-dsa-87 - post-quantum ml-dsa (fips 204), needs
#                                    openssl 3.5 or newer
# values are matched case-insensitively. a new config defaults to ec-p384 for
# the ca and sub-ca and ec-p256 for the others (default_sca_config.sh).

################################################################################
# the rsa key size every entity ships with. it must match the *_bits_default
# lines in default_sca_config.sh: 'sca create key' warns that the bits of a
# non-rsa key are ignored only when they differ from it, so the defaults never
# warn.
common_key_algo_shipped_bits=2048

################################################################################
# print the canonical (lower case) form of a key algorithm value
#
# parameters
#   algo - the configured value; empty means rsa
#
# empty means rsa on purpose, not the current default: a config written by an
# sca from before *_algo has no <entity>_algo_default line, and its keys must
# stay rsa at the <entity>_bits it saved. don't change it to the new default.
common_key_algo_normalize() {
  local algo="${1:-rsa}"
  printf '%s' "${algo,,}"
}

################################################################################
# print the configured key algorithm of an entity. a conventions file written
# by an older sca has no <entity>_algo line, so fall back to the value
# 'sca config set' saved as <entity>_algo_default.
#
# parameters
#   entity - 'ca' 'subca' 'user' 'host' or 'service'
#
common_key_algo_of() {
  local algo_var="${1}_algo"
  local default_var="${1}_algo_default"
  printf '%s' "${!algo_var:-${!default_var}}"
}

################################################################################
# check that a key algorithm is supported here and fits the entity's storage.
# exits through 'error' with code 1 on the first problem found.
#
# parameters
#   entity           - the entity the key is for, used in the messages
#   algo             - the configured <entity>_algo value
#   use_security_key - the entity's <entity>_use_security_key value
#
common_key_algo_check() {
  local entity="$1"
  local algo
  algo="$(common_key_algo_normalize "$2")"
  local use_security_key="$3"
  case "${algo}" in
    rsa|ec-p256|ec-p384|ed25519|ml-dsa-44|ml-dsa-65|ml-dsa-87 ) ;;
    ec )
      error "'ec' needs a curve: set ${entity} algo to 'ec-p256' or 'ec-p384'." 1
    ;;
    * )
      error "unsupported key algorithm '$2' for ${entity}. allowed values are "\
"'rsa', 'ec-p256', 'ec-p384', 'ed25519', 'ml-dsa-44', 'ml-dsa-65' and 'ml-dsa-87'." 1
    ;;
  esac
  if [[ "${algo}" == ml-dsa-* ]]; then
    local openssl_name="${algo^^}"
    if ! openssl list -signature-algorithms 2>/dev/null | grep -qiw -- "${openssl_name}"; then
      error "${openssl_name} needs OpenSSL 3.5 or newer; this system has "\
"$(openssl version 2>/dev/null | cut -d ' ' -f 1-2)." 1
    fi
  fi
  if [ "${use_security_key}" = true ]; then
    case "${algo}" in
      rsa|ec-p256|ec-p384 ) ;;
      * )
        error "'${algo}' keys can't be stored on a YubiKey: sca uploads keys to YubiKey "\
"PIV, which holds only RSA and EC P-256/P-384 keys. set ${entity} use_security_key to "\
"false to keep this key in software, or choose rsa, ec-p256 or ec-p384." 1
      ;;
    esac
  fi
}

################################################################################
# check that an rsa key size is a whole number from 2048 to 16384, the largest
# size openssl recommends for genrsa. exits through 'error' with code 1
# otherwise. the regex also refuses signs, leading zeros and digit strings
# long enough to overflow $(( )).
#
# parameters
#   entity - the entity the key is for, used in the message
#   bits   - the configured <entity>_bits value
#
common_key_algo_check_bits() {
  local entity="$1"
  local bits="$2"
  if ! [[ "${bits}" =~ ^[1-9][0-9]{0,4}$ ]] || (( bits < 2048 || bits > 16384 )); then
    error "invalid rsa key size '${bits}' for ${entity}: bits must be a whole number "\
"from 2048 to 16384." 1
  fi
}

################################################################################
# print the openssl command that generates a key with the given algorithm.
# the algorithm must have passed common_key_algo_check, so that only known
# values reach the command (it is run with eval).
#
# parameters
#   algo     - the configured <entity>_algo value
#   key_file - the private key file to write
#   bits     - the rsa key size, used for rsa only
#
common_key_algo_genkey_command() {
  local algo
  algo="$(common_key_algo_normalize "$1")"
  local key_file="$2"
  local bits="$3"
  case "${algo}" in
    rsa )
      printf '%s' "openssl genrsa -out $(printf '%q' "${key_file}") ${bits}"
    ;;
    ec-p256|ec-p384 )
      printf '%s' "openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-${algo#ec-p} "\
"-pkeyopt ec_param_enc:named_curve -out $(printf '%q' "${key_file}")"
    ;;
    ed25519|ml-dsa-44|ml-dsa-65|ml-dsa-87 )
      printf '%s' "openssl genpkey -algorithm ${algo^^} -out $(printf '%q' "${key_file}")"
    ;;
    * )
      error "unsupported key algorithm '$1'." 1
    ;;
  esac
}
