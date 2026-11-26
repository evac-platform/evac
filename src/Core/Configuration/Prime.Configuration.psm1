#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-PrimeBuiltInConfiguration {
    [CmdletBinding()]
    param()

    return [ordered]@{
        SchemaId = 'evac.platform-config'
        SchemaVersion = '1.0'
        Platform = [ordered]@{
            Name = 'WinPE Recovery Platform'
            Version = '0.1.0'
        }
        Logging = [ordered]@{
            Enabled = $true
            Path = $null
            MinimumLevel = 'Information'
        }
        Time = [ordered]@{
            NetworkSynchronizationEnabled = $true
            NetworkTimeServers = @(
                'time.cloudflare.com'
                'time.google.com'
                'time.windows.com'
            )
            NetworkTimeTimeoutMilliseconds = 1500
            ValidationToleranceSeconds = 5
            MaximumAutomaticCorrectionDays = 7
        }
        Modules = [ordered]@{
            Environment = @{ Enabled = $true }
            Storage = @{ Enabled = $true }
            Networking = @{ Enabled = $true }
            DriverLoading = @{ Enabled = $true }
            Diagnostics = @{ Enabled = $false }
        }
        PlatformData = [ordered]@{
            SelectedIdentity = $null
        }
    }
}

function Assert-PrimePlatformConfiguration {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Configuration
    )

    if (-not $Configuration.Contains('SchemaId') -or
            $Configuration.SchemaId -notin @('evac.platform-config','winpe-recovery.platform-config')) {
        throw 'Platform configuration has an unsupported or missing SchemaId.'
    }
    if (-not $Configuration.Contains('SchemaVersion') -or
            $Configuration.SchemaVersion -ne '1.0') {
        throw "Unsupported platform configuration schema '$($Configuration.SchemaVersion)'."
    }
    if ($Configuration.Contains('Credentials')) {
        throw 'Platform configuration must not contain credential material.'
    }
    return $true
}

function Import-PrimePlatformConfiguration {
    [CmdletBinding()]
    param (
        [string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Path) -or
            -not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return Get-PrimeBuiltInConfiguration
    }
    try {
        $configuration = Import-PowerShellDataFile -Path $Path -ErrorAction Stop
        [void](Assert-PrimePlatformConfiguration -Configuration $configuration)
        return $configuration
    }
    catch {
        throw "Unable to load recovery configuration '$Path': $($_.Exception.Message)"
    }
}

Export-ModuleMember -Function @(
    'Assert-PrimePlatformConfiguration'
    'Get-PrimeBuiltInConfiguration'
    'Import-PrimePlatformConfiguration'
)
