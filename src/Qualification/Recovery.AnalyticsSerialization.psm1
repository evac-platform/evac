#Requires -Version 5.1

function Compress-RecoveryAnalyticsEvidence {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Evidence)

    # Normalize to the JSON data model before comparing serialized objects.
    $tree = $Evidence | ConvertTo-Json -Depth 80 -Compress | ConvertFrom-Json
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

Export-ModuleMember -Function Compress-RecoveryAnalyticsEvidence,Expand-RecoveryAnalyticsEvidence
