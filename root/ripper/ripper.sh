#!/bin/bash

RIPPER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOGFILE="${LOG_FILE:-${RIPPER_DIR}/Ripper.log}"
CDDB_URL="http://gnudb.gnudb.org/~cddb/cddb.cgi"

# Startup Info
printf "%s : Starting Ripper. Optical Discs will be detected and ripped within 60 seconds.\n" "$(date "+%d.%m.%Y %T")"

# Set default values for configuration options if not already set
: "${EJECTENABLED:=true}"
: "${JUSTMAKEISO:=false}"
: "${STORAGE_CD:=/out/Ripper/CD}"
: "${STORAGE_DATA:=/out/Ripper/DATA}"
: "${STORAGE_DVD:=/out/Ripper/DVD}"
: "${STORAGE_BD:=/out/Ripper/BluRay}"
: "${DRIVE:=/dev/sr0}"
: "${BAD_THRESHOLD:=5}"
: "${DEBUG:=false}"
: "${DEBUGTOWEB:=false}"
: "${SEPARATERAWFINISH:=false}"
: "${ALSOMAKEISO:=false}"
: "${TIMESTAMPPREFIX:=false}"
: "${MINIMUMLENGTH:=600}"
: "${FILEUSER:=nobody}"
: "${FILEGROUP:=users}"
: "${FILEMODE:=g+rw}"
: "${RIPMODE:=auto}"
# Print the values of configuration options if DEBUG is enabled
if [[ "$DEBUG" == true ]]; then
   printf "SEPARATERAWFINISH: %s\n" "$SEPARATERAWFINISH"
   printf "EJECTENABLED: %s\n" "$EJECTENABLED"
   printf "TIMESTAMPPREFIX: %s\n" "$TIMESTAMPPREFIX"
   printf "JUSTMAKEISO: %s\n" "$JUSTMAKEISO"
   printf "ALSOMAKEISO: %s\n" "$ALSOMAKEISO"
   printf "STORAGE_CD: %s\n" "$STORAGE_CD"
   printf "STORAGE_DATA: %s\n" "$STORAGE_DATA"
   printf "STORAGE_DVD: %s\n" "$STORAGE_DVD"
   printf "STORAGE_BD: %s\n" "$STORAGE_BD"
   printf "DRIVE: %s\n" "$DRIVE"
   printf "BAD_THRESHOLD: %s\n" "$BAD_THRESHOLD"
   printf "DEBUG: %s\n" "$DEBUG"
   printf "DEBUGTOWEB: %s\n" "$DEBUGTOWEB"
   printf "MINIMUMLENGTH: %s\n" "$MINIMUMLENGTH"
   printf "FILEUSER: %s\n" "$FILEUSER"
   printf "FILEGROUP: %s\n" "$FILEGROUP"
   printf "FILEMODE: %s\n" "$FILEMODE"
   printf "RIPMODE: %s\n" "$RIPMODE"
fi

JUST_MADE_ISO=false
BAD_RESPONSE=0
DISC_TYPE=""
# Define the drive types and patterns to match against the output of makemkvcon
declare -A DRIVE_TYPE_PATTERNS=(
   [empty]='No disc is inserted'
   [open]='CD tray is open'
   [loading]='not ready'
   [audio]='(audio disc|mixed type CD .*audio)'
)

debug_log() {
   if [[ "$DEBUG" == true ]]; then
      printf "[DEBUG] %s: %s\n" "$(date "+%d.%m.%Y %T")" "$1"
   fi
   if [[ "$DEBUGTOWEB" == true ]]; then
      echo "$(date "+%d.%m.%Y %T"): $1" >>"$LOGFILE"
   fi
}

get_timestamp() {
   echo "$(date "+%Y%m%d_%H%M%S")"
}

get_disc_directory() {
   local storage_root="$1"
   local disc_label="$2"
   local timestamp_prefix="$3"
   local disc_directory=""

   if [[ "$TIMESTAMPPREFIX" == "true" ]]; then
      disc_directory="${storage_root}/$(get_timestamp)_${disc_label}"
   else
      disc_directory="${storage_root}/${disc_label}"
   fi

   echo "$disc_directory"
}

cleanup_tmp_files() {
   debug_log "Cleaning up temporary files."
   local tmp_dir="/tmp"
   cd "$tmp_dir" || exit
   rm -rf ./*.tmp 2>/dev/null
   cd - || exit
   debug_log "Temporary file cleanup completed."
}

check_disc() {
   debug_log "Checking disc."
   INFO=$(setcd -i $DRIVE | tail -n +2 | head -n 1)
   debug_log "INFO: $INFO"
   DISC_TYPE="" # Clear previous disc type value

   for TYPE in "${!DRIVE_TYPE_PATTERNS[@]}"; do
      PATTERN=${DRIVE_TYPE_PATTERNS[$TYPE]}
      if echo "$INFO" | grep -E -q "$PATTERN"; then
         DISC_TYPE=$TYPE
         debug_log "Detected disc type: $DISC_TYPE"
         break
      fi
   done

   if [[ -z "$DISC_TYPE" ]]; then
      printf "%s : Unexpected makemkvcon output: %s\n" "$(date "+%d.%m.%Y %T")" "$INFO"
      debug_log "Unexpected makemkvcon output."
      ((BAD_RESPONSE++))
   else
      BAD_RESPONSE=0
   fi
}

# Determine the disc kind: audiobook or music CD.
# RIPMODE pins it; otherwise auto-detect via gnudb (CDDB): audiobooks are
# usually filed under the 'spokenword' category or carry matching title
# keywords. Fallback on any lookup failure: audio.
detect_disc_kind() {
   case "${RIPMODE}" in
      audio|audiobook)
         echo "${RIPMODE}"
         return
         ;;
   esac

   local info discid ntracks offsets query response categories match title
   info=$(cd-discid "${DRIVE}" 2>/dev/null)
   if [[ -z "${info}" ]]; then
      echo "audio"
      return
   fi
   read -r discid ntracks offsets <<< "${info}"

   query="${CDDB_URL}?cmd=cddb+query+${discid}+${ntracks}+${offsets// /+}&hello=ripper+docker-ripper+docker-ripper+1&proto=6"
   response=$(curl -sf --max-time 15 "${query}" 2>/dev/null)
   if [[ -z "${response}" ]]; then
      echo "audio"
      return
   fi

   # match lines look like: "200 <category> <discid> <title>"
   categories=$(echo "${response}" | awk '/^(200|210|211) /{print $2}')
   if echo "${categories}" | grep -q "^spokenword$"; then
      echo "audiobook"
      return
   fi

   # check the title of the first match for audiobook keywords
   match=$(echo "${response}" | awk '/^(200|210|211) /{print $2" "$3; exit}')
   if [[ -n "${match}" ]]; then
      match="${match// /+}"
      title=$(curl -sf --max-time 15 "${CDDB_URL}?cmd=cddb+read+${match}&hello=ripper+docker-ripper+docker-ripper+1&proto=6" 2>/dev/null | grep -m1 -i "^DTITLE=")
      title="${title,,}"
      if [[ "${title}" =~ (audiobook|unabridged|spoken|hoerbuch|hörbuch) ]]; then
         echo "audiobook"
         return
      fi
   fi

   echo "audio"
}

handle_cd_disc() {
   local disc_info="$1"
   debug_log "Handling CD disc."
   local kind output_format
   kind=$(detect_disc_kind)
   case "${kind}" in
      audiobook)
         output_format="mp3"
         printf "%s : CD detected: Audiobook, saving as MP3\n" "$(date "+%d.%m.%Y %T")"
         ;;
      *)
         output_format="flac"
         printf "%s : CD detected: Music, saving as FLAC\n" "$(date "+%d.%m.%Y %T")"
         ;;
   esac
   debug_log "Disc kind: ${kind}, output format: ${output_format}"
   local alt_rip="${RIPPER_DIR}/CDrip.sh"
   if [[ -f $alt_rip && -x $alt_rip ]]; then
      printf "%s : CD detected: Executing %s\n" "$(date "+%d.%m.%Y %T")" "$alt_rip"
      debug_log "Executing alternative CD rip script."
      $alt_rip "$DRIVE" "$STORAGE_CD" "$LOGFILE"
   else
      debug_log "Saving CD as ${output_format}."
      /usr/bin/abcde -d "$DRIVE" -c "${RIPPER_DIR}/abcde.conf" -N -x -l -o "${output_format}" >>"$LOGFILE" 2>&1
   fi
   printf "%s : Completed CD rip.\n" "$(date "+%d.%m.%Y %T")"
   debug_log "Completed CD rip."
   chown -R "$FILEUSER":"$FILEGROUP" "$STORAGE_CD" && chmod -R "$FILEMODE" "$STORAGE_CD"
   debug_log "Changed owner and permissions for: $STORAGE_CD"
}

move_to_finished() {
   local src_path="$1"
   local dst_root="$2"
   if [ "$SEPARATERAWFINISH" = 'true' ]; then
      local finish_path="${dst_root}/finished/"
      mkdir -p "$finish_path"
      local base_name=$(basename "$src_path")
      finish_path+="$base_name"
      debug_log "Moving ${src_path} to finished directory: ${finish_path}"
      mv -v "$src_path" "$finish_path"
      chown -R "$FILEUSER":"$FILEGROUP" "$dst_root" && chmod -R "$FILEMODE" "$dst_root"
      debug_log "Moved $src_path to $finish_path"
   else
      debug_log "SEPARATERAWFINISH is disabled, not moving $src_path"
      chown -R "$FILEUSER":"$FILEGROUP" "$src_path" && chmod -R "$FILEMODE" "$src_path"
      debug_log "Changed owner and permissions for: $src_path"
   fi
}

ejectdisc() {
   if [[ "$EJECTENABLED" == "true" ]]; then
      if eject -v "$DRIVE" &>/dev/null; then
         printf "Ejecting disc Succeeded\n"
         debug_log "Ejecting disc succeeded."
      else
         printf "%s : Ejecting disc Failed. Attempting Alternative Method.\n" "$(date "+%d.%m.%Y %T")" >>"$LOGFILE"
         debug_log "Ejecting disc failed. Attempting alternative method."
         sleep 2
         sdparm --command=unlock "$DRIVE"
         sleep 1
         sdparm --command=eject "$DRIVE"
      fi
   else
      printf "It is now safe to eject.\n"
      debug_log "Ejecting is disabled, waiting for manual eject."
      while true; do
         check_disc
         if [[ "$DISC_TYPE" == "open" || "$DISC_TYPE" == "empty" ]]; then
            break
         fi
         debug_log "Disc still present or drive not open; rechecking in 5 seconds."
         sleep 5
      done
   fi

   if [ -z ${POVER_APP_TOKEN+x} ] || [ -z ${POVER_USER_KEY+x} ]; then
      debug_log "Pushover API keys not set, skipping"
   else
      debug_log "Sending pushover notification"
      curl --fail -s \
         --form-string "token=${POVER_APP_TOKEN}" \
         --form-string "user=${POVER_USER_KEY}" \
         --form-string "message=Ripper has finished ripping your disc!" \
         https://api.pushover.net/1/messages.json
   fi
}

process_disc_type() {
   debug_log "Processing disc type."
   case "$DISC_TYPE" in
   "empty")
      printf "%s : No disc inserted.\n" "$(date "+%d.%m.%Y %T")"
      debug_log "No disc inserted."
      ;;
   "open")
      printf "%s : Disc tray open.\n" "$(date "+%d.%m.%Y %T")"
      debug_log "Disc tray open."
      ;;
   "loading")
      printf "%s : Disc loading.\n" "$(date "+%d.%m.%Y %T")"
      debug_log "Disc loading."
      ;;
   "audio")
      handle_cd_disc "$INFO"
      ;;
   *)
      printf "%s : Disc type not recognized.\n" "$(date "+%d.%m.%Y %T")"
      debug_log "Disc type not recognized."

      ;;
   esac
}

launcher_function() {
   debug_log "Starting main function."
   while true; do
      JUST_MADE_ISO=false
      cleanup_tmp_files
      check_disc
      case "$DISC_TYPE" in
      "empty")
         printf "%s : No disc inserted, checking again in 1 minute.\n" "$(date "+%d.%m.%Y %T")"
         debug_log "No disc inserted, checking again in 1 minute."
         ;;
      "open")
         printf "%s : Disc tray open, checking again in 1 minute.\n" "$(date "+%d.%m.%Y %T")"
         debug_log "Disc tray open, checking again in 1 minute."
         ;;
      "loading")
         printf "%s : Disc loading, checking again in 1 minute.\n" "$(date "+%d.%m.%Y %T")"
         debug_log "Disc loading, checking again in 1 minute."
         ;;
      *)
         if [ "$BAD_RESPONSE" -lt "$BAD_THRESHOLD" ]; then
               process_disc_type
               ejectdisc
         else
            printf "%s : Too many bad responses, checking stopped.\n" "$(date "+%d.%m.%Y %T")"
            debug_log "Too many bad responses, checking stopped."
            ejectdisc
            exit 1
         fi
         ;;
      esac
      sleep 1m # Wait 1 minute before checking for a new disc
   done
}

debug_log "Script start."
launcher_function
