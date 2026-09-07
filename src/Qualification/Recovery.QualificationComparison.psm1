#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-RecoveryComparisonProperty {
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

function Import-RecoveryQualificationEvidence {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Evidence)
    if ($Evidence -is [string]) {
        $resolved = $ExecutionContext.SessionState.Path.
            GetUnresolvedProviderPathFromPSPath([string]$Evidence)
        $Evidence = Get-Content -LiteralPath $resolved -Raw -ErrorAction Stop |
            ConvertFrom-Json -ErrorAction Stop
    }
    if ((Get-RecoveryComparisonProperty $Evidence 'SchemaVersion') -eq '2.0' -and
            $null -ne (Get-RecoveryComparisonProperty $Evidence 'SharedObjects')) {
        Import-Module (Join-Path $PSScriptRoot 'Recovery.AnalyticsSerialization.psm1') -ErrorAction Stop
        return Expand-RecoveryAnalyticsEvidence -Evidence $Evidence
    }
    return $Evidence
}

function Get-RecoveryComparisonDiscovery {
    param ([Parameter(Mandatory)][object]$Evidence)
    $discovery = Get-RecoveryComparisonProperty $Evidence 'Discovery'
    if ($null -ne $discovery) { return $discovery }
    return $Evidence
}

function Get-RecoveryComparisonCapabilities {
    param ([Parameter(Mandatory)][object]$Evidence)
    $map = [ordered]@{}
    $discovery = Get-RecoveryComparisonDiscovery $Evidence
    $runtime = Get-RecoveryComparisonProperty $discovery 'RuntimeQualification'
    foreach ($check in @(Get-RecoveryComparisonProperty $runtime 'Checks' @())) {
        $name = [string](Get-RecoveryComparisonProperty $check 'Name')
        if (-not [string]::IsNullOrWhiteSpace($name)) {
            $map["Runtime/$name"] = [string](Get-RecoveryComparisonProperty `
                $check 'Passed' 'Unknown')
        }
    }
    $preflight = Get-RecoveryComparisonProperty $discovery 'Preflight'
    $preflightData = Get-RecoveryComparisonProperty $preflight 'Data' $preflight
    foreach ($check in @(Get-RecoveryComparisonProperty $preflightData 'Checks' @())) {
        $name = [string](Get-RecoveryComparisonProperty $check 'Name')
        if (-not [string]::IsNullOrWhiteSpace($name)) {
            $map["Preflight/$name"] = [string](Get-RecoveryComparisonProperty `
                $check 'Passed' 'Unknown')
        }
    }
    foreach ($command in @(Get-RecoveryComparisonProperty `
                $Evidence 'CommandOutputs' @())) {
        $name = [string](Get-RecoveryComparisonProperty $command 'Name')
        if (-not [string]::IsNullOrWhiteSpace($name)) {
            $map["Command/$name"] = [string](Get-RecoveryComparisonProperty `
                $command 'Status' 'Unknown')
        }
    }
    return $map
}

function Get-RecoveryComparisonWarnings {
    param ([Parameter(Mandatory)][object]$Evidence)
    $items = New-Object System.Collections.Generic.List[string]
    $time = Get-RecoveryComparisonProperty $Evidence 'Time'
    if ($null -eq $time) {
        $time = Get-RecoveryComparisonProperty `
            (Get-RecoveryComparisonDiscovery $Evidence) 'Time'
    }
    foreach ($warning in @(Get-RecoveryComparisonProperty $time 'Warnings' @())) {
        if (-not [string]::IsNullOrWhiteSpace([string]$warning)) {
            $items.Add("Time: $warning")
        }
    }
    foreach ($command in @(Get-RecoveryComparisonProperty `
                $Evidence 'CommandOutputs' @())) {
        $name = [string](Get-RecoveryComparisonProperty $command 'Name' 'Unknown')
        $data = Get-RecoveryComparisonProperty $command 'Data'
        $inventory = Get-RecoveryComparisonProperty $data 'Inventory' $data
        foreach ($warning in @(Get-RecoveryComparisonProperty `
                    $inventory 'Warnings' @())) {
            if (-not [string]::IsNullOrWhiteSpace([string]$warning)) {
                $items.Add("Command/$name`: $warning")
            }
        }
    }
    return @($items | Sort-Object -Unique)
}

function Get-RecoveryComparisonProviders {
    param ([Parameter(Mandatory)][object]$Evidence)
    $map = [ordered]@{}
    foreach ($command in @(Get-RecoveryComparisonProperty `
                $Evidence 'CommandOutputs' @())) {
        $name = [string](Get-RecoveryComparisonProperty $command 'Name')
        $data = Get-RecoveryComparisonProperty $command 'Data'
        if ($name -eq 'imaging.providers') {
            foreach ($provider in @($data)) {
                $id = [string](Get-RecoveryComparisonProperty $provider 'ProviderId')
                if (-not [string]::IsNullOrWhiteSpace($id)) {
                    $map["Imaging/$id"] = [string](Get-RecoveryComparisonProperty `
                        $provider 'Version' 'Unknown')
                }
            }
        }
        $inventory = Get-RecoveryComparisonProperty $data 'Inventory' $data
        foreach ($field in @('Provider', 'AdapterProvider', 'IPProvider',
                'InstalledDriverPackageProvider', 'DetectedDeviceProvider')) {
            $value = [string](Get-RecoveryComparisonProperty $inventory $field)
            if (-not [string]::IsNullOrWhiteSpace($value)) {
                $map["Command/$name/$field"] = $value
            }
        }
    }
    return $map
}

function Add-RecoveryComparisonTimings {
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
            Add-RecoveryComparisonTimings $item "$Path/$index" $Map ($Depth + 1)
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
            Add-RecoveryComparisonTimings $property.Value $nextPath $Map ($Depth + 1)
        }
    }
}

function Get-RecoveryComparisonSafety {
    param ([Parameter(Mandatory)][object]$Evidence)
    $map = [ordered]@{}
    $discovery = Get-RecoveryComparisonDiscovery $Evidence
    $storage = Get-RecoveryComparisonProperty $discovery 'StorageInventory'
    foreach ($kind in @('Disks', 'Partitions')) {
        foreach ($item in @(Get-RecoveryComparisonProperty $storage $kind @())) {
            $id = [string](Get-RecoveryComparisonProperty $item 'StableId')
            if ([string]::IsNullOrWhiteSpace($id)) { continue }
            $map["$kind/$id"] = [pscustomobject][ordered]@{
                AddressableForMutation = Get-RecoveryComparisonProperty `
                    $item 'AddressableForMutation'
                ProtectedReasons = @((Get-RecoveryComparisonProperty `
                        $item 'ProtectedReasons' @()) | Sort-Object -Unique)
                SafetyFlags = @((Get-RecoveryComparisonProperty `
                        $item 'SafetyFlags' @()) | Sort-Object -Unique)
            }
        }
    }
    return $map
}

function Compare-RecoveryStringMap {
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

function Compare-RecoveryQualificationEvidence {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$ReferenceEvidence,
        [Parameter(Mandatory)][object]$CandidateEvidence,
        [ValidateRange(1.0, 10.0)][double]$TimingRegressionRatio = 1.25,
        [ValidateRange(0.0, 3600.0)][double]$TimingRegressionMinimumSeconds = 0.5
    )
    $reference = Import-RecoveryQualificationEvidence $ReferenceEvidence
    $candidate = Import-RecoveryQualificationEvidence $CandidateEvidence
    $capabilities = Compare-RecoveryStringMap `
        (Get-RecoveryComparisonCapabilities $reference) `
        (Get-RecoveryComparisonCapabilities $candidate)
    $providers = Compare-RecoveryStringMap `
        (Get-RecoveryComparisonProviders $reference) `
        (Get-RecoveryComparisonProviders $candidate)
    $referenceWarnings = @(Get-RecoveryComparisonWarnings $reference)
    $candidateWarnings = @(Get-RecoveryComparisonWarnings $candidate)
    $referenceTimings = [ordered]@{}
    $candidateTimings = [ordered]@{}
    Add-RecoveryComparisonTimings $reference 'Evidence' $referenceTimings
    Add-RecoveryComparisonTimings $candidate 'Evidence' $candidateTimings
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
    $referenceSafety = Get-RecoveryComparisonSafety $reference
    $candidateSafety = Get-RecoveryComparisonSafety $candidate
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
    $referenceTime = Get-RecoveryComparisonProperty $reference 'Time'
    if ($null -eq $referenceTime) {
        $referenceTime = Get-RecoveryComparisonProperty `
            (Get-RecoveryComparisonDiscovery $reference) 'Time'
    }
    $candidateTime = Get-RecoveryComparisonProperty $candidate 'Time'
    if ($null -eq $candidateTime) {
        $candidateTime = Get-RecoveryComparisonProperty `
            (Get-RecoveryComparisonDiscovery $candidate) 'Time'
    }
    $timestampTrustChange = [pscustomobject][ordered]@{
        Changed = [bool](Get-RecoveryComparisonProperty $referenceTime `
                'TimestampsTrusted' $false) -ne
            [bool](Get-RecoveryComparisonProperty $candidateTime `
                'TimestampsTrusted' $false)
        ReferenceTrusted = [bool](Get-RecoveryComparisonProperty `
            $referenceTime 'TimestampsTrusted' $false)
        CandidateTrusted = [bool](Get-RecoveryComparisonProperty `
            $candidateTime 'TimestampsTrusted' $false)
        ReferenceSource = Get-RecoveryComparisonProperty $referenceTime 'TimeSource'
        CandidateSource = Get-RecoveryComparisonProperty $candidateTime 'TimeSource'
        ReferenceConfidence = Get-RecoveryComparisonProperty `
            $referenceTime 'TimeSourceConfidence'
        CandidateConfidence = Get-RecoveryComparisonProperty `
            $candidateTime 'TimeSourceConfidence'
    }
    return [pscustomobject][ordered]@{
        SchemaId='winpe-recovery.qualification-comparison'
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

Export-ModuleMember -Function 'Compare-RecoveryQualificationEvidence'
