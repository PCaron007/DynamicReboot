# config.json — Référence des options

Ce fichier configure les deux scripts de la remédiation Intune :

- `Detect_Reboot.ps1` (détection) ;
- `Remediate_Reboot_Toast.ps1` (remédiation et toast).

Les postes le téléchargent à chaque exécution depuis :

```
https://raw.githubusercontent.com/PCaron007/DynamicReboot/refs/heads/main/production/config.json
```

---

## Exemple complet

```json
{
  "HeureRedemarrage": 23,
  "MaxUptimeDays": 3,
  "PlageDebut": "08:00",
  "PlageFin": "16:00",
  "VerifierMaj": true,
  "LogoUrl": "https://raw.githubusercontent.com/PCaron007/DynamicReboot/refs/heads/main/production/logo.png",
  "TitreFR": "Redémarrage automatique à {HEURE}",
  "TitreEN": "Automatic restart at {HEURE}",
  "MessageFR": "{RAISON} Votre poste redémarrera automatiquement à {HEURE}. Enregistrez votre travail avant cette heure.",
  "MessageEN": "{RAISON} Your computer will restart automatically at {HEURE}. Please save your work before then.",
  "RaisonMajFR": "Des mises à jour nécessitant un redémarrage sont en attente.",
  "RaisonMajEN": "Updates requiring a restart are pending.",
  "RaisonUptimeFR": "Ce poste n'a pas été redémarré depuis {JOURS} jours.",
  "RaisonUptimeEN": "This computer has not been restarted for {JOURS} days."
}
```

---

## Résumé

| Option | Type | Exemple | Utilisée par |
|---|---|---|---|
| `HeureRedemarrage` | Nombre entier | `23` | Remédiation |
| `MaxUptimeDays` | Nombre entier | `3` | Détection et remédiation |
| `PlageDebut` | Texte `HH:mm` | `"08:00"` | Détection |
| `PlageFin` | Texte `HH:mm` | `"16:00"` | Détection |
| `VerifierMaj` | `true` / `false` | `true` | Détection et remédiation |
| `LogoUrl` | Adresse web | `"https://..."` | Remédiation |
| `TitreFR` / `TitreEN` | Texte | | Remédiation (toast) |
| `MessageFR` / `MessageEN` | Texte | | Remédiation (toast) |
| `RaisonMajFR` / `RaisonMajEN` | Texte | | Remédiation (toast) |
| `RaisonUptimeFR` / `RaisonUptimeEN` | Texte | | Remédiation (toast) |

---

## Options de fonctionnement

### `HeureRedemarrage`

Heure à laquelle le poste redémarre automatiquement.

- **Valeurs** : nombre entier de `0` à `23` (heure pile). Pas de guillemets.
- **Exemple** : `23` = redémarrage à 23 h 00.
- Si l'heure est déjà passée au moment de la remédiation, le redémarrage est planifié pour le lendemain à la même heure.
- Si le poste redémarre de lui-même avant cette heure, la tâche ne fait rien.
- **Valeur invalide** : remplacée par `23`, avec un avertissement dans le journal.

### `MaxUptimeDays`

Nombre de jours d'uptime (temps écoulé depuis le dernier démarrage) à partir duquel un redémarrage est requis.

- **Valeurs** : nombre entier, `1` ou plus. Pas de guillemets.
- **Exemple** : `3` = redémarrage requis dès que le poste est allumé depuis 3 jours ou plus.
- La détection l'utilise pour décider si le poste doit redémarrer ; la remédiation l'utilise pour choisir la raison affichée dans le toast.
- **Valeur invalide** : remplacée par `3`, avec un avertissement.

### `PlageDebut` et `PlageFin`

Plage horaire pendant laquelle la détection vérifie le poste.

- **Valeurs** : heure au format `HH:mm` sur 24 heures, entre guillemets. Ex. `"08:00"`, `"16:30"`.
- **Pendant la plage** : la détection vérifie l'uptime et les mises à jour normalement.
- **Hors de la plage** : la détection déclare le poste conforme sans rien vérifier. La remédiation ne s'exécute pas : aucun toast, aucune planification.
- `PlageFin` est exclue : avec `"16:00"`, la vérification s'arrête à 16 h 00 pile.
- **Plage qui traverse minuit** : acceptée. Ex. `"22:00"` à `"06:00"`.
- **Toute la journée** : `"00:00"` à `"23:59"`.
- **Valeur invalide** (ex. `"8h"`, `"25:00"`) : la vérification se fait à toute heure, avec un avertissement.
- La plage s'applique tous les jours, fins de semaine comprises.

> La remédiation Intune doit être planifiée **toutes les heures** pour que la plage soit utile.

### `VerifierMaj`

Active ou désactive la vérification des mises à jour Windows en attente.

- **Valeurs** : `true` ou `false`, sans guillemets.
- **`true`** : un redémarrage est requis si une mise à jour attend un redémarrage **ou** si l'uptime atteint `MaxUptimeDays`. Le module PowerShell `PSWindowsUpdate` est installé automatiquement s'il est absent.
- **`false`** : seul l'uptime compte. Le module n'est ni installé ni utilisé, et le toast ne mentionne jamais les mises à jour.

### `LogoUrl`

Adresse de l'image affichée dans le toast.

- **Valeurs** : adresse web publique commençant par `https://`, pointant vers une image **PNG**.
- Utiliser l'adresse **« raw »** du fichier (`https://raw.githubusercontent.com/...`), pas l'adresse de la page GitHub (`https://github.com/.../blob/...`). Sinon le script télécharge une page web, la rejette et garde l'ancien logo.
- Recommandé : PNG carré à fond transparent, environ 128 × 128 pixels.
- **Pour changer de logo** : remplacer `logo.png` dans le dépôt, ou téléverser une nouvelle image et modifier cette adresse.
- Le logo est téléchargé seulement s'il a changé.

---

## Textes du toast

Le toast s'affiche en **français** si Windows est en français, sinon en **anglais**. Chaque texte existe donc en deux versions : `FR` et `EN`.

### `TitreFR` / `TitreEN`

Titre du toast, en gras sur la première ligne. Garder court (une ligne).

### `MessageFR` / `MessageEN`

Texte principal du toast. Contient normalement `{RAISON}` et `{HEURE}`.

### `RaisonMajFR` / `RaisonMajEN`

Phrase utilisée à la place de `{RAISON}` quand une mise à jour Windows attend un redémarrage. Jamais utilisée si `VerifierMaj` vaut `false`.

### `RaisonUptimeFR` / `RaisonUptimeEN`

Phrase utilisée à la place de `{RAISON}` quand l'uptime atteint `MaxUptimeDays`. Contient normalement `{JOURS}`.

Si les deux raisons s'appliquent en même temps, les deux phrases sont affichées l'une à la suite de l'autre.

### Variables utilisables dans tous les textes

| Variable | Remplacée par | Exemple |
|---|---|---|
| `{HEURE}` | Heure du redémarrage | `23:00` |
| `{JOURS}` | Jours écoulés depuis le dernier redémarrage, arrondis au jour le plus proche | `4` |
| `{RAISON}` | La ou les phrases `RaisonMaj…` / `RaisonUptime…` applicables | `Ce poste n'a pas été redémarré depuis 4 jours.` |

### Résultat affiché (exemple)

> **Redémarrage automatique à 23:00**
> Ce poste n'a pas été redémarré depuis 4 jours. Votre poste redémarrera automatiquement à 23:00. Enregistrez votre travail avant cette heure.

---

## Règles de modification

1. **Toutes les options sont obligatoires.** S'il en manque une, ou si le JSON est mal formé, la remédiation ignore la nouvelle version et garde la copie précédente du poste. Le journal indique la cause.
2. **Enregistrer en UTF-8**, sinon les accents s'affichent mal.
3. **Respecter la syntaxe JSON** :
   - une virgule après chaque ligne, **sauf la dernière** ;
   - le texte entre guillemets droits `"` ;
   - nombres et `true` / `false` **sans** guillemets ;
   - un guillemet dans un texte s'écrit `\"`.
4. **Délai de prise en compte** :
   - GitHub garde le fichier en cache environ **5 minutes** ;
   - les postes lisent le fichier à la prochaine exécution de la remédiation Intune ;
   - un texte modifié apparaît au prochain toast, donc **au plus tard le lendemain** pour un usager qui a déjà vu le toast du jour.
5. **Vérifier avant de publier** : coller le contenu dans un validateur JSON, ou dans PowerShell :

```powershell
Get-Content .\config.json -Raw -Encoding UTF8 | ConvertFrom-Json
```

Aucune erreur = syntaxe valide.

---

## Erreurs fréquentes

| Erreur | Conséquence | Correction |
|---|---|---|
| Virgule après la dernière option | JSON invalide, ancienne config conservée | Retirer la virgule |
| `"HeureRedemarrage": "23"` | Accepté, mais à éviter | Écrire `23` sans guillemets |
| `"VerifierMaj": "non"` | Vérification gardée active | Écrire `false` sans guillemets |
| `"PlageDebut": "8:00"` | Plage ignorée, vérification à toute heure | Écrire `"08:00"` |
| `LogoUrl` vers `github.com/.../blob/...` | Logo rejeté, ancien logo conservé | Utiliser l'adresse `raw.githubusercontent.com` |
| Option supprimée ou renommée | Ancienne config conservée | Remettre l'option avec son nom exact (majuscules comprises) |
