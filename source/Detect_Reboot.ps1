# ==========================================================
# DETECTION - Redemarrage conditionnel
# Exit 0 = Conforme (pas de redemarrage necessaire)
# Exit 1 = Non-conforme (redemarrage requis -> remediation)
# ==========================================================

$MaxUptimeDays = 3

# ---------------- UPTIME ----------------
try {
    $LastBootTime = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
    $Uptime = (Get-Date) - $LastBootTime
    $UptimeDays = [math]::Round($Uptime.TotalDays, 1)
    Write-Output "Uptime actuel : $UptimeDays jours"
} catch {
    Write-Output "ERREUR - Impossible de lire le dernier demarrage : $_"
    exit 1
}

# ---------------- DETECTION REDEMARRAGE REQUIS ----------------
$RebootRequired = $false
$Reasons = @()

if (-not (Get-Module -ListAvailable -Name PSWindowsUpdate)) {
    try {
        Install-Module -Name PSWindowsUpdate -Force -Scope AllUsers -ErrorAction Stop
    } catch {
        Write-Output "AVERTISSEMENT - Impossible d'installer PSWindowsUpdate : $_"
    }
}

Import-Module PSWindowsUpdate -ErrorAction SilentlyContinue
try {
    $WUStatus = Get-WURebootStatus -Silent
    if ($WUStatus.RebootRequired) {
        $RebootRequired = $true
        $Reasons += "Windows Update (Get-WURebootStatus)"
    }
} catch {
    Write-Output "AVERTISSEMENT - Get-WURebootStatus a echoue : $_"
}

Write-Output "Redemarrage requis par Windows : $RebootRequired ($($Reasons -join ', '))"

# ---------------- CONDITION GLOBALE ----------------
if ($UptimeDays -ge $MaxUptimeDays -or $RebootRequired) {
    Write-Output "NON-CONFORME - Redemarrage necessaire. Uptime : $UptimeDays jours. Raisons : $($Reasons -join ', ')"
    exit 1
} else {
    Write-Output "CONFORME - Aucune condition de redemarrage atteinte. Uptime : $UptimeDays jours."
    exit 0
}
