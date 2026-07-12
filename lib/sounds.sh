#!/usr/bin/env bash
# Génération et lecture des sons.
#
# Pourquoi pré-mixer plutôt que régler le volume au moment de jouer ?
# Aucun player ne sait le faire sous WSL2 (cf. README, section « Impasses ») :
# SoundPlayer n'a pas de réglage de volume, MediaPlayer.Volume est ignoré, et
# ffplay ne sort aucun son. On grave donc le gain dans le .wav avec ffmpeg.
#
# Bonus : les .wav livrés avec Windows sont enregistrés très bas (crête à -20 dB,
# soit 20 dB de marge inexploitée). Les normaliser les rend enfin audibles.

AB_PEAK_TARGET=-0.4    # dBFS visé à 100% — sous 0 pour garder une marge anti-clipping

# événement -> .wav source Windows
cn_source_for() {
  case "$1" in
    needs-you) printf '/mnt/c/Windows/Media/Windows Exclamation.wav' ;;
    done)      printf '/mnt/c/Windows/Media/Windows Notify.wav' ;;
    *) die "événement inconnu : $1 (attendu: needs-you | done)" ;;
  esac
}

cn_events() { printf 'needs-you\ndone\n'; }

# Crête réelle d'un fichier, en dBFS.
cn_peak_db() {
  ffmpeg -nostdin -hide_banner -i "$1" -af volumedetect -f null /dev/null 2>&1 \
    | grep -oP 'max_volume: \K-?[0-9.]+'
}

# Génère les .wav au volume demandé (1..100).
cn_generate() {
  local vol="$1"
  cn_require ffmpeg
  [[ "$vol" =~ ^[0-9]+$ ]] && (( vol >= 1 && vol <= 100 )) \
    || die "volume: entier entre 1 et 100 (reçu: $vol)"

  local dir; dir="$(cn_sound_dir_wsl)"
  mkdir -p "$dir"

  local ev src peak gain
  while read -r ev; do
    src="$(cn_source_for "$ev")"
    [[ -f "$src" ]] || die "source introuvable : $src"
    peak="$(cn_peak_db "$src")"
    # (cible - crête) remonte à pleine échelle ; le terme en log applique le volume.
    gain="$(awk -v p="$peak" -v t="$AB_PEAK_TARGET" -v v="$vol" \
            'BEGIN { printf "%.2f", (t - p) + 20 * log(v / 100) / log(10) }')"
    ffmpeg -nostdin -y -loglevel error -i "$src" -filter:a "volume=${gain}dB" "$dir/$ev.wav"
    printf '  %-12s crête source %7s dB  ->  gain %+7s dB\n' "$ev.wav" "$peak" "$gain"
  done < <(cn_events)

  info "Sons générés à ${vol}% dans $(cn_sound_dir_win)"
}

# Joue un son. PlaySync() et pas Play() : Play() est asynchrone et le process
# PowerShell meurt avant que le son sorte.
cn_play() {
  local ev="$1"
  local win; win="$(cn_sound_dir_win)\\$ev.wav"
  powershell.exe -NoProfile -c \
    "(New-Object Media.SoundPlayer '$win').PlaySync()" >/dev/null 2>&1
}
