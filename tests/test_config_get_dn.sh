#!/bin/bash
# config get dn: `sca config get <entity> <other id>` reads names from the
# certificate subject with config_get_dn_field. it must give the same values
# whether openssl prints 'name = Bob' or 'name=Bob', and must not depend on
# the host's openssl, so the subjects here are fixed strings.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"
# shellcheck source=src/config/get/config_get.sh
. "$(dirname "$0")/../src/config/get/config_get.sh"

# the subject as -nameopt multiline prints it
spaced='subject=
    name                      = Bob
    surname                   = Builder
    givenName                 = Robert
    initials                  = B.B.
    countryName               = IL
    organizationName          = Test, Inc
    commonName                = Test Inc User - bob
    emailAddress              = bob@test.systems'

# check_subject FORM SUBJECT - every field of SUBJECT reads back as given
check_subject() {
  local form=$1 subject=$2
  assert_eq "Bob" "$(config_get_dn_field name <<< "${subject}")" "${form}: name"
  assert_eq "Builder" "$(config_get_dn_field surname <<< "${subject}")" "${form}: surname"
  assert_eq "Robert" "$(config_get_dn_field givenName <<< "${subject}")" "${form}: givenName"
  assert_eq "B.B." "$(config_get_dn_field initials <<< "${subject}")" "${form}: initials"
  # a comma in the value stays
  assert_eq "Test, Inc" "$(config_get_dn_field organizationName <<< "${subject}")" \
    "${form}: organizationName"
  assert_eq "Test Inc User - bob" "$(config_get_dn_field commonName <<< "${subject}")" \
    "${form}: commonName"
  assert_eq "bob@test.systems" "$(config_get_dn_field emailAddress <<< "${subject}")" \
    "${form}: emailAddress"
  # a missing field is empty, not an error
  assert_eq "" "$(config_get_dn_field title <<< "${subject}")" "${form}: missing field"
}
check_subject spaced "${spaced}"
# the same subject with no spaces around '='
check_subject compact "$(sed 's/ *= */=/' <<< "${spaced}")"

# 'name' matches neither givenName nor commonName, wherever name is
no_name='subject=
    givenName                 = Robert
    commonName                = Test Inc User - bob'
assert_eq "" "$(config_get_dn_field name <<< "${no_name}")" "name vs givenName/commonName"
assert_eq "" "$(config_get_dn_field Name <<< "${no_name}")" "Name vs givenName/commonName"

# ' = ' inside a value stays, only the separator goes
assert_eq "a = b, c=d" "$(config_get_dn_field name <<< '    name                      = a = b, c=d')" \
  "value with ' = ' (spaced)"
assert_eq "a = b, c=d" "$(config_get_dn_field name <<< '    name=a = b, c=d')" \
  "value with ' = ' (compact)"

# non-ascii letters come back as they are
assert_eq "Bób" "$(config_get_dn_field name <<< '    name                      = Bób')" \
  "non-ascii value"

test_done
