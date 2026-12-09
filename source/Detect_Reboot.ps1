# ==========================================================
# DETECTION - Redemarrage conditionnel
# Exit 0 = Conforme (pas de redemarrage necessaire)
# Exit 1 = Non-conforme (redemarrage requis -> remediation)
#
# Colonnes Intune :
#  - Sortie de detection  : toutes les lignes ; la DERNIERE ligne est un resume
#                           (etat, uptime, seuil, raisons ou heure prevue).
#  - Erreur de detection  : les vraies erreurs (aussi ecrites dans la sortie).
# ==========================================================

# Ecrit une erreur dans la sortie ET dans la colonne "Erreur" d'Intune (stderr)
function Write-Erreur {
    param([string]$Texte)
    Write-Output "ERREUR - $Texte"
    [Console]::Error.WriteLine("ERREUR - $Texte")
}

# ---------------- CONFIGURATION ----------------
# MaxUptimeDays est lu dans config.json (meme fichier que Remediate_Reboot_Toast.ps1) :
#   1. GitHub  2. copie locale laissee par la remediation  3. valeur par defaut
$UrlConfig     = "https://raw.githubusercontent.com/PCaron007/DynamicReboot/refs/heads/main/production/config.json"
$ConfigLocale  = "C:\ProgramData\STFE\AvisDRIC\config.json"
$MaxUptimeDays = 4
$Source        = "valeur par defaut"

$Cfg = $null
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("Cache-Control", "no-cache")
    $texte = [System.Text.Encoding]::UTF8.GetString($wc.DownloadData($UrlConfig)).TrimStart([char]0xFEFF)
    $wc.Dispose()
    $Cfg = $texte | ConvertFrom-Json -ErrorAction Stop
    $Source = "GitHub"
} catch {
    Write-Output "AVERTISSEMENT - config.json GitHub illisible : $($_.Exception.Message)"
    if (Test-Path $ConfigLocale) {
        try {
            $Cfg = [System.IO.File]::ReadAllText($ConfigLocale) | ConvertFrom-Json -ErrorAction Stop
            $Source = "copie locale"
        } catch {}
    }
}

$valeur = if ($Cfg) { $Cfg.MaxUptimeDays -as [int] } else { $null }
if ($null -ne $valeur -and $valeur -ge 1) {
    $MaxUptimeDays = $valeur
} else {
    if ($Cfg) { Write-Erreur "MaxUptimeDays invalide ('$($Cfg.MaxUptimeDays)') dans la config ($Source), 3 jours utilises." }
    $Source = "valeur par defaut"
}
Write-Output "Seuil d'uptime : $MaxUptimeDays jours ($Source)"

# ---------------- PLAGE HORAIRE ----------------
# En dehors de la plage PlageDebut-PlageFin (config.json), le poste est declare conforme
# sans verification : la remediation ne s'execute pas et aucun toast n'est affiche.
# Plage absente ou invalide -> verification a toute heure.
$PlageDebut = if ($Cfg) { [string]$Cfg.PlageDebut } else { "" }
$PlageFin   = if ($Cfg) { [string]$Cfg.PlageFin } else { "" }
$debut = $null; $fin = $null
try {
    $inv   = [System.Globalization.CultureInfo]::InvariantCulture
    $debut = [datetime]::ParseExact($PlageDebut, "HH:mm", $inv).TimeOfDay
    $fin   = [datetime]::ParseExact($PlageFin, "HH:mm", $inv).TimeOfDay
} catch {
    if ($Cfg) { Write-Erreur "Plage horaire invalide ('$PlageDebut' a '$PlageFin'), format attendu HH:mm. Verification a toute heure." }
}

if ($null -ne $debut -and $null -ne $fin) {
    $maintenant = (Get-Date).TimeOfDay
    if ($debut -le $fin) {
        $dansPlage = ($maintenant -ge $debut -and $maintenant -lt $fin)
    } else {
        # Plage qui traverse minuit, ex. 22:00 a 06:00
        $dansPlage = ($maintenant -ge $debut -or $maintenant -lt $fin)
    }
    if (-not $dansPlage) {
        Write-Output "CONFORME - Hors plage horaire ($PlageDebut a $PlageFin), aucune verification. Seuil : $MaxUptimeDays j ($Source)."
        exit 0
    }
    Write-Output "Plage horaire : $PlageDebut a $PlageFin (en cours)"
}

# ---------------- UPTIME ----------------
try {
    $LastBootTime = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
    $Uptime = (Get-Date) - $LastBootTime
    $UptimeDays = [math]::Round($Uptime.TotalDays, 1)
    Write-Output "Uptime actuel : $UptimeDays jours"
} catch {
    Write-Erreur "Impossible de lire le dernier demarrage : $_"
    exit 1
}

# ---------------- REDEMARRAGE DEJA PLANIFIE ? ----------------
# Si Remediate_Reboot_Toast.ps1 a deja planifie le redemarrage pour le demarrage actuel,
# le poste est conforme : Intune affiche "Probleme resolu" au lieu d'un echec.
$Tache = Get-ScheduledTask -TaskName "STFE_AvisDRIC_Redemarrage" -ErrorAction SilentlyContinue
if ($Tache -and $Tache.Triggers.Count -gt 0) {
    $Prevu = [datetime]$Tache.Triggers[0].StartBoundary
    $Ref   = (Get-ItemProperty -Path "HKLM:\SOFTWARE\STFE\AvisDRIC" -Name DemarrageReference -ErrorAction SilentlyContinue).DemarrageReference
    if ($Prevu -gt (Get-Date) -and $Ref -eq $LastBootTime.ToString("yyyy-MM-ddTHH:mm:ss")) {
        Write-Output "CONFORME - Redemarrage planifie le $($Prevu.ToString('yyyy-MM-dd')) a $($Prevu.ToString('HH:mm')). Uptime : $UptimeDays j (seuil $MaxUptimeDays j, $Source)."
        exit 0
    }
}

# ---------------- DETECTION REDEMARRAGE REQUIS ----------------
$RebootRequired = $false
$Reasons = @()

# ---------------- VERIFICATION DES MISES A JOUR ----------------
# VerifierMaj = false dans config.json -> seul l'uptime compte
$VerifierMaj = -not ($Cfg -and $Cfg.VerifierMaj -eq $false)

if (-not $VerifierMaj) {
    Write-Output "Verification des mises a jour desactivee (VerifierMaj = false), seul l'uptime compte."
} else {
    # ---------------- MODULE PSWindowsUpdate ----------------
    # Installe le module s'il est absent (contexte SYSTEM -> tous les usagers)
    if (-not (Get-Module -ListAvailable -Name PSWindowsUpdate)) {
        Write-Output "PSWindowsUpdate absent, installation en cours..."
        try {
            # PSGallery exige TLS 1.2
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

            # Fournisseur NuGet requis par Install-Module (sinon une question bloque le script)
            $nuget = Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue |
                     Where-Object { $_.Version -ge [version]"2.8.5.201" }
            if (-not $nuget) {
                Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope AllUsers -Force -ErrorAction Stop | Out-Null
            }

            Install-Module -Name PSWindowsUpdate -Scope AllUsers -Force -AllowClobber -ErrorAction Stop
            Write-Output "PSWindowsUpdate installe."
        } catch {
            Write-Erreur "Installation de PSWindowsUpdate impossible : $_"
        }
    }

    try {
        Import-Module PSWindowsUpdate -ErrorAction Stop
        $WUStatus = Get-WURebootStatus -Silent
        # Avec -Silent, Get-WURebootStatus retourne True/False directement
        $WUReboot = if ($WUStatus -is [bool]) { $WUStatus } else { [bool]$WUStatus.RebootRequired }
        if ($WUReboot) {
            $RebootRequired = $true
            $Reasons += "Windows Update (Get-WURebootStatus)"
        }
    } catch {
        Write-Erreur "Verification Windows Update impossible, seul l'uptime est verifie : $_"
    }
}

if ($VerifierMaj) { Write-Output "Redemarrage requis par Windows : $RebootRequired ($($Reasons -join ', '))" }

# ---------------- CONDITION GLOBALE ----------------
# Derniere ligne = resume pour la colonne Intune
if ($UptimeDays -ge $MaxUptimeDays) { $Reasons += "Uptime >= $MaxUptimeDays j" }
$Maj = if ($VerifierMaj) { "MAJ verifiees" } else { "MAJ non verifiees" }
if ($Reasons.Count -gt 0) {
    Write-Output "NON-CONFORME - Redemarrage necessaire. Raisons : $($Reasons -join ' + '). Uptime : $UptimeDays j (seuil $MaxUptimeDays j, $Source), $Maj."
    exit 1
} else {
    Write-Output "CONFORME - Aucune condition de redemarrage. Uptime : $UptimeDays j (seuil $MaxUptimeDays j, $Source), $Maj."
    exit 0
}
