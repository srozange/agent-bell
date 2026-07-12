# agent-bell

Notifications **sonores** et **Windows natives** pour Claude Code, sous WSL2.
Un son audible et une notification quand Claude a besoin de toi — avec un volume
réellement réglable.

```bash
./bin/agent-bell install            # sons + hooks, volume 100%
./bin/agent-bell volume 30          # plus discret
./bin/agent-bell test               # vérifier
./bin/agent-bell doctor             # diagnostic
```

Redémarrer Claude Code après `install` : les hooks ne sont lus qu'au démarrage.

## Ce que ça branche

| Hook Claude Code | Déclencheur | Notification |
|---|---|---|
| `Notification` | Claude attend une permission ou une réponse | son + toast |
| `Stop` | fin de chaque réponse | son + toast |

Le hook `Stop` se déclenche à *chaque* tour. Trop bavard ? `install --no-stop`.

Les hooks appellent `agent-bell notify <event>` plutôt que d'embarquer une ligne
de PowerShell : changer le volume ou couper les toasts ne demande donc jamais de
retoucher `settings.json`, ni de redémarrer Claude Code.

## Ce que le toast affiche

Claude Code passe un payload JSON sur stdin du hook. `share/payload.py` en tire le
contenu de la notification, plutôt que d'afficher un texte générique :

| | Titre | Corps | Attribution |
|---|---|---|---|
| permission | Permission demandée | le message exact de Claude (`Bash(git push origin main)`) | projet |
| attente | Claude t'attend | `message` | projet |
| fin de tour | Réponse terminée | `last_assistant_message`, aplati et tronqué | projet · N tâches en cours |

`last_assistant_message` donne le texte de la réponse sans avoir à parser le
transcript (dont le format est interne et change entre versions).
`stop_hook_active` fait taire la notification quand Claude relance déjà après un
stop hook — sinon on notifie deux fois le même tour.

## Ne pas déranger quand Claude n'attend rien

Le hook `Notification` se déclenche sur **8** types, et seule la moitié demande
vraiment quelque chose. Les autres arrivent alors que **Claude enchaîne sans
t'attendre** : les notifier, c'est sonner dans le vide.

| notifié par défaut (la session est bloquée) | ignoré par défaut (Claude continue) |
|---|---|
| `permission_prompt` · `idle_prompt` | `auth_success` · `agent_completed` |
| `agent_needs_input` · `elicitation_dialog` | `elicitation_complete` · `elicitation_response` |

Réglable dans `~/.config/agent-bell/config.env` :

```bash
AB_NOTIFY_ON='permission_prompt'   # uniquement quand Claude demande une permission
AB_NOTIFY_ON='all'                 # tout, y compris ce qui n'attend rien de toi
```

Un `notification_type` inconnu (nouvelle version de Claude Code) **notifie quand
même** : mieux vaut une notification de trop qu'une permission manquée.

## Le son et le toast sont deux canaux distincts

C'est délibéré, et c'est le réglage qui compte le plus au quotidien : **élargir
les toasts n'élargit jamais les sons.** Un toast, on le voit du coin de l'œil ; un
son, ça t'arrache à ce que tu fais. Ils ne méritent donc pas le même seuil.

Par défaut, **seule une demande de permission sonne** (plus la fin de réponse).
Même avec `AB_NOTIFY_ON='all'`, tout le reste s'affiche **en silence**.

```bash
AB_SOUND_ON='permission_prompt,done'   # défaut
AB_SOUND_ON='permission_prompt'        # ne plus sonner en fin de réponse
AB_SOUND_ON='none'                     # tout en silence
AB_SOUND_ON='all'                      # sonner à chaque notification
```

La fin de chaque réponse (`Stop`) est encore un autre canal — coupe-la entièrement,
son *et* toast, avec `agent-bell toggle stop`.

Champs : [docs officielles des hooks](https://code.claude.com/docs/en/hooks.md).
Tout est lu défensivement : un renommage de clé dégrade le toast, il ne le casse pas.

`AB_PERSIST=1` dans la config fait rester le toast « permission » à l'écran jusqu'à
interaction (`scenario="reminder"`) — c'est justement le cas où la session est bloquée.

## Le volume est gravé dans le `.wav`

C'est le cœur du projet, et c'est contre-intuitif.

**Aucun player ne permet de régler le volume dans cet environnement.** Le seul qui
sorte réellement du son est `SoundPlayer`… et il n'a pas de réglage de volume. On
règle donc le volume **en amont**, dans le fichier : `ffmpeg` normalise chaque son
à sa crête maximale, puis applique le volume voulu. `SoundPlayer` joue le résultat.

Effet de bord bienvenu : les `.wav` livrés avec Windows sont enregistrés **très
bas** — crête à −20 dB, soit 20 dB de marge inexploitée. C'est la vraie cause du
son famélique qu'on obtient en les jouant tels quels. Une fois normalisés, c'est
enfin audible.

`volume 100` = le plus fort possible sans distorsion (crête à −0.4 dB).

## Impasses (testées, ne pas refaire)

1. **`MediaPlayer.Volume` ne fait rien.** C'est *le* candidat évident — la classe
   `System.Windows.Media.MediaPlayer` expose bien une propriété `.Volume` de 0.0 à
   1.0 — et elle joue le son. Mais le volume est ignoré, qu'on le règle avant
   `Open()`, après, ou même après `Play()`. Aucune différence entre 1.0 et 0.05.
2. **`ffplay` ne sort aucun son.** Il est installé, accepte `-volume`, et rend un
   exit 0 impeccable — mais la sortie audio WSLg/PulseAudio ne remonte pas jusqu'à
   l'hôte Windows. Idem pour tout player Linux.
3. **`[System.Media.SystemSounds]::Exclamation.Play()`** (recommandé par la plupart
   des articles) délègue au schéma sonore Windows. Si les événements pointent vers
   le même `.wav`, ou aucun, ça sort en code 0 **sans aucun son**.
4. **Toasts : pas besoin de BurntToast.** L'API WinRT native
   (`Windows.UI.Notifications`) suffit, à condition d'émettre au nom d'une
   application déjà connue de Windows — on emprunte l'AppUserModelID de PowerShell.
5. **Ne pas passer le texte du toast en argument de PowerShell.** PowerShell 5.1
   lit ses arguments (et les `.ps1`) en ANSI : « Permission demandée » devient
   « Permission demand?e ». Le texte transite donc par un fichier UTF-8, relu avec
   `[System.IO.File]::ReadAllLines(..., [System.Text.Encoding]::UTF8)`.
6. **Les colonnes `<group>`/`<subgroup>` du toast ne s'affichent pas.** Le parseur
   les accepte sans broncher, mais rien n'apparaît. S'en tenir aux 3 `<text>`
   (titre, corps, attribution).

**Corollaire qui vaut pour tout ce projet : un exit 0 ne prouve rien.** Les trois
impasses ci-dessus retournent toutes 0. Il faut écouter, et regarder.

## Détails qui comptent

- **`PlaySync()`, pas `Play()`** : `Play()` est asynchrone, le process PowerShell
  meurt avant que le son sorte.
- **`async: true`** sur les hooks, sinon Claude Code attend ~1 s le lancement de
  PowerShell à chaque notification.
- Le son sort sur la machine **Windows hôte**. Pour une surveillance à distance
  (Superterm sur mobile), passer par la notif navigateur.
- Les toasts sont émis en `audio silent` : le son est joué séparément, à volume
  maîtrisé.

## Modifier la config

`install`, `volume` et `toggle` éditent `~/.claude/settings.json` directement — de
façon **idempotente** : les entrées du projet portent le marqueur `# agent-bell`
et sont remplacées, jamais empilées. Les hooks tiers (Superterm…) ne sont pas
touchés. Une sauvegarde est écrite dans `settings.json.bak-agent-bell`.

Pour ce qui sort du cadre des sous-commandes (matchers fins, autres événements,
hooks composites), une porte de sortie délègue à Claude en mode non interactif :

```bash
./bin/agent-bell ai-config "ajoute un son sur SessionStart"
```

L'édition directe reste la voie par défaut : déterministe, hors-ligne, testable.
`ai-config` sauvegarde et revalide le JSON derrière Claude.

## Diagnostic

```bash
./bin/agent-bell doctor
```

Si le son reste faible alors que `status` affiche bien une crête à −0.4 dB : c'est
le **mixeur de volume Windows**. `powershell.exe` y a son propre curseur,
indépendant du volume général.

## Prérequis

WSL2 sur Windows • `ffmpeg` • `python3` • `powershell.exe` accessible depuis WSL.
