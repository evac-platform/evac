#Requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Scout.BuilderModel.psm1')

function Write-ScoutSetupProgress {
    param([Parameter(Mandatory)][string]$SessionRoot, [Parameter(Mandatory)][string]$Stage, [string]$Detail, [ValidateSet('Running','Waiting','Complete','Error','Restart')][string]$State = 'Running')
    [void][IO.Directory]::CreateDirectory($SessionRoot)
    $path = Join-Path $SessionRoot 'progress.json'
    $temporary = Join-Path $SessionRoot ('progress-' + [guid]::NewGuid().ToString('N') + '.tmp')
    $json = [pscustomobject]@{ Stage = $Stage; Detail = $Detail; State = $State } | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($temporary, $json, (New-Object Text.UTF8Encoding($false)))
    try {
        if ([IO.File]::Exists($path)) { [IO.File]::Replace($temporary, $path, [NullString]::Value) }
        else { [IO.File]::Move($temporary, $path) }
    }
    catch [IO.IOException] { if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) } }
}

function Get-ScoutAdkSetupCatalog {
    # Microsoft 26100.9457, linked from ADK install documentation on 2026-11-30.
    # CAB offsets refer only to these hash-pinned, signed bootstrapper files.
    @(
        [pscustomobject]@{ Kind = 'Adk'; Name = 'Windows ADK - Deployment Tools'; FileName = 'adksetup.exe'; Url = 'https://download.microsoft.com/download/8e0c0f5a-abb5-4358-a51b-168eb40b1590/adk/adksetup.exe'; Sha256 = 'ac6a930fdb5c2980ba5fefe606d47edaafcf5f647b4337411500d158ea77300f'; CabOffset = 733184; CabLength = 1489895; Feature = 'OptionId.DeploymentTools' },
        [pscustomobject]@{ Kind = 'WinPEAddon'; Name = 'Windows PE add-on'; FileName = 'adkwinpesetup.exe'; Url = 'https://download.microsoft.com/download/a4a79e7a-f085-41c4-aebf-2538fd000790/adkwinpeaddons/adkwinpesetup.exe'; Sha256 = 'd4de67acc83de253ccc941dd0590808d83726bdd8ea768a374a7beaff7949d6a'; CabOffset = 733184; CabLength = 1207903; Feature = 'OptionId.WindowsPreinstallationEnvironment' }
    )
}

function Get-ScoutAdkKitRoot {
    param([Parameter(Mandatory)][string]$AdkRoot)
    $root = $AdkRoot.TrimEnd([char[]]'\/')
    if ((Split-Path -Leaf $root) -ine 'Assessment and Deployment Kit') { throw 'This custom ADK folder requires manual setup. Use the downloaded-installer option.' }
    # Microsoft's /installpath is KITSROOT, one level above the ADK directory.
    Split-Path -Parent $root
}

function Get-ScoutAdkSetupPlan {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Status)
    if ($Status.DeploymentToolsFound -and $Status.WinPeAddonFound) { return @() }
    [void](Get-ScoutAdkKitRoot -AdkRoot $Status.AdkRoot)
    $dism = Join-Path $Status.AdkRoot 'Deployment Tools\amd64\DISM\dism.exe'
    if ($Status.DeploymentToolsFound) {
        if (-not (Test-Path -LiteralPath $dism)) { throw 'Deployment Tools are incomplete. Repair the ADK using the downloaded-installer option.' }
        $version = (Get-Item -LiteralPath $dism).VersionInfo.FileVersion
        if ($version -notmatch '^10\.(?:0|1)\.26100\.') {
            throw 'Automatic setup supports ADK 10.1.26100. Use the downloaded-installer option to keep a different ADK version.'
        }
    }
    if (-not $Status.DeploymentToolsFound -and $Status.WinPeAddonFound) {
        throw 'An existing WinPE add-on without Deployment Tools needs manual setup to avoid mixing ADK versions.'
    }
    @(Get-ScoutAdkSetupCatalog | Where-Object {
        ($_.Kind -eq 'Adk' -and -not $Status.DeploymentToolsFound) -or
        ($_.Kind -eq 'WinPEAddon' -and -not $Status.WinPeAddonFound)
    })
}

function Test-ScoutAdkSetupPackage {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Package)
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ine $Package.Sha256) { throw 'The Microsoft setup download failed SHA-256 verification.' }
    $fact = Get-ScoutInstallerFact -Path $Path
    $decision = Test-ScoutAdkInstallerFact -Fact $fact -InstalledAdkVersion '10.1.26100.9457'
    if (-not $decision.Allowed -or $decision.Kind -ne $Package.Kind) { throw 'The Microsoft setup signature or package identity is invalid.' }
}

function Export-ScoutAdkSetupLicense {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Package, [Parameter(Mandatory)][string]$Folder)
    Test-ScoutAdkSetupPackage -Path $Path -Package $Package
    $bytes = [IO.File]::ReadAllBytes($Path)
    $cab = New-Object byte[] $Package.CabLength
    [Array]::Copy($bytes, $Package.CabOffset, $cab, 0, $cab.Length)
    $cabPath = Join-Path $Folder 'license-source.cab'
    [IO.File]::WriteAllBytes($cabPath, $cab)
    $expand = Join-Path $env:SystemRoot 'System32\expand.exe'
    & $expand '-F:u5' $cabPath $Folder | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not read the Microsoft license terms.' }
    $license = Join-Path $Folder 'u5'
    if ((Get-FileHash -LiteralPath $license -Algorithm SHA256).Hash -ine '3c0c45033614cd4882ff0195ca7f77c8077f2f4917806ada519855f7f87da595') {
        throw 'The Microsoft license terms did not match this setup package.'
    }
    return $license
}

function Save-ScoutAdkSetupPackages {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Status, [Parameter(Mandatory)][string]$SessionRoot)
    [void](New-Item -ItemType Directory -Path $SessionRoot -Force)
    $prepared = foreach ($package in @(Get-ScoutAdkSetupPlan -Status $Status)) {
        Write-ScoutSetupProgress $SessionRoot ('Downloading ' + $package.Name) 'Getting the Microsoft setup package. Please keep this window open.'
        $folder = Join-Path $SessionRoot $package.Kind
        [void](New-Item -ItemType Directory -Path $folder -Force)
        $path = Join-Path $folder $package.FileName
        $previousProtocol = [Net.ServicePointManager]::SecurityProtocol
        try {
            [Net.ServicePointManager]::SecurityProtocol = $previousProtocol -bor [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -Uri $package.Url -OutFile $path -UseBasicParsing -TimeoutSec 180 -ErrorAction Stop
        }
        finally { [Net.ServicePointManager]::SecurityProtocol = $previousProtocol }
        Write-ScoutSetupProgress $SessionRoot ('Verifying ' + $package.Name) 'Checking the Microsoft signature and license terms.'
        $license = Export-ScoutAdkSetupLicense -Path $path -Package $package -Folder $folder
        [pscustomobject]@{ Kind = $package.Kind; Name = $package.Name; Path = $path; LicensePath = $license }
    }
    [pscustomobject]@{ Packages = @($prepared); AdkRoot = $Status.AdkRoot }
}

function Invoke-ScoutAdkSetupInstall {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SessionRoot, [Parameter(Mandatory)][string]$AdkRoot, [switch]$LicensesAccepted)
    if (-not $LicensesAccepted) { throw 'Accept the Microsoft license terms before installing.' }
    $kitRoot = Get-ScoutAdkKitRoot -AdkRoot $AdkRoot
    $status = Get-ScoutAdkPrerequisiteStatus -AdkRoot $AdkRoot
    $plan = @(Get-ScoutAdkSetupPlan -Status $status)
    foreach ($package in $plan) {
        Write-ScoutSetupProgress $SessionRoot ('Installing ' + $package.Name) 'Microsoft setup is downloading and installing components. This can take several minutes.'
        $path = Join-Path (Join-Path $SessionRoot $package.Kind) $package.FileName
        $lease = [IO.File]::Open($path, 'Open', 'Read', 'Read')
        try {
            Test-ScoutAdkSetupPackage -Path $path -Package $package
            if ($package.Kind -eq 'WinPEAddon' -and -not (Get-ScoutAdkPrerequisiteStatus -AdkRoot $AdkRoot).DeploymentToolsFound) {
                throw 'Deployment Tools did not finish installing. WinPE setup was not started.'
            }
            $logPath = Join-Path $SessionRoot ($package.Kind + '-install.log')
            $arguments = @('/quiet', '/norestart', '/ceip', 'off', '/installpath', $kitRoot, '/features', $package.Feature, '/log', $logPath)
            $process = Start-Process -FilePath $path -ArgumentList (ConvertTo-ScoutProcessArgumentString -Argument $arguments) -Wait -PassThru -ErrorAction Stop
            $code = $process.ExitCode
            $process.Dispose()
        }
        finally { $lease.Dispose() }
        if ($code -eq 3010) { return [pscustomobject]@{ Ready = $false; RestartRequired = $true; Message = 'Restart Windows, then run prerequisite setup again.' } }
        if ($code -ne 0) { throw ($package.Name + " setup stopped (exit $code). See $logPath") }
    }
    Write-ScoutSetupProgress $SessionRoot 'Checking ADK and WinPE' 'Confirming that the required components are ready.'
    $final = Get-ScoutAdkPrerequisiteStatus -AdkRoot $AdkRoot
    if (-not $final.Ready) { throw 'Microsoft setup finished, but the ADK or WinPE add-on is still missing. Check the setup logs.' }
    [pscustomobject]@{ Ready = $true; RestartRequired = $false; Message = 'Windows ADK and WinPE setup completed.' }
}

Export-ModuleMember -Function Get-ScoutAdkSetupPlan, Save-ScoutAdkSetupPackages, Invoke-ScoutAdkSetupInstall, Write-ScoutSetupProgress
