################################################################################
# set up git to sign commits and tags with a FIDO2 SSH key (ed25519-sk or
# ecdsa-sk), and print that key's public key for the git host
#
# neither mode reads the sca configuration or talks to the yubikey: they read a
# .pub file and the git config. sca never asks for, reads or logs the FIDO2
# PIN, and never runs ssh-keygen: git does, when it signs.
security_key_fido2_git() {
  local mode="$1"
  case "$mode" in
    -h | --help )
      security_key_fido2_git_help
      return
      ;;
    setup|public_key )
      shift
      log_detailed "security_key_fido2_git: start (mode=${mode})"
      security_key_fido2_git_$mode "$@"
      ;;
    * )
      error "security_key_fido2_git: invalid value '$mode' for the mode. supported "\
"values are 'setup' and 'public_key'. use sca security_key fido2_git -h for help." 1
      ;;
  esac
}
################################################################################
# sca security_key fido2_git setup
security_key_fido2_git_setup() {
  local scope='--global'
  local tags=true
  local dry_run=false
  local key_file=''
  local email=''
  local OPTS
  OPTS=`getopt -o hn --long help,key:,email:,local,no-tags,dry-run -n "sca security_key fido2_git setup" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key fido2_git -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_fido2_git_help
        return
      ;;
      --key )
        key_file=$2
        shift;shift
      ;;
      --email )
        email=$2
        shift;shift
      ;;
      --local )
        scope='--local'
        shift
      ;;
      --no-tags )
        tags=false
        shift
      ;;
      -n | --dry-run )
        dry_run=true
        shift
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
  [ $# -gt 0 ] && error "security_key_fido2_git setup: unexpected argument '$1'. "\
"use sca security_key fido2_git -h for help." 1
  log_detailed "security_key_fido2_git_setup: started (scope=$scope, tags=$tags, dry_run=$dry_run)"
  security_key_fido2_git_check_versions
  if [ "$scope" = --local ] && ! git rev-parse --git-dir >/dev/null 2>&1; then
    error "security_key_fido2_git setup: --local must be run inside a git "\
"repository. cd into one, or leave out --local to set up every repository." 1
  fi
  security_key_fido2_git_find_key setup "$key_file"
  local pub="$security_key_fido2_git_pub"
  if [ -z "$email" ]; then
    email=$(git config --get user.email 2>/dev/null)
    [ -z "$email" ] && \
      error "security_key_fido2_git setup: no email to put in the allowed signers "\
"file. pass --email EMAIL, or set it with 'git config --global user.email EMAIL'." 1
  fi
  log_detailed "security_key_fido2_git_setup: email='$email'"
  # the principals of an allowed signers line are comma-separated patterns: a
  # * or ? would trust this key for other identities too
  [[ "$email" =~ [[:space:],*?\"!] ]] && \
    error "security_key_fido2_git setup: the email '$email' has a space or one of "\
", * ? \" !, which the allowed signers file reads as a list or a pattern. "\
"use a plain address with --email EMAIL." 1

  # read every target first: nothing is written unless none of them conflicts,
  # since a half-applied config (commit.gpgsign with another signingkey) would
  # make every commit fail
  local keys=(gpg.format user.signingkey commit.gpgsign)
  local wanted=(ssh "$pub" true)
  if [ $tags = true ]; then
    keys+=(tag.gpgSign)
    wanted+=(true)
  fi
  local i key want current rc
  local to_set=() already=() conflicts=()
  for i in "${!keys[@]}"; do
    key=${keys[$i]}
    want=${wanted[$i]}
    if [ "$want" = true ]; then
      # --type=bool: yes, on and 1 count as true
      current=$(git config "$scope" --type=bool --get "$key" 2>/dev/null)
    else
      current=$(git config "$scope" --get "$key" 2>/dev/null)
    fi
    rc=$?
    log_detailed "security_key_fido2_git_setup: $key='$current' (rc=$rc, wanted '$want')"
    if [ $rc = 1 ]; then
      to_set+=("$i")
    elif [ $rc = 0 ] && { [ "$current" = "$want" ] || \
        { [ "$key" = gpg.format ] && [ "${current,,}" = ssh ]; }; }; then
      already+=("$i")
    else
      # not a boolean git understands, or a different value: show it as written
      current=$(git config "$scope" --get "$key" 2>/dev/null) || \
        error "security_key_fido2_git setup: could not read $key with "\
"'git config $scope'. check that git config file." 1
      conflicts+=("$key"$'\x1f'"$current"$'\x1f'"$want")
    fi
  done
  # an allowed signers file that is already set is the user's, and is reused:
  # the key is added to it
  local signers
  signers=$(git config "$scope" --type=path --get gpg.ssh.allowedSignersFile 2>/dev/null)
  rc=$?
  log_detailed "security_key_fido2_git_setup: gpg.ssh.allowedSignersFile='$signers' (rc=$rc)"
  if [ $rc = 1 ]; then
    signers="$HOME/.ssh/allowed_signers"
    keys+=(gpg.ssh.allowedSignersFile)
    wanted+=("$signers")
    to_set+=($(( ${#keys[@]} - 1 )))
  elif [ $rc != 0 ] || [ -z "$signers" ]; then
    error "security_key_fido2_git setup: could not read gpg.ssh.allowedSignersFile "\
"with 'git config $scope'. check that git config file." 1
  fi

  if [ ${#conflicts[@]} -gt 0 ]; then
    local entry
    {
      echo "these git settings ($scope) already have another value. nothing was changed:"
      for entry in "${conflicts[@]}"; do
        IFS=$'\x1f' read -r key current want <<< "$entry"
        echo
        echo "  $key"
        echo "    current: $current"
        echo "    wanted:  $want"
        echo "    to accept it, run: git config $scope $key '$want'"
      done
      echo
    } >&2
    error "security_key_fido2_git setup: ${#conflicts[@]} conflicting git "\
"setting(s). change them as shown above, or keep them and set up signing by "\
"hand (docs/ssh-yubikey-options.md, FIDO2 SSH section 4), then rerun." 1
  fi

  local prefix=''
  [ $dry_run = true ] && prefix='would '
  # the allowed signers file first: git verifies against it, so it must not be
  # set before the key is in it
  local type=$security_key_fido2_git_type
  local blob=$security_key_fido2_git_blob
  if [ -f "$signers" ] && awk -v email="$email" -v type="$type" -v blob="$blob" '
      /^[[:space:]]*(#|$)/ { next }
      {
        n = split($1, principals, ",")
        listed = 0
        for (i = 1; i <= n; i++) if (principals[i] == email) listed = 1
        if (!listed) next
        for (i = 2; i < NF; i++) if ($i == type && $(i + 1) == blob) found = 1
      }
      END { exit !found }' "$signers"; then
    echo "already present: '$email' in $signers"
  else
    echo "${prefix}append to: $signers"
    echo "  $email $type $blob"
    if [ $dry_run = false ]; then
      local signers_dir
      signers_dir=$(dirname "$signers")
      if [ ! -d "$signers_dir" ]; then
        (umask 077; mkdir -p "$signers_dir") || \
          error "security_key_fido2_git setup: could not create '$signers_dir'." 1
      fi
      # a last line with no newline would run into the new one
      local newline=''
      [ -s "$signers" ] && [ -n "$(tail -c 1 "$signers")" ] && newline=$'\n'
      printf '%s%s %s %s\n' "$newline" "$email" "$type" "$blob" >> "$signers" || \
        error "security_key_fido2_git setup: could not append to '$signers'." 1
    fi
  fi
  for i in "${already[@]}"; do
    echo "already set: git config $scope ${keys[$i]} ${wanted[$i]}"
  done
  for i in "${to_set[@]}"; do
    echo "${prefix}set: git config $scope ${keys[$i]} ${wanted[$i]}"
    if [ $dry_run = false ]; then
      git config "$scope" "${keys[$i]}" "${wanted[$i]}" || \
        error "security_key_fido2_git setup: 'git config $scope ${keys[$i]} "\
"${wanted[$i]}' failed." 1
    fi
  done

  cat <<'GIT_HINT'

get the public key for your git host with
'sca security_key fido2_git public_key', and add it as a Signing key (GitHub:
Settings, SSH and GPG keys, key type "Signing Key"; GitLab: Preferences, SSH
Keys, usage type "Signing"), then test signing in a repository:

  git commit --allow-empty -m test && git log --show-signature -1

every signature needs a touch of the YubiKey, and the FIDO2 PIN too for a
verify-required key.
GIT_HINT
  log_detailed "security_key_fido2_git_setup: finished (dry_run=$dry_run)"
}
################################################################################
# sca security_key fido2_git public_key
security_key_fido2_git_public_key() {
  local key_file=''
  local output=''
  local OPTS
  OPTS=`getopt -o ho: --long help,key:,output: -n "sca security_key fido2_git public_key" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key fido2_git -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_fido2_git_help
        return
      ;;
      --key )
        key_file=$2
        shift;shift
      ;;
      -o | --output )
        output=$2
        shift;shift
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
  [ $# -gt 0 ] && error "security_key_fido2_git public_key: unexpected argument '$1'. "\
"use sca security_key fido2_git -h for help." 1
  log_detailed "security_key_fido2_git_public_key: started (output='$output')"
  [ -n "$output" ] && [ -e "$output" ] && \
    error "security_key_fido2_git public_key: '$output' already exists and is "\
"never overwritten. choose another file with -o FILE." 1
  security_key_fido2_git_find_key public_key "$key_file"
  if [ -z "$output" ]; then
    printf '%s\n' "$security_key_fido2_git_line"
  else
    local tmp
    tmp=$(mktemp "$(dirname "$output")/.sca-fido2-git.XXXXXX") || \
      error "security_key_fido2_git public_key: could not create a temporary "\
"file next to '$output'." 1
    trap 'rm -f "$tmp"' EXIT
    printf '%s\n' "$security_key_fido2_git_line" > "$tmp" || \
      error "security_key_fido2_git public_key: could not write '$output'." 1
    chmod 644 "$tmp"
    # -n: a file that appeared meanwhile is still not overwritten
    if ! mv -n "$tmp" "$output" || [ -e "$tmp" ]; then
      error "security_key_fido2_git public_key: could not write '$output'." 1
    fi
    trap - EXIT
    >&2 echo "the SSH public key was written to '$output'. add it to your git host as a Signing key."
  fi
  log_detailed "security_key_fido2_git_public_key: finished (output='$output')"
}
################################################################################
# finds the FIDO2 key's .pub file and checks its type, or exits with what to
# do. sets
#   security_key_fido2_git_pub  - the absolute path of the .pub file
#   security_key_fido2_git_line - its first line, as it is
#   security_key_fido2_git_type - the key type, e.g. sk-ssh-ed25519@openssh.com
#   security_key_fido2_git_blob - the base64 public key
#
# parameters
#   mode     - setup or public_key, for the error messages
#   key_file - the --key value: the .pub file or the private key handle next to
#              it. empty to look for the one ~/.ssh/id_*_sk*.pub
security_key_fido2_git_find_key() {
  local mode="$1"
  local key_file="$2"
  local pub
  if [ -n "$key_file" ]; then
    pub=$key_file
    [[ "$pub" == *.pub ]] || pub="$pub.pub"
  else
    local candidates=() file
    for file in ~/.ssh/id_*_sk*.pub; do
      [ -e "$file" ] && candidates+=("$file")
    done
    log_detailed "security_key_fido2_git_find_key: ${#candidates[@]} candidate(s)"
    if [ ${#candidates[@]} -eq 0 ]; then
      error "security_key_fido2_git $mode: no FIDO2 SSH key found (~/.ssh/id_*_sk*.pub). "\
"create one with 'sca security_key fido2_ssh create', get a resident one back "\
"with 'sca security_key fido2_ssh restore', or pass another with --key FILE." 1
    fi
    if [ ${#candidates[@]} -gt 1 ]; then
      {
        echo "these FIDO2 SSH keys were found:"
        for file in "${candidates[@]}"; do
          echo "  $file"
        done
      } >&2
      error "security_key_fido2_git $mode: ${#candidates[@]} FIDO2 SSH keys found. "\
"choose one with --key FILE." 1
    fi
    pub=${candidates[0]}
  fi
  [[ "$pub" == /* ]] || pub="$PWD/$pub"
  { [ -f "$pub" ] && [ -r "$pub" ]; } || \
    error "security_key_fido2_git $mode: the public key '$pub' does not exist or "\
"can not be read. pass the key's .pub file, or the key file next to it, with --key FILE." 1
  local line type blob
  IFS= read -r line < "$pub"
  read -r type blob _ <<< "$line"
  log_detailed "security_key_fido2_git_find_key: pub='$pub', type='$type'"
  case "$type" in
    sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com )
      ;;
    * )
      error "security_key_fido2_git $mode: '$pub' is a '${type:-empty}' key, not a "\
"FIDO2 SSH key (sk-ssh-ed25519@openssh.com or sk-ecdsa-sha2-nistp256@openssh.com). "\
"create one with 'sca security_key fido2_ssh create'." 1
      ;;
  esac
  [ -n "$blob" ] || \
    error "security_key_fido2_git $mode: '$pub' has no public key after '$type'." 1
  security_key_fido2_git_pub=$pub
  security_key_fido2_git_line=$line
  security_key_fido2_git_type=$type
  security_key_fido2_git_blob=$blob
}
################################################################################
# checks that git (2.34 or later) and OpenSSH (8.2 or later) can sign with a
# FIDO2 SSH key, or exits with the version found and what to do
security_key_fido2_git_check_versions() {
  command -v git >/dev/null 2>&1 || \
    error "security_key_fido2_git: git not found. install git 2.34 or later "\
"(e.g. sudo apt install git)." 1
  command -v ssh-keygen >/dev/null 2>&1 || \
    error "security_key_fido2_git: ssh-keygen not found. install OpenSSH 8.2 or "\
"later with FIDO2 support; on Ubuntu/Debian sca install --fido2." 1
  local version
  version=$(git --version 2>/dev/null | sed -n 's/^git version \([0-9]*\.[0-9]*\).*/\1/p')
  log_detailed "security_key_fido2_git_check_versions: git version='$version'"
  [ -z "$version" ] && \
    error "security_key_fido2_git: could not tell the git version from 'git --version'. "\
"signing with an SSH key needs git 2.34 or later." 1
  openssh_version_at_least "$version" 2.34 || \
    error "security_key_fido2_git: git $version is too old to sign with an SSH key, "\
"which needs 2.34 or later. install a newer git." 1
  version=$(openssh_client_version)
  log_detailed "security_key_fido2_git_check_versions: openssh version='$version'"
  [ -z "$version" ] && \
    error "security_key_fido2_git: could not tell the OpenSSH version from 'ssh -V'. "\
"FIDO2 SSH keys need the OpenSSH client 8.2 or later; on Ubuntu/Debian sca install --fido2." 1
  openssh_version_at_least "$version" 8.2 || \
    error "security_key_fido2_git: OpenSSH $version is too old for FIDO2 SSH keys, "\
"which need 8.2 or later. install a newer OpenSSH; on Ubuntu/Debian sca install --fido2." 1
}
security_key_fido2_git_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
