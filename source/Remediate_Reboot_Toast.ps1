# ==========================================================
# REMEDIATION - Redemarrage conditionnel (notification toast)
# A utiliser avec Detect_Reboot.ps1 (inchange)
# Colonne Intune "Erreur de correction" : les erreurs (aussi dans C:\STFE-logs\AvisDRIC.log)
# Contexte Intune : SYSTEM (ne PAS cocher "Executer avec les informations
#                   d'identification de l'utilisateur connecte")
# Exit 0 = Remediation reussie / Exit 1 = Remediation echouee
#
# Fonctionnement :
#  1. Planifie une tache SYSTEM qui redemarre le poste a l'heure fixe (23 h).
#     La tache ne redemarre PAS si le poste a deja redemarre entre-temps.
#  2. Affiche un toast a l'usager (FR ou EN selon la langue de Windows),
#     au maximum une fois par jour par usager. Bouton OK seulement.
#
# Configuration et logo : config.json heberge sur GitHub. L'adresse du logo
#   est dans config.json (champ LogoUrl).
#  - A chaque passage, le script les telecharge et les compare aux copies
#    locales (C:\ProgramData\STFE\AvisDRIC). S'ils different, il les remplace.
#  - GitHub injoignable : les copies locales sont utilisees.
#  - Le nouveau texte s'affiche au prochain toast (au plus tard le lendemain).
#
# Tests manuels (en SYSTEM, ex. psexec -s) :
#   .\Remediate_Reboot_Toast.ps1 -Test    -> toast seulement, aucune tache creee,
#                                            ne compte pas dans la limite d'un toast par jour
#   .\Remediate_Reboot_Toast.ps1 -Force   -> ignore la limite d'un toast par jour
# ==========================================================
param(
    [switch]$Test,
    [switch]$Force
)

$ScriptNom = "Redemarrage"

# ================= GITHUB =================
# Adresse "raw" du depot public (branche main)
$GitHubBase = "https://raw.githubusercontent.com/PCaron007/DynamicReboot/refs/heads/main/production"
$UrlConfig  = "$GitHubBase/config.json"

# Valeurs par defaut : utilisees SEULEMENT si GitHub n'a jamais pu etre joint
# sur ce poste. La configuration a modifier est config.json sur GitHub.
# Variables dans les textes : {HEURE} = heure du redemarrage,
#   {RAISON} = raison detectee, {JOURS} = jours depuis le dernier redemarrage
$ConfigDefaut = [ordered]@{
    HeureRedemarrage = 23
    MaxUptimeDays    = 4
    PlageDebut       = "08:00"
    PlageFin         = "16:00"
    VerifierMaj      = $true
    LogoUrl          = "$GitHubBase/logo.png"
    TitreFR          = "Redémarrage automatique à {HEURE}"
    TitreEN          = "Automatic restart at {HEURE}"
    MessageFR        = "{RAISON} Votre poste redémarrera automatiquement à {HEURE}. Enregistrez votre travail avant cette heure."
    MessageEN        = "{RAISON} Your computer will restart automatically at {HEURE}. Please save your work before then."
    RaisonMajFR      = "Des mises à jour nécessitant un redémarrage sont en attente."
    RaisonMajEN      = "Updates requiring a restart are pending."
    RaisonUptimeFR   = "Ce poste n'a pas été redémarré depuis {JOURS} jours."
    RaisonUptimeEN   = "This computer has not been restarted for {JOURS} days."
}
# ================= FIN DE GITHUB =================

# ==========================================================
# MOTEUR - normalement rien a modifier sous cette ligne
# ==========================================================
$CompanyName = "Cégep de Saint-Félicien"
$AppId       = "STFE.AvisDRIC"
$BaseDir     = "C:\ProgramData\STFE\AvisDRIC"
$LogDir      = "C:\STFE-logs"
$LogFile     = Join-Path $LogDir "AvisDRIC.log"
$RegBase     = "HKLM:\SOFTWARE\STFE\AvisDRIC"
$LogoPath    = Join-Path $BaseDir "logo.png"
$ToastScript = Join-Path $BaseDir "AfficherToast.ps1"
$ToastData   = Join-Path $BaseDir "toast.json"
$Aujourdhui  = (Get-Date).ToString("yyyy-MM-dd")
$Utf8SansBom = New-Object System.Text.UTF8Encoding($false)

function Write-Log {
    param([string]$Texte, [switch]$Erreur)
    $ligne = "{0} [{1}] {2}" -f (Get-Date).ToString("yyyy-MM-dd HH:mm:ss"), $ScriptNom, $Texte
    # Write-Host (et non Write-Output) pour ne pas polluer la valeur de retour des fonctions
    Write-Host $Texte
    # Erreurs : aussi dans la colonne "Erreur de correction" d'Intune (stderr)
    if ($Erreur) { [Console]::Error.WriteLine($Texte) }
    try { Add-Content -Path $LogFile -Value $ligne -Encoding UTF8 -ErrorAction Stop } catch {}
}

# Ecrit un fichier seulement si son contenu differe (retourne $true si modifie)
function Set-FichierSiDifferent {
    param([string]$Chemin, [string]$Contenu, [System.Text.Encoding]$Encodage = $Utf8SansBom)
    $actuel = if (Test-Path $Chemin) { [System.IO.File]::ReadAllText($Chemin) } else { $null }
    if ($actuel -ne $Contenu) {
        [System.IO.File]::WriteAllText($Chemin, $Contenu, $Encodage)
        return $true
    }
    return $false
}

function Initialize-AvisDRIC {
    # Le script doit tourner en SYSTEM (Intune) ou dans une console administrateur
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw "Ce script doit etre lance en SYSTEM ou dans une console PowerShell 'Executer en tant qu'administrateur'."
    }

    foreach ($d in @($LogDir, $BaseDir)) {
        if (-not (Test-Path $d)) { New-Item -Path $d -ItemType Directory -Force | Out-Null }
    }
    # Droits : SYSTEM et Administrateurs = controle total, Utilisateurs = lecture seulement.
    # Empeche un usager de deposer un script que la tache SYSTEM executerait.
    # Applique seulement si l'heritage n'est pas deja coupe (premier passage).
    if (-not (Get-Acl -Path $BaseDir).AreAccessRulesProtected) {
        $sortie = & icacls.exe $BaseDir /inheritance:r /grant:r "*S-1-5-18:(OI)(CI)F" "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-32-545:(OI)(CI)RX" 2>&1
        if ($LASTEXITCODE -ne 0) { Write-Log "AVERTISSEMENT - icacls : $sortie" }
    }


    if (-not (Test-Path $RegBase)) { New-Item -Path $RegBase -Force | Out-Null }
}

# Telecharge un fichier depuis GitHub. Retourne les octets, ou $null si echec.
function Get-FichierGitHub {
    param([string]$Url)
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add("Cache-Control", "no-cache")
        $octets = $wc.DownloadData($Url)
        $wc.Dispose()
        return ,$octets
    } catch {
        $raison = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
        Write-Log "AVERTISSEMENT - Telechargement impossible ($Url) : $raison"
        return $null
    }
}

# Telecharge le JSON de config depuis GitHub et le compare a la copie locale.
# Different -> la copie locale est remplacee.
# GitHub injoignable ou JSON invalide -> la copie locale est utilisee.
# Aucune copie locale -> valeurs par defaut du script.
function Sync-ConfigGitHub {
    param([string]$Url, [string]$Chemin, $Defaut, [string[]]$Requis)
    $octets = Get-FichierGitHub $Url
    if ($octets) {
        $texte = [System.Text.Encoding]::UTF8.GetString($octets).TrimStart([char]0xFEFF)
        $valide = $false
        try {
            $obj = $texte | ConvertFrom-Json -ErrorAction Stop
            $manquants = @($Requis | Where-Object { $null -eq $obj.$_ })
            if ($manquants.Count -eq 0) { $valide = $true }
            else { Write-Log -Erreur "ERREUR - Config GitHub incomplete, champs manquants : $($manquants -join ', '). Copie locale conservee." }
        } catch {
            Write-Log -Erreur "ERREUR - Config GitHub invalide (JSON) : $($_.Exception.Message). Copie locale conservee."
        }
        if ($valide) {
            if (Set-FichierSiDifferent -Chemin $Chemin -Contenu $texte) {
                Write-Log "Config GitHub differente de la copie locale : $Chemin mis a jour."
            } else {
                Write-Log "Config GitHub identique a la copie locale."
            }
        }
    }
    if (Test-Path $Chemin) {
        return ([System.IO.File]::ReadAllText($Chemin) | ConvertFrom-Json)
    }
    Write-Log "AVERTISSEMENT - Aucune config disponible, valeurs par defaut du script utilisees."
    return ([pscustomobject]$Defaut)
}

# Telecharge le logo (adresse LogoUrl de config.json) et remplace la copie locale s'il a change.
function Sync-LogoGitHub {
    param([string]$Url)
    $octets = Get-FichierGitHub $Url
    if (-not $octets) { return }
    # Verifie la signature PNG pour ne pas enregistrer une page d'erreur
    if ($octets.Length -lt 8 -or $octets[0] -ne 0x89 -or $octets[1] -ne 0x50 -or $octets[2] -ne 0x4E -or $octets[3] -ne 0x47) {
        Write-Log -Erreur "ERREUR - Le fichier telecharge n'est pas un PNG, logo local conserve."
        return
    }
    $actuel = if (Test-Path $LogoPath) { [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($LogoPath)) } else { "" }
    if ($actuel -ne [Convert]::ToBase64String($octets)) {
        [System.IO.File]::WriteAllBytes($LogoPath, $octets)
        Write-Log "Logo different de la copie locale ($Url) : $LogoPath mis a jour."
    } else {
        Write-Log "Logo identique a la copie locale."
    }
}

# Usager de la session interactive (fonctionne aussi en RDP, contrairement a Win32_ComputerSystem)
function Get-UsagerConnecte {
    try {
        $explorer = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop | Select-Object -First 1
        if ($explorer) {
            $o = Invoke-CimMethod -InputObject $explorer -MethodName GetOwner
            if ($o.User) { return "$($o.Domain)\$($o.User)" }
        }
    } catch {}
    return $null
}

# Etat par usager (un poste de labo peut avoir plusieurs usagers)
function Get-CleEtat {
    param([string]$Usager)
    $nom = ($Usager -replace '[\\/:*?"<>|]', '_')
    $cle = Join-Path $RegBase "Etat\$nom"
    if (-not (Test-Path $cle)) { New-Item -Path $cle -Force | Out-Null }
    return $cle
}

function Get-Etat {
    param([string]$Usager, [string]$Nom)
    $v = Get-ItemProperty -Path (Get-CleEtat $Usager) -Name $Nom -ErrorAction SilentlyContinue
    if ($v) { return $v.$Nom }
    return $null
}

function Set-Etat {
    param([string]$Usager, [string]$Nom, [string]$Valeur)
    Set-ItemProperty -Path (Get-CleEtat $Usager) -Name $Nom -Value $Valeur
}

# Script execute dans la session de l'usager : choisit FR/EN et affiche le toast
$ContenuScriptToast = @'
$ErrorActionPreference = "Stop"
$Base = "C:\ProgramData\STFE\AvisDRIC"
$c = [System.IO.File]::ReadAllText("$Base\toast.json") | ConvertFrom-Json

$fr = (Get-UICulture).Name -like "fr*"
$titre = if ($fr) { $c.TitreFR } else { $c.TitreEN }
$texte = if ($fr) { $c.MessageFR } else { $c.MessageEN }

# Nom et icone de l'application dans les notifications (au lieu de "Windows PowerShell")
$k = "HKCU:\Software\Classes\AppUserModelId\$($c.AppId)"
if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
Set-ItemProperty -Path $k -Name DisplayName -Value $c.AppName
$n = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\$($c.AppId)"
if (-not (Test-Path $n)) { New-Item -Path $n -Force | Out-Null }
Set-ItemProperty -Path $n -Name ShowInActionCenter -Value 1 -Type DWord

function E([string]$t) { [System.Security.SecurityElement]::Escape($t) }

# Logo seulement s'il a deja ete telecharge
$img = ""
if (Test-Path $c.Logo) {
    Set-ItemProperty -Path $k -Name IconUri -Value $c.Logo
    $img = '<image placement="appLogoOverride" src="' + (E $c.Logo) + '"/>'
}

$xml = @"
<toast scenario="reminder">
  <visual>
    <binding template="ToastGeneric">
      <text>$(E $titre)</text>
      <text>$(E $texte)</text>
      <text placement="attribution">$(E $c.AppName)</text>
      $img
    </binding>
  </visual>
  <actions>
    <action activationType="system" arguments="dismiss" content="OK"/>
  </actions>
  <audio src="ms-winsoundevent:Notification.Reminder"/>
</toast>
"@

[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
$doc = New-Object Windows.Data.Xml.Dom.XmlDocument
$doc.LoadXml($xml)
$toast = New-Object Windows.UI.Notifications.ToastNotification $doc
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($c.AppId).Show($toast)
exit 0
'@

# Affiche un toast dans la session de l'usager via une tache planifiee temporaire.
# Retourne $true si le toast a ete affiche.
function Show-ToastUsager {
    param([string]$Usager, [string]$TitreFR, [string]$MessageFR, [string]$TitreEN, [string]$MessageEN)

    [void](Set-FichierSiDifferent -Chemin $ToastScript -Contenu $ContenuScriptToast -Encodage (New-Object System.Text.UTF8Encoding($true)))

    $donnees = [ordered]@{
        AppId     = $AppId
        AppName   = $CompanyName
        Logo      = $LogoPath
        TitreFR   = $TitreFR
        MessageFR = $MessageFR
        TitreEN   = $TitreEN
        MessageEN = $MessageEN
    } | ConvertTo-Json
    [System.IO.File]::WriteAllText($ToastData, $donnees, $Utf8SansBom)

    $nomTache  = "STFE_AvisDRIC_Toast"
    $argsPS    = "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ToastScript`""

    # Lanceur VBScript : demarre PowerShell sans aucune fenetre (evite le flash de console noire).
    # Si VBScript n'est pas disponible sur le poste, PowerShell est lance directement.
    $wscript = Join-Path $env:SystemRoot "System32\wscript.exe"
    $vbsDll  = Join-Path $env:SystemRoot "System32\vbscript.dll"
    if ((Test-Path $wscript) -and (Test-Path $vbsDll)) {
        $lanceur = Join-Path $BaseDir "LancerToast.vbs"
        $cmd = "powershell.exe " + $argsPS.Replace('"', '""')
        $contenuVbs = "Dim r`r`nr = CreateObject(""WScript.Shell"").Run(""$cmd"", 0, True)`r`nWScript.Quit r`r`n"
        [void](Set-FichierSiDifferent -Chemin $lanceur -Contenu $contenuVbs -Encodage ([System.Text.Encoding]::ASCII))
        $action = New-ScheduledTaskAction -Execute $wscript -Argument "//B //NoLogo `"$lanceur`""
    } else {
        $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument $argsPS
    }
    $principal = New-ScheduledTaskPrincipal -UserId $Usager -LogonType Interactive -RunLevel Limited
    $reglages  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 2)

    Register-ScheduledTask -TaskName $nomTache -Action $action -Principal $principal -Settings $reglages -Force | Out-Null
    Start-ScheduledTask -TaskName $nomTache

    # Le script usager se termine des que le toast est affiche (quelques secondes)
    $attente = 0
    do {
        Start-Sleep -Seconds 2
        $attente += 2
        $etat = (Get-ScheduledTask -TaskName $nomTache -ErrorAction SilentlyContinue).State
    } while ($etat -eq "Running" -and $attente -lt 60)

    $resultat = (Get-ScheduledTaskInfo -TaskName $nomTache -ErrorAction SilentlyContinue).LastTaskResult
    Unregister-ScheduledTask -TaskName $nomTache -Confirm:$false -ErrorAction SilentlyContinue

    if ($resultat -eq 0) { return $true }
    Write-Log -Erreur "ERREUR - Le script de notification a retourne le code $resultat."
    return $false
}
# ================= FIN DU MOTEUR COMMUN =================

$NomTacheReboot = "STFE_AvisDRIC_Redemarrage"
$ScriptReboot   = Join-Path $BaseDir "Redemarrer.ps1"

# Execute par la tache SYSTEM a l'heure prevue.
# Redemarre seulement si le poste n'a pas redemarre depuis la planification.
$ContenuScriptReboot = @'
$ref  = (Get-ItemProperty -Path "HKLM:\SOFTWARE\STFE\AvisDRIC" -Name DemarrageReference -ErrorAction SilentlyContinue).DemarrageReference
$boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString("yyyy-MM-ddTHH:mm:ss")
$log  = "C:\STFE-logs\AvisDRIC.log"
$h    = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
if ($ref -and $boot -eq $ref) {
    Add-Content -Path $log -Value "$h [Tache] Redemarrage lance." -Encoding UTF8
    shutdown.exe /r /f /t 60 /c "Redémarrage automatique planifié par la DRIC / Automatic restart scheduled by IT"
} else {
    Add-Content -Path $log -Value "$h [Tache] Poste deja redemarre depuis la planification, rien a faire." -Encoding UTF8
}
'@

function Test-MajEnAttente {
    # Meme verification que Detect_Reboot.ps1 (module installe par la detection),
    # avec le registre en secours si le module n'est pas disponible
    if (Get-Module -ListAvailable -Name PSWindowsUpdate) {
        try {
            Import-Module PSWindowsUpdate -ErrorAction Stop
            $s = Get-WURebootStatus -Silent
            if ($s -is [bool]) { return $s }
            return [bool]$s.RebootRequired
        } catch {}
    }
    $cles = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending",
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired"
    )
    foreach ($k in $cles) { if (Test-Path $k) { return $true } }
    return $false
}

# ---------------- INITIALISATION ----------------
try {
    Initialize-AvisDRIC
    $Cfg = Sync-ConfigGitHub -Url $UrlConfig -Chemin (Join-Path $BaseDir "config.json") -Defaut $ConfigDefaut -Requis @($ConfigDefaut.Keys)
    if ($Cfg.LogoUrl -match '^https?://') {
        Sync-LogoGitHub -Url $Cfg.LogoUrl
    } else {
        Write-Log -Erreur "ERREUR - LogoUrl absent ou invalide ('$($Cfg.LogoUrl)'), logo local conserve."
    }
} catch {
    Write-Log -Erreur "ERREUR - Initialisation impossible : $_"
    exit 1
}

# ---------------- HEURE DU REDEMARRAGE ----------------
$Now        = Get-Date
$heureCfg   = $Cfg.HeureRedemarrage -as [int]
if ($null -eq $heureCfg -or $heureCfg -lt 0 -or $heureCfg -gt 23) {
    Write-Log -Erreur "ERREUR - HeureRedemarrage invalide ('$($Cfg.HeureRedemarrage)'), 23 h utilisee."
    $heureCfg = 23
}
$RebootTime = Get-Date -Hour $heureCfg -Minute 0 -Second 0
if ($Now -ge $RebootTime) { $RebootTime = $RebootTime.AddDays(1) }

# ---------------- RAISON(S) DU REDEMARRAGE ----------------
# Memes regles que Detect_Reboot.ps1 : mise a jour en attente et/ou uptime >= MaxUptimeDays
$maxJours = $Cfg.MaxUptimeDays -as [int]
if ($null -eq $maxJours -or $maxJours -lt 1) {
    Write-Log -Erreur "ERREUR - MaxUptimeDays invalide ('$($Cfg.MaxUptimeDays)'), 3 jours utilises."
    $maxJours = 3
}
$uptime  = ((Get-Date) - (Get-CimInstance Win32_OperatingSystem).LastBootUpTime).TotalDays
$jours   = [math]::Round($uptime)
# VerifierMaj = false dans config.json -> seul l'uptime compte
if ($Cfg.VerifierMaj -eq $false) {
    $maj = $false
    Write-Log "Verification des mises a jour desactivee (VerifierMaj = false)."
} else {
    $maj = Test-MajEnAttente
}
$depasse = ([math]::Round($uptime, 1) -ge $maxJours)

$listeFR = @(); $listeEN = @(); $listeLog = @()
if ($maj) {
    $listeFR += $Cfg.RaisonMajFR; $listeEN += $Cfg.RaisonMajEN
    $listeLog += "mise a jour Windows en attente"
}
if ($depasse) {
    $listeFR += $Cfg.RaisonUptimeFR; $listeEN += $Cfg.RaisonUptimeEN
    $listeLog += "uptime de $([math]::Round($uptime, 1)) jours (seuil : $maxJours)"
}
if (-not $maj -and -not $depasse) {
    # La detection a vu une raison qui a disparu depuis : on garde le texte d'uptime
    $listeFR += $Cfg.RaisonUptimeFR; $listeEN += $Cfg.RaisonUptimeEN
    $listeLog += "aucune raison au moment de la remediation (uptime de $([math]::Round($uptime, 1)) jours)"
}
$raisFR = $listeFR -join " "
$raisEN = $listeEN -join " "
Write-Log "Raison(s) du redemarrage : $($listeLog -join ' + ')."

# ---------------- PLANIFICATION DE LA TACHE ----------------
if ($Test) {
    Write-Log "MODE TEST - Aucune tache de redemarrage creee (aurait ete $($RebootTime.ToString('yyyy-MM-dd HH:mm')))."
} else {
    try {
        [void](Set-FichierSiDifferent -Chemin $ScriptReboot -Contenu $ContenuScriptReboot -Encodage (New-Object System.Text.UTF8Encoding($true)))

        # Reference = demarrage actuel. Si le poste redemarre avant l'heure prevue,
        # la tache verra un demarrage different et ne fera rien.
        $boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString("yyyy-MM-ddTHH:mm:ss")
        Set-ItemProperty -Path $RegBase -Name DemarrageReference -Value $boot

        $tache = Get-ScheduledTask -TaskName $NomTacheReboot -ErrorAction SilentlyContinue
        $garder = $false
        if ($tache -and $tache.Triggers.Count -gt 0) {
            $debut = [datetime]$tache.Triggers[0].StartBoundary
            if ($debut -gt $Now) { $garder = $true; $RebootTime = $debut }
        }

        if ($garder) {
            Write-Log "Tache de redemarrage deja planifiee pour $($RebootTime.ToString('yyyy-MM-dd HH:mm'))."
        } else {
            $action    = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ScriptReboot`""
            $trigger   = New-ScheduledTaskTrigger -Once -At $RebootTime
            $principal = New-ScheduledTaskPrincipal -UserId "S-1-5-18" -LogonType ServiceAccount -RunLevel Highest
            # WakeToRun : sort le poste de veille pour redemarrer a l'heure prevue.
            # Pas de StartWhenAvailable : une heure manquee ne redemarre pas le poste le lendemain matin.
            $reglages  = New-ScheduledTaskSettingsSet -WakeToRun -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
            Register-ScheduledTask -TaskName $NomTacheReboot -Action $action -Trigger $trigger -Principal $principal -Settings $reglages -Force | Out-Null
            Write-Log "Tache de redemarrage planifiee pour $($RebootTime.ToString('yyyy-MM-dd HH:mm'))."
        }
    } catch {
        Write-Log -Erreur "ERREUR - Impossible de planifier le redemarrage : $_"
        exit 1
    }
}

# ---------------- NOTIFICATION ----------------
$Usager = Get-UsagerConnecte
if (-not $Usager) {
    Write-Log "Aucun usager connecte, pas de notification."
    exit 0
}

$cleJour = "Redemarrage_DernierAffichage"
if (-not $Force -and -not $Test -and (Get-Etat $Usager $cleJour) -eq $Aujourdhui) {
    Write-Log "Toast deja affiche aujourd'hui a $Usager, rien a faire."
    exit 0
}

$heure  = $RebootTime.ToString("HH:mm")

function Remplir([string]$Texte, [string]$Raison) {
    $Texte -replace '\{RAISON\}', $Raison -replace '\{HEURE\}', $heure -replace '\{JOURS\}', $jours
}

try {
    $ok = Show-ToastUsager -Usager $Usager `
        -TitreFR   (Remplir $Cfg.TitreFR   $raisFR) `
        -MessageFR (Remplir $Cfg.MessageFR $raisFR) `
        -TitreEN   (Remplir $Cfg.TitreEN   $raisEN) `
        -MessageEN (Remplir $Cfg.MessageEN $raisEN)
    if ($ok -and $Test) {
        Write-Log "MODE TEST - Toast affiche a $Usager (non compte dans la limite quotidienne)."
    } elseif ($ok) {
        Set-Etat $Usager $cleJour $Aujourdhui
        Write-Log "Toast affiche a $Usager (redemarrage a $heure)."
    }
} catch {
    Write-Log -Erreur "ERREUR - Erreur lors de l'affichage du toast : $_"
}

exit 0
