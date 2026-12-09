# DynamicReboot

Redémarrage conditionnel des postes Windows gérés par Microsoft Intune, avec un avis à l'usager sous forme de notification Windows (toast).

Ce dépôt héberge la **configuration** (`config.json`) et le **logo** (`logo.png`) lus par les postes. Pour changer un texte, l'heure de redémarrage ou le logo, il suffit de modifier ces fichiers ici : rien à redéployer dans Intune.

---

## Fonctionnement

La solution est une **remédiation Intune** composée de deux scripts :

| Script | Rôle |
|---|---|
| `Detect_Reboot.ps1` | Détecte si le poste doit redémarrer (uptime de 3 jours ou plus, ou mises à jour Windows en attente d'un redémarrage). |
| `Remediate_Reboot_Toast.ps1` | Planifie le redémarrage et avertit l'usager. |

Lorsque le poste doit redémarrer, la remédiation :

1. **Télécharge** `config.json` et `logo.png` depuis ce dépôt et les compare aux copies du poste. S'ils diffèrent, les copies locales sont remplacées.
2. **Planifie une tâche SYSTEM** qui redémarre le poste à l'heure prévue (23 h par défaut).
   - Si le poste a déjà redémarré avant cette heure, la tâche ne fait rien.
   - Si le poste est en veille, la tâche le réveille pour redémarrer.
   - Si le poste était éteint à l'heure prévue, il ne redémarre pas le lendemain matin.
3. **Affiche un toast** à l'usager connecté, en français ou en anglais selon la langue de Windows, avec un seul bouton **OK**.
   - Au maximum **un toast par jour par usager**, pour ne pas déranger.
   - Le redémarrage est planifié automatiquement : l'usager n'a aucune action à faire.

Si GitHub est injoignable, le script utilise les dernières copies gardées sur le poste.

---

## Fichiers de ce dépôt

| Fichier | Description |
|---|---|
| `config.json` | Heure de redémarrage et textes du toast (FR / EN). |
| `logo.png` | Logo affiché dans le toast (PNG, fond transparent, 128 × 128 recommandé). |

Les postes lisent les fichiers à l'adresse :

```
[https://raw.githubusercontent.com/PCaron007/DynamicReboot/main/config.json](https://raw.githubusercontent.com/PCaron007/DynamicReboot/refs/heads/main/production/config.json)
[https://raw.githubusercontent.com/PCaron007/DynamicReboot/main/](https://raw.githubusercontent.com/PCaron007/DynamicReboot/refs/heads/main/production/logo.png)
```

> Le dépôt doit rester **public** pour que les postes puissent lire les fichiers sans authentification. N'y déposez rien de confidentiel.

---

## Configuration (`config.json`)

```json
{
  "HeureRedemarrage": 23,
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

| Champ | Description |
|---|---|
| `HeureRedemarrage` | Heure du redémarrage, de 0 à 23. Une valeur invalide est remplacée par 23. |
| `TitreFR` / `TitreEN` | Titre du toast. |
| `MessageFR` / `MessageEN` | Texte du toast. |
| `RaisonMajFR` / `RaisonMajEN` | Raison affichée quand des mises à jour attendent un redémarrage. |
| `RaisonUptimeFR` / `RaisonUptimeEN` | Raison affichée quand le poste est allumé depuis trop longtemps. |

### Variables utilisables dans les textes

| Variable | Remplacée par |
|---|---|
| `{HEURE}` | Heure du redémarrage, ex. `23:00` |
| `{RAISON}` | La raison détectée (`RaisonMaj…` ou `RaisonUptime…`) |
| `{JOURS}` | Nombre de jours depuis le dernier redémarrage, arrondi vers le bas |

### Règles importantes

- **Tous les champs sont obligatoires.** S'il en manque un, ou si le JSON est mal formé, les postes ignorent la nouvelle version et gardent la précédente.
- **Enregistrez le fichier en UTF-8** pour que les accents s'affichent correctement.
- GitHub garde les fichiers en cache **environ 5 minutes** : une modification peut prendre quelques minutes avant d'être lue par les postes.
- Un texte modifié s'affiche au prochain toast, donc **au plus tard le lendemain** pour un usager qui a déjà vu le toast du jour.

---

## Déploiement dans Intune

**Appareils > Scripts et corrections (Remédiations) > Créer**

| Paramètre | Valeur |
|---|---|
| Script de détection | `Detect_Reboot.ps1` |
| Script de correction | `Remediate_Reboot_Toast.ps1` |
| Exécuter avec les informations d'identification de l'utilisateur connecté | **Non** (le script doit tourner en SYSTEM) |
| Appliquer la vérification de la signature du script | Non |
| Exécuter le script dans PowerShell 64 bits | Oui |

Assigner à un groupe d'appareils et choisir la fréquence d'exécution (ex. toutes les heures ou une fois par jour). La limite d'un toast par jour est gérée par le script.

---

## Tests sur un poste

Ouvrir PowerShell **en tant qu'administrateur** (ou en SYSTEM, ex. `psexec -s`) :

```powershell
# Affiche le toast sans planifier de redémarrage
.\Remediate_Reboot_Toast.ps1 -Test

# Ignore la limite d'un toast par jour
.\Remediate_Reboot_Toast.ps1 -Force
```

Le mode `-Test` ne compte pas dans la limite quotidienne.

---

## Fichiers créés sur les postes

| Emplacement | Contenu |
|---|---|
| `C:\ProgramData\STFE\AvisDRIC\` | Copies locales de `config.json` et `logo.png`, scripts internes. Accès en lecture seule pour les usagers. |
| `C:\STFE-logs\AvisDRIC.log` | Journal des exécutions. |
| `HKLM:\SOFTWARE\STFE\AvisDRIC` | État (date du dernier toast par usager, référence de démarrage). |
| Tâche planifiée `STFE_AvisDRIC_Redemarrage` | Redémarrage à l'heure prévue. |

---

## Dépannage

| Message dans le journal | Cause probable |
|---|---|
| `Telechargement impossible` | Pas d'accès Internet, proxy qui bloque le compte SYSTEM, ou dépôt privé. |
| `Config GitHub invalide (JSON)` | Erreur de syntaxe dans `config.json` (virgule, guillemet). |
| `Config GitHub incomplete, champs manquants` | Un champ a été supprimé ou renommé. |
| `Le fichier telecharge n'est pas un PNG` | `logo.png` n'est pas une image PNG valide. |
| `Toast deja affiche aujourd'hui` | Comportement normal : un toast par jour par usager. |
| `Ce script doit etre lance en SYSTEM...` | Le script a été lancé dans une console sans droits d'administrateur. |

Le toast peut être masqué si l'usager a activé le mode **Ne pas déranger** de Windows ; il reste alors disponible dans le centre de notifications.

---

Cégep de Saint-Félicien
