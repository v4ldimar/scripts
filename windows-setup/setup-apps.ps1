<#
.SYNOPSIS
Restore the selected Windows applications using WinGet and official installers.

.DESCRIPTION
Run after Windows setup, from a normal PowerShell prompt. WinGet is provided by
Microsoft's App Installer and may not work until the first interactive sign-in.

.PARAMETER DryRun
Show the WinGet commands without installing anything.

.PARAMETER Only
Install one item, or a comma-separated list. Names: teams, chrome, dbeaver,
notepadpp, git, vscode-insiders, azure-storage, postman, xrmtoolbox, docker,
nvm, visual-studio.

.EXAMPLE
.\setup-apps.ps1 -DryRun

.EXAMPLE
.\setup-apps.ps1 -Only dbeaver
#>
#Requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$DryRun,
    [string]$Only = ''
)

$ErrorActionPreference = 'Stop'
$ScriptDir = $PSScriptRoot
$LogFile = if ($env:SETUP_LOG_FILE) { $env:SETUP_LOG_FILE } else { Join-Path $ScriptDir 'setup-apps.log' }
$OnlyList = if ($Only) { $Only -split ',' } else { @() }

$successes = [System.Collections.Generic.List[string]]::new()
$skipped   = [System.Collections.Generic.List[string]]::new()
$failures  = [System.Collections.Generic.List[string]]::new()

function Write-Log {
    param([string]$Message)
    $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Write-Host $line
    if (-not $DryRun) { Add-Content -Path $LogFile -Value $line }
}

function Test-Selected {
    param([string]$Name)
    if ($OnlyList.Count -eq 0) { return $true }
    return $OnlyList -contains $Name
}

function Invoke-Winget {
    param([string[]]$WingetArgs)
    if ($DryRun) {
        Write-Host "+ winget $($WingetArgs -join ' ')"
        return $true
    }
    & winget @WingetArgs
    return $LASTEXITCODE -eq 0
}

function Install-WingetApp {
    param([string]$Name, [string]$Id, [string[]]$ExtraArgs = @())
    if (-not (Test-Selected $Name)) { return }
    Write-Log "Installing $Name ($Id)"
    $wingetArgs = @('install', '--id', $Id, '--exact', '--source', 'winget',
        '--silent', '--accept-source-agreements', '--accept-package-agreements') + $ExtraArgs
    if (Invoke-Winget $wingetArgs) {
        $successes.Add($Name)
        Write-Log "OK    $Name"
    } else {
        $failures.Add($Name)
        Write-Log "FAIL  ${Name}: WinGet returned a failure (the installer may require elevation or a different scope)"
    }
}

function Install-Docker {
    if (-not (Test-Selected 'docker')) { return }
    Write-Log 'Installing Docker Desktop in per-user mode'
    $wingetArgs = @('install', '--id', 'Docker.DockerDesktop', '--exact', '--source', 'winget',
        '--scope', 'user', '--silent', '--accept-source-agreements', '--accept-package-agreements')
    if (Invoke-Winget $wingetArgs) {
        $successes.Add('docker')
        Write-Log 'OK    docker'
    } else {
        $failures.Add('docker')
        Write-Log 'FAIL  docker: Docker installation failed; WSL 2 and virtualization may need to be enabled by an administrator'
    }
}

function Install-VisualStudio {
    if (-not (Test-Selected 'visual-studio')) { return }
    Write-Log 'Installing Visual Studio 2026 Professional stable (administrator elevation is expected)'
    $wingetArgs = @('install', '--id', 'Microsoft.VisualStudio.Professional', '--exact', '--source', 'winget',
        '--silent', '--accept-source-agreements', '--accept-package-agreements')
    if (Invoke-Winget $wingetArgs) {
        $successes.Add('visual-studio')
        Write-Log 'OK    visual-studio'
    } else {
        $failures.Add('visual-studio')
        Write-Log 'FAIL  visual-studio: Visual Studio requires elevation; WinGet could not install Microsoft.VisualStudio.Professional'
    }
}

if (-not $DryRun) {
    New-Item -ItemType File -Path $LogFile -Force | Out-Null
}
Write-Log "Starting Windows application restore (DryRun=$($DryRun.IsPresent))"

if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    Write-Host 'setup-apps.ps1: error: WinGet is unavailable. Sign in to Windows once so App Installer can register, then retry.' -ForegroundColor Red
    exit 1
}

Install-WingetApp -Name 'teams' -Id 'Microsoft.Teams'
Install-WingetApp -Name 'chrome' -Id 'Google.Chrome'
Install-WingetApp -Name 'dbeaver' -Id 'DBeaver.DBeaver.Community'
Install-WingetApp -Name 'notepadpp' -Id 'Notepad++.Notepad++'
Install-WingetApp -Name 'git' -Id 'Git.Git'
Install-WingetApp -Name 'vscode-insiders' -Id 'Microsoft.VisualStudioCode'
Install-WingetApp -Name 'azure-storage' -Id 'Microsoft.Azure.StorageExplorer'
Install-WingetApp -Name 'postman' -Id 'Postman.Postman'
Install-WingetApp -Name 'xrmtoolbox' -Id 'MscrmTools.XrmToolBox'
Install-WingetApp -Name 'nvm' -Id 'CoreyButler.NVMforWindows'
Install-Docker
Install-VisualStudio

Write-Log "Completed: $($successes.Count) installed, $($skipped.Count) skipped, $($failures.Count) failed"
if ($failures.Count -gt 0) {
    Write-Host "setup-apps.ps1: failed items: $($failures -join ', ')" -ForegroundColor Red
    exit 1
}
