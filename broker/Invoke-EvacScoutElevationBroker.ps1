#requires -Version 5.1

<#
.SYNOPSIS
Processes allowlisted WinPE/DISM requests from a protected queue as SYSTEM.

.DESCRIPTION
This script is installed at C:\ProgramData\EvacScoutElevation and invoked by
a scheduled task with a fixed command line. It never accepts a command, script
path, or request path as an argument. Requests are claimed into a SYSTEM-only
directory before they are parsed.
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$BrokerVersion = '1.5.3'
$WinreSourceHelperSha256 = 'EVAC_MSI_WINRE_HELPER_SHA256'
$BrokerRoot = 'C:\ProgramData\EvacScoutElevation'
$QueueRoot = Join-Path $BrokerRoot 'Queue'
$ProcessingRoot = Join-Path $BrokerRoot 'Processing'
$ResultRoot = Join-Path $BrokerRoot 'Results'
$LogRoot = Join-Path $BrokerRoot 'Logs'
$LogFile = Join-Path $LogRoot 'broker.log'
$DismPath = Join-Path $env:SystemRoot 'System32\dism.exe'
$script:ActiveRequestId = '-'

# Paths the broker may use for WIM files that can later be committed.
$WritableImageRoots = @(
    'C:\Dev\winpe-recovery-platform',
    'C:\ProgramData\EVAC',
    'C:\WinPE-Recovery-Integration',
    'C:\DISM-Readiness-Test'
)

# Whole removable/fixed drive roots are intentionally not allowed. These two
# exact files preserve the D:/E: workflow discussed during broker design.
$ExactWritableImageFiles = @(
    'D:\windows-pe.wim',
    'E:\windows-pe.wim'
)

# Get-WimInfo may also inspect the stock ADK images. Mount-Wim may not mount an
# ADK image directly; copy it into a writable root first.
$ReadableImageRoots = @(
    'C:\Dev\winpe-recovery-platform',
    'C:\ProgramData\EVAC',
    'C:\WinPE-Recovery-Integration',
    'C:\DISM-Readiness-Test',
    'C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit'
)

# Metadata inspection only: this exact file is produced by the pinned,
# privileged WinRE source helper. No WinRE directory is an allowed root.
$ProtectedWinreMetadataPath = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'EVAC\WinreSource\source.wim'

$ExactReadableImageFiles = @(
    'D:\windows-pe.wim',
    'E:\windows-pe.wim'
)

$AllowedMountRoots = @(
    'C:\Dev\winpe-recovery-platform',
    'C:\ProgramData\EVAC',
    'C:\WinPE-Recovery-Integration',
    'C:\DISM-Readiness-Test',
    'C:\Mount',
    'C:\Mounts'
)

# Add-Package may read explicit package files from these locations. Directory
# package paths are rejected so DISM cannot recursively discover unintended
# packages. The ADK path is a package source only; the broker never writes to it.
$AllowedPackageRoots = @(
    'C:\Dev\winpe-recovery-platform',
    'C:\ProgramData\EVAC',
    'C:\WinPE-Recovery-Integration',
    'C:\DISM-Readiness-Test',
    'C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit'
)

$AllowedOperations = @(
    'Mount-Wim',
    'Dismount-Wim-Save',
    'Dismount-Wim-Discard',
    'Cleanup-Wim',
    'Get-MountedWim',
    'Get-WimInfo',
    'Get-Packages',
    'Add-Package',
    'Get-PackageInfo',
    'Set-ScoutStartnet',
    'Set-ScoutWinpeshl',
    'Prepare-WinreWifiSource'
)

$AllowedRequestProperties = @(
    'Id',
    'Operation',
    'ImagePath',
    'MountPath',
    'PackagePaths',
    'Index',
    'CreatedAt',
    'SuppressWinreShell'
)

function Assert-ScoutPackagedWifiHelper {
    param([Parameter(Mandatory)][string]$Path)
    $trusted = @('S-1-5-18','S-1-5-32-544','S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    $install = Split-Path -Parent $Path
    for($cursor=$Path;$cursor;){
        Assert-NoExistingReparsePoint -Path $cursor
        $acl = Get-Acl -LiteralPath $cursor -ErrorAction Stop
        $sd = [Security.AccessControl.RawSecurityDescriptor]::new($acl.GetSecurityDescriptorBinaryForm(),0)
        if($null -eq $sd.DiscretionaryAcl -or $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted){
            throw 'Wi-Fi helper path is not protected.'
        }
        $rights = [Security.AccessControl.FileSystemRights]'Write,Delete,DeleteSubdirectoriesAndFiles,ChangePermissions,TakeOwnership'
        if($cursor -ne $Path -and $cursor -ne $install){
            $rights = $rights -band (-bnot [int][Security.AccessControl.FileSystemRights]'WriteData,AppendData')
        }
        foreach($rule in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])){
            if($rule.AccessControlType -eq 'Allow' -and ($rule.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) -eq 0 -and
                ($rule.FileSystemRights -band $rights) -and $rule.IdentityReference.Value -notin $trusted){
                throw 'Wi-Fi helper path is not protected.'
            }
        }
        $next = Split-Path -Parent $cursor
        if($next -eq $cursor){break}
        $cursor=$next
    }
}

function Disable-ScoutCopiedWinreShell {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$System32Path)
    # Called only after active read/write mount and ancestor validation.
    $shellPath = Join-Path $System32Path 'winpeshl.ini'
    if (Test-Path -LiteralPath $shellPath) {
        Assert-ScoutStartnetTarget -LiteralPath $shellPath
        try { Remove-Item -LiteralPath $shellPath -Force -ErrorAction Stop }
        catch [UnauthorizedAccessException] {
            Repair-ScoutStartnetAcl -LiteralPath $shellPath
            Remove-Item -LiteralPath $shellPath -Force -ErrorAction Stop
        }
    }
    if (Test-Path -LiteralPath $shellPath) { throw 'Copied WinRE shell suppression failed.' }
}

function Write-BrokerLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Message,

        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )

    $timestamp = [DateTime]::UtcNow.ToString('o')
    $singleLine = $Message -replace '[\r\n]+', ' '
    Add-Content -LiteralPath $LogFile -Encoding UTF8 -Value (
        '[{0}] [{1}] [{2}] {3}' -f $timestamp, $Level, $script:ActiveRequestId, $singleLine
    )
}

function ConvertTo-NormalizedLocalPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        throw 'A required path is empty.'
    }

    if ($Path.Length -gt 240) {
        throw 'Paths longer than 240 characters are not accepted by this broker.'
    }

    if ($Path -match '[\x00-\x1f]' -or $Path.IndexOfAny([IO.Path]::GetInvalidPathChars()) -ge 0) {
        throw 'The path contains invalid or control characters.'
    }

    if ($Path -notmatch '^[A-Za-z]:\\') {
        throw 'Only absolute, drive-letter local paths are allowed. UNC and provider paths are rejected.'
    }

    if ($Path.Substring(2).Contains(':')) {
        throw 'NTFS alternate data stream paths are not allowed.'
    }

    foreach ($segment in ($Path.Substring(3) -split '\\')) {
        if ($segment.EndsWith('.') -or $segment.EndsWith(' ')) {
            throw 'Path segments ending in a dot or space are not allowed.'
        }
    }

    $fullPath = [IO.Path]::GetFullPath($Path)
    $volumeRoot = [IO.Path]::GetPathRoot($fullPath)
    if (-not $fullPath.Equals($volumeRoot, [StringComparison]::OrdinalIgnoreCase)) {
        $fullPath = $fullPath.TrimEnd('\')
    }

    return $fullPath
}

function Test-IsPathWithinRoot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string]$Root,

        [switch]$AllowRootItself
    )

    $normalizedRoot = ConvertTo-NormalizedLocalPath -Path $Root

    if ($Path.Equals($normalizedRoot, [StringComparison]::OrdinalIgnoreCase)) {
        return [bool]$AllowRootItself
    }

    $rootWithSeparator = $normalizedRoot
    if (-not $rootWithSeparator.EndsWith('\')) {
        $rootWithSeparator += '\'
    }

    return $Path.StartsWith($rootWithSeparator, [StringComparison]::OrdinalIgnoreCase)
}

function Assert-NoExistingReparsePoint {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $current = $Path
    $volumeRoot = [IO.Path]::GetPathRoot($Path)

    while ($true) {
        if (Test-Path -LiteralPath $current) {
            $item = Get-Item -LiteralPath $current -Force
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "Reparse points and junctions are not allowed in broker paths: $current"
            }
        }

        if ($current.Equals($volumeRoot, [StringComparison]::OrdinalIgnoreCase)) {
            break
        }

        $parent = [IO.Directory]::GetParent($current)
        if ($null -eq $parent) {
            throw "Could not validate the path ancestry: $Path"
        }

        $current = $parent.FullName
    }
}

function Resolve-AllowlistedPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [string[]]$AllowedRoots = @(),

        [string[]]$AllowedExactFiles = @(),

        [switch]$AllowRootItself
    )

    $fullPath = ConvertTo-NormalizedLocalPath -Path $Path
    $isAllowed = $false

    foreach ($exactFile in $AllowedExactFiles) {
        $normalizedFile = ConvertTo-NormalizedLocalPath -Path $exactFile
        if ($fullPath.Equals($normalizedFile, [StringComparison]::OrdinalIgnoreCase)) {
            $isAllowed = $true
            break
        }
    }

    if (-not $isAllowed) {
        foreach ($root in $AllowedRoots) {
            if (Test-IsPathWithinRoot -Path $fullPath -Root $root -AllowRootItself:$AllowRootItself) {
                $isAllowed = $true
                break
            }
        }
    }

    if (-not $isAllowed) {
        throw "Path is outside the broker allowlist: $fullPath"
    }

    Assert-NoExistingReparsePoint -Path $fullPath
    return $fullPath
}

function Resolve-AllowlistedImagePath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [switch]$ReadOnly
    )

    if ($ReadOnly) {
        $fullPath = Resolve-AllowlistedPath `
            -Path $Path `
            -AllowedRoots $ReadableImageRoots `
            -AllowedExactFiles ($ExactReadableImageFiles + $ProtectedWinreMetadataPath)
    }
    else {
        $fullPath = Resolve-AllowlistedPath `
            -Path $Path `
            -AllowedRoots $WritableImageRoots `
            -AllowedExactFiles $ExactWritableImageFiles
    }

    if (-not [IO.Path]::GetExtension($fullPath).Equals('.wim', [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Only .wim image files are accepted.'
    }

    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        throw "WIM image file not found: $fullPath"
    }

    Assert-NoExistingReparsePoint -Path $fullPath
    if ($ReadOnly -and $fullPath.Equals($ProtectedWinreMetadataPath, [StringComparison]::OrdinalIgnoreCase)) {
        Assert-ScoutPackagedWifiHelper -Path $fullPath
    }
    return $fullPath
}

function Resolve-AllowlistedMountPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [switch]$MustExist
    )

    # The allowlisted root itself is never a valid mount directory.
    $fullPath = Resolve-AllowlistedPath -Path $Path -AllowedRoots $AllowedMountRoots

    if ($MustExist -and -not (Test-Path -LiteralPath $fullPath -PathType Container)) {
        throw "Mount directory not found: $fullPath"
    }

    if ((Test-Path -LiteralPath $fullPath) -and -not (Test-Path -LiteralPath $fullPath -PathType Container)) {
        throw "Mount path is not a directory: $fullPath"
    }

    Assert-NoExistingReparsePoint -Path $fullPath
    return $fullPath
}

function Resolve-AllowlistedPackagePath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $fullPath = Resolve-AllowlistedPath -Path $Path -AllowedRoots $AllowedPackageRoots
    $extension = [IO.Path]::GetExtension($fullPath)
    if ($extension -notin @('.cab', '.msu')) {
        throw "Only explicit .cab or .msu package files are accepted: $fullPath"
    }

    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        throw "Package file not found: $fullPath"
    }

    Assert-NoExistingReparsePoint -Path $fullPath
    return $fullPath
}

function Get-RequiredRequestString {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [psobject]$Request,

        [Parameter(Mandatory)]
        [string]$Name
    )

    $property = $Request.PSObject.Properties[$Name]
    if ($null -eq $property -or [string]::IsNullOrWhiteSpace([string]$property.Value)) {
        throw "Request property '$Name' is required."
    }

    return [string]$property.Value
}

function Get-RequiredRequestStringArray {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [psobject]$Request,

        [Parameter(Mandatory)]
        [string]$Name,

        [ValidateRange(1, 100)]
        [int]$MaximumCount = 100
    )

    $property = $Request.PSObject.Properties[$Name]
    if ($null -eq $property) {
        throw "Request property '$Name' is required."
    }

    $values = @($property.Value)
    if ($values.Count -lt 1 -or $values.Count -gt $MaximumCount) {
        throw "Request property '$Name' must contain between 1 and $MaximumCount values."
    }

    $result = New-Object 'Collections.Generic.List[string]'
    foreach ($value in $values) {
        if ($value -isnot [string] -or [string]::IsNullOrWhiteSpace($value)) {
            throw "Every value in request property '$Name' must be a non-empty string."
        }
        $result.Add([string]$value)
    }

    return $result.ToArray()
}

function Assert-RequestShape {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [psobject]$Request,

        [Parameter(Mandatory)]
        [string]$FileRequestId
    )

    foreach ($property in $Request.PSObject.Properties) {
        if ($property.Name -notin $AllowedRequestProperties) {
            throw "Unexpected request property: $($property.Name)"
        }
    }

    $bodyRequestId = Get-RequiredRequestString -Request $Request -Name 'Id'
    $parsedId = [guid]::Empty
    if (-not [guid]::TryParseExact($bodyRequestId, 'D', [ref]$parsedId)) {
        throw 'Request Id is not a canonical GUID.'
    }

    if (-not $parsedId.ToString('D').Equals($FileRequestId, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The request Id does not match its queue filename.'
    }

    $operation = Get-RequiredRequestString -Request $Request -Name 'Operation'
    if ($operation -notin $AllowedOperations) {
        throw "Operation is not approved: $operation"
    }

    if ($operation -eq 'Prepare-WinreWifiSource') {
        foreach ($property in $Request.PSObject.Properties) {
            if ($property.Name -notin @('Id', 'Operation', 'CreatedAt')) {
                throw 'Prepare-WinreWifiSource takes no operation arguments.'
            }
        }
    }

    if ($operation -in @('Set-ScoutStartnet', 'Set-ScoutWinpeshl')) {
        $allowedProperties = @('Id', 'Operation', 'MountPath', 'CreatedAt')
        if ($operation -eq 'Set-ScoutStartnet') { $allowedProperties += 'SuppressWinreShell' }
        foreach ($property in $Request.PSObject.Properties) {
            if ($property.Name -notin $allowedProperties) {
                throw "Set-ScoutStartnet accepts only MountPath; unexpected request property: $($property.Name)"
            }
        }
    }

    if ($Request.PSObject.Properties['SuppressWinreShell']) {
        if ($operation -ne 'Set-ScoutStartnet' -or $Request.SuppressWinreShell -isnot [bool]) {
            throw 'SuppressWinreShell must be a Boolean on fixed Scout startup only.'
        }
    }
    if ($operation -eq 'Get-WimInfo') {
        $allowedProperties = @('Id', 'Operation', 'ImagePath', 'Index', 'CreatedAt')
        foreach ($property in $Request.PSObject.Properties) {
            if ($property.Name -notin $allowedProperties) {
                throw "Get-WimInfo accepts only ImagePath and an optional Index; unexpected request property: $($property.Name)"
            }
        }
    }

    $createdAtText = Get-RequiredRequestString -Request $Request -Name 'CreatedAt'
    $createdAt = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParse(
        $createdAtText,
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::RoundtripKind,
        [ref]$createdAt
    )) {
        throw 'CreatedAt must be an ISO 8601 timestamp.'
    }

    $now = [DateTimeOffset]::UtcNow
    if ($createdAt -lt $now.AddDays(-1) -or $createdAt -gt $now.AddMinutes(5)) {
        throw 'Request timestamp is outside the accepted window.'
    }

    return $operation
}

function Get-ActiveMountedImageRecord {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$MountPath,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string[]]$DismOutput
    )

    $records = New-Object 'Collections.Generic.List[object]'
    $current = $null
    foreach ($line in $DismOutput) {
        if ($line -match '^\s*Mount Dir\s*:\s*(?<value>.+?)\s*$') {
            if ($null -ne $current) {
                $records.Add([pscustomobject]$current)
            }
            $current = [ordered]@{
                MountPath = $Matches['value']
                Status = $null
                ReadWrite = $null
            }
            continue
        }

        if ($null -eq $current) {
            continue
        }

        if ($line -match '^\s*Status\s*:\s*(?<value>.+?)\s*$') {
            $current.Status = $Matches['value']
        }
        elseif ($line -match '^\s*Mounted Read/Write\s*:\s*(?<value>.+?)\s*$') {
            $current.ReadWrite = $Matches['value']
        }
    }
    if ($null -ne $current) {
        $records.Add([pscustomobject]$current)
    }

    $matchingRecords = @(
        foreach ($record in $records) {
            try {
                $reportedPath = ConvertTo-NormalizedLocalPath -Path ([string]$record.MountPath)
                if ($reportedPath.Equals($MountPath, [StringComparison]::OrdinalIgnoreCase)) {
                    $record.MountPath = $reportedPath
                    $record
                }
            }
            catch {
                Write-BrokerLog -Level 'WARN' -Message (
                    'Ignoring an invalid mount path reported by DISM: {0}' -f $record.MountPath
                )
            }
        }
    )

    if ($matchingRecords.Count -ne 1) {
        throw "DISM did not report exactly one actively mounted image at the normalized path: $MountPath"
    }

    $matchingRecord = $matchingRecords[0]
    if (-not ([string]$matchingRecord.Status).Equals('Ok', [StringComparison]::OrdinalIgnoreCase)) {
        throw "DISM reported that the mounted image is not active and healthy at '$MountPath': $($matchingRecord.Status)"
    }
    if (-not ([string]$matchingRecord.ReadWrite).Equals('Yes', [StringComparison]::OrdinalIgnoreCase)) {
        throw "DISM did not report a writable mounted image at '$MountPath': $($matchingRecord.ReadWrite)"
    }

    return $matchingRecord
}

function Repair-ScoutStartnetAcl {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$LiteralPath
    )

    $takeownPath = Join-Path $env:SystemRoot 'System32\takeown.exe'
    $icaclsPath = Join-Path $env:SystemRoot 'System32\icacls.exe'
    foreach ($toolPath in @($takeownPath, $icaclsPath)) {
        if (-not (Test-Path -LiteralPath $toolPath -PathType Leaf)) {
            throw "Required ACL repair tool was not found: $toolPath"
        }
    }

    # LiteralPath is always the internally constructed, fixed startnet.cmd path.
    # Neither command uses /R or /T, so no parent or sibling ACL can be changed.
    Write-BrokerLog -Level 'WARN' -Message "Repairing ownership on the fixed file only: $LiteralPath"
    $takeownOutput = @(& $takeownPath '/F' $LiteralPath '/A' 2>&1 | ForEach-Object { [string]$_ })
    if ($LASTEXITCODE -ne 0) {
        throw "Could not take ownership of the fixed startnet.cmd file. $($takeownOutput -join ' ')"
    }

    Write-BrokerLog -Level 'WARN' -Message "Granting SYSTEM access on the fixed file only: $LiteralPath"
    $icaclsOutput = @(& $icaclsPath $LiteralPath '/grant' '*S-1-5-18:F' 2>&1 | ForEach-Object { [string]$_ })
    if ($LASTEXITCODE -ne 0) {
        throw "Could not grant SYSTEM access to the fixed startnet.cmd file. $($icaclsOutput -join ' ')"
    }
}

function Assert-ScoutStartnetTarget {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$LiteralPath
    )

    if (-not (Test-Path -LiteralPath $LiteralPath)) {
        return
    }
    if (-not (Test-Path -LiteralPath $LiteralPath -PathType Leaf)) {
        throw "The fixed startnet.cmd target is not a file: $LiteralPath"
    }

    $item = Get-Item -LiteralPath $LiteralPath -Force
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) {
        return
    }

    # DISM projects unmaterialized WIM files with Microsoft's non-name-surrogate
    # WIM reparse tag. Permit only that exact tag on this exact fixed file; all
    # ancestry remains subject to the generic no-reparse-point check.
    $fsutilPath = Join-Path $env:SystemRoot 'System32\fsutil.exe'
    if (-not (Test-Path -LiteralPath $fsutilPath -PathType Leaf)) {
        throw "Required reparse-tag inspection tool was not found: $fsutilPath"
    }
    $tagOutput = @(& $fsutilPath 'reparsepoint' 'query' $LiteralPath 2>&1 | ForEach-Object { [string]$_ })
    if ($LASTEXITCODE -ne 0) {
        throw "Could not inspect the fixed startnet.cmd reparse tag: $LiteralPath"
    }
    $tagText = $tagOutput -join "`n"
    $tagMatches = [regex]::Matches($tagText, '(?im)^\s*[^:\r\n]+:\s*0x(?<tag>[0-9a-f]{8})\s*$')
    if ($tagMatches.Count -ne 1 -or
            -not $tagMatches[0].Groups['tag'].Value.Equals(
                '80000008',
                [StringComparison]::OrdinalIgnoreCase
            )) {
        throw "The fixed startnet.cmd target has an unapproved reparse tag: $LiteralPath"
    }

    Write-BrokerLog -Message "Accepted DISM WIM projection tag 0x80000008 on fixed file: $LiteralPath"
}

function Protect-ClaimedRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $systemSid = New-Object Security.Principal.SecurityIdentifier('S-1-5-18')
    $administratorsSid = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')
    $acl = New-Object Security.AccessControl.FileSecurity
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetOwner($systemSid)

    foreach ($sid in @($systemSid, $administratorsSid)) {
        $rule = New-Object Security.AccessControl.FileSystemAccessRule(
            $sid,
            [Security.AccessControl.FileSystemRights]::FullControl,
            [Security.AccessControl.AccessControlType]::Allow
        )
        [void]$acl.AddAccessRule($rule)
    }

    Set-Acl -LiteralPath $Path -AclObject $acl
}

function Invoke-DismCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Arguments
    )

    if (-not (Test-Path -LiteralPath $DismPath -PathType Leaf)) {
        throw "DISM was not found at the expected path: $DismPath"
    }

    Write-BrokerLog -Message ('DISM {0}' -f ($Arguments -join ' '))
    $output = @(& $DismPath @Arguments 2>&1 | ForEach-Object { [string]$_ })
    $exitCode = $LASTEXITCODE

    foreach ($line in $output) {
        Write-BrokerLog -Message ("[DISM] $line")
    }

    if ($exitCode -ne 0) {
        $tail = @($output | Select-Object -Last 20) -join [Environment]::NewLine
        $exception = New-Object Exception("DISM exited with code $exitCode.`n$tail")
        $exception.Data['DismExitCode'] = $exitCode
        $exception.Data['DismOutput'] = $output
        throw $exception
    }

    return [pscustomobject]@{
        ExitCode = $exitCode
        Output = $output
    }
}

function Write-ResultFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$RequestId,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Result
    )

    $resultPath = Join-Path $ResultRoot "$RequestId.result.json"
    if (Test-Path -LiteralPath $resultPath) {
        throw "A result already exists for request $RequestId; refusing to overwrite it."
    }

    $temporaryPath = Join-Path $ResultRoot ('.{0}.{1}.tmp' -f $RequestId, [guid]::NewGuid().ToString('N'))
    $json = $Result | ConvertTo-Json -Depth 8
    $utf8WithoutBom = New-Object Text.UTF8Encoding($false)

    try {
        [IO.File]::WriteAllText($temporaryPath, $json, $utf8WithoutBom)
        [IO.File]::Move($temporaryPath, $resultPath)
    }
    finally {
        if (Test-Path -LiteralPath $temporaryPath) {
            Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction SilentlyContinue
        }
    }

    Write-BrokerLog -Message "Result written: $resultPath"
}

function Clear-StaleBrokerFile {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    $resultCutoff = [DateTime]::UtcNow.AddDays(-14)
    Get-ChildItem -LiteralPath $ResultRoot -File -Force -ErrorAction SilentlyContinue |
        Where-Object {
            $_.LastWriteTimeUtc -lt $resultCutoff -and
            ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0
        } |
        ForEach-Object {
            if ($PSCmdlet.ShouldProcess($_.FullName, 'Remove stale broker file')) {
                Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
            }
        }

    $temporaryCutoff = [DateTime]::UtcNow.AddDays(-1)
    foreach ($directory in @($QueueRoot, $ProcessingRoot)) {
        Get-ChildItem -LiteralPath $directory -File -Force -ErrorAction SilentlyContinue |
            Where-Object {
                $_.LastWriteTimeUtc -lt $temporaryCutoff -and
                ($_.Name -like '*.tmp' -or $_.Name -like '*.processing.json') -and
                ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0
            } |
            ForEach-Object {
                if ($PSCmdlet.ShouldProcess($_.FullName, 'Remove stale broker file')) {
                    Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
                }
            }
    }
}

foreach ($requiredDirectory in @($BrokerRoot, $QueueRoot, $ProcessingRoot, $ResultRoot, $LogRoot)) {
    if (-not (Test-Path -LiteralPath $requiredDirectory -PathType Container)) {
        throw "Broker directory is missing. Re-run the installer: $requiredDirectory"
    }

    $directoryItem = Get-Item -LiteralPath $requiredDirectory -Force
    if (($directoryItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Broker directories cannot be reparse points: $requiredDirectory"
    }
}

Clear-StaleBrokerFile
Write-BrokerLog -Message "Broker $BrokerVersion started."

while ($true) {
    $candidate = Get-ChildItem -LiteralPath $QueueRoot -Filter '*.request.json' -File -Force |
        Where-Object { ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0 } |
        Sort-Object CreationTimeUtc, Name |
        Select-Object -First 1

    if ($null -eq $candidate) {
        break
    }

    $script:ActiveRequestId = '-'
    $claimedPath = $null
    $requestId = $null
    $operation = $null
    $startedAt = [DateTimeOffset]::UtcNow

    if ($candidate.Name -notmatch '^(?<id>[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\.request\.json$') {
        Write-BrokerLog -Level 'WARN' -Message "Discarding a request with an invalid filename: $($candidate.Name)"
        Remove-Item -LiteralPath $candidate.FullName -Force -ErrorAction SilentlyContinue
        continue
    }

    $requestId = $Matches['id'].ToLowerInvariant()
    $script:ActiveRequestId = $requestId
    $claimedName = '{0}.{1}.processing.json' -f $requestId, [guid]::NewGuid().ToString('N')
    $claimedPath = Join-Path $ProcessingRoot $claimedName

    try {
        if (Test-Path -LiteralPath (Join-Path $ResultRoot "$requestId.result.json")) {
            throw "A result already exists for request $requestId; possible replay rejected."
        }

        Move-Item -LiteralPath $candidate.FullName -Destination $claimedPath -ErrorAction Stop
        Protect-ClaimedRequest -Path $claimedPath

        $claimedItem = Get-Item -LiteralPath $claimedPath -Force
        if ($claimedItem.Length -gt 65536) {
            throw 'Request file exceeds the 64 KiB size limit.'
        }

        $requestText = [IO.File]::ReadAllText($claimedPath, [Text.Encoding]::UTF8)
        $request = $requestText | ConvertFrom-Json -ErrorAction Stop
        $operation = Assert-RequestShape -Request $request -FileRequestId $requestId
        Write-BrokerLog -Message "Processing operation: $operation"

        $execution = $null
        $operationData = $null
        switch ($operation) {
            'Prepare-WinreWifiSource' {
                $installedRoot = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'EVAC'
                $helper = Join-Path $installedRoot 'EVAC-WinreSource.exe'
                if ($WinreSourceHelperSha256 -cnotmatch '^[0-9a-f]{64}$') {
                    throw 'Install the servicing broker from the matching Builder MSI to enable native Wi-Fi.'
                }
                Assert-ScoutPackagedWifiHelper -Path $helper
                if (Test-Path -LiteralPath ($helper + '.config')) {
                    throw 'Unexpected WinRE helper configuration; no source copy attempted.'
                }
                $heldHelper = [IO.File]::Open($helper, 'Open', 'Read', 'Read')
                try {
                    if ((Get-FileHash -LiteralPath $helper -Algorithm SHA256).Hash -ine $WinreSourceHelperSha256) {
                        throw 'The installed Wi-Fi helper does not match the approved Builder package.'
                    }
                    $process = Start-Process -FilePath $helper -WorkingDirectory $installedRoot -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
                    switch ($process.ExitCode) {
                        0 { }
                        2 { throw 'Wi-Fi needs a supported locally registered WinRE image or an administrator-provisioned WinRE under Program Files\EVAC\WinreInput. See docs/wlan-support.md. Wi-Fi off is still available.' }
                        10 { throw 'Wi-Fi helper refused the protected installation.' }
                        11 { throw 'Wi-Fi helper could not validate the Windows recovery registration.' }
                        12 { throw 'Wi-Fi cannot use this PC''s registered recovery partition safely. Use Wi-Fi off, or have an administrator provision an original matching Microsoft WinRE under Program Files\EVAC\WinreInput. See docs/wlan-support.md; do not change recovery-partition permissions.' }
                        13 { throw 'Wi-Fi helper could not write or update protected staging.' }
                        14 { throw 'Wi-Fi helper refused the fixed WinreInput directory or source.wim. An administrator must supply a local, non-redirected, protected input or remove the provisioning directory to use registered WinRE. See docs/wlan-support.md.' }
                        default { throw ('WinRE source helper stopped with exit code {0}.' -f $process.ExitCode) }
                    }
                } finally { $heldHelper.Dispose() }
                $execution = [pscustomobject]@{ ExitCode = 0; Output = @('Validated WinRE copied to fixed protected staging.') }
            }
            'Mount-Wim' {
                $imagePath = Resolve-AllowlistedImagePath -Path (
                    Get-RequiredRequestString -Request $request -Name 'ImagePath'
                )
                $mountPath = Resolve-AllowlistedMountPath -Path (
                    Get-RequiredRequestString -Request $request -Name 'MountPath'
                )

                $indexProperty = $request.PSObject.Properties['Index']
                $index = 0
                if ($null -eq $indexProperty -or -not [int]::TryParse(
                    [string]$indexProperty.Value,
                    [ref]$index
                ) -or $index -lt 1 -or $index -gt 1000) {
                    throw 'Index must be an integer between 1 and 1000.'
                }

                if (-not (Test-Path -LiteralPath $mountPath)) {
                    New-Item -ItemType Directory -Path $mountPath -Force | Out-Null
                }

                if ((Get-ChildItem -LiteralPath $mountPath -Force | Select-Object -First 1)) {
                    throw "Mount directory must be empty: $mountPath"
                }

                # Re-check immediately before handing the paths to a privileged process.
                Assert-NoExistingReparsePoint -Path $imagePath
                Assert-NoExistingReparsePoint -Path $mountPath
                $execution = Invoke-DismCommand -Arguments @(
                    '/English',
                    '/Mount-Image',
                    "/ImageFile:$imagePath",
                    "/Index:$index",
                    "/MountDir:$mountPath"
                )
            }

            'Dismount-Wim-Save' {
                $mountPath = Resolve-AllowlistedMountPath -Path (
                    Get-RequiredRequestString -Request $request -Name 'MountPath'
                ) -MustExist
                Assert-NoExistingReparsePoint -Path $mountPath
                $execution = Invoke-DismCommand -Arguments @(
                    '/English',
                    '/Unmount-Image',
                    "/MountDir:$mountPath",
                    '/Commit'
                )
            }

            'Dismount-Wim-Discard' {
                $mountPath = Resolve-AllowlistedMountPath -Path (
                    Get-RequiredRequestString -Request $request -Name 'MountPath'
                ) -MustExist
                Assert-NoExistingReparsePoint -Path $mountPath
                $execution = Invoke-DismCommand -Arguments @(
                    '/English',
                    '/Unmount-Image',
                    "/MountDir:$mountPath",
                    '/Discard'
                )
            }

            'Cleanup-Wim' {
                $execution = Invoke-DismCommand -Arguments @('/English', '/Cleanup-Wim')
            }

            'Get-MountedWim' {
                $execution = Invoke-DismCommand -Arguments @('/English', '/Get-MountedImageInfo')
            }

            'Get-WimInfo' {
                $imagePath = Resolve-AllowlistedImagePath -Path (
                    Get-RequiredRequestString -Request $request -Name 'ImagePath'
                ) -ReadOnly
                Assert-NoExistingReparsePoint -Path $imagePath

                $dismArguments = New-Object 'Collections.Generic.List[string]'
                $dismArguments.Add('/English')
                $dismArguments.Add('/Get-WimInfo')
                $dismArguments.Add("/WimFile:$imagePath")

                # An explicit per-index query is optional and read-only: it returns
                # architecture, version, and language detail for one already-listed
                # image instead of the file-level index summary.
                $indexProperty = $request.PSObject.Properties['Index']
                if ($null -ne $indexProperty) {
                    $index = 0
                    if (-not [int]::TryParse([string]$indexProperty.Value, [ref]$index) -or
                            $index -lt 1 -or $index -gt 1000) {
                        throw 'Index must be an integer between 1 and 1000.'
                    }
                    $dismArguments.Add("/Index:$index")
                }

                $execution = Invoke-DismCommand -Arguments $dismArguments.ToArray()
            }

            'Get-Packages' {
                $mountPath = Resolve-AllowlistedMountPath -Path (
                    Get-RequiredRequestString -Request $request -Name 'MountPath'
                ) -MustExist
                Assert-NoExistingReparsePoint -Path $mountPath
                $execution = Invoke-DismCommand -Arguments @(
                    '/English',
                    "/Image:$mountPath",
                    '/Get-Packages',
                    '/Format:Table'
                )
            }

            'Add-Package' {
                $mountPath = Resolve-AllowlistedMountPath -Path (
                    Get-RequiredRequestString -Request $request -Name 'MountPath'
                ) -MustExist
                $packagePathInputs = @(Get-RequiredRequestStringArray `
                    -Request $request `
                    -Name 'PackagePaths' `
                    -MaximumCount 100
                )
                $packagePaths = @(
                    foreach ($packagePathInput in $packagePathInputs) {
                        Resolve-AllowlistedPackagePath -Path $packagePathInput
                    }
                )

                Assert-NoExistingReparsePoint -Path $mountPath
                foreach ($packagePath in $packagePaths) {
                    Assert-NoExistingReparsePoint -Path $packagePath
                }

                $dismArguments = New-Object 'Collections.Generic.List[string]'
                $dismArguments.Add('/English')
                $dismArguments.Add("/Image:$mountPath")
                $dismArguments.Add('/Add-Package')
                foreach ($packagePath in $packagePaths) {
                    $dismArguments.Add("/PackagePath:$packagePath")
                }

                $execution = Invoke-DismCommand -Arguments $dismArguments.ToArray()
            }

            'Get-PackageInfo' {
                $packagePathInputs = @(Get-RequiredRequestStringArray `
                    -Request $request `
                    -Name 'PackagePaths' `
                    -MaximumCount 1
                )
                $packagePath = Resolve-AllowlistedPackagePath -Path $packagePathInputs[0]
                Assert-NoExistingReparsePoint -Path $packagePath
                $execution = Invoke-DismCommand -Arguments @(
                    '/English',
                    '/Online',
                    '/Get-PackageInfo',
                    "/PackagePath:$packagePath"
                )
            }

            'Set-ScoutWinpeshl' {
                $mountPath = Resolve-AllowlistedMountPath -Path (
                    Get-RequiredRequestString -Request $request -Name 'MountPath'
                ) -MustExist
                $system32Path = Join-Path $mountPath 'Windows\System32'
                Assert-NoExistingReparsePoint -Path $system32Path
                if (-not (Test-Path -LiteralPath $system32Path -PathType Container)) {
                    throw "Mounted image System32 directory not found: $system32Path"
                }
                $mountInfo = Invoke-DismCommand -Arguments @('/English', '/Get-MountedImageInfo')
                [void](Get-ActiveMountedImageRecord -MountPath $mountPath -DismOutput $mountInfo.Output)
                Assert-NoExistingReparsePoint -Path $system32Path
                $target = Join-Path $system32Path 'winpeshl.ini'
                $content = @('[LaunchApp]', 'AppPath = %SystemDrive%\EVAC\launcher\ScoutBootShell.exe', '') -join [Environment]::NewLine
                # Create one fixed file; never replace a custom configuration.
                $file = [IO.File]::Open($target, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
                try {
                    $bytes = [Text.Encoding]::ASCII.GetBytes($content)
                    $file.Write($bytes, 0, $bytes.Length)
                } finally { $file.Dispose() }
                $execution = [pscustomobject]@{ ExitCode = 0; Output = @('Fixed WinPE boot entry installed.') }
            }

            'Set-ScoutStartnet' {
                $mountPath = Resolve-AllowlistedMountPath -Path (
                    Get-RequiredRequestString -Request $request -Name 'MountPath'
                ) -MustExist
                $windowsPath = Join-Path $mountPath 'Windows'
                $system32Path = Join-Path $windowsPath 'System32'
                if (-not (Test-Path -LiteralPath $windowsPath -PathType Container)) {
                    throw "Mounted image Windows directory not found: $windowsPath"
                }
                if (-not (Test-Path -LiteralPath $system32Path -PathType Container)) {
                    throw "Mounted image System32 directory not found: $system32Path"
                }

                Assert-NoExistingReparsePoint -Path $mountPath
                Assert-NoExistingReparsePoint -Path $windowsPath
                Assert-NoExistingReparsePoint -Path $system32Path

                # This read-only DISM check must succeed before any file or ACL mutation.
                $mountedImageInfo = Invoke-DismCommand -Arguments @(
                    '/English',
                    '/Get-MountedImageInfo'
                )
                $mountedRecord = Get-ActiveMountedImageRecord `
                    -MountPath $mountPath `
                    -DismOutput $mountedImageInfo.Output

                # Only the fixed shell on a validated active read/write mount.
                if ($request.PSObject.Properties['SuppressWinreShell'] -and $request.SuppressWinreShell) {
                    Disable-ScoutCopiedWinreShell -System32Path $system32Path
                }
                $targetPath = Join-Path $system32Path 'startnet.cmd'
                Assert-ScoutStartnetTarget -LiteralPath $targetPath
                $content = @(
                    '@echo off'
                    'wpeinit'
                    'set "PATH=%SystemRoot%\System32\WindowsPowerShell\v1.0;%SystemRoot%\System32;%PATH%"'
                    'set "PATHEXT=.COM;.EXE;.BAT;.CMD"'
                    '"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoExit -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SystemDrive%\EVAC\launcher\Start-Prime.ps1"'
                    ''
                ) -join "`r`n"
                $ascii = New-Object Text.ASCIIEncoding
                $aclRepaired = $false

                try {
                    [IO.File]::WriteAllText($targetPath, $content, $ascii)
                }
                catch [UnauthorizedAccessException] {
                    if (-not (Test-Path -LiteralPath $targetPath -PathType Leaf)) {
                        throw
                    }
                    Repair-ScoutStartnetAcl -LiteralPath $targetPath
                    $aclRepaired = $true
                    [IO.File]::WriteAllText($targetPath, $content, $ascii)
                }

                $actualContent = [IO.File]::ReadAllText($targetPath, $ascii)
                if ($actualContent -cne $content) {
                    throw "The fixed startnet.cmd content failed exact read-back verification: $targetPath"
                }

                Write-BrokerLog -Message "Replaced and verified fixed recovery startup file: $targetPath"
                $execution = [pscustomobject]@{
                    ExitCode = 0
                    Output = @('Fixed recovery startnet.cmd content written and verified.')
                }
                $operationData = [ordered]@{
                    MountPath = $mountPath
                    TargetPath = $targetPath
                    DismMountStatus = [string]$mountedRecord.Status
                    DismReadWrite = [string]$mountedRecord.ReadWrite
                    Encoding = 'ASCII'
                    LineEndings = 'CRLF'
                    BytesWritten = $ascii.GetByteCount($content)
                    AclRepaired = $aclRepaired
                    ContentVerified = $true
                }
            }
        }

        $completedAt = [DateTimeOffset]::UtcNow
        $result = [ordered]@{
            SchemaVersion = 1
            BrokerVersion = $BrokerVersion
            Id = $requestId
            Operation = $operation
            Success = $true
            ExitCode = [int]$execution.ExitCode
            StartedAt = $startedAt.ToString('o')
            CompletedAt = $completedAt.ToString('o')
            DurationMs = [math]::Round(($completedAt - $startedAt).TotalMilliseconds)
            Output = @($execution.Output)
            Data = $operationData
            Error = $null
        }

        Write-ResultFile -RequestId $requestId -Result $result
    }
    catch {
        $completedAt = [DateTimeOffset]::UtcNow
        $exitCode = 1
        $failureOutput = @()

        if ($_.Exception.Data.Contains('DismExitCode')) {
            $exitCode = [int]$_.Exception.Data['DismExitCode']
        }
        if ($_.Exception.Data.Contains('DismOutput')) {
            $failureOutput = @($_.Exception.Data['DismOutput'])
        }

        Write-BrokerLog -Level 'ERROR' -Message $_.Exception.Message

        if ($null -ne $requestId -and -not (Test-Path -LiteralPath (Join-Path $ResultRoot "$requestId.result.json"))) {
            $result = [ordered]@{
                SchemaVersion = 1
                BrokerVersion = $BrokerVersion
                Id = $requestId
                Operation = $operation
                Success = $false
                ExitCode = $exitCode
                StartedAt = $startedAt.ToString('o')
                CompletedAt = $completedAt.ToString('o')
                DurationMs = [math]::Round(($completedAt - $startedAt).TotalMilliseconds)
                Output = $failureOutput
                Data = $null
                Error = $_.Exception.Message
            }

            try {
                Write-ResultFile -RequestId $requestId -Result $result
            }
            catch {
                Write-BrokerLog -Level 'ERROR' -Message "Could not write failure result: $($_.Exception.Message)"
            }
        }
    }
    finally {
        if ($null -ne $claimedPath -and (Test-Path -LiteralPath $claimedPath)) {
            Remove-Item -LiteralPath $claimedPath -Force -ErrorAction SilentlyContinue
        }
    }
}

$script:ActiveRequestId = '-'
Write-BrokerLog -Message 'Queue drained; broker exiting.'
exit 0
