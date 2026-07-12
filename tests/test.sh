#!/usr/bin/env bash
# Tests non interactifs. Ne valident pas que le son SORT (seule l'oreille le peut,
# cf. README « un exit 0 ne prouve rien ») mais que la chaîne est cohérente :
# génération, niveaux, idempotence des hooks, non-régression sur les hooks tiers.

set -uo pipefail
CN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/agent-bell"
SETTINGS="$HOME/.claude/settings.json"
pass=0; fail=0

check() { # check <libellé> <commande...>  — attend un succès
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then printf '  ok    %s\n' "$label"; ((pass++))
  else printf '  FAIL  %s\n' "$label"; ((fail++)); fi
}

refute() { # refute <libellé> <commande...>  — attend un échec
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then printf '  FAIL  %s (a réussi alors qu'\''un échec était attendu)\n' "$label"; ((fail++))
  else printf '  ok    %s\n' "$label"; ((pass++)); fi
}

echo "== CLI =="
check  "--help répond"                "$CN" --help
refute "commande inconnue rejetée"    "$CN" pouet
refute "volume hors bornes rejeté"    "$CN" volume 200
refute "volume non numérique rejeté"  "$CN" volume abc
refute "notify sans événement rejeté" "$CN" notify
refute "événement inconnu rejeté"     "$CN" notify pouet

echo "== Génération =="
check "volume 100 génère"        "$CN" volume 100
peak() { ffmpeg -hide_banner -i "$1" -af volumedetect -f null /dev/null 2>&1 \
         | grep -oP 'max_volume: \K-?[0-9.]+'; }
DIR="$(wslpath "$(powershell.exe -NoProfile -c '$env:LOCALAPPDATA' | tr -d '\r')\\agent-bell\\sounds")"
for ev in needs-you done; do
  check "$ev.wav existe" test -f "$DIR/$ev.wav"
  p="$(peak "$DIR/$ev.wav" 2>/dev/null || echo 99)"
  # à 100%, la crête doit être calée sur la cible -0.4 dB
  check "$ev.wav crête ≈ -0.4 dB (mesuré: $p)" \
    awk -v p="$p" 'BEGIN { exit !(p > -1.0 && p < 0) }'
done
check "volume 30 abaisse la crête" bash -c "
  '$CN' volume 30 >/dev/null
  p=\$(ffmpeg -hide_banner -i '$DIR/needs-you.wav' -af volumedetect -f null /dev/null 2>&1 \
      | grep -oP 'max_volume: \K-?[0-9.]+')
  awk -v p=\"\$p\" 'BEGIN { exit !(p < -8) }'"
"$CN" volume 100 >/dev/null 2>&1

echo "== Payload des hooks =="
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

check "permission_prompt -> titre dédié" bash -c \
  "pay() { printf '%s' \"\$2\" | python3 '$ROOT/share/payload.py' \"\$1\"; }
   pay needs-you '{\"notification_type\":\"permission_prompt\",\"message\":\"use Bash\"}' \
     | head -1 | grep -q 'Permission demandée'"
check "idle_prompt -> titre dédié" bash -c \
  "printf '%s' '{\"notification_type\":\"idle_prompt\"}' | python3 '$ROOT/share/payload.py' needs-you \
     | head -1 | grep -q \"t'attend\""
check "le message de Claude est repris" bash -c \
  "printf '%s' '{\"message\":\"use Bash(git push)\"}' | python3 '$ROOT/share/payload.py' needs-you \
     | sed -n 2p | grep -q 'git push'"
check "le projet est extrait du cwd" bash -c \
  "printf '%s' '{\"cwd\":\"/home/x/mon-projet\"}' | python3 '$ROOT/share/payload.py' needs-you \
     | sed -n 3p | grep -q 'mon-projet'"
check "Stop reprend last_assistant_message" bash -c \
  "printf '%s' '{\"last_assistant_message\":\"bug corrigé\"}' | python3 '$ROOT/share/payload.py' done \
     | sed -n 2p | grep -q 'bug corrigé'"
check "Stop compte les tâches en cours" bash -c \
  "printf '%s' '{\"background_tasks\":[{\"status\":\"running\"},{\"status\":\"completed\"}]}' \
     | python3 '$ROOT/share/payload.py' done | sed -n 3p | grep -q '1 tâche en cours'"
check "corps long tronqué (pas de toast illisible)" bash -c \
  "long=\$(printf 'a%.0s' {1..400})
   printf '%s' \"{\\\"message\\\":\\\"\$long\\\"}\" | python3 '$ROOT/share/payload.py' needs-you \
     | sed -n 2p | awk '{ exit !(length(\$0) <= 130) }'"
refute "stop_hook_active -> silencieux (rc 10)" bash -c \
  "printf '%s' '{\"stop_hook_active\":true}' | python3 '$ROOT/share/payload.py' done"

echo "== Filtrage: ne pas déranger quand Claude n'attend rien =="
ptype() { printf '%s' "{\"notification_type\":\"$1\",\"message\":\"m\"}" \
          | python3 "$ROOT/share/payload.py" needs-you; }
for ty in permission_prompt idle_prompt agent_needs_input elicitation_dialog; do
  check  "$ty notifie (Claude est bloqué)" ptype "$ty"
done
for ty in auth_success agent_completed elicitation_complete elicitation_response; do
  refute "$ty silencieux (Claude enchaîne)" ptype "$ty"
done
check  "AB_NOTIFY_ON=all rétablit agent_completed" bash -c \
  "AB_NOTIFY_ON=all printf '%s' '{\"notification_type\":\"agent_completed\"}' \
     | AB_NOTIFY_ON=all python3 '$ROOT/share/payload.py' needs-you"
refute "AB_NOTIFY_ON restreint fait taire idle_prompt" bash -c \
  "printf '%s' '{\"notification_type\":\"idle_prompt\"}' \
     | AB_NOTIFY_ON=permission_prompt python3 '$ROOT/share/payload.py' needs-you"
check  "type absent -> notifie quand même (repli prudent)" bash -c \
  "printf '%s' '{\"message\":\"m\"}' | python3 '$ROOT/share/payload.py' needs-you"

echo "== Son: canal distinct du toast =="
# 4e ligne de payload.py : 1 = ça sonne, 0 = toast silencieux.
check  "permission_prompt sonne"          bash -c "[ \"\$(printf '%s' '{\"notification_type\":\"permission_prompt\"}' | python3 '$ROOT/share/payload.py' needs-you | sed -n 4p)\" = 1 ]"
check  "idle_prompt ne sonne pas"         bash -c "[ \"\$(printf '%s' '{\"notification_type\":\"idle_prompt\"}' | python3 '$ROOT/share/payload.py' needs-you | sed -n 4p)\" = 0 ]"
check  "fin de réponse sonne"             bash -c "[ \"\$(printf '{}' | python3 '$ROOT/share/payload.py' done | sed -n 4p)\" = 1 ]"
# le cœur de la demande : élargir les toasts n'élargit pas les sons
check  "NOTIFY_ON=all: permission sonne"  bash -c "[ \"\$(printf '%s' '{\"notification_type\":\"permission_prompt\"}' | AB_NOTIFY_ON=all python3 '$ROOT/share/payload.py' needs-you | sed -n 4p)\" = 1 ]"
for ty in idle_prompt auth_success agent_completed elicitation_complete elicitation_response; do
  check "NOTIFY_ON=all: $ty reste muet" bash -c \
    "[ \"\$(printf '%s' '{\"notification_type\":\"$ty\"}' | AB_NOTIFY_ON=all python3 '$ROOT/share/payload.py' needs-you | sed -n 4p)\" = 0 ]"
done
check  "SOUND_ON=none mute tout"          bash -c "[ \"\$(printf '%s' '{\"notification_type\":\"permission_prompt\"}' | AB_SOUND_ON=none python3 '$ROOT/share/payload.py' needs-you | sed -n 4p)\" = 0 ]"
check  "SOUND_ON=all fait tout sonner"    bash -c "[ \"\$(printf '%s' '{\"notification_type\":\"auth_success\"}' | AB_NOTIFY_ON=all AB_SOUND_ON=all python3 '$ROOT/share/payload.py' needs-you | sed -n 4p)\" = 1 ]"
check "JSON corrompu -> repli, pas de crash" bash -c \
  "printf '%s' 'pas du json{{' | python3 '$ROOT/share/payload.py' needs-you | head -1 | grep -q Claude"
check "stdin vide -> repli, pas de crash" bash -c \
  "printf '' | python3 '$ROOT/share/payload.py' needs-you | head -1 | grep -q Claude"

echo "== Hooks =="
# Compte les hooks portant (ou non) notre marqueur, dans settings.json.
count_hooks() { python3 - "$SETTINGS" "$1" <<'PY'
import json, sys
cfg  = json.load(open(sys.argv[1]))
mine = sys.argv[2] == 'ours'
print(sum(1 for gs in cfg.get('hooks', {}).values() for g in gs
          for h in g.get('hooks', [])
          if ('# agent-bell' in h.get('command', '')) == mine))
PY
}
count_ours()  { count_hooks ours; }
count_third() { count_hooks third; }

before_third="$(count_third)"

check "install écrit les hooks"   "$CN" install
check "JSON valide après install" python3 -c "import json;json.load(open('$SETTINGS'))"
check "les 2 hooks sont là"       test "$(count_ours)" = "2"

n1="$(count_ours)"; "$CN" install >/dev/null 2>&1; n2="$(count_ours)"
check "install idempotent (pas d'empilement: $n1 -> $n2)" test "$n1" = "$n2"
check "hooks tiers préservés ($before_third -> $(count_third))" \
      test "$before_third" = "$(count_third)"

"$CN" uninstall >/dev/null 2>&1
check "uninstall retire nos hooks"             test "$(count_ours)" = "0"
check "hooks tiers intacts après uninstall"    test "$(count_third)" = "$before_third"

# Migration. Deux vies antérieures laissent des hooks qui feraient tout sonner en
# double : le montage manuel d'avant le projet ('# claude-sound-hook') et le nom
# d'avant le renommage en agent-bell ('# claude-notif'). install doit purger les deux.
for legacy in claude-sound-hook claude-notif; do
  "$CN" install >/dev/null 2>&1
  LEGACY="$legacy" python3 - "$SETTINGS" <<'PY'
import collections, json, os, sys
tag = os.environ['LEGACY']
cfg = json.load(open(sys.argv[1]), object_pairs_hook=collections.OrderedDict)
cfg['hooks'].setdefault('Notification', []).append(collections.OrderedDict([
    ('matcher', ''),
    ('hooks', [{'type': 'command', 'async': True,
                'command': f"powershell.exe -c 'legacy'  # {tag}"}]),
]))
json.dump(cfg, open(sys.argv[1], 'w'), indent=2, ensure_ascii=False)
PY
  n_legacy() { grep -c "# $legacy" "$SETTINGS" || true; }
  check "hook '$legacy' injecté pour le test" test "$(n_legacy)" -ge 1
  "$CN" install >/dev/null 2>&1
  check "install purge '$legacy' (sinon tout sonne en double)" test "$(n_legacy)" = "0"
  check "hooks tiers intacts après migration depuis '$legacy'" \
        test "$(count_third)" = "$before_third"
done

"$CN" install >/dev/null 2>&1   # remettre en état

printf '\n%d ok, %d échec(s)\n' "$pass" "$fail"
exit $(( fail > 0 ))
