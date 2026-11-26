#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-PrimeComparisonProperty {
    param (
        [AllowNull()][object]$InputObject,
        [Parameter(Mandatory)][string]$Name,
        [AllowNull()][object]$Default = $null
    )
    if ($null -eq $InputObject) { return $Default }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) { return $Default }
    return $property.Value
}

function Import-PrimeQualificationEvidence {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Evidence)
    if ($Evidence -is [string]) {
        $resolved = $ExecutionContext.SessionState.Path.
            GetUnresolvedProviderPathFromPSPath([string]$Evidence)
        $Evidence = Get-Content -LiteralPath $resolved -Raw -ErrorAction Stop |
            ConvertFrom-Json -ErrorAction Stop
    }
    if ((Get-PrimeComparisonProperty $Evidence 'SchemaVersion') -eq '2.0' -and
            $null -ne (Get-PrimeComparisonProperty $Evidence 'SharedObjects')) {
        Import-Module (Join-Path $PSScriptRoot 'Prime.AnalyticsSerialization.psm1') -ErrorAction Stop
        return Expand-PrimeAnalyticsEvidence -Evidence $Evidence
    }
    return $Evidence
}

function Get-PrimeComparisonDiscovery {
    param ([Parameter(Mandatory)][object]$Evidence)
    $discovery = Get-PrimeComparisonProperty $Evidence 'Discovery'
    if ($null -ne $discovery) { return $discovery }
    return $Evidence
}

function Get-PrimeComparisonCapabilities {
    param ([Parameter(Mandatory)][object]$Evidence)
    $map = [ordered]@{}
    $discovery = Get-PrimeComparisonDiscovery $Evidence
    $runtime = Get-PrimeComparisonProperty $discovery 'RuntimeQualification'
    foreach ($check in @(Get-PrimeComparisonProperty $runtime 'Checks' @())) {
        $name = [string](Get-PrimeComparisonProperty $check 'Name')
        if (-not [string]::IsNullOrWhiteSpace($name)) {
            $map["Runtime/$name"] = [string](Get-PrimeComparisonProperty `
                $check 'Passed' 'Unknown')
        }
    }
    $preflight = Get-PrimeComparisonProperty $discovery 'Preflight'
    $preflightData = Get-PrimeComparisonProperty $preflight 'Data' $preflight
    foreach ($check in @(Get-PrimeComparisonProperty $preflightData 'Checks' @())) {
        $name = [string](Get-PrimeComparisonProperty $check 'Name')
        if (-not [string]::IsNullOrWhiteSpace($name)) {
            $map["Preflight/$name"] = [string](Get-PrimeComparisonProperty `
                $check 'Passed' 'Unknown')
        }
    }
    foreach ($command in @(Get-PrimeComparisonProperty `
                $Evidence 'CommandOutputs' @())) {
        $name = [string](Get-PrimeComparisonProperty $command 'Name')
        if (-not [string]::IsNullOrWhiteSpace($name)) {
            $map["Command/$name"] = [string](Get-PrimeComparisonProperty `
                $command 'Status' 'Unknown')
        }
    }
    return $map
}

function Get-PrimeComparisonWarnings {
    param ([Parameter(Mandatory)][object]$Evidence)
    $items = New-Object System.Collections.Generic.List[string]
    $time = Get-PrimeComparisonProperty $Evidence 'Time'
    if ($null -eq $time) {
        $time = Get-PrimeComparisonProperty `
            (Get-PrimeComparisonDiscovery $Evidence) 'Time'
    }
    foreach ($warning in @(Get-PrimeComparisonProperty $time 'Warnings' @())) {
        if (-not [string]::IsNullOrWhiteSpace([string]$warning)) {
            $items.Add("Time: $warning")
        }
    }
    foreach ($command in @(Get-PrimeComparisonProperty `
                $Evidence 'CommandOutputs' @())) {
        $name = [string](Get-PrimeComparisonProperty $command 'Name' 'Unknown')
        $data = Get-PrimeComparisonProperty $command 'Data'
        $inventory = Get-PrimeComparisonProperty $data 'Inventory' $data
        foreach ($warning in @(Get-PrimeComparisonProperty `
                    $inventory 'Warnings' @())) {
            if (-not [string]::IsNullOrWhiteSpace([string]$warning)) {
                $items.Add("Command/$name`: $warning")
            }
        }
    }
    return @($items | Sort-Object -Unique)
}

function Get-PrimeComparisonProviders {
    param ([Parameter(Mandatory)][object]$Evidence)
    $map = [ordered]@{}
    foreach ($command in @(Get-PrimeComparisonProperty `
                $Evidence 'CommandOutputs' @())) {
        $name = [string](Get-PrimeComparisonProperty $command 'Name')
        $data = Get-PrimeComparisonProperty $command 'Data'
        if ($name -eq 'imaging.providers') {
            foreach ($provider in @($data)) {
                $id = [string](Get-PrimeComparisonProperty $provider 'ProviderId')
                if (-not [string]::IsNullOrWhiteSpace($id)) {
                    $map["Imaging/$id"] = [string](Get-PrimeComparisonProperty `
                        $provider 'Version' 'Unknown')
                }
            }
        }
        $inventory = Get-PrimeComparisonProperty $data 'Inventory' $data
        foreach ($field in @('Provider', 'AdapterProvider', 'IPProvider',
                'InstalledDriverPackageProvider', 'DetectedDeviceProvider')) {
            $value = [string](Get-PrimeComparisonProperty $inventory $field)
            if (-not [string]::IsNullOrWhiteSpace($value)) {
                $map["Command/$name/$field"] = $value
            }
        }
    }
    return $map
}

function Add-PrimeComparisonTimings {
    param (
        [AllowNull()][object]$InputObject,
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Map,
        [int]$Depth = 0
    )
    if ($null -eq $InputObject -or $Depth -gt 10 -or
            $InputObject -is [string] -or $InputObject -is [ValueType]) { return }
    if ($InputObject -is [Collections.IEnumerable]) {
        $index = 0
        foreach ($item in @($InputObject)) {
            Add-PrimeComparisonTimings $item "$Path/$index" $Map ($Depth + 1)
            $index++
        }
        return
    }
    foreach ($property in @($InputObject.PSObject.Properties)) {
        $nextPath = "$Path/$($property.Name)"
        if ($property.Name -match '(?i)(Duration|Elapsed).*(Seconds|Ms)$' -and
                $property.Value -is [ValueType]) {
            $Map[$nextPath] = [double]$property.Value
        }
        else {
            Add-PrimeComparisonTimings $property.Value $nextPath $Map ($Depth + 1)
        }
    }
}

function Get-PrimeComparisonSafety {
    param ([Parameter(Mandatory)][object]$Evidence)
    $map = [ordered]@{}
    $discovery = Get-PrimeComparisonDiscovery $Evidence
    $storage = Get-PrimeComparisonProperty $discovery 'StorageInventory'
    foreach ($kind in @('Disks', 'Partitions')) {
        foreach ($item in @(Get-PrimeComparisonProperty $storage $kind @())) {
            $id = [string](Get-PrimeComparisonProperty $item 'StableId')
            if ([string]::IsNullOrWhiteSpace($id)) { continue }
            $map["$kind/$id"] = [pscustomobject][ordered]@{
                AddressableForMutation = Get-PrimeComparisonProperty `
                    $item 'AddressableForMutation'
                ProtectedReasons = @((Get-PrimeComparisonProperty `
                        $item 'ProtectedReasons' @()) | Sort-Object -Unique)
                SafetyFlags = @((Get-PrimeComparisonProperty `
                        $item 'SafetyFlags' @()) | Sort-Object -Unique)
            }
        }
    }
    return $map
}

function Compare-PrimeStringMap {
    param (
        [Parameter(Mandatory)][System.Collections.IDictionary]$Reference,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Candidate
    )
    $referenceKeys = @($Reference.Keys | ForEach-Object { [string]$_ })
    $candidateKeys = @($Candidate.Keys | ForEach-Object { [string]$_ })
    return [pscustomobject][ordered]@{
        Added = @($candidateKeys | Where-Object { $_ -notin $referenceKeys })
        Removed = @($referenceKeys | Where-Object { $_ -notin $candidateKeys })
        Changed = @($referenceKeys | Where-Object {
                $_ -in $candidateKeys -and
                [string]$Reference[$_] -ne [string]$Candidate[$_]
            } | ForEach-Object {
                [pscustomobject][ordered]@{
                    Name=$_; Reference=$Reference[$_]; Candidate=$Candidate[$_]
                }
            })
    }
}

function Compare-PrimeQualificationEvidence {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$ReferenceEvidence,
        [Parameter(Mandatory)][object]$CandidateEvidence,
        [ValidateRange(1.0, 10.0)][double]$TimingRegressionRatio = 1.25,
        [ValidateRange(0.0, 3600.0)][double]$TimingRegressionMinimumSeconds = 0.5
    )
    $reference = Import-PrimeQualificationEvidence $ReferenceEvidence
    $candidate = Import-PrimeQualificationEvidence $CandidateEvidence
    $capabilities = Compare-PrimeStringMap `
        (Get-PrimeComparisonCapabilities $reference) `
        (Get-PrimeComparisonCapabilities $candidate)
    $providers = Compare-PrimeStringMap `
        (Get-PrimeComparisonProviders $reference) `
        (Get-PrimeComparisonProviders $candidate)
    $referenceWarnings = @(Get-PrimeComparisonWarnings $reference)
    $candidateWarnings = @(Get-PrimeComparisonWarnings $candidate)
    $referenceTimings = [ordered]@{}
    $candidateTimings = [ordered]@{}
    Add-PrimeComparisonTimings $reference 'Evidence' $referenceTimings
    Add-PrimeComparisonTimings $candidate 'Evidence' $candidateTimings
    $timingRegressions = @($referenceTimings.Keys | Where-Object {
            $candidateTimings.Contains($_) -and
            [double]$candidateTimings[$_] - [double]$referenceTimings[$_] -ge
                $TimingRegressionMinimumSeconds -and
            [double]$candidateTimings[$_] -gt
                [double]$referenceTimings[$_] * $TimingRegressionRatio
        } | ForEach-Object {
            [pscustomobject][ordered]@{
                Path=$_; Reference=[double]$referenceTimings[$_]
                Candidate=[double]$candidateTimings[$_]
                Delta=[double]$candidateTimings[$_] - [double]$referenceTimings[$_]
            }
        })
    $referenceSafety = Get-PrimeComparisonSafety $reference
    $candidateSafety = Get-PrimeComparisonSafety $candidate
    $safetyRegressions = New-Object System.Collections.Generic.List[object]
    foreach ($key in @($referenceSafety.Keys)) {
        if (-not $candidateSafety.Contains($key)) { continue }
        $before = $referenceSafety[$key]
        $after = $candidateSafety[$key]
        $removedProtection = @($before.ProtectedReasons | Where-Object {
                $_ -notin @($after.ProtectedReasons)
            })
        $addedFlags = @($after.SafetyFlags | Where-Object {
                $_ -notin @($before.SafetyFlags)
            })
        if ($removedProtection.Count -gt 0 -or $addedFlags.Count -gt 0 -or
                ($before.AddressableForMutation -eq $true -and
                    $after.AddressableForMutation -eq $false)) {
            $safetyRegressions.Add([pscustomobject][ordered]@{
                    Identity=$key; RemovedProtectedReasons=$removedProtection
                    AddedSafetyFlags=$addedFlags
                    AddressabilityChanged=$before.AddressableForMutation -ne
                        $after.AddressableForMutation
                })
        }
    }
    $referenceTime = Get-PrimeComparisonProperty $reference 'Time'
    if ($null -eq $referenceTime) {
        $referenceTime = Get-PrimeComparisonProperty `
            (Get-PrimeComparisonDiscovery $reference) 'Time'
    }
    $candidateTime = Get-PrimeComparisonProperty $candidate 'Time'
    if ($null -eq $candidateTime) {
        $candidateTime = Get-PrimeComparisonProperty `
            (Get-PrimeComparisonDiscovery $candidate) 'Time'
    }
    $timestampTrustChange = [pscustomobject][ordered]@{
        Changed = [bool](Get-PrimeComparisonProperty $referenceTime `
                'TimestampsTrusted' $false) -ne
            [bool](Get-PrimeComparisonProperty $candidateTime `
                'TimestampsTrusted' $false)
        ReferenceTrusted = [bool](Get-PrimeComparisonProperty `
            $referenceTime 'TimestampsTrusted' $false)
        CandidateTrusted = [bool](Get-PrimeComparisonProperty `
            $candidateTime 'TimestampsTrusted' $false)
        ReferenceSource = Get-PrimeComparisonProperty $referenceTime 'TimeSource'
        CandidateSource = Get-PrimeComparisonProperty $candidateTime 'TimeSource'
        ReferenceConfidence = Get-PrimeComparisonProperty `
            $referenceTime 'TimeSourceConfidence'
        CandidateConfidence = Get-PrimeComparisonProperty `
            $candidateTime 'TimeSourceConfidence'
    }
    return [pscustomobject][ordered]@{
        SchemaId='evac.qualification-comparison'
        SchemaVersion='1.0'
        ComparedAtUtc=[DateTime]::UtcNow.ToString('o')
        Capabilities=$capabilities
        Warnings=[pscustomobject][ordered]@{
            Added=@($candidateWarnings | Where-Object { $_ -notin $referenceWarnings })
            Removed=@($referenceWarnings | Where-Object { $_ -notin $candidateWarnings })
        }
        Providers=$providers
        TimingRegressions=$timingRegressions
        SafetyStateRegressions=$safetyRegressions.ToArray()
        TimestampTrustChange=$timestampTrustChange
    }
}

Export-ModuleMember -Function 'Compare-PrimeQualificationEvidence'
