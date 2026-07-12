#!/usr/bin/env bash
# Écriture des hooks dans ~/.claude/settings.json.
#
# Les hooks appellent `agent-bell notify <event>` plutôt que d'embarquer une
# ligne de PowerShell : on peut ainsi changer le volume, couper les toasts ou
# corriger un bug sans jamais retoucher settings.json.
#
# Idempotent : les entrées sont marquées par AB_HOOK_TAG et remplacées, pas
# empilées. Les hooks tiers (Superterm…) ne sont jamais touchés.

# Écrit/supprime les hooks. cn_hooks_apply <install|uninstall>
cn_hooks_apply() {
  local mode="$1"
  local bin="$AB_ROOT/bin/agent-bell"

  [[ -f "$AB_SETTINGS" ]] || die "introuvable : $AB_SETTINGS"
  cp "$AB_SETTINGS" "$AB_SETTINGS.bak-agent-bell"

  AB_MODE="$mode" AB_BIN="$bin" AB_TAG="$AB_HOOK_TAG" AB_STOP="$AB_STOP_HOOK" \
  python3 - "$AB_SETTINGS" <<'PY'
import collections, json, os, sys

path  = sys.argv[1]
mode  = os.environ['AB_MODE']
bin_  = os.environ['AB_BIN']
tag   = os.environ['AB_TAG']
stop  = os.environ['AB_STOP'] == '1'

with open(path) as f:
    cfg = json.load(f, object_pairs_hook=collections.OrderedDict)

hooks = cfg.setdefault('hooks', collections.OrderedDict())
events = {'Notification': 'needs-you', 'Stop': 'done'}

# Marqueurs à purger : le nôtre, plus ceux de nos vies antérieures — le montage
# manuel d'avant le projet, et le nom d'avant le renommage en agent-bell. Sans ça
# les hooks coexistent et tout se déclenche en double.
LEGACY = ('# claude-sound-hook', '# claude-notif')
def ours(h):
    cmd = h.get('command', '')
    return tag in cmd or any(l in cmd for l in LEGACY)

# 1. purger nos entrées précédentes, en laissant les hooks tiers intacts
for ev in events:
    groups = hooks.get(ev, [])
    for g in groups:
        g['hooks'] = [h for h in g.get('hooks', []) if not ours(h)]
    hooks[ev] = [g for g in groups if g.get('hooks')]
    if not hooks[ev]:
        del hooks[ev]

# 2. réinstaller
if mode == 'install':
    for ev, name in events.items():
        if ev == 'Stop' and not stop:
            continue
        hooks.setdefault(ev, []).append(collections.OrderedDict([
            ('matcher', ''),
            ('hooks', [collections.OrderedDict([
                ('type', 'command'),
                # async: sinon Claude Code attend ~1 s le lancement de PowerShell
                ('async', True),
                ('command', f'{bin_} notify {name}  {tag}'),
            ])]),
        ]))

with open(path, 'w') as f:
    json.dump(cfg, f, indent=2, ensure_ascii=False)
    f.write('\n')

print(f'hooks {mode}és : ' + ', '.join(
    ev for ev in events if any(tag in h.get('command','')
    for g in hooks.get(ev, []) for h in g.get('hooks', []))) or 'aucun')
PY
}

cn_hooks_status() {
  [[ -f "$AB_SETTINGS" ]] || { echo "  settings.json absent"; return; }
  AB_TAG="$AB_HOOK_TAG" python3 - "$AB_SETTINGS" <<'PY'
import json, os, sys
tag = os.environ['AB_TAG']
cfg = json.load(open(sys.argv[1]))
found = False
for ev, groups in cfg.get('hooks', {}).items():
    for g in groups:
        for h in g.get('hooks', []):
            if tag in h.get('command', ''):
                found = True
                print(f"  {ev:<14} {h['command'].split(tag)[0].strip()}")
if not found:
    print("  aucun hook agent-bell installé (lance: agent-bell install)")
PY
}

# Délégation à Claude en mode non interactif, pour les réglages qui sortent du
# cadre des sous-commandes (matchers fins, autres événements, hooks composites).
# L'édition directe reste la voie par défaut : déterministe, hors-ligne, testable.
cn_ai_config() {
  local instruction="$*"
  [[ -n "$instruction" ]] || die "usage: agent-bell ai-config \"<instruction>\""
  cn_require claude

  info "Délégation à Claude (mode non interactif)…"
  info "Sauvegarde : $AB_SETTINGS.bak-agent-bell"
  cp "$AB_SETTINGS" "$AB_SETTINGS.bak-agent-bell"

  claude -p "Modifie $AB_SETTINGS pour répondre à cette demande : $instruction

Contraintes impératives :
- Le fichier doit rester du JSON valide. Vérifie-le avant de finir.
- Ne touche à AUCUN hook existant qui ne porte pas le marqueur '$AB_HOOK_TAG'
  (notamment les hooks Superterm).
- Les hooks de ce projet appellent '$AB_ROOT/bin/agent-bell notify <event>'
  et portent le marqueur '$AB_HOOK_TAG' en fin de commande.
- Événements disponibles pour 'notify' : needs-you, done.
- Garde 'async: true' sur ces hooks.
Résume en fin de réponse ce que tu as changé." \
    --allowedTools 'Read,Edit,Bash(python3:*)' || die "claude -p a échoué"

  info "Vérification du JSON…"
  python3 -c "import json,sys; json.load(open('$AB_SETTINGS'))" \
    || die "settings.json est corrompu — restaure avec: cp '$AB_SETTINGS.bak-agent-bell' '$AB_SETTINGS'"
  info "settings.json valide."
}
