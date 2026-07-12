#!/usr/bin/env bash
# Socle commun : config, chemins, helpers Windows.

set -euo pipefail

AB_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AB_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/agent-bell"
AB_CONFIG="$AB_CONFIG_DIR/config.env"
AB_SETTINGS="$HOME/.claude/settings.json"
AB_HOOK_TAG="# agent-bell"

# --- valeurs par défaut, écrasées par le fichier de config ---
AB_VOLUME=100          # 1..100, gravé dans le .wav (voir lib/sounds.sh)
AB_SOUND=1             # jouer un son
AB_TOAST=1             # afficher une notification Windows
AB_STOP_HOOK=1         # son/toast aussi à la fin de chaque réponse
AB_PERSIST=0           # le toast "besoin de toi" reste affiché jusqu'à interaction

# Types de notification qui te dérangent. Le hook Notification en émet 8, mais la
# moitié n'attend rien de toi (auth_success, agent_completed…) : Claude enchaîne.
# Par défaut on ne notifie que ce qui BLOQUE la session. 'all' pour tout avoir.
AB_NOTIFY_ON='permission_prompt,idle_prompt,agent_needs_input,elicitation_dialog'

# Ce qui SONNE. Canal distinct du toast : élargir AB_NOTIFY_ON (jusqu'à 'all')
# ajoute des toasts, jamais des sons. Le son reste réservé à ce qui mérite de te
# sortir de ce que tu fais ; le reste s'affiche en silence. 'none' pour tout muter.
AB_SOUND_ON='permission_prompt,done'

die() { printf 'agent-bell: %s\n' "$*" >&2; exit 1; }
info() { printf '%s\n' "$*"; }

cn_load_config() {
  # shellcheck disable=SC1090
  [[ -f "$AB_CONFIG" ]] && source "$AB_CONFIG"
  return 0
}

cn_save_config() {
  mkdir -p "$AB_CONFIG_DIR"
  cat > "$AB_CONFIG" <<EOF
# Config agent-bell — régénéré par 'agent-bell volume|toggle'
AB_VOLUME=$AB_VOLUME
AB_SOUND=$AB_SOUND
AB_TOAST=$AB_TOAST
AB_STOP_HOOK=$AB_STOP_HOOK
AB_PERSIST=$AB_PERSIST
AB_NOTIFY_ON='$AB_NOTIFY_ON'
AB_SOUND_ON='$AB_SOUND_ON'
EOF
}

# Exécute du PowerShell sur l'hôte Windows.
# Un script est copié dans le TEMP Windows plutôt que passé en -Command : les
# here-strings multi-lignes (XML du toast) ne survivent pas au passage par stdin.
cn_pwsh_file() {
  local script="$1"; shift
  local wintmp; wintmp="$(cn_win_temp)"
  local dest; dest="$(wslpath "$wintmp")/agent-bell-$(basename "$script")"
  cp "$script" "$dest"
  powershell.exe -NoProfile -File "$wintmp\\agent-bell-$(basename "$script")" "$@"
}

cn_win_temp() { powershell.exe -NoProfile -c '$env:TEMP' | tr -d '\r'; }

# Dossier des sons, côté Windows (SoundPlayer ne lit pas les chemins WSL).
cn_sound_dir_win() {
  printf '%s\\agent-bell\\sounds' "$(powershell.exe -NoProfile -c '$env:LOCALAPPDATA' | tr -d '\r')"
}

cn_sound_dir_wsl() {
  wslpath "$(cn_sound_dir_win)"
}

cn_require() {
  command -v "$1" >/dev/null || die "'$1' est requis mais introuvable."
}
