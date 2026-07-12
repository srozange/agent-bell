#!/usr/bin/env bash
# Notifications Windows natives (toasts).

# cn_toast <titre> <corps> <attribution> [persist]
#
# Le texte passe par un fichier UTF-8, pas par les arguments : PowerShell 5.1 lit
# ses arguments en ANSI et « Permission demandée » y devient « Permission demand?e ».
cn_toast() {
  local title="$1" body="$2" attr="$3" persist="${4:-0}"

  local wintmp; wintmp="$(cn_win_temp)"
  # nom unique : deux notifications peuvent se déclencher en même temps
  local name="agent-bell-toast-$$.txt"
  printf '%s\n%s\n%s\n' "$title" "$body" "$attr" > "$(wslpath "$wintmp")/$name"

  local args=(-ContentFile "$wintmp\\$name")
  (( persist == 1 )) && args+=(-Persist)
  cn_pwsh_file "$AB_ROOT/share/toast.ps1" "${args[@]}" >/dev/null 2>&1

  rm -f "$(wslpath "$wintmp")/$name"
}

# Les toasts peuvent être désactivés globalement, ou l'assistant de concentration
# peut les avaler silencieusement. Rien de tout ça ne remonte via un code retour :
# on interroge donc le registre.
cn_toast_status() {
  powershell.exe -NoProfile -c '
    $p = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\PushNotifications"
    $t = (Get-ItemProperty -Path $p -Name ToastEnabled -EA SilentlyContinue).ToastEnabled
    if ($t -eq 0) { "toasts DESACTIVES globalement (Parametres > Systeme > Notifications)" }
    else { "toasts actifs" }
    $app = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Notifications\Settings\{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe"
    $l = (Get-ItemProperty -Path $app -Name LastNotificationAddedTime -EA SilentlyContinue).LastNotificationAddedTime
    if ($l) { "dernier toast delivre : " + [DateTime]::FromFileTime($l).ToString("yyyy-MM-dd HH:mm:ss") }
    else { "aucun toast delivre pour l instant" }
  ' 2>/dev/null | tr -d '\r'
}
