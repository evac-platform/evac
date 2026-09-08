#Requires -Version 5.1

function ConvertTo-RecoveryEvidenceValue {
    [CmdletBinding()]
    param ([AllowNull()][object]$InputObject)

    # Do not round-trip through ConvertFrom-Json: PS 5.1 reparses ISO dates
    # and subsequently emits legacy /Date(...)/ values, losing the offset.
    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [DateTime] -or $InputObject -is [DateTimeOffset]) {
        return $InputObject.ToString('o', [Globalization.CultureInfo]::InvariantCulture)
    }
    if ($InputObject -is [string] -or $InputObject -is [ValueType]) { return $InputObject }
    if ($InputObject -is [Collections.IDictionary]) {
        $record = [ordered]@{}
        foreach ($key in $InputObject.Keys) {
            $record[[string]$key] = ConvertTo-RecoveryEvidenceValue $InputObject[$key]
        }
        return [pscustomobject]$record
    }
    if ($InputObject -is [Collections.IEnumerable]) {
        return ,@(foreach ($item in $InputObject) { ConvertTo-RecoveryEvidenceValue $item })
    }
    $record = [ordered]@{}
    foreach ($property in $InputObject.PSObject.Properties) {
        $record[$property.Name] = ConvertTo-RecoveryEvidenceValue $property.Value
    }
    return [pscustomobject]$record
}

function Compress-RecoveryAnalyticsEvidence {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Evidence)

    # Normalize to the JSON data model before comparing serialized objects.
    $tree = ConvertTo-RecoveryEvidenceValue $Evidence
    $counts = @{}
    function Measure-Node($node) {
        if ($null -eq $node -or $node -is [string] -or $node -is [ValueType]) { return }
        $key = ConvertTo-Json -InputObject $node -Depth 80 -Compress
        if ($key.Length -ge 256) {
            if (-not $counts.ContainsKey($key)) { $counts[$key] = 0 }
            $counts[$key]++
        }
        if ($node -is [array]) { foreach ($item in $node) { Measure-Node $item } }
        else { foreach ($property in $node.PSObject.Properties) { Measure-Node $property.Value } }
    }
    Measure-Node $tree
    $ids = @{}
    $shared = [ordered]@{}
    function Convert-Node($node, [bool]$inline = $false) {
        if ($null -eq $node -or $node -is [string] -or $node -is [ValueType]) { return $node }
        $key = ConvertTo-Json -InputObject $node -Depth 80 -Compress
        if (-not $inline -and $counts.ContainsKey($key) -and $counts[$key] -gt 1) {
            if (-not $ids.ContainsKey($key)) {
                $id = 'object{0}' -f $ids.Count
                $ids[$key] = $id
                $shared[$id] = Convert-Node $node $true
            }
            return [pscustomobject]@{ '$ref' = $ids[$key] }
        }
        if ($node -is [array]) {
            $items = @($node | ForEach-Object { Convert-Node $_ })
            return ,$items
        }
        $record = [ordered]@{}
        foreach ($property in $node.PSObject.Properties) {
            $record[$property.Name] = Convert-Node $property.Value
        }
        return [pscustomobject]$record
    }
    $document = Convert-Node $tree $true
    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.analytics-dump'
        SchemaVersion = '2.0'
        ReferenceFormat = 'SharedObjects key; expand before interpreting evidence'
        SharedObjects = [pscustomobject]$shared
        Document = $document
    }
}

function Expand-RecoveryAnalyticsEvidence {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Evidence)
    if ($Evidence.SchemaVersion -ne '2.0' -or
            $null -eq $Evidence.PSObject.Properties['SharedObjects']) { return $Evidence }
    function Expand-Node($node, [string[]]$stack = @()) {
        if ($null -eq $node -or $node -is [string] -or $node -is [ValueType]) { return $node }
        if ($node -is [array]) {
            return ,@($node | ForEach-Object { Expand-Node $_ $stack })
        }
        if ($node.PSObject.Properties.Name -contains '$ref') {
            $id = [string]$node.'$ref'
            $property = $Evidence.SharedObjects.PSObject.Properties[$id]
            if ($null -eq $property -or $id -in $stack) { throw "Invalid analytics reference: $id" }
            return Expand-Node $property.Value @($stack + $id)
        }
        $record = [ordered]@{}
        foreach ($property in $node.PSObject.Properties) {
            $record[$property.Name] = Expand-Node $property.Value $stack
        }
        return [pscustomobject]$record
    }
    return Expand-Node $Evidence.Document
}

Export-ModuleMember -Function Compress-RecoveryAnalyticsEvidence,Expand-RecoveryAnalyticsEvidence,ConvertTo-RecoveryEvidenceValue
