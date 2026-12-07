################################################################################
# create an OpenPGP identity (an offline certify-only master key with sign,
# encrypt and authenticate subkeys) and back it up, then move the subkeys to
# the OpenPGP applet of a yubikey (from the keyring, or from the backup to a
# second yubikey), point gpg at the yubikey plugged in now, set the touch
# policies of its keys, extend the expiry of its subkeys, replace them with
# new ones (rotate) when a card is lost or stolen, and revoke the master key
# with its revocation certificate when the key itself is lost or exposed
#
# no mode reads the sca configuration. without --passphrase-file and
# --admin-pin-file, create and to_card handle no secret: gpg's pinentry asks
# for them. with them, the secrets go to gpg through a file it reads (create,
# and extend's and rotate's --passphrase-file) or the --command-fd pipe
# (to_card), never through argv, the environment or the log. touch sends the admin PIN to ykman
# on its stdin. use_card (with --import or --fetch too), extend --show and
# revoke need no secret.
security_key_openpgp_key() {
  local mode="$1"
  case "$mode" in
    -h | --help )
      security_key_openpgp_key_help
      return
      ;;
    create|to_card|use_card|touch|extend|rotate|revoke )
      shift
      log_detailed "security_key_openpgp_key: start (mode=${mode})"
      security_key_openpgp_key_$mode "$@"
      ;;
    * )
      error "security_key_openpgp_key: invalid value '$mode' for the mode. supported "\
"values are 'create', 'to_card', 'use_card', 'touch', 'extend', 'rotate' and 'revoke'. use sca security_key openpgp_key -h for help." 1
      ;;
  esac
}
# the backup files create writes, named as in docs/gpg-yubikey.md section 3.3
security_key_openpgp_key_backups=(master-and-subkeys.asc subkeys.asc public.asc revoke.asc)
################################################################################
# sca security_key openpgp_key create
security_key_openpgp_key_create() {
  local name='' email='' algo=ed25519 expire=2y backup_dir='' passphrase_file=''
  local OPTS
  OPTS=`getopt -o h --long help,name:,email:,algo:,expire:,backup-dir:,passphrase-file: -n "sca security_key openpgp_key create" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key openpgp_key -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_openpgp_key_help
        return
      ;;
      --name )
        name=$2
        shift;shift
      ;;
      --email )
        email=$2
        shift;shift
      ;;
      --algo )
        algo=$2
        shift;shift
      ;;
      --expire )
        expire=$2
        shift;shift
      ;;
      --backup-dir )
        backup_dir=$2
        shift;shift
      ;;
      --passphrase-file )
        passphrase_file=$2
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
  [ $# -gt 0 ] && error "security_key_openpgp_key create: unexpected argument '$1'. "\
"use sca security_key openpgp_key -h for help." 1
  [ -n "$name" ] && [ -n "$email" ] || error "security_key_openpgp_key create: "\
"--name and --email are required. use sca security_key openpgp_key -h for help." 1
  [[ "$name" == *[\<\>]* || "$name" == *$'\n'* ]] && error "security_key_openpgp_key "\
"create: the name '$name' must not contain '<', '>' or a newline." 1
  [[ "$email" =~ ^[^[:space:]\<\>@]+@[^[:space:]\<\>@]+$ ]] || error \
"security_key_openpgp_key create: '$email' is not an email address (name@domain)." 1
  local master_algo sub_algos
  security_key_openpgp_key_sub_algos create "$algo"
  sub_algos=("${security_key_openpgp_key_algos[@]}")
  master_algo=${sub_algos[0]}
  # checked here: a value gpg refuses would leave a master key without subkeys
  security_key_openpgp_key_check_expire create "$expire"
  security_key_openpgp_need_tools security_key_openpgp_key gpg gpgconf
  local secret_opts=()
  if [ -n "$passphrase_file" ]; then
    # only checked: gpg reads the file itself
    security_key_openpgp_key_read_secret '' "$passphrase_file" --passphrase-file
    secret_opts=(--pinentry-mode loopback --passphrase-file "$passphrase_file")
  fi
  local uid="$name <$email>"
  log_detailed "security_key_openpgp_key_create: started (uid='$uid', algo=$algo, "\
"expire=$expire, backup_dir='$backup_dir', passphrase_file='$passphrase_file')"
  local homedir
  homedir=$(gpgconf --list-dirs homedir)
  if [ $? != 0 ] || [ -z "$homedir" ]; then
    error "security_key_openpgp_key create: 'gpgconf --list-dirs homedir' failed. "\
"check the GnuPG installation, or run sca install --openpgp." 1
  fi

  # everything that can stop the backup is checked before a key exists, so a
  # refusal leaves no key without a backup in the keyring
  local file
  if [ -n "$backup_dir" ]; then
    for file in "${security_key_openpgp_key_backups[@]}"; do
      [ -e "$backup_dir/$file" ] && error "security_key_openpgp_key create: "\
"'$backup_dir/$file' already exists and is never overwritten. nothing was "\
"created. choose another --backup-dir." 1
    done
    security_key_openpgp_key_make_dir "$backup_dir" create
  else
    security_key_openpgp_key_make_dir "$HOME/.sca/keys/openpgp" create
  fi

  local status fingerprint
  status=$(gpg --batch "${secret_opts[@]}" --status-fd 3 \
    --quick-generate-key "$uid" "$master_algo" cert never 3>&1 1>&2)
  local rc=$?
  log_detailed "security_key_openpgp_key_create: generate rc=$rc, status: $status"
  # KEY_CREATED P <fingerprint>
  fingerprint=$(printf '%s\n' "$status" | awk '$1 == "[GNUPG:]" && $2 == "KEY_CREATED" { print $4; exit }')
  if [ $rc != 0 ] || ! [[ "$fingerprint" =~ ^[0-9A-F]{40}([0-9A-F]{24})?$ ]]; then
    error "security_key_openpgp_key create: gpg could not create the master "\
"key (see its message above). nothing was created." 1
  fi
  local usages=(sign encr auth) i
  for i in 0 1 2; do
    if ! gpg --batch "${secret_opts[@]}" --quick-add-key "$fingerprint" \
        "${sub_algos[$i]}" "${usages[$i]}" "$expire"; then
      error "security_key_openpgp_key create: the master key $fingerprint was "\
"created, but gpg could not add its ${usages[$i]} subkey (see its message "\
"above). nothing was backed up. delete the key (gpg --delete-secret-and-public-key "\
"$fingerprint) and retry, or add the subkeys by hand (docs/gpg-yubikey.md section 3.2)." 1
    fi
  done

  [ -z "$backup_dir" ] && backup_dir="$HOME/.sca/keys/openpgp/$fingerprint"
  local written=() missing=()
  # a failure here shows up below as files not written
  [ -d "$backup_dir" ] || (umask 077; mkdir -p "$backup_dir")
  for file in "${security_key_openpgp_key_backups[@]}"; do
    case "$file" in
      master-and-subkeys.asc )
        set -- gpg --batch "${secret_opts[@]}" --armor --export-secret-keys "$fingerprint" ;;
      subkeys.asc )
        set -- gpg --batch "${secret_opts[@]}" --armor --export-secret-subkeys "$fingerprint" ;;
      public.asc )
        set -- gpg --batch --armor --export "$fingerprint" ;;
      revoke.asc )
        set -- cat "$homedir/openpgp-revocs.d/$fingerprint.rev" ;;
    esac
    if security_key_openpgp_key_write_backup "$backup_dir/$file" "$@"; then
      written+=("$file")
    else
      missing+=("$file")
    fi
  done
  log_detailed "security_key_openpgp_key_create: written='${written[*]}', missing='${missing[*]}'"
  if [ ${#missing[@]} -gt 0 ]; then
    error "security_key_openpgp_key create: the key $fingerprint was created, but "\
"not all of its backup was written to '$backup_dir'. written: ${written[*]:-none}. "\
"not written: ${missing[*]}. the key was not deleted: write the missing files by "\
"hand (docs/gpg-yubikey.md section 3.3) before moving it to a card." 1
  fi

  cat <<CREATE_DONE
created the OpenPGP key $fingerprint
  user ID:     $uid
  subkeys:     [S] ${sub_algos[0]}, [E] ${sub_algos[1]}, [A] ${sub_algos[2]}, expiring $expire
  GNUPGHOME:   $homedir
  backup:      $backup_dir
               $(printf '%s ' "${security_key_openpgp_key_backups[@]}")

copy the backup files, together with the admin PIN and reset code, to an
encrypted USB drive (or two) that stays offline. only public.asc leaves the
offline machine. the secret key backups are protected by the key's
passphrase: keep the passphrase with them, or they can't be restored. to load
a backup YubiKey from them later, run 'sca security_key openpgp_key to_card
--from-backup'. keep a copy of the whole GNUPGHOME too, to rotate subkeys
later, or run 'sca security_key openpgp_key extend' there to extend their
expiry.

next, move the subkeys to the YubiKey:

  sca security_key openpgp_key to_card --device <serial>
CREATE_DONE
  log_detailed "security_key_openpgp_key_create: finished (fingerprint=$fingerprint)"
}
################################################################################
# sca security_key openpgp_key to_card
security_key_openpgp_key_to_card() {
  local device='' fingerprint='' backup_dir='' force=false backup_check=true
  local from_backup=false passphrase_file='' admin_pin_file=''
  local OPTS
  OPTS=`getopt -o h --long help,device:,fingerprint:,backup-dir:,force,no-backup-check,from-backup,passphrase-file:,admin-pin-file: -n "sca security_key openpgp_key to_card" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key openpgp_key -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_openpgp_key_help
        return
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      --fingerprint )
        fingerprint=$2
        shift;shift
      ;;
      --backup-dir )
        backup_dir=$2
        shift;shift
      ;;
      --force )
        force=true
        shift
      ;;
      --no-backup-check )
        backup_check=false
        shift
      ;;
      --from-backup )
        from_backup=true
        shift
      ;;
      --passphrase-file )
        passphrase_file=$2
        shift;shift
      ;;
      --admin-pin-file )
        admin_pin_file=$2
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
  [ $# -gt 0 ] && error "security_key_openpgp_key to_card: unexpected argument '$1'. "\
"use sca security_key openpgp_key -h for help." 1
  security_key_openpgp_need_tools security_key_openpgp_key gpg
  # with a secret file gpg runs in loopback mode, and every secret, given or
  # not, comes through the --command-fd pipe. without, pinentry asks for them.
  local loopback=false passphrase='' admin_pin=''
  if [ -n "$passphrase_file" ] || [ -n "$admin_pin_file" ]; then
    loopback=true
    # loopback mode has no pinentry to fall back on for the admin PIN
    [ -n "$admin_pin_file" ] || error "security_key_openpgp_key to_card: "\
"--passphrase-file needs --admin-pin-file too, or leave out both to type them "\
"in pinentry." 1
    security_key_openpgp_need_tools security_key_openpgp_key gpg-connect-agent
    [ -n "$passphrase_file" ] && \
      security_key_openpgp_key_read_secret passphrase "$passphrase_file" --passphrase-file
    [ -n "$admin_pin_file" ] && \
      security_key_openpgp_key_read_secret admin_pin "$admin_pin_file" --admin-pin-file
  fi
  log_detailed "security_key_openpgp_key_to_card: started (device='$device', "\
"fingerprint='$fingerprint', backup_dir='$backup_dir', force=$force, "\
"backup_check=$backup_check, from_backup=$from_backup, "\
"passphrase_file='$passphrase_file', admin_pin_file='$admin_pin_file')"

  # --from-backup: the subkeys come from the backup, imported into a throwaway
  # GNUPGHOME where everything below runs, so save deletes them only there.
  # the user's keyring and the backup files are never written.
  if [ $from_backup = true ]; then
    security_key_openpgp_need_tools security_key_openpgp_key gpgconf
    # found and checked before anything is created or the card is touched
    security_key_openpgp_key_find_backup "$backup_dir" "$fingerprint"
    local backup=$security_key_openpgp_key_backup
    fingerprint=$security_key_openpgp_key_backup_fpr
    local user_homedir
    user_homedir=$(gpgconf --list-dirs homedir)
    security_key_openpgp_key_tmp_home=$(mktemp -d) || error "security_key_openpgp_key "\
"to_card: could not create a temporary GNUPGHOME. nothing was moved." 1
    trap security_key_openpgp_key_cleanup EXIT
    trap 'exit 1' INT TERM HUP
    chmod 700 "$security_key_openpgp_key_tmp_home" || error "security_key_openpgp_key "\
"to_card: could not make the temporary GNUPGHOME private. nothing was moved." 1
    log_detailed "security_key_openpgp_key_to_card: from the backup '$backup', in "\
"the temporary GNUPGHOME '$security_key_openpgp_key_tmp_home'"
    # the user's scdaemon would hold the card the throwaway one needs
    gpgconf --kill scdaemon >/dev/null 2>&1
    # sca install's reader settings (pcsc-shared, disable-ccid, reader-port)
    if [ -n "$user_homedir" ] && [ -f "$user_homedir/scdaemon.conf" ]; then
      cp -- "$user_homedir/scdaemon.conf" "$security_key_openpgp_key_tmp_home/" && \
        chmod 400 "$security_key_openpgp_key_tmp_home/scdaemon.conf"
    fi
    export GNUPGHOME=$security_key_openpgp_key_tmp_home
    # with loopback, gpg-agent stores the keys protected, as KEYINFO expects
    local import_opts=()
    [ -n "$passphrase_file" ] && \
      import_opts=(--pinentry-mode loopback --passphrase-file "$passphrase_file")
    gpg --batch "${import_opts[@]}" --import "$backup" || error \
"security_key_openpgp_key to_card: gpg could not import '$backup' (see its "\
"message above; a wrong passphrase?). nothing was moved." 1
  fi

  # 1 and 2: the key, and one subkey per card slot
  security_key_openpgp_key_pick "$fingerprint"
  fingerprint=$security_key_openpgp_key_fpr
  local slot_names=('' 'Signature key' 'Encryption key' 'Authentication key')
  local index=('' "${security_key_openpgp_key_index[@]}")
  local sub_fpr=('' "${security_key_openpgp_key_sub_fpr[@]}")
  local grip=('' "${security_key_openpgp_key_grip[@]}")
  local attr=('' "${security_key_openpgp_key_attr[@]}")
  local slot
  for slot in 1 2 3; do
    log_detailed "security_key_openpgp_key_to_card: slot $slot: key ${index[$slot]} "\
"${sub_fpr[$slot]} (${attr[$slot]})"
  done

  # 3: the card gpg will write to
  security_key_openpgp_read_card security_key_openpgp_key to_card
  local card_status=$security_key_openpgp_card_status
  local card_serial
  card_serial=$(printf '%s\n' "$card_status" | awk -F: '$1 == "serial" { sub(/^0+/, "", $2); print $2; exit }')
  log_detailed "security_key_openpgp_key_to_card: card serial='$card_serial'"
  local ykman_device=''
  if [ -n "$device" ]; then
    # a yubikey 5's OpenPGP serial is its device serial
    [ "$card_serial" = "$(sed 's/^0*//' <<< "$device")" ] || \
      error "security_key_openpgp_key to_card: gpg would write to the card "\
"with serial '$card_serial', not $device. unplug the other keys, so only $device "\
"is attached, and retry." 1
    ykman_device=$device
  else
    command -v ykman >/dev/null 2>&1 || error "security_key_openpgp_key to_card: "\
"ykman not found, so sca can't check that only one YubiKey is attached. install "\
"it with sca install --openpgp, or name the key with --device SERIAL." 1
    local serials
    mapfile -t serials < <(ykman list --serials 2>/dev/null | grep .)
    log_detailed "security_key_openpgp_key_to_card: attached serials: ${serials[*]}"
    if [ ${#serials[@]} -gt 1 ]; then
      {
        echo "more than one YubiKey is attached:"
        printf '  %s\n' "${serials[@]}"
      } >&2
      error "security_key_openpgp_key to_card: choose the key with --device "\
"SERIAL, and unplug the others: gpg writes to whichever card it finds first." 1
    fi
    ykman_device=${serials[0]}
  fi

  # 4: ed25519 and cv25519 on the card need firmware 5.2.3
  if [[ "${attr[*]}" == *25519* ]]; then
    if ! command -v ykman >/dev/null 2>&1; then
      >&2 echo "warning: ykman not found, so the firmware is not checked. ed25519 "\
"and cv25519 keys need YubiKey firmware 5.2.3 or later."
    else
      local firmware
      if [ -n "$ykman_device" ]; then
        firmware=$(ykman --device "$ykman_device" info 2>/dev/null)
      else
        firmware=$(ykman info 2>/dev/null)
      fi
      firmware=$(printf '%s\n' "$firmware" | awk -F': *' '/^Firmware version/ { print $2; exit }')
      log_detailed "security_key_openpgp_key_to_card: firmware='$firmware'"
      if [[ "$firmware" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+) ]]; then
        if [ $(( BASH_REMATCH[1] * 10000 + BASH_REMATCH[2] * 100 + BASH_REMATCH[3] )) -lt 50203 ]; then
          error "security_key_openpgp_key to_card: the YubiKey has firmware "\
"$firmware, and ed25519/cv25519 keys need 5.2.3 or later. recreate the key "\
"with 'sca security_key openpgp_key create --algo rsa4096'." 1
        fi
      else
        >&2 echo "warning: could not read the YubiKey's firmware version, so it "\
"is not checked. ed25519 and cv25519 keys need firmware 5.2.3 or later."
      fi
    fi
  fi

  # 5: slots that already hold a key. fpr:<signature>:<encryption>:<authentication>:
  local card_fpr card_attr filled=()
  IFS=: read -r -a card_fpr <<< "$(printf '%s\n' "$card_status" | awk -F: '$1 == "fpr" { print; exit }')"
  for slot in 1 2 3; do
    [ -n "${card_fpr[$slot]}" ] && filled+=("  ${slot_names[$slot]}: ${card_fpr[$slot]}")
  done
  if [ ${#filled[@]} -gt 0 ]; then
    if [ $force = false ]; then
      {
        echo "these card slots already hold a key:"
        printf '%s\n' "${filled[@]}"
      } >&2
      error "security_key_openpgp_key to_card: nothing was moved. to replace "\
"those keys (they are lost unless they are backed up), rerun with --force." 1
    fi
    >&2 echo "replacing the keys in these card slots (--force):"
    >&2 printf '%s\n' "${filled[@]}"
  fi

  # 6: a backup of this key and of the subkeys moved, since save deletes them
  # from the disk: the newest master-and-subkeys-<time>.asc (after a rotate),
  # or master-and-subkeys.asc. with --from-backup, the backup is where they
  # came from
  [ -z "$backup_dir" ] && backup_dir="$HOME/.sca/keys/openpgp/$fingerprint"
  if [ $backup_check = true ] && [ $from_backup = false ]; then
    local backup
    backup=$(security_key_openpgp_key_newest "$backup_dir" master-and-subkeys)
    [ -n "$backup" ] || error "security_key_openpgp_key to_card: no backup "\
"'$backup_dir/master-and-subkeys.asc' found. moving the subkeys deletes them "\
"from this machine, so back them up first (docs/gpg-yubikey.md section 3.3), "\
"give its folder with --backup-dir DIR, or skip this check with --no-backup-check." 1
    local backup_fprs
    backup_fprs=$(gpg --batch --show-keys --with-colons "$backup" 2>/dev/null | \
      awk -F: '$1 == "fpr" { print toupper($10) }')
    printf '%s\n' "$backup_fprs" | grep -qx "$fingerprint" || \
      error "security_key_openpgp_key to_card: '$backup' is not a backup of "\
"the key $fingerprint. give the right folder with --backup-dir DIR, or skip "\
"this check with --no-backup-check." 1
    local not_backed_up=()
    for slot in 1 2 3; do
      printf '%s\n' "$backup_fprs" | grep -qx "${sub_fpr[$slot]}" || \
        not_backed_up+=("${sub_fpr[$slot]}")
    done
    [ ${#not_backed_up[@]} = 0 ] || error "security_key_openpgp_key to_card: "\
"'$backup' does not hold the subkeys ${not_backed_up[*]}, and moving them "\
"deletes them from this machine. back them up first (docs/gpg-yubikey.md "\
"section 3.3), give the folder of their backup with --backup-dir DIR, or skip "\
"this check with --no-backup-check." 1
  fi

  # which secrets loopback mode will ask for: the key's passphrase only when
  # the subkey is protected, and the admin PIN once per verification
  local protected=('' '' '' '') pin_asks=('' 1 1 1)
  if [ $loopback = true ]; then
    local keyinfo
    for slot in 1 2 3; do
      keyinfo=$(gpg-connect-agent "KEYINFO ${grip[$slot]}" /bye 2>/dev/null | awk '$1 == "S" && $2 == "KEYINFO" { print $8; exit }')
      log_detailed "security_key_openpgp_key_to_card: slot $slot protection='$keyinfo'"
      case "$keyinfo" in
        P ) protected[$slot]=true ;;
        C ) protected[$slot]=false ;;
        * )
          error "security_key_openpgp_key to_card: gpg-agent can't tell whether "\
"the subkey ${sub_fpr[$slot]} has a passphrase. leave out --passphrase-file and "\
"--admin-pin-file, and type them in pinentry." 1
          ;;
      esac
      if [ ${protected[$slot]} = true ] && [ -z "$passphrase_file" ]; then
        error "security_key_openpgp_key to_card: the subkeys have a passphrase: "\
"give it with --passphrase-file FILE as well, or leave out --admin-pin-file to "\
"type both in pinentry." 1
      fi
      # GnuPG 2.2 asks for the admin PIN a second time when it first has to
      # change the slot's key attribute (e.g. from rsa2048 to ed25519)
      card_attr=$(printf '%s\n' "$card_status" | awk -F: -v slot=$slot '$1 == "keyattr" && $2 == slot { print $3 ":" $4; exit }')
      [ -n "$card_attr" ] && [ "${card_attr,,}" != "${attr[$slot],,}" ] && pin_asks[$slot]=2
      log_detailed "security_key_openpgp_key_to_card: slot $slot card attribute "\
"'$card_attr', admin PIN asked at most ${pin_asks[$slot]} time(s)"
    done
  fi

  # 7: move them, in one gpg --edit-key session
  local cmds=()
  for slot in 1 2 3; do
    cmds+=("key ${index[$slot]}" keytocard "key ${index[$slot]}")
  done
  cmds+=(save)
  local gpg_opts=(--no-tty --no-greeting --command-fd 0 --status-fd 1)
  [ $loopback = true ] && gpg_opts+=(--pinentry-mode loopback)
  # stdin is the pipe, so tell pinentry which terminal to use
  [ -z "$GPG_TTY" ] && [ -t 0 ] && GPG_TTY=$(tty) && export GPG_TTY
  >&2 echo "moving the subkeys of $fingerprint to the card $card_serial..."
  log_detailed "security_key_openpgp_key_to_card: gpg ${gpg_opts[*]} --edit-key $fingerprint"
  coproc SCA_OPENPGP_KEY_GPG { gpg "${gpg_opts[@]}" --edit-key "$fingerprint"; }
  local gpg_pid=$SCA_OPENPGP_KEY_GPG_PID gpg_out gpg_in
  # copies: bash closes the coproc's own descriptors as soon as gpg exits
  exec {gpg_out}<&"${SCA_OPENPGP_KEY_GPG[0]}" {gpg_in}>&"${SCA_OPENPGP_KEY_GPG[1]}"
  local line words answer next=0 step=0 failure='' written=()
  local asked_slot=0 sent_passphrase=0 sent_pin=0 op_failed=''
  local prompts=0
  while IFS= read -r line <&"$gpg_out"; do
    [[ "$line" == "[GNUPG:] "* ]] || continue
    log_detailed "security_key_openpgp_key_to_card: gpg: ${line#\[GNUPG:\] }"
    read -r -a words <<< "${line#\[GNUPG:\] }"
    answer=''
    case "${words[0]}" in
      SC_OP_FAILURE )
        case "${words[1]}" in
          1 ) op_failed='it was cancelled' ;;
          2 ) op_failed='the card refused the admin PIN' ;;
          * ) op_failed='gpg-agent or the card reported an error (wrong passphrase?)' ;;
        esac
        continue
        ;;
      GET_LINE|GET_BOOL|GET_HIDDEN )
        prompts=$((prompts + 1))
        ;;
      * )
        continue
        ;;
    esac
    # a prompt: anything not expected right now aborts the run
    case "${words[0]} ${words[1]}" in
      "GET_LINE keyedit.prompt" )
        if [ $step != 0 ]; then
          # back from keytocard: it worked if it asked for the slot and
          # nothing failed. gpg prints no status for success.
          if [ -z "$failure" ] && [ $asked_slot = 1 ] && [ -z "$op_failed" ]; then
            written+=("$step")
          elif [ -z "$failure" ]; then
            failure="moving the subkey to the ${slot_names[$step],,} slot failed: ${op_failed:-see the gpg messages above}"
          fi
          step=0
        fi
        if [ -n "$failure" ]; then
          answer=quit
        else
          answer=${cmds[$next]}
          next=$((next + 1))
          if [ "$answer" = keytocard ]; then
            step=$(( (next + 2) / 3 ))
            asked_slot=0 sent_passphrase=0 sent_pin=0 op_failed=''
          fi
        fi
        ;;
      "GET_LINE cardedit.genkeys.storekeytype" )
        if [ -z "$failure" ] && [ $step != 0 ] && [ $asked_slot = 0 ]; then
          answer=$step
          asked_slot=1
        else
          [ -z "$failure" ] && failure="gpg asked for the card slot again (the card may not take this key type)"
          answer=$'\x04'
        fi
        ;;
      "GET_BOOL cardedit.genkeys.replace_key" )
        if [ -z "$failure" ] && [ $step != 0 ] && [ $force = true ]; then
          answer=y
        else
          [ -z "$failure" ] && failure="the ${slot_names[$step],,} slot already holds a key (use --force to replace it)"
          answer=n
        fi
        ;;
      "GET_BOOL keyedit.save.okay" )
        answer=n
        ;;
      "GET_HIDDEN passphrase.enter" )
        # gpg-agent asks for the subkey's passphrase first, every time, then
        # scdaemon for the admin PIN. a wrong one fails the operation before
        # anything else is asked, so nothing is ever sent twice after a refusal.
        answer=$'\x04'
        if [ -n "$failure" ] || [ $loopback = false ] || [ $step = 0 ] || [ $asked_slot = 0 ]; then
          [ -z "$failure" ] && failure="gpg asked for a passphrase or PIN where sca expects none"
        elif [ "${protected[$step]}" = true ] && [ $sent_passphrase = 0 ]; then
          if [ $sent_pin = 0 ]; then
            log_detailed "security_key_openpgp_key_to_card: answering with the passphrase (not logged)"
            printf '%s\n' "$passphrase" >&"$gpg_in"
            sent_passphrase=1
            continue
          fi
          failure="gpg asked for the passphrase after the admin PIN"
        elif [ $sent_pin -lt "${pin_asks[$step]}" ] && [ -n "$admin_pin_file" ]; then
          log_detailed "security_key_openpgp_key_to_card: answering with the admin PIN (not logged)"
          printf '%s\n' "$admin_pin" >&"$gpg_in"
          sent_pin=$((sent_pin + 1))
          continue
        elif [ -z "$admin_pin_file" ]; then
          failure="gpg asked for the admin PIN: give it with --admin-pin-file FILE too, or leave out --passphrase-file to type both in pinentry"
        else
          failure="gpg asked for a passphrase or PIN again, so the one given was probably wrong. nothing more was sent"
        fi
        ;;
      * )
        [ -z "$failure" ] && failure="gpg asked something sca does not expect (${words[0]} ${words[1]})"
        if [ "${words[0]}" = GET_BOOL ]; then answer=n; else answer=$'\x04'; fi
        ;;
    esac
    # a gpg that keeps asking is stopped; its secrets are still on disk
    if [ $prompts -gt 100 ]; then
      kill "$gpg_pid" 2>/dev/null
      break
    fi
    log_detailed "security_key_openpgp_key_to_card: answering '${answer//$'\x04'/^D}'"
    printf '%s\n' "$answer" >&"$gpg_in"
  done
  exec {gpg_in}>&- {gpg_out}<&-
  wait "$gpg_pid"
  local rc=$?
  log_detailed "security_key_openpgp_key_to_card: gpg exited with $rc"
  if [ -z "$failure" ] && [ $next -lt ${#cmds[@]} ]; then
    failure="gpg stopped before the subkeys were moved (exit code $rc)"
  fi
  if [ -n "$failure" ]; then
    local done_slots=() s
    for s in "${written[@]}"; do done_slots+=("${slot_names[$s],,}"); done
    error "security_key_openpgp_key to_card: $failure. the changes were not "\
"saved, so the subkeys are still on this machine. card slots already written: "\
"${done_slots[*]:-none}. fix the cause and rerun (with --force, if a slot was "\
"written), or move them by hand (docs/gpg-yubikey.md section 3.4)." 1
  fi

  # 8: the subkeys must now be stubs pointing to the card
  local listing stubs=0
  listing=$(gpg --batch --list-secret-keys --with-colons "$fingerprint" 2>/dev/null)
  for slot in 1 2 3; do
    printf '%s\n' "$listing" | awk -F: -v fpr="${sub_fpr[$slot]}" '
      $1 == "ssb" { serial = $15 }
      $1 == "fpr" && $10 == fpr && serial != "+" && serial != "" { found = 1 }
      END { exit !found }' && stubs=$((stubs + 1))
  done
  [ $stubs = 3 ] || error "security_key_openpgp_key to_card: gpg saved, but "\
"only $stubs of the 3 subkeys now point to the card. check with 'gpg --card-status' "\
"and 'gpg --list-secret-keys $fingerprint', and restore the missing ones from "\
"the backup if needed." 1
  echo "the subkeys of $fingerprint are on the card $card_serial (ssb> below):"
  gpg --batch --list-secret-keys "$fingerprint"
  if [ $from_backup = true ]; then
    security_key_openpgp_key_cleanup
    trap - EXIT INT TERM HUP
    cat <<TO_CARD_BACKUP_DONE
they were loaded from the backup '$backup'. your keyring
and the backup files were not changed, and the temporary GNUPGHOME is deleted.

to use the card $card_serial on a machine, plug it in there and run
'sca security_key openpgp_key use_card --device $card_serial'. run it again
each time you swap cards. the touch policy was not changed: see
'sca security_key openpgp_key touch' (docs/gpg-yubikey.md section 4).
TO_CARD_BACKUP_DONE
    log_detailed "security_key_openpgp_key_to_card: finished (fingerprint=$fingerprint, from the backup)"
    return 0
  fi
  cat <<'TO_CARD_DONE'
the touch policy was not changed: to require a touch for each use, run
'sca security_key openpgp_key touch all on' (docs/gpg-yubikey.md section 4).
then set up SSH or Git with 'sca security_key openpgp_ssh' and
'sca security_key openpgp_git'.
TO_CARD_DONE
  log_detailed "security_key_openpgp_key_to_card: finished (fingerprint=$fingerprint)"
}
################################################################################
# sca security_key openpgp_key use_card
#
# points the user's gpg stubs at the card plugged in now (scd serialno, then
# learn --force), as docs/gpg-yubikey.md section 6 does by hand, and says
# which card and key that is. it asks for no PIN and never changes the card.
#
# with --import FILE or --fetch (the URL on the card), it first sets gpg up on
# a new machine, as section 5.1 does by hand: it imports the public key, only
# if it holds no secret, exactly one primary key, and every key on the card as
# a subkey of it, then sets that key's ownertrust to ultimate, since the card
# proves the key is the user's own. --fetch downloads into a temporary
# GNUPGHOME, so the user's keyring only ever gets a checked key.
security_key_openpgp_key_use_card() {
  local command='security_key_openpgp_key use_card'
  local device='' import_file='' fetch=false
  local OPTS
  OPTS=`getopt -o h --long help,device:,import:,fetch -n "sca security_key openpgp_key use_card" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key openpgp_key -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_openpgp_key_help
        return
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      --import )
        import_file=$2
        shift;shift
      ;;
      --fetch )
        fetch=true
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
  [ $# -gt 0 ] && error "$command: unexpected argument '$1'. "\
"use sca security_key openpgp_key -h for help." 1
  [ -n "$import_file" ] && [ $fetch = true ] && error "$command: use either "\
"--import FILE or --fetch, not both." 1
  if [ -n "$import_file" ]; then
    [ -f "$import_file" ] && [ -r "$import_file" ] || error "$command: --import "\
"'$import_file' is not a readable file." 1
    [ -s "$import_file" ] || error "$command: --import '$import_file' is empty." 1
  fi
  security_key_openpgp_need_tools security_key_openpgp_key gpg gpg-connect-agent
  log_detailed "security_key_openpgp_key_use_card: started (device='$device', "\
"import='$import_file', fetch=$fetch)"

  # ykman goes first: it selects another application on the card, and with
  # pcsc-shared the next scdaemon command after it fails. the scd serialno
  # below takes that failure, so read_card and learn --force find the card
  # where scdaemon left it.
  if [ -z "$device" ] && command -v ykman >/dev/null 2>&1; then
    local serials
    mapfile -t serials < <(ykman list --serials 2>/dev/null | grep .)
    log_detailed "security_key_openpgp_key_use_card: attached serials: ${serials[*]}"
    if [ ${#serials[@]} -gt 1 ]; then
      {
        echo "more than one YubiKey is attached:"
        printf '  %s\n' "${serials[@]}"
      } >&2
      error "$command: choose the key with --device SERIAL, and unplug the "\
"others: gpg uses whichever card it finds first." 1
    fi
  fi

  # scdaemon switches to the card that is plugged in now
  gpg-connect-agent "scd serialno" /bye >/dev/null 2>&1
  security_key_openpgp_read_card security_key_openpgp_key use_card
  local card_status=$security_key_openpgp_card_status
  local card_serial
  card_serial=$(printf '%s\n' "$card_status" | awk -F: '$1 == "serial" { sub(/^0+/, "", $2); print $2; exit }')
  log_detailed "security_key_openpgp_key_use_card: card serial='$card_serial'"
  if [ -n "$device" ]; then
    [ "$card_serial" = "$(sed 's/^0*//' <<< "$device")" ] || \
      error "$command: gpg sees the card with serial '$card_serial', not "\
"$device. unplug the other keys, so only $device is attached, and retry." 1
  fi

  # fpr:<signature>:<encryption>:<authentication>:
  local card_fpr slot have_keys=false
  IFS=: read -r -a card_fpr <<< "$(printf '%s\n' "$card_status" | awk -F: '$1 == "fpr" { print toupper($0); exit }')"
  for slot in 1 2 3; do
    [ -n "${card_fpr[$slot]}" ] && have_keys=true
  done
  [ $have_keys = true ] || error "$command: the card $card_serial holds no "\
"OpenPGP keys. load them with 'sca security_key openpgp_key to_card', or "\
"'to_card --from-backup' for a backup card." 1

  # --import, --fetch: the public key goes into the keyring only once it is
  # checked against the card
  local import_fpr='' import_from=''
  if [ -n "$import_file" ] || [ $fetch = true ]; then
    local key_file=$import_file
    import_from="'$import_file'"
    if [ $fetch = true ]; then
      # gpg writes ':' in the URL as \x3a, and '\' as '\\'
      local url
      url=$(printf '%s\n' "$card_status" | awk -F: '$1 == "url" { print $2; exit }')
      url=$(printf '%b' "$url")
      log_detailed "security_key_openpgp_key_use_card: card URL='$url'"
      [ -n "$url" ] || error "$command: the card $card_serial has no URL. set "\
"one with gpg --card-edit (admin, url), or use --import public.asc." 1
      import_from="'$url'"
      security_key_openpgp_key_tmp_home=$(mktemp -d) || error "$command: could "\
"not create a temporary GNUPGHOME to fetch the key in." 1
      trap security_key_openpgp_key_cleanup EXIT
      trap 'exit 1' INT TERM HUP
      chmod 700 "$security_key_openpgp_key_tmp_home" || error "$command: could "\
"not make the temporary GNUPGHOME private." 1
      key_file=$security_key_openpgp_key_tmp_home/fetched.asc
      GNUPGHOME=$security_key_openpgp_key_tmp_home gpg --batch --fetch-keys "$url" || \
        error "$command: gpg could not fetch the public key from '$url' (see its "\
"message above). check the URL and the network, or use --import public.asc." 1
      GNUPGHOME=$security_key_openpgp_key_tmp_home gpg --batch --armor --export \
        > "$key_file" && [ -s "$key_file" ] || error "$command: '$url' holds no "\
"OpenPGP public key. use --import public.asc." 1
    fi
    security_key_openpgp_key_check_import "$key_file" "$import_from" "$card_serial" \
      "${card_fpr[1]}" "${card_fpr[2]}" "${card_fpr[3]}"
    import_fpr=$security_key_openpgp_key_import_fpr
    gpg --batch --import "$key_file" || error "$command: gpg could not import the "\
"public key from $import_from (see its message above)." 1
    if [ $fetch = true ]; then
      security_key_openpgp_key_cleanup
      trap - EXIT INT TERM HUP
    fi
    log_detailed "security_key_openpgp_key_use_card: imported $import_fpr from $import_from"
  fi

  # the master key each card key is a subkey of, in the user's keyring
  local subkeys
  subkeys=$(gpg --batch --list-keys --with-colons 2>/dev/null | awk -F: '
    $1 == "pub" { primary = ""; want = "pub"; next }
    $1 == "sub" { want = "sub"; next }
    $1 == "fpr" && want == "pub" { primary = toupper($10); want = ""; next }
    $1 == "fpr" && want == "sub" { print toupper($10), primary; want = "" }')
  local slot_tags=('' '[S]' '[E]' '[A]') primary='' found lines=()
  for slot in 1 2 3; do
    [ -n "${card_fpr[$slot]}" ] || continue
    found=$(printf '%s\n' "$subkeys" | awk -v fpr="${card_fpr[$slot]}" '$1 == fpr { print $2; exit }')
    if [ -n "$found" ]; then
      [ -z "$primary" ] && primary=$found
      lines+=("  ${slot_tags[$slot]} ${card_fpr[$slot]}")
    else
      lines+=("  ${slot_tags[$slot]} ${card_fpr[$slot]} (not in this keyring)")
    fi
  done
  [ -n "$primary" ] || error "$command: none of the keys on the card "\
"$card_serial is a subkey in this keyring. import the public key first with "\
"'sca security_key openpgp_key use_card --import public.asc' (or --fetch, if "\
"the card holds its URL), or by hand (docs/gpg-yubikey.md section 5.1)." 1
  if [ -n "$import_fpr" ]; then
    [ "$primary" = "$import_fpr" ] || error "$command: the card's keys belong to "\
"$primary in this keyring, not to the imported $import_fpr. the key was "\
"imported, but the trust was not changed. check 'gpg -k' for a key that "\
"shares the card's subkeys." 1
    # the user's own key, proven by the card: 6 is ultimate
    printf '%s:6:\n' "$primary" | gpg --batch --import-ownertrust || error \
"$command: gpg could not set the trust of $primary (see its message above)." 1
    gpg --batch --export-ownertrust 2>/dev/null | grep -qx "$primary:6:" || error \
"$command: the trust of $primary is not ultimate after gpg --import-ownertrust. "\
"set it by hand (docs/gpg-yubikey.md section 5.1)." 1
    log_detailed "security_key_openpgp_key_use_card: ownertrust of $primary set to ultimate"
  fi

  # a failed learn is tried once more, after scdaemon asks for the card again
  local output rc attempt learned=false
  for attempt in 1 2; do
    [ $attempt = 2 ] && gpg-connect-agent "scd serialno" /bye >/dev/null 2>&1
    output=$(gpg-connect-agent "learn --force" /bye 2>&1)
    rc=$?
    log_detailed "security_key_openpgp_key_use_card: learn --force (attempt "\
"$attempt) rc=$rc: $(printf '%s\n' "$output" | grep -m1 '^ERR' || echo OK)"
    if [ $rc = 0 ] && ! printf '%s\n' "$output" | grep -q '^ERR'; then
      learned=true
      break
    fi
  done
  if [ $learned = false ]; then
    local done_note=''
    [ -n "$import_fpr" ] && done_note=" the public key $primary was already "\
"imported and its trust set to ultimate: running the same command again is "\
"safe, and only learns the card."
    error "$command: gpg-agent could not learn the card $card_serial: "\
"$(printf '%s\n' "$output" | grep -m1 '^ERR' || echo "exit code $rc"). "\
"check it with 'gpg --card-status'.$done_note" 1
  fi
  [ -n "$import_fpr" ] && echo "imported the public key $primary from "\
"$import_from, and set its trust to ultimate: the card holds its subkeys."
  echo "gpg now uses the card $card_serial for the key $primary:"
  printf '%s\n' "${lines[@]}"
  log_detailed "security_key_openpgp_key_use_card: finished (serial=$card_serial, key=$primary)"
}
################################################################################
# sca security_key openpgp_key touch
#
# sets the touch policy of one key of the OpenPGP applet, or of all of them,
# with ykman openpgp keys set-touch, or shows them (--show). the admin PIN is
# read once, from --admin-pin-file or the terminal, and written to each
# ykman's stdin by the printf builtin: never on a command line or in the log.
# fixed and cached-fixed are not offered, as only an OpenPGP reset undoes them.
security_key_openpgp_key_touch() {
  local command='security_key_openpgp_key touch'
  local device='' admin_pin_file='' show=false
  local OPTS
  OPTS=`getopt -o h --long help,device:,admin-pin-file:,show -n "sca security_key openpgp_key touch" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key openpgp_key -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_openpgp_key_help
        return
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      --admin-pin-file )
        admin_pin_file=$2
        shift;shift
      ;;
      --show )
        show=true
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
  local key='' policy=''
  if [ $show = true ]; then
    [ $# -gt 0 ] && error "$command: --show takes no key or policy, but "\
"'$1' was given. use sca security_key openpgp_key -h for help." 1
    [ -n "$admin_pin_file" ] && error "$command: --show needs no admin PIN: "\
"leave out --admin-pin-file. use sca security_key openpgp_key -h for help." 1
  else
    [ $# -lt 2 ] && error "$command: give the key (sig, dec, aut, att or all) "\
"and the policy (on, off or cached), or --show. use sca security_key "\
"openpgp_key -h for help." 1
    [ $# -gt 2 ] && error "$command: unexpected argument '$3'. use sca "\
"security_key openpgp_key -h for help." 1
    key=$1
    policy=$2
    case "$key" in
      sig|dec|aut|att|all ) ;;
      * )
        error "$command: invalid key '$key'. use sig, dec, aut, att or all." 1
        ;;
    esac
    case "$policy" in
      on|off|cached ) ;;
      fixed|cached-fixed )
        error "$command: sca does not set the policy '$policy': only an "\
"OpenPGP reset, which deletes the keys on the card, undoes it. if you want it, "\
"run 'ykman openpgp keys set-touch $key $policy' (docs/gpg-yubikey.md section 4)." 1
        ;;
      * )
        error "$command: invalid policy '$policy'. use on, off or cached." 1
        ;;
    esac
  fi
  security_key_openpgp_need_tools security_key_openpgp_key ykman
  local admin_pin=''
  if [ $show = false ]; then
    if [ -n "$admin_pin_file" ]; then
      security_key_openpgp_key_read_secret admin_pin "$admin_pin_file" --admin-pin-file
    elif [ ! -t 0 ]; then
      error "$command: the admin PIN is needed, but --admin-pin-file was not "\
"given and stdin is not a terminal to ask for it. nothing was changed." 1
    fi
  fi
  log_detailed "security_key_openpgp_key_touch: started (device='$device', "\
"show=$show, key='$key', policy='$policy', admin_pin_file='$admin_pin_file')"
  local serial
  serial=$(security_key_openpgp_select_device "$command" "$device") || exit $?
  log_detailed "security_key_openpgp_key_touch: acting on the yubikey with serial '$serial'"
  # ykman can't reach the card while scdaemon holds it. gpg is not needed here
  command -v gpgconf >/dev/null 2>&1 && gpgconf --kill scdaemon >/dev/null 2>&1

  local policies
  policies=$(security_key_openpgp_key_touch_policies "$serial") || exit $?
  if [ $show = true ]; then
    printf '%s\n' "$policies"
    log_detailed "security_key_openpgp_key_touch: finished (show, serial=$serial)"
    return 0
  fi

  # the keys to set, each checked against its current policy before any PIN
  # is sent: a fixed policy can't be changed, and would cost an admin PIN try
  local targets=() k current
  if [ "$key" = all ]; then
    while read -r k current; do
      targets+=("$k")
    done <<< "$policies"
  else
    printf '%s\n' "$policies" | awk -v k="$key" '$1 == k { found = 1 } END { exit !found }' || \
      error "$command: 'ykman openpgp info' lists no touch policy for the $key "\
"key of the YubiKey $serial. ykman 5.6 and later lists only the keys on the "\
"card, and never the attestation key (att); older ykman lists att from "\
"firmware 5.2. nothing was changed." 1
    targets=("$key")
  fi
  for k in "${targets[@]}"; do
    current=$(printf '%s\n' "$policies" | awk -v k="$k" '$1 == k { $1 = ""; sub(/^ /, ""); print; exit }')
    case "$current" in
      fixed|cached-fixed )
        error "$command: the touch policy of the $k key is '$current', and only "\
"an OpenPGP reset, which deletes the keys on the card, changes it. nothing was "\
"changed." 1
        ;;
    esac
  done

  if [ -z "$admin_pin_file" ]; then
    IFS= read -r -s -p "Enter the admin PIN: " admin_pin
    echo >&2
    [ -n "$admin_pin" ] || error "$command: no admin PIN was given. nothing "\
"was changed." 1
  fi

  # the first failure stops the run, so a wrong admin PIN costs one try
  local changed=() output
  for k in "${targets[@]}"; do
    log_detailed "security_key_openpgp_key_touch: ykman --device $serial openpgp "\
"keys set-touch -f $k $policy, admin PIN (not logged) on stdin"
    if ! output=$(printf '%s\n' "$admin_pin" | \
        ykman --device "$serial" openpgp keys set-touch -f "$k" "$policy" 2>&1); then
      log_detailed "security_key_openpgp_key_touch: set-touch $k failed: '$output'"
      error "$command: ykman could not set the touch policy of the $k key: "\
"${output:-no output}. keys already changed: ${changed[*]:-none}." 1
    fi
    changed+=("$k")
  done

  # the new policies, as the card reports them
  if policies=$(security_key_openpgp_key_touch_policies "$serial" 2>/dev/null); then
    echo "touch policies of the YubiKey $serial:"
    for k in "${changed[@]}"; do
      printf '%s\n' "$policies" | awk -v k="$k" '$1 == k { print; exit }'
    done
  else
    echo "the touch policies were set, but could not be read back: check them"\
" with 'sca security_key openpgp_key touch --device $serial --show'."
  fi
  log_detailed "security_key_openpgp_key_touch: finished (serial=$serial, "\
"changed=${changed[*]}, policy=$policy)"
}
################################################################################
# prints the touch policies of the OpenPGP applet of a yubikey, one "<key>
# <policy>" line per key, as security_key_openpgp_parse_touch_policies prints
# them. exits if 'ykman openpgp info' fails or lists none.
#
# parameters
#   serial - the yubikey serial
security_key_openpgp_key_touch_policies() {
  local info
  info=$(ykman --device "$1" openpgp info 2>&1) || \
    error "security_key_openpgp_key touch: 'ykman --device $1 openpgp info' "\
"failed: ${info:-no output}. check that the OpenPGP application is enabled "\
"(ykman --device $1 info)." 1
  local policies
  policies=$(security_key_openpgp_parse_touch_policies "$info")
  log_detailed "security_key_openpgp_key_touch_policies: ${policies//$'\n'/; }"
  [ -n "$policies" ] || error "security_key_openpgp_key touch: 'ykman --device "\
"$1 openpgp info' lists no touch policies. ykman 5.6 and later lists them only "\
"for the keys on the card: move keys there first (sca security_key openpgp_key "\
"to_card). older ykman lists them from firmware 4.2.6; check the ykman version "\
"(sca install --openpgp)." 1
  printf '%s\n' "$policies"
}
################################################################################
# prints the touch policies in the output of 'ykman openpgp info', one "<key>
# <policy>" line per key (sig, dec, aut, att), with the policy as ykman
# openpgp keys set-touch names it (off, on, fixed, cached, cached-fixed), or
# lower-cased as ykman prints it if unknown. prints nothing if there are none.
#
# ykman before 5.6 prints every key's policy in a block after "Touch
# policies" ("  Signature key:      On (fixed)" in ykman 5, the same without
# indent or colons in ykman 4); the block ends at the first other line.
# ykman 5.6 and later prints a block per key that is on the card, never the
# attestation key, with the encryption key named "Decryption key":
# "Signature key:", then "  Fingerprint: ..." and "  Touch policy: Off".
#
# parameters
#   info - the output of 'ykman openpgp info'
security_key_openpgp_parse_touch_policies() {
  printf '%s\n' "$1" | awk '
    BEGIN { name["Signature"] = "sig"; name["Encryption"] = "dec"
            name["Decryption"] = "dec"; name["Authentication"] = "aut"
            name["Attestation"] = "att" }
    function show(label, value) {
      value = tolower(value)
      sub(/[ \t\r]+$/, "", value)
      if (value == "on (fixed)") value = "fixed"
      else if (value == "cached (fixed)") value = "cached-fixed"
      print name[label], value
    }
    { sub(/\r$/, "") }
    /^[ \t]*Touch policies:?[ \t]*$/ { block = 1; key = ""; next }
    block {
      line = $0
      sub(/^[ \t]+/, "", line)
      if (match(line, /^(Signature|Encryption|Authentication|Attestation) key:?[ \t]+/)) {
        show(substr(line, 1, index(line, " ") - 1), substr(line, RLENGTH + 1))
        next
      }
      block = 0
    }
    /^(Signature|Decryption|Authentication|Attestation) key:[ \t]*$/ {
      key = substr($0, 1, index($0, " ") - 1); next }
    key && /^[ \t]+Touch policy:?[ \t]+/ {
      line = $0
      match(line, /^[ \t]+Touch policy:?[ \t]+/)
      show(key, substr(line, RLENGTH + 1))
      key = ""
      next
    }
    /^[^ \t]/ { key = "" }'
}
################################################################################
# sca security_key openpgp_key extend
#
# sets the expiry of every subkey of a key that isn't revoked, expired ones
# included, with gpg --quick-set-expire and their fingerprints ('*' would skip
# the expired ones), and exports the public key to a new public-<time>.asc in
# the backup folder. it needs the master key's secret, so it runs on the
# offline machine; the keys on the card don't change. --show prints each
# subkey's expiry, and needs only the public key.
security_key_openpgp_key_extend() {
  local command='security_key_openpgp_key extend'
  local fingerprint='' expire=2y expire_given=false backup_dir='' passphrase_file='' show=false
  local OPTS
  OPTS=`getopt -o h --long help,fingerprint:,expire:,backup-dir:,passphrase-file:,show -n "sca security_key openpgp_key extend" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key openpgp_key -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_openpgp_key_help
        return
      ;;
      --fingerprint )
        fingerprint=$2
        shift;shift
      ;;
      --expire )
        expire=$2
        expire_given=true
        shift;shift
      ;;
      --backup-dir )
        backup_dir=$2
        shift;shift
      ;;
      --passphrase-file )
        passphrase_file=$2
        shift;shift
      ;;
      --show )
        show=true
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
  [ $# -gt 0 ] && error "$command: unexpected argument '$1'. "\
"use sca security_key openpgp_key -h for help." 1
  if [ $show = true ]; then
    [ $expire_given = true ] || [ -n "$backup_dir" ] || [ -n "$passphrase_file" ] && \
      error "$command: --show changes nothing, so it takes only --fingerprint: "\
"leave out --expire, --backup-dir and --passphrase-file." 1
  else
    security_key_openpgp_key_check_expire extend "$expire"
  fi
  security_key_openpgp_need_tools security_key_openpgp_key gpg gpgconf
  local secret_opts=()
  if [ -n "$passphrase_file" ]; then
    # only checked: gpg reads the file itself
    security_key_openpgp_key_read_secret '' "$passphrase_file" --passphrase-file
    secret_opts=(--pinentry-mode loopback --passphrase-file "$passphrase_file")
  fi
  log_detailed "security_key_openpgp_key_extend: started (fingerprint='$fingerprint', "\
"show=$show, expire=$expire, backup_dir='$backup_dir', passphrase_file='$passphrase_file')"

  if [ $show = true ]; then
    security_key_openpgp_key_pick_master "$command" "$fingerprint" false extended
    fingerprint=$security_key_openpgp_key_master_fpr
    echo "the subkeys of $fingerprint:"
    security_key_openpgp_key_subkeys "$fingerprint" | security_key_openpgp_key_show_subkeys
    log_detailed "security_key_openpgp_key_extend: finished (show, fingerprint=$fingerprint)"
    return 0
  fi

  security_key_openpgp_key_pick_master "$command" "$fingerprint" true extended \
    '--show works without it.'
  fingerprint=$security_key_openpgp_key_master_fpr
  # <caps> <fingerprint> <validity> <expiry> per subkey; revoked ones stay
  local subkeys targets=()
  subkeys=$(security_key_openpgp_key_subkeys "$fingerprint")
  mapfile -t targets < <(printf '%s\n' "$subkeys" | awk '$3 !~ /r/ && $2 != "" { print $2 }')
  log_detailed "security_key_openpgp_key_extend: subkeys of $fingerprint: ${subkeys//$'\n'/; }"
  [ ${#targets[@]} -gt 0 ] || error "$command: the key $fingerprint has no "\
"subkey that isn't revoked. nothing was changed." 1

  # checked before the keyring changes, so a refusal changes nothing
  [ -z "$backup_dir" ] && backup_dir="$HOME/.sca/keys/openpgp/$fingerprint"
  security_key_openpgp_key_make_dir "$backup_dir" extend
  local file
  file="$backup_dir/public-$(date -u +%Y%m%dT%H%M%SZ).asc"
  [ -e "$file" ] && error "$command: '$file' already exists and is never "\
"overwritten. nothing was changed. wait a second and retry." 1
  security_key_openpgp_key_check_passphrase "$command" "$fingerprint" "${secret_opts[@]}"

  log_detailed "security_key_openpgp_key_extend: gpg --quick-set-expire $fingerprint $expire ${targets[*]}"
  gpg --batch "${secret_opts[@]}" --quick-set-expire "$fingerprint" "$expire" "${targets[@]}" || \
    error "$command: gpg could not set the expiry of the subkeys of "\
"$fingerprint to '$expire' (see its message above; a date in the past, or a "\
"wrong passphrase?). nothing was exported." 1

  # read back from gpg: each one must now expire as asked
  subkeys=$(security_key_openpgp_key_subkeys "$fingerprint")
  log_detailed "security_key_openpgp_key_extend: now: ${subkeys//$'\n'/; }"
  local now stale
  now=$(date -u +%s)
  stale=$(printf '%s\n' "$subkeys" | awk -v now="$now" -v never="$([ "$expire" = never ] && echo 1)" '
    $3 ~ /r/ { next }
    (never && $4 != "-") || (!never && ($4 == "-" || $4 + 0 <= now + 0)) { printf "%s ", $2 }')
  [ -z "$stale" ] || error "$command: gpg ran, but these subkeys of "\
"$fingerprint don't expire as asked ('$expire'): $stale. check them with "\
"'gpg --list-keys $fingerprint'. nothing was exported." 1

  if ! security_key_openpgp_key_write_backup "$file" gpg --batch --armor --export "$fingerprint"; then
    error "$command: the subkeys' expiry was changed in this keyring, but the "\
"public key could not be written to '$file'. export it by hand: gpg --armor "\
"--export $fingerprint > public.asc" 1
  fi

  echo "the subkeys of $fingerprint now expire as follows:"
  printf '%s\n' "$subkeys" | security_key_openpgp_key_show_subkeys
  cat <<EXTEND_DONE
the updated public key is in $file

next:
  1. copy it off this offline machine.
  2. on each machine that uses the key, run: gpg --import $(basename "$file")
  3. update the public key on your Git host (and any key server you use).
no to_card is needed: the keys on the card don't change.

master-and-subkeys.asc and subkeys.asc in the backup still hold the old
expiry dates. a keyring or backup YubiKey loaded from them needs extend again.
EXTEND_DONE
  log_detailed "security_key_openpgp_key_extend: finished (fingerprint=$fingerprint, "\
"expire=$expire, file='$file')"
}
################################################################################
# sca security_key openpgp_key rotate
#
# replaces the subkeys of a key, when its card is lost or stolen or for a
# planned rotation: revokes every subkey that isn't revoked yet (expired ones
# included) in one gpg --edit-key session, adds a new sign, encrypt and
# authenticate subkey with gpg --quick-add-key, and writes
# master-and-subkeys-<time>.asc, subkeys-<time>.asc and public-<time>.asc to
# the backup folder, never overwriting a file. it needs the master key's
# secret, so it runs on the offline machine. everything is checked before the
# keyring changes, and each step is read back from gpg. a failure after the
# keyring changed says what was done, and whether rotate may run again: once
# it added a subkey, a second run would revoke it.
security_key_openpgp_key_rotate() {
  local command='security_key_openpgp_key rotate'
  local fingerprint='' reason=compromised algo='' expire=2y backup_dir=''
  local passphrase_file='' yes=false
  local OPTS
  OPTS=`getopt -o h --long help,fingerprint:,reason:,algo:,expire:,backup-dir:,passphrase-file:,yes -n "sca security_key openpgp_key rotate" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key openpgp_key -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_openpgp_key_help
        return
      ;;
      --fingerprint )
        fingerprint=$2
        shift;shift
      ;;
      --reason )
        reason=$2
        shift;shift
      ;;
      --algo )
        algo=$2
        shift;shift
      ;;
      --expire )
        expire=$2
        shift;shift
      ;;
      --backup-dir )
        backup_dir=$2
        shift;shift
      ;;
      --passphrase-file )
        passphrase_file=$2
        shift;shift
      ;;
      --yes )
        yes=true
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
  [ $# -gt 0 ] && error "$command: unexpected argument '$1'. "\
"use sca security_key openpgp_key -h for help." 1
  # the answer to gpg's revocation reason menu
  local reason_code
  case "$reason" in
    compromised ) reason_code=1 ;;
    superseded ) reason_code=2 ;;
    * )
      error "$command: invalid value '$reason' for --reason. supported values "\
"are 'compromised' (the default) and 'superseded'." 1
      ;;
  esac
  local sub_algos=()
  if [ -n "$algo" ]; then
    security_key_openpgp_key_sub_algos rotate "$algo"
    sub_algos=("${security_key_openpgp_key_algos[@]}")
  fi
  security_key_openpgp_key_check_expire rotate "$expire"
  security_key_openpgp_need_tools security_key_openpgp_key gpg gpgconf
  local secret_opts=()
  if [ -n "$passphrase_file" ]; then
    # only checked: gpg reads the file itself
    security_key_openpgp_key_read_secret '' "$passphrase_file" --passphrase-file
    secret_opts=(--pinentry-mode loopback --passphrase-file "$passphrase_file")
  fi
  log_detailed "security_key_openpgp_key_rotate: started (fingerprint='$fingerprint', "\
"reason=$reason, algo='$algo', expire=$expire, backup_dir='$backup_dir', "\
"passphrase_file='$passphrase_file', yes=$yes)"

  security_key_openpgp_key_pick_master "$command" "$fingerprint" true rotated \
    "rotate must run where the master key is."
  fingerprint=$security_key_openpgp_key_master_fpr
  # <caps> <fingerprint> <validity> <expiry> per subkey. the ones to revoke
  # are all that aren't revoked yet
  local subkeys before targets=()
  subkeys=$(security_key_openpgp_key_subkeys "$fingerprint")
  before=$subkeys
  mapfile -t targets < <(printf '%s\n' "$subkeys" | awk '$2 != "" && $3 !~ /r/ { print $2 }')
  log_detailed "security_key_openpgp_key_rotate: subkeys of $fingerprint: ${subkeys//$'\n'/; }"

  # without --algo, the algorithm of the [S] subkey being replaced, or else
  # of the master key
  if [ ${#sub_algos[@]} = 0 ]; then
    local found
    found=$(gpg --batch --no-auto-check-trustdb --list-keys --with-colons "$fingerprint" 2>/dev/null | awk -F: '
      # RSA (1, 2, 3): rsa<bits>; ECC: the curve, as gpg names it
      function name() {
        if ($4 <= 3) return "rsa" $3
        return ($17 != "") ? tolower($17) : "algorithm " $4
      }
      $1 == "pub" { inkey++; if (inkey == 1) master = name(); next }
      $1 == "sub" && inkey == 1 && $2 !~ /r/ && $12 ~ /s/ && sign == "" { sign = name() }
      END { print (sign != "" ? "[S] subkey:" sign : "master key:" master) }')
    log_detailed "security_key_openpgp_key_rotate: algorithm of the $found"
    case "${found#*:}" in
      ed25519|rsa4096 ) algo=${found#*:} ;;
      * )
        error "$command: the ${found%%:*} of $fingerprint is ${found#*:}, and "\
"sca makes only ed25519 and rsa4096 subkeys. choose the algorithm of the new "\
"subkeys with --algo ed25519 or --algo rsa4096. nothing was changed." 1
        ;;
    esac
    security_key_openpgp_key_sub_algos rotate "$algo"
    sub_algos=("${security_key_openpgp_key_algos[@]}")
  fi

  # checked before the keyring changes, so a refusal changes nothing
  [ -z "$backup_dir" ] && backup_dir="$HOME/.sca/keys/openpgp/$fingerprint"
  security_key_openpgp_key_make_dir "$backup_dir" rotate
  local time file files
  time=$(date -u +%Y%m%dT%H%M%SZ)
  files=("master-and-subkeys-$time.asc" "subkeys-$time.asc" "public-$time.asc")
  for file in "${files[@]}"; do
    [ -e "$backup_dir/$file" ] && error "$command: '$backup_dir/$file' already "\
"exists and is never overwritten. nothing was changed. wait a second and retry." 1
  done

  # a second run by accident would revoke the subkeys just moved to a new card
  if [ ${#targets[@]} -gt 0 ]; then
    {
      echo "these subkeys of $fingerprint will be revoked (reason: $reason):"
      printf '%s\n' "$subkeys" | awk '$3 !~ /r/' | security_key_openpgp_key_show_subkeys
      echo "this can't be undone once the public key is published."
    } >&2
    if [ $yes = false ]; then
      [ -t 0 ] || error "$command: stdin is not a terminal to confirm this, "\
"and --yes was not given. nothing was changed." 1
      local answer=''
      read -r -p "revoke them and add new subkeys? [y/N] " answer
      [[ "$answer" =~ ^[yY]([eE][sS])?$ ]] || error "$command: not confirmed. "\
"nothing was changed." 1
    fi
  fi
  security_key_openpgp_key_check_passphrase "$command" "$fingerprint" "${secret_opts[@]}"

  # 1: revoke. the keyring is read back, since a failure can come after save
  local revoked=() added=() written=() fpr
  if [ ${#targets[@]} -gt 0 ]; then
    security_key_openpgp_key_revoke_subkeys "$fingerprint" "$reason_code" "$passphrase_file" "${targets[@]}"
    local failure=$security_key_openpgp_key_revoke_failure not_revoked=()
    subkeys=$(security_key_openpgp_key_subkeys "$fingerprint")
    for fpr in "${targets[@]}"; do
      if printf '%s\n' "$subkeys" | awk -v fpr="$fpr" '$2 == fpr && $3 ~ /r/ { found = 1 } END { exit !found }'; then
        revoked+=("$fpr")
      else
        not_revoked+=("$fpr")
      fi
    done
    log_detailed "security_key_openpgp_key_rotate: revoked='${revoked[*]}', not revoked='${not_revoked[*]}'"
    if [ ${#not_revoked[@]} -gt 0 ]; then
      [ ${#revoked[@]} = 0 ] && error "$command: ${failure:-gpg did not revoke "\
"the subkeys (see its messages above)}. nothing was changed. fix the cause and "\
"retry, or revoke them by hand (docs/gpg-yubikey.md section 7)." 1
      security_key_openpgp_key_rotate_failed "$fingerprint" "${failure:-gpg "\
"revoked only some of the subkeys}. not revoked: ${not_revoked[*]}" \
        "${revoked[*]}" "" ""
    fi
  fi

  # 2: the new subkeys
  local usages=(sign encr auth) tags=('[S]' '[E]' '[A]') i
  for i in 0 1 2; do
    if ! gpg --batch "${secret_opts[@]}" --quick-add-key "$fingerprint" \
        "${sub_algos[$i]}" "${usages[$i]}" "$expire"; then
      security_key_openpgp_key_rotate_failed "$fingerprint" "gpg could not add "\
"the ${tags[$i]} subkey (see its message above)" "${revoked[*]}" "${added[*]}" ""
    fi
    added+=("${tags[$i]}")
  done

  # 3: read back: every target revoked, and one new valid [S], [E] and [A]
  subkeys=$(security_key_openpgp_key_subkeys "$fingerprint")
  log_detailed "security_key_openpgp_key_rotate: now: ${subkeys//$'\n'/; }"
  local new
  new=$(printf '%s\n' "$subkeys" | awk -v before="$(printf '%s\n' "$before" | awk '{ print $2 }' | paste -sd' ' -)" '
    BEGIN { n = split(before, fprs, " "); for (i = 1; i <= n; i++) old[fprs[i]] = 1 }
    $2 != "" && !($2 in old)')
  local new_caps
  new_caps=$(printf '%s\n' "$new" | awk '$3 !~ /[re]/ && $1 != "" { print $1 }' | LC_ALL=C sort | paste -sd' ' -)
  if [ "$new_caps" != "a e s" ] || [ "$(printf '%s\n' "$new" | grep -c .)" != 3 ]; then
    security_key_openpgp_key_rotate_failed "$fingerprint" "gpg ran, but the key "\
"doesn't have exactly one new valid [S], [E] and [A] subkey (new: ${new_caps:-none}). "\
"check it with 'gpg --list-keys $fingerprint'" "${revoked[*]}" "${added[*]}" ""
  fi

  # 4: the backup
  local missing=()
  for file in "${files[@]}"; do
    case "$file" in
      master-and-subkeys-* )
        set -- gpg --batch "${secret_opts[@]}" --armor --export-secret-keys "$fingerprint" ;;
      subkeys-* )
        set -- gpg --batch "${secret_opts[@]}" --armor --export-secret-subkeys "$fingerprint" ;;
      public-* )
        set -- gpg --batch --armor --export "$fingerprint" ;;
    esac
    if security_key_openpgp_key_write_backup "$backup_dir/$file" "$@"; then
      written+=("$file")
    else
      missing+=("$file")
    fi
  done
  log_detailed "security_key_openpgp_key_rotate: written='${written[*]}', missing='${missing[*]}'"
  [ ${#missing[@]} -gt 0 ] && security_key_openpgp_key_rotate_failed "$fingerprint" \
"not all of the backup was written to '$backup_dir' (not written: ${missing[*]})" \
    "${revoked[*]}" "${added[*]}" "${written[*]}"

  echo "rotated the subkeys of $fingerprint"
  if [ ${#revoked[@]} -gt 0 ]; then
    echo "revoked (reason: $reason):"
    printf '%s\n' "$before" | awk '$3 !~ /r/' | security_key_openpgp_key_show_subkeys
  else
    echo "nothing was revoked: every subkey was revoked already."
  fi
  echo "new subkeys:"
  printf '%s\n' "$new" | security_key_openpgp_key_show_subkeys
  cat <<ROTATE_DONE
the backup, in $backup_dir:
  ${files[0]}  secret: keep it offline
  ${files[1]}  secret: keep it offline
  ${files[2]}  the public key to publish
copy the secret ones to the offline backup drives, with the other backup
files.

next:
  1. move the new subkeys to a new YubiKey:
       sca security_key openpgp_key to_card --device <new serial>
  2. a backup YubiKey still holds the revoked subkeys. load the new ones from
     the backup, replacing them:
       sca security_key openpgp_key to_card --from-backup --device <backup serial> --force
  3. copy ${files[2]} off this offline machine. on each machine that
     uses the key, run: gpg --import ${files[2]}
  4. update the public key on your Git host (and any key server you use).
ROTATE_DONE
  log_detailed "security_key_openpgp_key_rotate: finished (fingerprint=$fingerprint, "\
"reason=$reason, algo=$algo, expire=$expire, backup_dir='$backup_dir', time=$time)"
}
################################################################################
# exits with what rotate did before it failed, once the keyring changed, and
# what to do. once a subkey was added, running rotate again would revoke it,
# so the rest is done by hand. before that, a second run revokes only the old
# subkeys left, and adds the new ones
#
# parameters
#   fingerprint - the key
#   failure     - what went wrong
#   revoked     - the fingerprints of the subkeys revoked, or empty
#   added       - the subkeys added ([S] [E] [A]), or empty
#   written     - the backup files written, or empty
security_key_openpgp_key_rotate_failed() {
  local what_now
  if [ -z "$4" ]; then
    what_now="no subkey was added, so fix the cause and run rotate again: it "\
"revokes only the old subkeys left, and adds new ones."
  else
    what_now="don't run rotate again: it would revoke the subkeys it added. "\
"finish by hand: add the missing subkeys (docs/gpg-yubikey.md section 3.2) and "\
"back the key up (section 3.3)."
  fi
  error "security_key_openpgp_key rotate: $2. the keyring of $1 was changed. "\
"revoked: ${3:-none}. added: ${4:-none}. backups written: ${5:-none}. $what_now" 1
}
################################################################################
# revokes subkeys of a key in one gpg --edit-key session over --command-fd
# and --status-fd, answering each prompt by its name, in the order gpg asks
# them. anything it doesn't expect aborts the session without saving. no
# secret goes down the pipe: pinentry asks for the passphrase, or in loopback
# mode gpg reads it from --passphrase-file itself. sets
# security_key_openpgp_key_revoke_failure to what went wrong, or empty. the
# caller reads the keyring back to see what was revoked.
#
# parameters
#   fingerprint     - the key
#   reason          - the answer to gpg's revocation reason menu: 1 (key has
#                     been compromised) or 2 (key is superseded)
#   passphrase_file - gpg's --passphrase-file, or empty for pinentry
#   subkey...       - the fingerprints of the subkeys to revoke
security_key_openpgp_key_revoke_subkeys() {
  local fingerprint="$1" reason="$2" passphrase_file="$3"
  shift 3
  local cmds=() fpr
  # "key <fingerprint>" toggles the selection of that subkey
  for fpr in "$@"; do cmds+=("key $fpr"); done
  cmds+=(revkey save)
  local gpg_opts=(--no-tty --no-greeting --command-fd 0 --status-fd 1)
  [ -n "$passphrase_file" ] && \
    gpg_opts+=(--pinentry-mode loopback --passphrase-file "$passphrase_file")
  # stdin is the pipe, so tell pinentry which terminal to use
  [ -z "$GPG_TTY" ] && [ -t 0 ] && GPG_TTY=$(tty) && export GPG_TTY
  log_detailed "security_key_openpgp_key_revoke_subkeys: gpg ${gpg_opts[*]} --edit-key $fingerprint"
  coproc SCA_OPENPGP_KEY_REVOKE { gpg "${gpg_opts[@]}" --edit-key "$fingerprint"; }
  local gpg_pid=$SCA_OPENPGP_KEY_REVOKE_PID gpg_out gpg_in
  # copies: bash closes the coproc's own descriptors as soon as gpg exits
  exec {gpg_out}<&"${SCA_OPENPGP_KEY_REVOKE[0]}" {gpg_in}>&"${SCA_OPENPGP_KEY_REVOKE[1]}"
  # stage: 0 selecting, 1 revkey sent, 2 confirmed, 3 reason given, 4
  # description ended, 5 reason confirmed
  local line words answer next=0 stage=0 failure='' prompts=0
  while IFS= read -r line <&"$gpg_out"; do
    [[ "$line" == "[GNUPG:] "* ]] || continue
    log_detailed "security_key_openpgp_key_revoke_subkeys: gpg: ${line#\[GNUPG:\] }"
    read -r -a words <<< "${line#\[GNUPG:\] }"
    case "${words[0]}" in
      ERROR|FAILURE )
        # e.g. "ERROR keysig <code>" when gpg-agent can't sign (a wrong
        # passphrase): nothing is saved after it
        [ -z "$failure" ] && failure="gpg could not sign the revocation (${words[*]}; a wrong passphrase?)"
        continue
        ;;
      GET_LINE|GET_BOOL|GET_HIDDEN ) prompts=$((prompts + 1)) ;;
      * ) continue ;;
    esac
    answer=''
    case "${words[0]} ${words[1]}:$stage" in
      "GET_LINE keyedit.prompt:"[05] )
        if [ -n "$failure" ]; then
          answer=quit
        elif [ "${cmds[$next]}" = save ] && [ $stage != 5 ]; then
          failure="gpg did not ask for the revocation (see its messages above)"
          answer=quit
        else
          answer=${cmds[$next]}
          next=$((next + 1))
          [ "$answer" = revkey ] && stage=1
        fi
        ;;
      "GET_LINE keyedit.prompt:"* )
        [ -z "$failure" ] && failure="gpg did not finish the revocation (see its messages above)"
        answer=quit
        ;;
      "GET_BOOL keyedit.revoke.subkey.okay:1" )
        answer=y
        stage=2
        ;;
      "GET_LINE ask_revocation_reason.code:2" )
        answer=$reason
        stage=3
        ;;
      "GET_LINE ask_revocation_reason.text:3" )
        # an empty line ends the description
        stage=4
        ;;
      "GET_BOOL ask_revocation_reason.okay:4" )
        answer=y
        stage=5
        ;;
      "GET_BOOL keyedit.save.okay:"* )
        answer=n
        ;;
      "GET_HIDDEN "* )
        [ -z "$failure" ] && failure="gpg asked for the passphrase again, so "\
"the one given was probably wrong. nothing more was sent"
        answer=$'\x04'
        ;;
      * )
        [ -z "$failure" ] && failure="gpg asked something sca does not expect (${words[0]} ${words[1]})"
        if [ "${words[0]}" = GET_BOOL ]; then answer=n; else answer=$'\x04'; fi
        ;;
    esac
    # after a failure, a prompt sca never saw means gpg is stuck in a loop
    if [ $prompts -gt 100 ]; then
      kill "$gpg_pid" 2>/dev/null
      break
    fi
    log_detailed "security_key_openpgp_key_revoke_subkeys: answering '${answer//$'\x04'/^D}'"
    printf '%s\n' "$answer" >&"$gpg_in"
  done
  exec {gpg_in}>&- {gpg_out}<&-
  wait "$gpg_pid"
  local rc=$?
  log_detailed "security_key_openpgp_key_revoke_subkeys: gpg exited with $rc"
  if [ -z "$failure" ] && { [ $next -lt ${#cmds[@]} ] || [ $rc != 0 ]; }; then
    failure="gpg stopped before the revocation was saved (exit code $rc)"
  fi
  security_key_openpgp_key_revoke_failure=$failure
}
################################################################################
# sca security_key openpgp_key revoke
#
# revokes the master key, when it is lost or exposed, with the revocation
# certificate gpg made with it (revoke.asc in the backup folder, or
# --revocation-file), and writes the revoked public key to publish. the file
# is checked to be a single key revocation (sigclass 0x20) by that key before
# anything is imported, and the leading ':' gpg puts in front of it is removed
# only in a copy in a temporary folder: the file itself is never written. the
# result is read back from the keyring. it needs no card, no secret and no sca
# configuration: the public key is enough.
security_key_openpgp_key_revoke() {
  local command='security_key_openpgp_key revoke'
  local fingerprint='' backup_dir='' revocation_file='' output='' yes=false
  local OPTS
  OPTS=`getopt -o h --long help,fingerprint:,backup-dir:,revocation-file:,output:,yes -n "sca security_key openpgp_key revoke" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key openpgp_key -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_openpgp_key_help
        return
      ;;
      --fingerprint )
        fingerprint=$2
        shift;shift
      ;;
      --backup-dir )
        backup_dir=$2
        shift;shift
      ;;
      --revocation-file )
        revocation_file=$2
        shift;shift
      ;;
      --output )
        output=$2
        shift;shift
      ;;
      --yes )
        yes=true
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
  [ $# -gt 0 ] && error "$command: unexpected argument '$1'. "\
"use sca security_key openpgp_key -h for help." 1
  security_key_openpgp_need_tools security_key_openpgp_key gpg
  log_detailed "security_key_openpgp_key_revoke: started (fingerprint='$fingerprint', "\
"backup_dir='$backup_dir', revocation_file='$revocation_file', output='$output', yes=$yes)"

  # 1: the key, from its secret, a stub or only the public key
  local import_hint
  import_hint="import its public key first: gpg --import "\
"${backup_dir:-$HOME/.sca/keys/openpgp/${fingerprint:-<fingerprint>}}/public.asc"
  security_key_openpgp_key_pick_master "$command" "$fingerprint" false revoked "$import_hint"
  fingerprint=$security_key_openpgp_key_master_fpr
  [ -z "$backup_dir" ] && backup_dir="$HOME/.sca/keys/openpgp/$fingerprint"

  # 2: already revoked: nothing to do
  if [[ "$(security_key_openpgp_key_validity "$fingerprint")" == *r* ]]; then
    echo "the key $fingerprint is already revoked. nothing was changed."
    echo "to publish it: gpg --armor --export $fingerprint > revoked-public-$fingerprint.asc"
    echo "and replace the key on your Git host, key servers and with your correspondents."
    log_detailed "security_key_openpgp_key_revoke: finished ($fingerprint already revoked)"
    return 0
  fi

  # 3: the certificate
  if [ -z "$revocation_file" ]; then
    revocation_file="$backup_dir/revoke.asc"
    [ -e "$revocation_file" ] || error "$command: no revocation certificate "\
"'$revocation_file'. give the backup folder with --backup-dir DIR, or the file "\
"with --revocation-file FILE. nothing was imported." 1
  fi
  [ -f "$revocation_file" ] && [ -r "$revocation_file" ] && [ -s "$revocation_file" ] || \
    error "$command: '$revocation_file' is not a readable, non-empty file. "\
"nothing was imported." 1

  # 4: a copy without the ':' guard, checked
  security_key_openpgp_key_tmp_home=$(mktemp -d) || error "$command: could not "\
"create a temporary folder. nothing was imported." 1
  trap security_key_openpgp_key_cleanup EXIT
  trap 'exit 1' INT TERM HUP
  chmod 700 "$security_key_openpgp_key_tmp_home" || error "$command: could not "\
"make the temporary folder private. nothing was imported." 1
  local copy=$security_key_openpgp_key_tmp_home/revoke.asc
  awk '/^:-----BEGIN PGP PUBLIC KEY BLOCK-----\r?$/ { $0 = substr($0, 2) } { print }' \
    "$revocation_file" > "$copy" || error "$command: could not copy "\
"'$revocation_file'. nothing was imported." 1
  log_detailed "security_key_openpgp_key_revoke: checking '$revocation_file' (copy: '$copy')"
  # "<packets> <revocations> <issuer>": the issuer's fingerprint, or else its
  # key ID, of the first key revocation
  local packets count revocations issuer
  packets=$(gpg --batch --list-packets "$copy" 2>/dev/null) || packets=''
  read -r count revocations issuer < <(printf '%s\n' "$packets" | awk '
    /^:[a-z][a-z ]* packet:/ { n++; sig = 0 }
    /^:signature packet:/ { sig = 1; m = $0; sub(/.*keyid /, "", m); sub(/[^0-9A-Fa-f].*/, "", m); keyid = m }
    sig && /sigclass 0x20([^0-9a-fA-F]|$)/ { rev++; if (issuer == "") { issuer = keyid; first = 1 } }
    sig && /issuer fpr v[0-9]+ [0-9A-Fa-f]+/ && first {
      m = $0; sub(/.*issuer fpr v[0-9]+ /, "", m); sub(/[^0-9A-Fa-f].*/, "", m); issuer = m; first = 0 }
    END { print n + 0, rev + 0, toupper(issuer) }')
  log_detailed "security_key_openpgp_key_revoke: $count packet(s), $revocations key "\
"revocation(s), issuer '$issuer'"
  [ "$count" = 1 ] && [ "$revocations" = 1 ] || error "$command: "\
"'$revocation_file' is not a revocation certificate (gpg finds $count packet(s) "\
"in it, $revocations of them a key revocation). nothing was imported." 1
  # a key ID is the last 16 hex digits of the fingerprint
  [ "$issuer" = "$fingerprint" ] || { [ ${#issuer} = 16 ] && [[ "$fingerprint" == *"$issuer" ]]; } || \
    error "$command: '$revocation_file' is the revocation certificate of "\
"${issuer:-an unknown key}, not $fingerprint. nothing was imported." 1

  # 5: where the revoked public key goes, never overwritten
  if [ -z "$output" ]; then
    security_key_openpgp_key_make_dir "$backup_dir" revoke
    output="$backup_dir/revoked-public-$fingerprint.asc"
  fi
  [ -e "$output" ] && error "$command: '$output' already exists and is never "\
"overwritten. give another file with --output FILE. nothing was imported." 1
  [ -d "$(dirname "$output")" ] && [ -w "$(dirname "$output")" ] || error "$command: "\
"the folder of '$output' does not exist or is not writable. nothing was imported." 1

  # 6: there is no way back
  local uid
  uid=$(gpg --batch --no-auto-check-trustdb --list-keys --with-colons "$fingerprint" 2>/dev/null | \
    awk -F: '$1 == "uid" { print $10; exit }')
  {
    echo "the master key $fingerprint${uid:+ ($uid)} will be revoked."
    echo "once the revoked key is published, the key and all its subkeys can't be"
    echo "used again. this is permanent and can't be undone."
  } >&2
  if [ $yes = false ]; then
    [ -t 0 ] || error "$command: stdin is not a terminal to confirm this, and "\
"--yes was not given. nothing was imported." 1
    local answer=''
    read -r -p "revoke the master key $fingerprint? [y/N] " answer
    [[ "$answer" =~ ^[yY]([eE][sS])?$ ]] || error "$command: not confirmed. "\
"nothing was imported." 1
  fi

  # 7: import, and read the keyring back: gpg's exit code is not enough
  log_detailed "security_key_openpgp_key_revoke: gpg --batch --import '$copy'"
  gpg --batch --import "$copy"
  log_detailed "security_key_openpgp_key_revoke: gpg --import exited with $?"
  security_key_openpgp_key_cleanup
  trap - EXIT INT TERM HUP
  [[ "$(security_key_openpgp_key_validity "$fingerprint")" == *r* ]] || \
    error "$command: gpg did not apply the revocation certificate (see its "\
"message above). the key $fingerprint is not revoked." 1

  # 8: the revoked public key, to publish
  if ! security_key_openpgp_key_write_backup "$output" gpg --batch --armor --export "$fingerprint" || \
      ! chmod 644 "$output"; then
    error "$command: the key $fingerprint is revoked in this keyring, but the "\
"revoked public key could not be written to '$output'. export it by hand: "\
"gpg --armor --export $fingerprint > revoked-public-$fingerprint.asc" 1
  fi

  cat <<REVOKE_DONE
revoked the master key $fingerprint${uid:+ ($uid)}.
the revoked public key is in $output

next, publish it, so others stop using the key:
  1. on your Git host, replace the key with it.
  2. send it to the key servers you use, and put it at the URL stored on the
     card, if any (use_card --fetch reads it from there).
  3. send it to the people you exchange signed or encrypted mail with.
  4. on every other machine that has the key, run:
       gpg --import $(basename "$output")
start again with a new key: docs/gpg-yubikey.md section 3.
REVOKE_DONE
  log_detailed "security_key_openpgp_key_revoke: finished (fingerprint=$fingerprint, output='$output')"
}
################################################################################
# prints gpg's validity field of a key (r: revoked), or nothing
#
# parameters
#   fingerprint - the key
security_key_openpgp_key_validity() {
  gpg --batch --no-auto-check-trustdb --list-keys --with-colons "$1" 2>/dev/null | \
    awk -F: '$1 == "pub" { print $2; exit }'
}
################################################################################
# sets the array security_key_openpgp_key_algos to the algorithms of the
# sign, encrypt and authenticate subkeys for an --algo value, or exits. the
# first one is the master key's algorithm too.
#
# parameters
#   mode - the mode it is set for, for the error message
#   algo - ed25519 or rsa4096
security_key_openpgp_key_sub_algos() {
  case "$2" in
    ed25519 ) security_key_openpgp_key_algos=(ed25519 cv25519 ed25519) ;;
    rsa4096 ) security_key_openpgp_key_algos=(rsa4096 rsa4096 rsa4096) ;;
    * )
      error "security_key_openpgp_key $1: invalid value '$2' for --algo. "\
"supported values are 'ed25519' and 'rsa4096' (for firmware before 5.2.3)." 1
      ;;
  esac
}
################################################################################
# finds the key extend or rotate works on, or exits with what to do. sets
# security_key_openpgp_key_master_fpr.
#
# with need_secret, the master key's secret must be on disk in this GNUPGHOME
# (field 15 of its sec line is +), not a stub (#) or on a card (a serial).
# without, any key in the keyring will do: with no fingerprint, the only key
# with a secret or stub, or else the only key at all.
#
# parameters
#   command     - for the error messages
#   fingerprint - the key to use, or empty for the only one that fits
#   need_secret - true or false
#   verb        - what is done to the key's subkeys, for the error messages
#                 (extended, rotated, revoked)
#   hint        - appended to the message when the master key's secret
#                 (need_secret) or the key (without) is missing, or empty
security_key_openpgp_key_pick_master() {
  local command="$1" wanted="$2" need_secret="$3" verb="$4" hint="$5"
  # <fingerprint> <secret> per master key: + on disk, # stub, serial on a card
  local secrets publics
  secrets=$(gpg --batch --no-auto-check-trustdb --list-secret-keys --with-colons ${wanted:+"$wanted"} 2>/dev/null | awk -F: '
    $1 == "sec" { secret = ($15 == "") ? "#" : $15; want = 1; next }
    $1 == "fpr" && want { print toupper($10), secret; want = 0 }')
  log_detailed "security_key_openpgp_key_pick_master: secret keys: ${secrets//$'\n'/; }"
  local on_disk=() stubs=() fpr secret
  while read -r fpr secret; do
    [ -z "$fpr" ] && continue
    if [ "$secret" = + ]; then on_disk+=("$fpr"); else stubs+=("$fpr"); fi
  done <<< "$secrets"
  local found=("${on_disk[@]}" "${stubs[@]}")
  if [ "$need_secret" = false ] && [ ${#found[@]} = 0 ]; then
    publics=$(gpg --batch --no-auto-check-trustdb --list-keys --with-colons ${wanted:+"$wanted"} 2>/dev/null | awk -F: '
      $1 == "pub" { want = 1; next }
      $1 == "fpr" && want { print toupper($10); want = 0 }')
    mapfile -t found < <(printf '%s\n' "$publics" | grep .)
  fi
  [ "$need_secret" = true ] && found=("${on_disk[@]}")
  if [ ${#found[@]} = 1 ]; then
    security_key_openpgp_key_master_fpr=${found[0]}
    return 0
  fi
  if [ ${#found[@]} -gt 1 ]; then
    {
      if [ -n "$wanted" ]; then
        echo "'$wanted' matches more than one key:"
      else
        echo "more than one key could be $verb:"
      fi
      printf '  %s\n' "${found[@]}"
    } >&2
    error "$command: choose the key with --fingerprint FPR (the full fingerprint)." 1
  fi
  # none
  if [ "$need_secret" = false ]; then
    error "$command: no key${wanted:+ '$wanted'} in this machine's keyring "\
"(gpg --list-keys). import its public key, or check GNUPGHOME.${hint:+ $hint}" 1
  fi
  if [ ${#stubs[@]} -gt 0 ]; then
    {
      echo "this GNUPGHOME has only stubs of the master key (on a card, or moved away) of:"
      printf '  %s\n' "${stubs[@]}"
    } >&2
  elif [ -n "$wanted" ] && gpg --batch --no-auto-check-trustdb --list-keys "$wanted" >/dev/null 2>&1; then
    >&2 echo "this GNUPGHOME has only the public key of '$wanted'."
  fi
  error "$command: the master key's secret${wanted:+ of '$wanted'} is not in "\
"this GNUPGHOME, so its subkeys can't be $verb here. nothing was changed. run "\
"it on the offline machine that holds the master key, or point GNUPGHOME at a "\
"copy of the GNUPGHOME made with the key.${hint:+ $hint}" 1
}
################################################################################
# prints the subkeys of a key, one "<caps> <fingerprint> <validity> <expiry>"
# line each: the subkey's own capabilities (s, e, a, ...), gpg's validity
# field (r revoked, e expired), and the expiry in seconds since the epoch, or
# - when it never expires
#
# parameters
#   fingerprint - the key
security_key_openpgp_key_subkeys() {
  gpg --batch --no-auto-check-trustdb --list-keys --with-colons "$1" 2>/dev/null | awk -F: '
    $1 == "pub" { inkey++; next }
    $1 == "sub" && inkey == 1 { caps = $12; gsub(/[A-Z]/, "", caps); valid = $2
                                expiry = ($7 == "") ? "-" : $7; want = 1; next }
    $1 == "fpr" && want { print (caps == "" ? "-" : caps), toupper($10), (valid == "" ? "-" : valid), expiry; want = 0 }'
}
################################################################################
# reads security_key_openpgp_key_subkeys lines on stdin and prints one line
# per subkey: "  [S] <fingerprint> expires 2028-12-04 (730 days left)", or
# "never expires", "expired 2024-12-04 (365 days ago)", "revoked"
security_key_openpgp_key_show_subkeys() {
  local now caps fpr valid exp when days
  now=$(date -u +%s)
  while read -r caps fpr valid exp; do
    [ -z "$fpr" ] && continue
    if [[ "$valid" == *r* ]]; then
      when='revoked'
    elif [ "$exp" = - ]; then
      when='never expires'
    else
      # GNU date, or BSD date
      when=$(date -u -d "@$exp" +%Y-%m-%d 2>/dev/null || date -u -r "$exp" +%Y-%m-%d)
      if [ "$exp" -gt "$now" ]; then
        days=$(( (exp - now) / 86400 ))
        when="expires $when ($days days left)"
      else
        days=$(( (now - exp) / 86400 ))
        when="expired $when ($days days ago)"
      fi
    fi
    echo "  [${caps^^}] $fpr $when"
  done
}
################################################################################
# finds the key to move and one movable subkey per card slot, or exits with
# what to do. sets security_key_openpgp_key_fpr, and the arrays (signature,
# encryption, authentication) security_key_openpgp_key_index (N in the gpg
# --edit-key "key N"), _sub_fpr, _grip and _attr (algorithm:size or curve, as
# in the keyattr lines of gpg --card-status --with-colons)
#
# parameters
#   fingerprint - the key to use, or empty for the only one that fits
security_key_openpgp_key_pick() {
  local wanted="$1"
  local listing
  listing=$(gpg --batch --list-secret-keys --with-colons --with-keygrip ${wanted:+"$wanted"} 2>/dev/null)
  if [ -n "$wanted" ] && [ -z "$listing" ]; then
    error "security_key_openpgp_key to_card: no secret key '$wanted' in this "\
"machine's keyring (gpg --list-secret-keys). check GNUPGHOME." 1
  fi
  # one line per key: <fpr>|<problems>|<signature>|<encryption>|<authentication>,
  # each subkey as "<n> <fpr> <grip> <attr>". a subkey is movable when it is
  # not expired or revoked and its secret is on disk (+), not a stub (#) or
  # on a card (a serial number). its own capabilities are the lower case ones.
  local keys
  keys=$(printf '%s\n' "$listing" | awk -F: '
    function end_sub(  u) {
      if (!insub) return
      insub = 0
      for (u in want)
        if (movable && index(caps, u)) { count[u]++; sel[u] = n " " sfpr " " sgrip " " attr }
    }
    function end_key(  u, problem) {
      end_sub()
      if (mfpr != "") {
        problem = (mcaps ~ /c/) ? "" : " no certify master key,"
        for (u in want) if (count[u] != 1) problem = problem " " count[u] + 0 " " want[u] ","
        if (problem == "" && (sel["s"] + 0 == sel["e"] + 0 || sel["s"] + 0 == sel["a"] + 0 || sel["e"] + 0 == sel["a"] + 0))
          problem = " one subkey for two uses,"
        sub(/,$/, "", problem)
        print mfpr "|" problem "|" sel["s"] "|" sel["e"] "|" sel["a"]
      }
      mfpr = ""; n = 0; split("", count); split("", sel)
    }
    BEGIN { want["s"] = "sign"; want["e"] = "encrypt"; want["a"] = "authenticate" }
    $1 == "sec" { end_key(); mcaps = $12; state = "sec"; next }
    $1 == "ssb" { end_sub(); insub = 1; n++; caps = $12; state = "ssb"
                  movable = ($15 == "+" && $2 !~ /[erid]/)
                  attr = ($4 == 1) ? "1:" $3 : $4 ":" $17; sfpr = ""; sgrip = ""; next }
    $1 == "fpr" && state == "sec" { mfpr = toupper($10); state = "" ; next }
    $1 == "fpr" && state == "ssb" && sfpr == "" { sfpr = toupper($10); next }
    $1 == "grp" && state == "ssb" && sgrip == "" { sgrip = $10; next }
    END { end_key() }')
  log_detailed "security_key_openpgp_key_pick: ${keys//$'\n'/; }"
  local line key problem s e a candidates=() chosen=''
  while IFS='|' read -r key problem s e a; do
    [ -z "$key" ] && continue
    if [ -n "$wanted" ]; then
      [ -n "$chosen" ] && error "security_key_openpgp_key to_card: '$wanted' "\
"matches more than one key. give the full fingerprint." 1
      [ -z "$problem" ] || error "security_key_openpgp_key to_card: the key "\
"$key needs exactly one subkey on disk, not expired or revoked, to sign, to "\
"encrypt and to authenticate. it has:$problem. move its subkeys by hand "\
"(docs/gpg-yubikey.md section 3.4)." 1
      chosen="$key|$s|$e|$a"
    elif [ -z "$problem" ]; then
      candidates+=("$key")
      chosen="$key|$s|$e|$a"
    fi
  done <<< "$keys"
  if [ -z "$wanted" ] && [ ${#candidates[@]} != 1 ]; then
    {
      if [ ${#candidates[@]} = 0 ]; then
        echo "no key in this keyring has a certify-only master key and exactly one"
        echo "[S], [E] and [A] subkey on disk."
      else
        echo "more than one key could be moved:"
        printf '  %s\n' "${candidates[@]}"
      fi
    } >&2
    error "security_key_openpgp_key to_card: choose the key with --fingerprint "\
"FPR, create one with 'sca security_key openpgp_key create', or move its "\
"subkeys by hand (docs/gpg-yubikey.md section 3.4)." 1
  fi
  IFS='|' read -r security_key_openpgp_key_fpr s e a <<< "$chosen"
  security_key_openpgp_key_index=() security_key_openpgp_key_sub_fpr=()
  security_key_openpgp_key_grip=() security_key_openpgp_key_attr=()
  local n fpr grip attr
  for line in "$s" "$e" "$a"; do
    read -r n fpr grip attr <<< "$line"
    security_key_openpgp_key_index+=("$n")
    security_key_openpgp_key_sub_fpr+=("$fpr")
    security_key_openpgp_key_grip+=("$grip")
    security_key_openpgp_key_attr+=("$attr")
  done
}
################################################################################
# finds the backup to_card --from-backup loads, or exits with what to do: the
# newest subkeys-<time>.asc (rotate writes them), else subkeys.asc, else the
# newest master-and-subkeys-<time>.asc, else master-and-subkeys.asc, skipping
# empty files, in the folder given, or in ~/.sca/keys/openpgp/<fingerprint>,
# or in the only folder under ~/.sca/keys/openpgp that holds one. the file must hold exactly one
# key, and that the one asked for. sets security_key_openpgp_key_backup (the
# file) and security_key_openpgp_key_backup_fpr (its fingerprint)
#
# parameters
#   backup_dir  - the folder, or empty
#   fingerprint - the key asked for, or empty
security_key_openpgp_key_find_backup() {
  local dir="$1" wanted="${2^^}"
  local command='security_key_openpgp_key to_card --from-backup'
  local root="$HOME/.sca/keys/openpgp" file
  if [ -z "$dir" ] && [ -n "$wanted" ]; then
    dir="$root/$wanted"
  elif [ -z "$dir" ]; then
    local candidates=() d
    for d in "$root"/*/; do
      d=${d%/}
      if [ -n "$(security_key_openpgp_key_newest "$d" subkeys)" ] || \
          [ -n "$(security_key_openpgp_key_newest "$d" master-and-subkeys)" ]; then
        candidates+=("$d")
      fi
    done
    if [ ${#candidates[@]} != 1 ]; then
      {
        if [ ${#candidates[@]} = 0 ]; then
          echo "no backup (subkeys.asc or master-and-subkeys.asc) found under $root."
        else
          echo "more than one backup was found:"
          printf '  %s\n' "${candidates[@]}"
        fi
      } >&2
      error "$command: give the key with --fingerprint FPR, or the backup "\
"folder with --backup-dir DIR." 1
    fi
    dir=${candidates[0]}
  fi
  [ -d "$dir" ] || error "$command: the backup folder '$dir' does not exist. "\
"give the folder of subkeys.asc with --backup-dir DIR. nothing was moved." 1
  file=$(security_key_openpgp_key_newest "$dir" subkeys)
  [ -n "$file" ] || file=$(security_key_openpgp_key_newest "$dir" master-and-subkeys)
  [ -n "$file" ] || error "$command: neither subkeys.asc nor "\
"master-and-subkeys.asc is in '$dir'. give the folder of the backup with "\
"--backup-dir DIR. nothing was moved." 1
  # only reads the file: --show-keys imports nothing
  local keys
  keys=$(gpg --batch --show-keys --with-colons "$file" 2>/dev/null | awk -F: '
    $1 == "sec" || $1 == "pub" { n++; want = 1; next }
    $1 == "fpr" && want { fpr = toupper($10); want = 0 }
    $1 == "ssb" || $1 == "sub" { want = 0 }
    END { print n + 0, fpr }')
  local count fpr
  read -r count fpr <<< "$keys"
  log_detailed "security_key_openpgp_key_find_backup: '$file' holds $count key(s), '$fpr'"
  [ "$count" = 1 ] || error "$command: '$file' must hold exactly one key, "\
"but gpg finds $count in it. nothing was moved." 1
  if [ -n "$wanted" ] && [[ "$fpr" != *"$wanted" ]]; then
    error "$command: '$file' is not a backup of the key $wanted, but of $fpr. "\
"give the right folder with --backup-dir DIR. nothing was moved." 1
  fi
  security_key_openpgp_key_backup=$file
  security_key_openpgp_key_backup_fpr=$fpr
}
################################################################################
# prints the newest non-empty <name>-<time>.asc in a folder, as rotate names
# them, else <name>.asc if it is not empty, else nothing. <time> is
# YYYYMMDDTHHMMSSZ: the names the pattern matches differ only in their
# digits, so the glob sorts them oldest first in any locale.
#
# parameters
#   dir  - the folder
#   name - the backup's name, without .asc (subkeys, master-and-subkeys)
security_key_openpgp_key_newest() {
  local file newest=''
  for file in "$1/$2"-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z.asc; do
    [ -s "$file" ] && newest=$file
  done
  [ -z "$newest" ] && [ -s "$1/$2.asc" ] && newest="$1/$2.asc"
  [ -n "$newest" ] && printf '%s\n' "$newest"
  return 0
}
################################################################################
# checks a public key file before use_card --import or --fetch imports it, and
# sets security_key_openpgp_key_import_fpr to its primary key, or exits: the
# file must hold no secret key, exactly one primary key, and each key on the
# card as a subkey of it. --show-keys (GnuPG 2.2.8 or later) only reads it.
#
# parameters
#   file   - the file to check
#   from   - where it came from, for the messages
#   serial - the card's serial
#   s e a  - the fingerprints of the card's signature, encryption and
#            authentication keys, empty for an empty slot
security_key_openpgp_key_import_fpr=''
security_key_openpgp_key_check_import() {
  local command='security_key_openpgp_key use_card'
  local file="$1" from="$2" serial="$3"
  local listing
  listing=$(gpg --batch --show-keys --with-colons "$file" 2>/dev/null)
  [ $? = 0 ] && [ -n "$listing" ] || error "$command: $from holds no OpenPGP "\
"key gpg can read. use the public.asc that openpgp_key create wrote." 1
  # "secret", "pub <fpr>" per primary key, "sub <fpr> <primary>" per subkey
  local keys
  keys=$(printf '%s\n' "$listing" | awk -F: '
    $1 == "sec" || $1 == "ssb" { print "secret" }
    $1 == "pub" || $1 == "sec" { primary = ""; want = "pub"; next }
    $1 == "sub" || $1 == "ssb" { want = "sub"; next }
    $1 == "fpr" && want == "pub" { primary = toupper($10); print "pub", primary; want = ""; next }
    $1 == "fpr" && want == "sub" { print "sub", toupper($10), primary; want = "" }')
  printf '%s\n' "$keys" | grep -qx secret && error "$command: $from holds a "\
"secret key, which must stay on the offline machine. nothing was imported. "\
"use public.asc." 1
  local primaries
  primaries=$(printf '%s\n' "$keys" | awk '$1 == "pub" { print $2 }')
  [ "$(printf '%s\n' "$primaries" | grep -c .)" = 1 ] || error "$command: $from "\
"holds $(printf '%s\n' "$primaries" | grep -c .) primary keys, not one. "\
"nothing was imported. use the public.asc of the key on the card." 1
  local card_fpr=('' "$4" "$5" "$6") slot_tags=('' '[S]' '[E]' '[A]')
  local slot fpr owner missing=()
  for slot in 1 2 3; do
    fpr=${card_fpr[$slot]}
    [ -n "$fpr" ] || continue
    owner=$(printf '%s\n' "$keys" | awk -v fpr="$fpr" '$1 == "sub" && $2 == fpr { print $3; exit }')
    [ "$owner" = "$primaries" ] || missing+=("${slot_tags[$slot]} $fpr")
  done
  [ ${#missing[@]} = 0 ] || error "$command: the key $primaries in $from does "\
"not hold the card $serial's key(s) ${missing[*]} as subkeys. nothing was "\
"imported, and the trust was not changed. use the public key of the card's "\
"keys." 1
  log_detailed "security_key_openpgp_key_check_import: $from holds $primaries, matching the card $serial"
  security_key_openpgp_key_import_fpr=$primaries
}
################################################################################
# stops the agent and scdaemon of to_card --from-backup's and use_card
# --fetch's temporary GNUPGHOME and deletes it. its EXIT trap, so it runs on
# errors too; does nothing if there is none
security_key_openpgp_key_tmp_home=''
security_key_openpgp_key_cleanup() {
  local dir=$security_key_openpgp_key_tmp_home
  security_key_openpgp_key_tmp_home=''
  [ -n "$dir" ] && [ -d "$dir" ] || return 0
  log_detailed "security_key_openpgp_key_cleanup: deleting '$dir'"
  GNUPGHOME="$dir" gpgconf --kill all >/dev/null 2>&1
  rm -rf -- "$dir"
}
################################################################################
# reads a secret file into a variable, or exits: the file must be readable,
# not empty, and one line (one trailing newline is dropped, as gpg does)
#
# parameters
#   variable - the name of the variable to set, or empty to only check
#   file     - the file
#   option   - the option it came from, for the error message
security_key_openpgp_key_read_secret() {
  local __content=''
  [ -f "$2" ] && [ -r "$2" ] || error "security_key_openpgp_key: $3 '$2' "\
"is not a readable file." 1
  IFS= read -r -d '' __content < "$2"
  __content=${__content%$'\n'}
  [ -n "$__content" ] || error "security_key_openpgp_key: $3 '$2' is empty." 1
  [[ "$__content" == *$'\n'* ]] && error "security_key_openpgp_key: $3 '$2' "\
"has more than one line. put only the secret in it." 1
  [ -z "$1" ] || printf -v "$1" '%s' "$__content"
}
################################################################################
# checks that the secret of the master key can be unlocked, or exits, before
# the keyring changes: gpg-agent must unlock a key to export it, and the
# export goes to /dev/null. without it, rotate relies on gpg failing the first
# revocation signature in --edit-key after a wrong passphrase, and a run on
# GnuPG 2.2 was reported to go on and change the keyring (it couldn't be
# reproduced with Debian 12's 2.2.40 or Ubuntu 22.04's 2.2.27). this holds on
# every version. without --passphrase-file pinentry asks here, and gpg-agent's
# cache answers the steps after it
#
# parameters
#   command     - the command it is checked for, for the error message
#   fingerprint - the master key
#   gpg_opt...  - the options that give gpg the passphrase, or none
security_key_openpgp_key_check_passphrase() {
  local command="$1" fingerprint="$2"
  shift 2
  log_detailed "security_key_openpgp_key_check_passphrase: unlocking the master key of $fingerprint"
  gpg --batch "$@" --armor --export-secret-keys "$fingerprint" >/dev/null || \
    error "$command: gpg could not unlock the master key of $fingerprint (see "\
"its message above; a wrong passphrase?). nothing was changed." 1
}
################################################################################
# checks a subkey expiry as gpg --quick-add-key and --quick-set-expire take
# it, or exits: never, N days, Nd, Nw, Nm, Ny, or YYYY-MM-DD
#
# parameters
#   mode   - the mode it is checked for, for the error message
#   expire - the value
security_key_openpgp_key_check_expire() {
  [[ "$2" =~ ^(never|[1-9][0-9]*[dwmy]?|[0-9]{4}-[0-9]{2}-[0-9]{2})$ ]] || \
    error "security_key_openpgp_key $1: invalid value '$2' for --expire. "\
"use never, a number of days, weeks, months or years (e.g. 2y), or a date "\
"(YYYY-MM-DD)." 1
}
################################################################################
# creates a folder (and its parents) only the user can read, or exits
#
# parameters
#   dir  - the folder
#   mode - the mode it is created for, for the error message
security_key_openpgp_key_make_dir() {
  [ -d "$1" ] || (umask 077; mkdir -p "$1") || \
    error "security_key_openpgp_key $2: could not create the folder '$1'." 1
  [ -w "$1" ] || error "security_key_openpgp_key $2: the folder '$1' is "\
"not writable." 1
}
################################################################################
# writes the output of a command to a new file with mode 600, through a
# temporary file in the same folder. an existing file is never overwritten.
# returns 1 if the command fails or prints nothing, or the file exists.
#
# parameters
#   file       - the file to write
#   command... - the command whose output goes into it
security_key_openpgp_key_write_backup() {
  local file="$1"
  shift
  local tmp
  if [ -e "$file" ]; then
    >&2 echo "error: '$file' already exists and is never overwritten."
    return 1
  fi
  tmp=$(mktemp "$(dirname "$file")/.sca-openpgp-key.XXXXXX") || return 1
  chmod 600 "$tmp"
  if ! "$@" > "$tmp" || [ ! -s "$tmp" ]; then
    rm -f "$tmp"
    return 1
  fi
  # -n: a file that appeared meanwhile is still not overwritten
  if ! mv -n "$tmp" "$file" || [ -e "$tmp" ]; then
    rm -f "$tmp"
    return 1
  fi
  log_detailed "security_key_openpgp_key_write_backup: wrote '$file'"
}
security_key_openpgp_key_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
