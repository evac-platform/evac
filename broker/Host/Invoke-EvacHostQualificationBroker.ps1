#Requires -Version 5.1
<#
.SYNOPSIS
SYSTEM broker for fixed host-side qualification tests. Not a restore broker.

.DESCRIPTION
Runs as SYSTEM through an on-demand scheduled task and drains a protected
queue. The only operation is 'Test-VhdxReader': a fixed, disposable-fixture
test of the read-only native VHDX reader. A request carries no script, path,
image or disk; any extra property is rejected. The test runs from the broker's
own Payload folder, whose files must match the SHA-256 manifest written by the
installer, in a child Windows PowerShell with a hard timeout.

This broker never opens a physical disk and never runs a restore. Restores run
inside WinPE. It is independent of the DISM broker and the qualification-VM
broker: different root, task and queue.
#>
[CmdletBinding()]
param ()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$BrokerVersion = '1.0.1'
$BrokerRoot = 'C:\ProgramData\EvacHostQualification'
$QueueRoot = Join-Path $BrokerRoot 'Queue'
$ProcessingRoot = Join-Path $BrokerRoot 'Processing'
$ResultRoot = Join-Path $BrokerRoot 'Results'
$LogRoot = Join-Path $BrokerRoot 'Logs'
$WorkRoot = Join-Path $BrokerRoot 'Work'
$PayloadRoot = Join-Path $BrokerRoot 'Payload'
$LogFile = Join-Path $LogRoot 'broker.log'
$AllowedOperations = @('Test-VhdxReader')
$AllowedRequestProperties = @('Id', 'Operation', 'CreatedAt')
$TestTimeoutSeconds = 300
$script:ActiveRequestId = '-'

function Write-BrokerLog {
    param([Parameter(Mandatory)][string]$Message, [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO')
    Add-Content -LiteralPath $LogFile -Encoding UTF8 -Value (
        '[{0}] [{1}] [{2}] {3}' -f [DateTime]::UtcNow.ToString('o'), $Level, $script:ActiveRequestId, ($Message -replace '[\r\n]+', ' '))
}

function Assert-HostRequestShape {
    param([Parameter(Mandatory)]$Request, [Parameter(Mandatory)][string]$FileRequestId)
    foreach ($property in @($Request.PSObject.Properties.Name)) {
        if ($property -cnotin $AllowedRequestProperties) { throw "Request property '$property' is not accepted." }
    }
    foreach ($property in $AllowedRequestProperties) {
        if ($null -eq $Request.PSObject.Properties[$property]) { throw "Request is missing '$property'." }
    }
    if (-not ([string]$Request.Id).Equals($FileRequestId, [StringComparison]::OrdinalIgnoreCase)) { throw 'Request Id does not match its file name.' }
    if ($Request.Operation -isnot [string] -or $Request.Operation -cnotin $AllowedOperations) { throw 'Operation is not allowlisted.' }
    $created = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParse([string]$Request.CreatedAt, [ref]$created)) { throw 'CreatedAt is not a timestamp.' }
    $age = [DateTimeOffset]::UtcNow - $created
    if ($age.TotalMinutes -gt 30 -or $age.TotalMinutes -lt -5) { throw 'Request is stale or from the future.' }
    [string]$Request.Operation
}

function Test-HostPayloadIntegrity {
    param([Parameter(Mandatory)][string]$Root)
    $manifestPath = Join-Path $Root 'payload.manifest.json'
    $manifest = Get-Content -LiteralPath $manifestPath -Raw -ErrorAction Stop | ConvertFrom-Json
    $expected = @{}
    foreach ($file in @($manifest.Files)) { $expected[[string]$file.Name] = [string]$file.Sha256 }
    if ($expected.Count -eq 0) { throw 'Payload manifest lists no files.' }
    $actual = @(Get-ChildItem -LiteralPath $Root -File -Force | Where-Object { $_.Name -ne 'payload.manifest.json' })
    if (@(Get-ChildItem -LiteralPath $Root -Force | Where-Object { $_.PSIsContainer -or ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }).Count) { throw 'Payload contains folders or reparse points.' }
    if ($actual.Count -ne $expected.Count) { throw 'Payload file set differs from the manifest.' }
    foreach ($item in $actual) {
        if (-not $expected.ContainsKey($item.Name)) { throw "Unexpected payload file: $($item.Name)" }
        if ((Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash -ine $expected[$item.Name]) { throw "Payload file changed: $($item.Name)" }
    }
}

function Invoke-VhdxReaderTest {
    Test-HostPayloadIntegrity -Root $PayloadRoot
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $info.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -PayloadRoot "{1}" -WorkRoot "{2}"' -f (Join-Path $PayloadRoot 'Invoke-VhdxReaderQualification.ps1'), $PayloadRoot, $WorkRoot
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $info
    try {
        [void]$process.Start()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TestTimeoutSeconds * 1000)) {
            try { $process.Kill() } catch { }
            throw "The reader test exceeded $TestTimeoutSeconds seconds and was stopped."
        }
        $text = $stdout.GetAwaiter().GetResult()
        if ($process.ExitCode -ne 0) { throw "The reader test failed to run: $($stderr.GetAwaiter().GetResult())" }
        $text | ConvertFrom-Json -ErrorAction Stop
    }
    finally { $process.Dispose() }
}

function Write-ResultFile {
    param([Parameter(Mandatory)][string]$RequestId, [Parameter(Mandatory)][System.Collections.IDictionary]$Result)
    $resultPath = Join-Path $ResultRoot "$RequestId.result.json"
    if (Test-Path -LiteralPath $resultPath) { throw "A result already exists for request $RequestId; refusing to overwrite it." }
    $temporary = Join-Path $ResultRoot ('.{0}.{1}.tmp' -f $RequestId, [guid]::NewGuid().ToString('N'))
    try {
        [IO.File]::WriteAllText($temporary, ($Result | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding($false)))
        [IO.File]::Move($temporary, $resultPath)
    }
    finally { if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue } }
}

function Protect-ClaimedRequest {
    param([Parameter(Mandatory)][string]$Path)
    $system = New-Object Security.Principal.SecurityIdentifier('S-1-5-18')
    $admins = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')
    $acl = New-Object Security.AccessControl.FileSecurity
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetOwner($system)
    foreach ($sid in @($system, $admins)) {
        [void]$acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($sid, [Security.AccessControl.FileSystemRights]::FullControl, [Security.AccessControl.AccessControlType]::Allow)))
    }
    Set-Acl -LiteralPath $Path -AclObject $acl
}

function Get-NextHostRequest {
    param([string]$Root,[Collections.Generic.HashSet[string]]$Attempted)
    Get-ChildItem -LiteralPath $Root -Filter '*.request.json' -File -Force |
        Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and -not $Attempted.Contains($_.Name) } |
        Sort-Object CreationTimeUtc,Name | Select-Object -First 1
}
function Read-HostBrokerRequest {
    param([Parameter(Mandatory)][string]$Path)
    # A queued entry can itself be a hard link or be held open by its writer.
    # Reject links and acquire read-only custody before changing its ACL.
    $guard=Open-HostBrokerEntry $Path $false;$stream=$null;$reader=$null
    try{
        $stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        if($stream.Length -gt 4096){throw 'Request file exceeds the 4 KiB size limit.'}
        Protect-ClaimedRequest -Path $Path
        $reader=[IO.StreamReader]::new($stream,[Text.Encoding]::UTF8,$true)
        $reader.ReadToEnd() | ConvertFrom-Json -ErrorAction Stop
    }finally{if($reader){$reader.Dispose()}elseif($stream){$stream.Dispose()};$guard.Dispose()}
}
function Clear-StaleBrokerFile {
    $cutoff = [DateTime]::UtcNow.AddDays(-14)
    Get-ChildItem -LiteralPath $ResultRoot -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTimeUtc -lt $cutoff } | Remove-Item -Force -ErrorAction SilentlyContinue
    # Fixtures from a crashed run: only broker-created children of Work.
    Get-ChildItem -LiteralPath $WorkRoot -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^fixture-[0-9a-f]{32}$' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}

. (Join-Path $PSScriptRoot 'HostBrokerProtection.ps1')
$pathGuards=Lock-HostBrokerRuntimePaths $BrokerRoot
try {
foreach ($directory in @($BrokerRoot, $QueueRoot, $ProcessingRoot, $ResultRoot, $LogRoot, $WorkRoot, $PayloadRoot)) {
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) { throw "Broker directory is missing. Re-run the installer: $directory" }
    if ((Get-Item -LiteralPath $directory -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Broker directories cannot be reparse points: $directory" }
}

Clear-StaleBrokerFile
Write-BrokerLog -Message "Host qualification broker $BrokerVersion started."

$attempted=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
while ($true) {
    $candidate=Get-NextHostRequest -Root $QueueRoot -Attempted $attempted
    if($null -eq $candidate){break}
    # A locked, undeletable or replayed entry must not spin this drain forever.
    [void]$attempted.Add($candidate.Name)

    $claimedPath = $null; $requestId = $null; $operation = $null
    $startedAt = [DateTimeOffset]::UtcNow
    if ($candidate.Name -notmatch '^(?<id>[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\.request\.json$') {
        Write-BrokerLog -Level WARN -Message "Discarding a request with an invalid filename: $($candidate.Name)"
        Remove-Item -LiteralPath $candidate.FullName -Force -ErrorAction SilentlyContinue
        continue
    }
    $requestId = $Matches['id'].ToLowerInvariant()
    $script:ActiveRequestId = $requestId
    $claimedPath = Join-Path $ProcessingRoot ('{0}.{1}.processing.json' -f $requestId, [guid]::NewGuid().ToString('N'))
    try {
        Move-Item -LiteralPath $candidate.FullName -Destination $claimedPath -ErrorAction Stop
        if (Test-Path -LiteralPath (Join-Path $ResultRoot "$requestId.result.json")) { throw "A result already exists for request $requestId; possible replay rejected." }
        $request = Read-HostBrokerRequest -Path $claimedPath
        $operation = Assert-HostRequestShape -Request $request -FileRequestId $requestId
        Write-BrokerLog -Message "Processing operation: $operation"
        $data = Invoke-VhdxReaderTest
        $completed = [DateTimeOffset]::UtcNow
        Write-ResultFile -RequestId $requestId -Result ([ordered]@{
                SchemaVersion = 1; BrokerVersion = $BrokerVersion; Id = $requestId; Operation = $operation
                Success = [bool]$data.Passed; ExitCode = $(if ($data.Passed) { 0 } else { 1 })
                StartedAt = $startedAt.ToString('o'); CompletedAt = $completed.ToString('o')
                DurationMs = [math]::Round(($completed - $startedAt).TotalMilliseconds)
                Data = $data; Error = $(if ($data.Passed) { $null } else { 'One or more reader checks failed.' })
            })
    }
    catch {
        Write-BrokerLog -Level ERROR -Message $_.Exception.Message
        if ($null -ne $requestId -and -not (Test-Path -LiteralPath (Join-Path $ResultRoot "$requestId.result.json"))) {
            $completed = [DateTimeOffset]::UtcNow
            try {
                Write-ResultFile -RequestId $requestId -Result ([ordered]@{
                        SchemaVersion = 1; BrokerVersion = $BrokerVersion; Id = $requestId; Operation = $operation
                        Success = $false; ExitCode = 1; StartedAt = $startedAt.ToString('o'); CompletedAt = $completed.ToString('o')
                        DurationMs = [math]::Round(($completed - $startedAt).TotalMilliseconds); Data = $null; Error = $_.Exception.Message
                    })
            }
            catch { Write-BrokerLog -Level ERROR -Message "Could not write failure result: $($_.Exception.Message)" }
        }
    }
    finally {
        if ($null -ne $claimedPath -and (Test-Path -LiteralPath $claimedPath)) { Remove-Item -LiteralPath $claimedPath -Force -ErrorAction SilentlyContinue }
    }
}
$script:ActiveRequestId = '-'
Write-BrokerLog -Message 'Queue drained; broker exiting.'
} finally { Close-HostBrokerGuards $pathGuards }
exit 0
