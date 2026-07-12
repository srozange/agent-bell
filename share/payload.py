#!/usr/bin/env python3
"""Transforme le JSON stdin d'un hook Claude Code en contenu de notification.

Sortie : 3 lignes sur stdout — titre, corps, attribution.
Code retour 10 : rien à notifier (le hook doit rester silencieux).

Schéma des payloads : https://code.claude.com/docs/en/hooks.md
Les champs sont tous optionnels côté défensif — un hook ne doit jamais planter
parce qu'une version de Claude Code a renommé une clé.
"""
import json
import os
import sys

BODY_MAX = 130  # au-delà, Windows tronque de toute façon

# Les 8 valeurs de notification_type. Seules celles qui BLOQUENT réellement la
# session méritent de te déranger — les autres sont du bruit : Claude enchaîne
# sans rien attendre de toi.
TITLES = {
    "permission_prompt":    "Permission demandée",
    "idle_prompt":          "Claude t'attend",
    "agent_needs_input":    "Un agent attend une réponse",
    "elicitation_dialog":   "Claude demande une précision",
    # -- ci-dessous : Claude n'attend rien, silencieux par défaut --
    "agent_completed":      "Un agent a terminé",
    "auth_success":         "Authentification réussie",
    "elicitation_complete": "Précision enregistrée",
    "elicitation_response": "Réponse enregistrée",
}

DEFAULT_TYPES = "permission_prompt,idle_prompt,agent_needs_input,elicitation_dialog"

# Le son et le toast sont deux canaux DISTINCTS. Élargir AB_NOTIFY_ON (jusqu'à
# 'all') ajoute des toasts, jamais des sons : le son reste réservé à ce qui mérite
# de te sortir de ce que tu fais. Tout le reste s'affiche en silence.
DEFAULT_SOUND = "permission_prompt,done"


def _parse(var, default, universe):
    raw = os.environ.get(var, "").strip() or default
    if raw == "all":
        return set(universe)
    if raw in ("none", "-"):
        return set()
    return {t.strip() for t in raw.split(",") if t.strip()}


def wanted_types():
    """Types qui déclenchent une notification (toast). Via AB_NOTIFY_ON."""
    return _parse("AB_NOTIFY_ON", DEFAULT_TYPES, TITLES)


def plays_sound(key):
    """Le son sonne-t-il pour cette clé ? Via AB_SOUND_ON, indépendant du toast.

    Clé = le notification_type, ou 'done' pour la fin de réponse. Un type inconnu
    sonne : il peut s'agir d'un nouveau blocage, et rater une permission coûte
    plus cher qu'un son de trop.
    """
    universe = set(TITLES) | {"done"}
    if key and key not in universe:
        return True
    return key in _parse("AB_SOUND_ON", DEFAULT_SOUND, universe)


def clip(text, limit=BODY_MAX):
    text = " ".join((text or "").split())  # aplatit les retours à la ligne
    return text if len(text) <= limit else text[: limit - 1].rstrip() + "…"


def main():
    event = sys.argv[1] if len(sys.argv) > 1 else "needs-you"

    try:
        raw = sys.stdin.read() if not sys.stdin.isatty() else ""
        data = json.loads(raw) if raw.strip() else {}
    except (json.JSONDecodeError, OSError):
        data = {}  # appelé à la main (agent-bell test) : on retombe sur les défauts

    project = os.path.basename(data.get("cwd", "") or "") or "claude"
    # clé de décision pour le son : le type précis côté Notification, 'done' au Stop
    key = "done" if event == "done" else data.get("notification_type", "")

    if event == "done":
        # Réponse terminée. Le corps est le début de ce que Claude vient de dire.
        if data.get("stop_hook_active"):
            sys.exit(10)  # déjà relancé par un stop hook précédent : ne pas re-notifier
        title = "Réponse terminée"
        body = clip(data.get("last_assistant_message", "")) or "Claude a fini."
        running = [t for t in data.get("background_tasks") or []
                   if t.get("status") not in ("completed", "failed")]
        n = len(running)
        extra = f" · {n} tâche{'s' if n > 1 else ''} en cours" if n else ""
        attribution = f"{project}{extra}"

    else:
        # Le hook Notification se déclenche sur 8 types, dont la moitié n'attend
        # rien de toi (auth_success, agent_completed…). On ne notifie que ceux qui
        # bloquent réellement la session : sinon ça sonne pour rien.
        ntype = data.get("notification_type", "")
        if ntype and ntype not in wanted_types():
            sys.exit(10)

        title = TITLES.get(ntype, "Claude a besoin de toi")
        body = clip(data.get("message", "")) or "Claude attend ta réponse."
        attribution = project

    print(title)
    print(body)
    print(attribution)
    print("1" if plays_sound(key) else "0")


if __name__ == "__main__":
    main()
