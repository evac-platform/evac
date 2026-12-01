#Requires -Version 5.1
Set-StrictMode -Version Latest
$script:api = 'https://api.github.com/repos/evac-platform/evac/releases'
$script:page = 'https://github.com/evac-platform/evac/releases'

function ConvertTo-ScoutScriptVersion {
    param([Parameter(Mandatory)][string]$Version, [switch]$Builder)
    $pattern = if ($Builder) { '^\d+\.\d+\.\d+$' } else { '^\d+\.\d+\.\d+(?:\.\d+)?$' }
    if ($Version -notmatch $pattern) { throw "Invalid version: $Version" }
    $parsed = [version]$Version
    if ($parsed.ToString() -cne $Version) { throw "Noncanonical version: $Version" }
    [version]('{0}.{1}.{2}.{3}' -f $parsed.Major, $parsed.Minor, $parsed.Build, [Math]::Max(0, $parsed.Revision))
}

function Test-ScoutScriptPayloadPath {
    param([Parameter(Mandatory)][string]$Path)
    if ($Path -notmatch '^[A-Za-z0-9_-][A-Za-z0-9._/-]*$' -or $Path -match '//|(?:^|/)\.{1,2}(?:/|$)|/$') { return $false }
    if ($Path -cne 'LICENSE' -and [IO.Path]::GetExtension($Path) -cnotin @('.ps1', '.psm1', '.psd1', '.cs', '.c', '.json', '.md')) { return $false }
    # Windows names/ADS, normalization aliases and shell paths are never accepted.
    foreach ($part in $Path.Split('/')) {
        if ($part -match '[. ]$|^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') { return $false }
    }
    if ($Path -cmatch '^(launcher|src|schemas)/') { return $true }
    if ($Path -cmatch '^build/profiles/') { return $true }
    return $Path -cin @(
        'build/Build.ps1', 'build/Invoke-ScoutBuild.ps1', 'build/New-ScoutBuildPlan.ps1',
        'build/Test-ScoutBuildArtifact.ps1', 'build/Test-ScoutBuildPrerequisite.ps1',
        'build/Scout.BuildPlanning.psd1', 'build/Scout.BuildPlanning.psm1',
        'build/Scout.BuildValidation.psm1', 'build/Scout.ImageBuild.psm1',
        'build/Scout.BuildElevationBroker.psm1', 'build/ScriptSet.psd1',
        'tools/Prepare-ScoutWlan.ps1', 'LICENSE'
    )
}

function Assert-ScoutScriptManifest {
    param([Parameter(Mandatory)]$Manifest, [Parameter(Mandatory)][string]$Version)
    if ($Manifest.SchemaVersion -ne 1 -or $Manifest.Version -cne $Version) { throw 'Script manifest version/schema mismatch.' }
    [void](ConvertTo-ScoutScriptVersion $Manifest.Version)
    [void](ConvertTo-ScoutScriptVersion $Manifest.MinimumBuilderVersion -Builder)
    if ($Manifest.SourceCommit -notmatch '^[a-f0-9]{40}$') { throw 'Invalid source commit.' }
    $paths = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $total = [long]0
    $files = @($Manifest.Files)
    if ($files.Count -eq 0 -or $files.Count -gt 10000) { throw 'Invalid script file count.' }
    foreach ($file in $files) {
        if (-not (Test-ScoutScriptPayloadPath $file.Path) -or -not $paths.Add($file.Path)) { throw "Invalid/duplicate script path: $($file.Path)" }
        if ($file.Sha256 -cnotmatch '^[a-f0-9]{64}$' -or $file.SizeBytes -lt 0 -or $file.SizeBytes -gt 64MB) { throw 'Invalid script file hash/size.' }
        $total += [long]$file.SizeBytes
    }
    if ($total -gt 256MB) { throw 'Script set exceeds the size limit.' }
    foreach ($required in @('launcher/config.psd1', 'build/Invoke-ScoutBuild.ps1', 'build/Scout.BuildValidation.psm1', 'build/ScriptSet.psd1', 'LICENSE')) {
        if (-not $paths.Contains($required)) { throw "Required script missing: $required" }
    }
}

function Invoke-ScoutScriptReleaseRequest {
    param([Parameter(Mandatory)][string]$Uri)
    $protocol = [Net.ServicePointManager]::SecurityProtocol
    try {
        [Net.ServicePointManager]::SecurityProtocol = $protocol -bor [Net.SecurityProtocolType]::Tls12
        # WinPS 5.1 writes a JSON array as one pipeline object. Assignment and
        # return enumerate it, so callers receive individual release records.
        $response = Invoke-RestMethod -Uri $Uri -Headers @{ 'User-Agent' = 'EVAC-Builder'; Accept = 'application/vnd.github+json' } -TimeoutSec 20 -ErrorAction Stop
        return $response
    }
    finally { [Net.ServicePointManager]::SecurityProtocol = $protocol }
}

function ConvertTo-ScoutScriptRelease {
    param([Parameter(Mandatory)]$Release)
    if ($Release.draft -or $Release.prerelease -or $Release.tag_name -notmatch '^scout-v(\d+\.\d+\.\d+(?:\.\d+)?)$') { return }
    $version = $Matches[1]
    [void](ConvertTo-ScoutScriptVersion $version)
    $name = "EVAC-Scripts-$version.zip"
    $url = "$script:page/download/scout-v$version/$name"
    $assets = @($Release.assets | Where-Object { $_.name -ceq $name })
    if ($assets.Count -ne 1 -or $assets[0].browser_download_url -cne $url) { throw 'Missing or unofficial script release asset.' }
    if (-not $assets[0].PSObject.Properties['digest'] -or $assets[0].digest -notmatch '^sha256:([a-fA-F0-9]{64})$') { throw 'Script release has no GitHub SHA-256 digest.' }
    [pscustomobject]@{ Version = $version; FileName = $name; DownloadUrl = $url; Sha256 = $Matches[1].ToLowerInvariant() }
}

function Get-ScoutScriptUpdate {
    param([Parameter(Mandatory)][string]$CurrentVersion)
    $current = ConvertTo-ScoutScriptVersion $CurrentVersion
    $latest = $null
    # List all pages: Builder releases can otherwise hide a Scout release.
    for ($page = 1; $page -le 100; $page++) {
        $releases = @(Invoke-ScoutScriptReleaseRequest ($script:api + "?per_page=100&page=$page"))
        foreach ($release in $releases) {
            if ($release.draft -or $release.prerelease -or $release.tag_name -notmatch '^scout-v(\d+\.\d+\.\d+(?:\.\d+)?)$') { continue }
            $version = ConvertTo-ScoutScriptVersion $Matches[1]
            if ($version -gt $current -and ($null -eq $latest -or $version -gt $latest.Number)) {
                $latest = [pscustomobject]@{ Number = $version; Release = $release }
            }
        }
        if ($releases.Count -lt 100) { break }
        if ($page -eq 100) { throw 'Release listing exceeded the safety limit.' }
    }
    if ($latest) { ConvertTo-ScoutScriptRelease $latest.Release }
}

function Save-ScoutScriptArchive {
    param([Parameter(Mandatory)]$Release, [Parameter(Mandatory)][string]$Path)
    $protocol = [Net.ServicePointManager]::SecurityProtocol
    try {
        [Net.ServicePointManager]::SecurityProtocol = $protocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $Release.DownloadUrl -OutFile $Path -UseBasicParsing -TimeoutSec 180 -ErrorAction Stop
        if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ine $Release.Sha256) { throw 'Script archive SHA-256 mismatch.' }
    }
    catch { if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }; throw }
    finally { [Net.ServicePointManager]::SecurityProtocol = $protocol }
}

function Get-ScoutScriptArchiveManifest {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Release)
    if ((Get-Item -LiteralPath $Path -ErrorAction Stop).Length -gt 256MB) { throw 'Script archive exceeds the size limit.' }
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash -ine $Release.Sha256) { throw 'Script archive SHA-256 mismatch.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $entries = @($zip.Entries | Where-Object { $_.FullName -ceq 'script-set.json' })
        if ($entries.Count -ne 1 -or $entries[0].Length -gt 4MB) { throw 'Missing/oversized script manifest.' }
        $reader = New-Object IO.StreamReader($entries[0].Open())
        try { $manifest = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
        Assert-ScoutScriptManifest $manifest $Release.Version
        $expected = @{}; $seen = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($file in $manifest.Files) { $expected[$file.Path] = $file }
        foreach ($entry in $zip.Entries) {
            if (-not $seen.Add($entry.FullName)) { throw 'Duplicate ZIP entry.' }
            if (($entry.ExternalAttributes -band 0x400) -or (($entry.ExternalAttributes -shr 16) -band 0xF000) -eq 0xA000) { throw 'ZIP links are forbidden.' }
            if ($entry.FullName -ceq 'script-set.json') { continue }
            if (-not (Test-ScoutScriptPayloadPath $entry.FullName) -or -not $expected.ContainsKey($entry.FullName) -or $entry.Length -ne $expected[$entry.FullName].SizeBytes) { throw 'ZIP contents differ from the manifest.' }
        }
        if ($seen.Count -ne $expected.Count + 1) { throw 'ZIP is missing script files.' }
        $manifest
    }
    finally { $zip.Dispose() }
}

function Expand-ScoutScriptArchive {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Release, [Parameter(Mandatory)][string]$Destination)
    $manifest = Get-ScoutScriptArchiveManifest $Path $Release
    if (Test-Path -LiteralPath $Destination) { throw 'Script staging destination must be new.' }
    [void][IO.Directory]::CreateDirectory($Destination)
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        foreach ($entry in $zip.Entries) {
            $target = Join-Path $Destination $entry.FullName
            [void][IO.Directory]::CreateDirectory((Split-Path $target -Parent))
            $inputStream = $entry.Open()
            $outputStream = [IO.File]::Open($target, 'CreateNew', 'Write', 'None')
            try { $inputStream.CopyTo($outputStream) } finally { $inputStream.Dispose(); $outputStream.Dispose() }
        }
        Test-ScoutScriptDirectory -Root $Destination -Version $Release.Version | Out-Null
        $manifest
    }
    finally { $zip.Dispose() }
}

function Assert-ScoutScriptNoReparsePoint {
    param([Parameter(Mandatory)][string]$Path)
    $item = [IO.Path]::GetFullPath($Path)
    while ($item) {
        if ((Test-Path -LiteralPath $item) -and ((Get-Item -LiteralPath $item -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Script path contains a reparse point.' }
        $item = Split-Path $item -Parent
    }
}

function Test-ScoutScriptDirectory {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Version, [string]$ManifestSha256)
    Assert-ScoutScriptNoReparsePoint $Root
    $path = Join-Path $Root 'script-set.json'
    if ($ManifestSha256 -and (Get-FileHash -LiteralPath $path -Algorithm SHA256 -ErrorAction Stop).Hash -ine $ManifestSha256) { throw 'Installed script manifest changed.' }
    $manifest = Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json
    Assert-ScoutScriptManifest $manifest $Version
    $files = @(Get-ChildItem -LiteralPath $Root -Recurse -Force -File)
    if (@(Get-ChildItem -LiteralPath $Root -Recurse -Force | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }).Count) { throw 'Script set contains a reparse point.' }
    if ($files.Count -ne @($manifest.Files).Count + 1) { throw 'Installed script file count mismatch.' }
    foreach ($file in $manifest.Files) {
        $target = Join-Path $Root $file.Path
        if ((Get-Item -LiteralPath $target).Length -ne $file.SizeBytes -or (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ine $file.Sha256) { throw "Script file failed verification: $($file.Path)" }
    }
    $config = Import-PowerShellDataFile -LiteralPath (Join-Path $Root 'launcher/config.psd1')
    $requirements = Import-PowerShellDataFile -LiteralPath (Join-Path $Root 'build/ScriptSet.psd1')
    if ($config.Platform.Version -cne $Version -or $requirements.MinimumBuilderVersion -cne $manifest.MinimumBuilderVersion) { throw 'Script configuration and manifest disagree.' }
    $manifest
}

function Test-ScoutScriptBuilderCompatibility {
    param([Parameter(Mandatory)]$Manifest, [Parameter(Mandatory)][string]$BuilderVersion)
    (ConvertTo-ScoutScriptVersion $BuilderVersion -Builder) -ge (ConvertTo-ScoutScriptVersion $Manifest.MinimumBuilderVersion -Builder)
}

function Get-ScoutScriptStoreRoot {
    Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'EVAC/ScriptSets'
}

function Initialize-ScoutScriptNativeTypes {
    if (-not ('Evac.ScriptStoreCustody' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
namespace Evac {
    public static class ScriptStoreCustody {
        [StructLayout(LayoutKind.Sequential)]
        struct Luid { public uint Low; public int High; }
        [StructLayout(LayoutKind.Sequential)]
        struct Privileges { public uint Count; public Luid Luid; public uint Attributes; }
        [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
        [DllImport("advapi32.dll", SetLastError=true)]
        static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
        [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern bool LookupPrivilegeValue(string system, string name, out Luid luid);
        [DllImport("advapi32.dll", SetLastError=true)]
        static extern bool AdjustTokenPrivileges(IntPtr token, bool disableAll, ref Privileges next, uint size, out Privileges previous, out uint returned);
        sealed class PrivilegeScope : IDisposable {
            IntPtr token;
            readonly List<Privileges> previous = new List<Privileges>();
            public PrivilegeScope() {
                if (!OpenProcessToken(GetCurrentProcess(), 0x28, out token)) throw new Win32Exception(Marshal.GetLastWin32Error());
                try {
                    foreach (var name in new [] { "SeBackupPrivilege", "SeRestorePrivilege" }) {
                        Luid luid;
                        if (!LookupPrivilegeValue(null, name, out luid)) throw new Win32Exception(Marshal.GetLastWin32Error());
                        var next = new Privileges { Count = 1, Luid = luid, Attributes = 2 };
                        Privileges old; uint length;
                        bool ok = AdjustTokenPrivileges(token, false, ref next, (uint)Marshal.SizeOf(typeof(Privileges)), out old, out length);
                        if (!ok || Marshal.GetLastWin32Error() == 1300) throw new Win32Exception(Marshal.GetLastWin32Error());
                        previous.Add(old);
                    }
                } catch { Dispose(); throw; }
            }
            public void Dispose() {
                if (token == IntPtr.Zero) return;
                foreach (var item in previous) {
                    var old = item; Privileges ignored; uint length;
                    AdjustTokenPrivileges(token, false, ref old, (uint)Marshal.SizeOf(typeof(Privileges)), out ignored, out length);
                }
                CloseHandle(token); token = IntPtr.Zero;
            }
        }
        public static IDisposable EnableMigrationPrivileges() { return new PrivilegeScope(); }
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern SafeFileHandle CreateFile(string path, uint access, uint share, IntPtr security, uint creation, uint flags, IntPtr template);
        [DllImport("advapi32.dll", SetLastError=true)]
        static extern bool SetKernelObjectSecurity(SafeFileHandle handle, uint information, byte[] descriptor);
        [DllImport("advapi32.dll", SetLastError=true)]
        static extern bool GetKernelObjectSecurity(SafeFileHandle handle, uint information, byte[] descriptor, uint size, out uint needed);
        [StructLayout(LayoutKind.Sequential)]
        struct UnicodeString { public ushort Length, MaximumLength; public IntPtr Buffer; }
        [StructLayout(LayoutKind.Sequential)]
        struct ObjectAttributes { public int Length; public IntPtr Root, Name; public uint Attributes; public IntPtr Security, Quality; }
        [StructLayout(LayoutKind.Sequential)]
        struct IoStatus { public IntPtr Status; public UIntPtr Information; }
        [DllImport("ntdll.dll")]
        static extern int NtCreateFile(out SafeFileHandle handle, uint access, ref ObjectAttributes attributes, out IoStatus status, IntPtr allocation, uint fileAttributes, uint share, uint disposition, uint options, IntPtr ea, uint eaLength);
        [DllImport("ntdll.dll")] static extern uint RtlNtStatusToDosError(int status);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool GetFileInformationByHandleEx(SafeFileHandle handle, int kind, out BasicInfo info, uint size);
        [StructLayout(LayoutKind.Sequential)]
        struct BasicInfo { public long Creation, Access, Write, Change; public uint Attributes; }
        public static SafeFileHandle Open(string path) {
            // Deny both write-sharing and delete-sharing: existing writers or
            // renamers make migration fail, rather than surviving an ACL change.
            // Include FILE_LIST_DIRECTORY/FILE_READ_DATA: metadata-only opens
            // do not establish Windows sharing constraints against renames.
            var handle = CreateFile(path, 0x60081, 1, IntPtr.Zero, 3, 0x02200000, IntPtr.Zero);
            if (handle.IsInvalid) { handle.Dispose(); throw new Win32Exception(Marshal.GetLastWin32Error()); }
            try { Validate(handle); } catch { handle.Dispose(); throw; }
            return handle;
        }
        static void Validate(SafeFileHandle handle) {
            BasicInfo info;
            if (!GetFileInformationByHandleEx(handle, 0, out info, (uint)Marshal.SizeOf(typeof(BasicInfo))) || (info.Attributes & 0x400) != 0)
                throw new InvalidOperationException("Unsafe or unreadable migration path.");
        }
        public static SafeFileHandle Child(SafeFileHandle parent, string name, byte[] descriptor) {
            // RootDirectory binds the operation to the pinned directory object,
            // not to a pathname a legacy writer could redirect between checks.
            if (String.IsNullOrEmpty(name) || name.Length > 255 || name == "." || name == ".." || name.IndexOfAny(new [] { '\\', '/', ':' }) >= 0)
                throw new ArgumentException("Expected one child name.");
            Validate(parent);
            IntPtr text = Marshal.StringToHGlobalUni(name), unicode = IntPtr.Zero, security = IntPtr.Zero;
            try {
                var value = new UnicodeString { Length = checked((ushort)(name.Length * 2)), MaximumLength = checked((ushort)((name.Length + 1) * 2)), Buffer = text };
                unicode = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(UnicodeString)));
                Marshal.StructureToPtr(value, unicode, false);
                if (descriptor != null) { security = Marshal.AllocHGlobal(descriptor.Length); Marshal.Copy(descriptor, 0, security, descriptor.Length); }
                var attributes = new ObjectAttributes { Length = Marshal.SizeOf(typeof(ObjectAttributes)), Root = parent.DangerousGetHandle(), Name = unicode, Attributes = 0x1040, Security = security };
                SafeFileHandle handle; IoStatus status;
                int result = NtCreateFile(out handle, 0x160081, ref attributes, out status, IntPtr.Zero, descriptor == null ? 0u : 0x10u, 1, descriptor == null ? 1u : 2u, descriptor == null ? 0x204020u : 0x204021u, IntPtr.Zero, 0);
                if (result < 0) { if (handle != null) handle.Dispose(); throw new Win32Exception((int)RtlNtStatusToDosError(result)); }
                try { Validate(handle); } catch { handle.Dispose(); throw; }
                return handle;
            }
            finally {
                Marshal.FreeHGlobal(text);
                if (unicode != IntPtr.Zero) Marshal.FreeHGlobal(unicode);
                if (security != IntPtr.Zero) Marshal.FreeHGlobal(security);
                GC.KeepAlive(parent);
            }
        }
        public static byte[] ReadSecurity(SafeFileHandle handle) {
            uint needed;
            GetKernelObjectSecurity(handle, 5, null, 0, out needed);
            if (needed == 0 || needed > 1048576) throw new InvalidOperationException("Unreadable or oversized migration ACL.");
            var descriptor = new byte[needed];
            if (!GetKernelObjectSecurity(handle, 5, descriptor, needed, out needed)) throw new Win32Exception(Marshal.GetLastWin32Error());
            return descriptor;
        }
        public static void SetDacl(SafeFileHandle handle, byte[] descriptor) {
            if (!SetKernelObjectSecurity(handle, 0x80000004, descriptor)) throw new Win32Exception(Marshal.GetLastWin32Error());
        }
    }
}
'@
    }
}

function Open-ScoutScriptMigrationHandle {
    param([Parameter(Mandatory)][string]$Path)
    Initialize-ScoutScriptNativeTypes
    [Evac.ScriptStoreCustody]::Open($Path)
}

function Assert-ScoutScriptStoreAcl {
    param([Parameter(Mandatory)][string]$Path, [switch]$AllowInheritance, $Acl)
    Assert-ScoutScriptNoReparsePoint $Path
    if ($null -eq $Acl) { $Acl = Get-Acl -LiteralPath $Path -ErrorAction Stop }
    $trusted = @('S-1-5-18', 'S-1-5-32-544')
    $owner = $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
    if ($owner -notin $trusted -or (-not $AllowInheritance -and -not $acl.AreAccessRulesProtected)) { throw 'Script store has unsafe ownership or inherited permissions.' }
    $write = [Security.AccessControl.FileSystemRights]'Write,Delete,DeleteSubdirectoriesAndFiles,ChangePermissions,TakeOwnership'
    $granted = @{}
    foreach ($rule in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
        if ($rule.AccessControlType -eq 'Deny') { throw 'Script store has unexpected deny permissions.' }
        $sid = $rule.IdentityReference.Value
        if (-not $granted.ContainsKey($sid)) { $granted[$sid] = [long]0 }
        $granted[$sid] = $granted[$sid] -bor [long]$rule.FileSystemRights
        if ($rule.AccessControlType -eq 'Allow' -and $rule.IdentityReference.Value -notin $trusted -and ($rule.FileSystemRights -band $write)) { throw 'Script store is writable by an untrusted account.' }
    }
    foreach ($sid in @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-32-545')) {
        $required = if ($sid -eq 'S-1-5-32-545') { [long][Security.AccessControl.FileSystemRights]::ReadAndExecute } else { [long][Security.AccessControl.FileSystemRights]::FullControl }
        if (-not $granted.ContainsKey($sid) -or ($granted[$sid] -band $required) -ne $required) { throw 'Script store is missing required explicit access rights.' }
    }
}

function New-ScoutScriptProtectedAcl {
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $admins = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')
    $acl.SetOwner($admins)
    foreach ($sid in @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-32-545')) {
        $rights = if ($sid -eq 'S-1-5-32-545') { 'ReadAndExecute' } else { 'FullControl' }
        $identity = New-Object Security.Principal.SecurityIdentifier($sid)
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($identity, $rights, 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
    }
    $acl
}

function Set-ScoutScriptProtectedAcl {
    param([Parameter(Mandatory)][string]$Path, $Handle)
    $acl = New-ScoutScriptProtectedAcl
    if ($Handle) { [Evac.ScriptStoreCustody]::SetDacl($Handle, $acl.GetSecurityDescriptorBinaryForm()) }
    else { Set-Acl -LiteralPath $Path -AclObject $acl -ErrorAction Stop }
}

function Initialize-ScoutScriptStore {
    # Called only by the administrator worker, never by the ordinary-user window.
    $store = Get-ScoutScriptStoreRoot
    $data = Split-Path $store -Parent
    Assert-ScoutScriptNoReparsePoint $data
    $handles = New-Object 'Collections.Generic.List[IDisposable]'
    $privileges = $null
    try {
    # Legacy MSI ACLs can grant Users Modify without granting Administrators
    # WRITE_DAC. Use the elevated token's backup/restore rights to preserve data
    # ACLs without taking ownership, and restore the token state on every exit.
    Initialize-ScoutScriptNativeTypes
    $privileges = [Evac.ScriptStoreCustody]::EnableMigrationPrivileges()
    if (-not (Test-Path -LiteralPath $data)) {
        # Windows PowerShell 5.1/.NET Framework creates the initial DACL atomically.
        [void][IO.Directory]::CreateDirectory($data, (New-ScoutScriptProtectedAcl))
    }
    $rootHandle = Open-ScoutScriptMigrationHandle $data
    $handles.Add($rootHandle)
    $rootAcl = New-Object Security.AccessControl.DirectorySecurity
    $rootAcl.SetSecurityDescriptorBinaryForm([Evac.ScriptStoreCustody]::ReadSecurity($rootHandle))
    $owner = $rootAcl.GetOwner([Security.Principal.SecurityIdentifier]).Value
    if ($owner -notin @('S-1-5-18', 'S-1-5-32-544')) { throw 'EVAC data root is not administrator-owned; repair ownership before applying scripts.' }
    $unsafe = [Security.AccessControl.FileSystemRights]'ChangePermissions,TakeOwnership,DeleteSubdirectoriesAndFiles'
    foreach ($rule in $rootAcl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
        if ($rule.AccessControlType -eq 'Allow' -and $rule.IdentityReference.Value -notin @('S-1-5-18', 'S-1-5-32-544') -and
            -not ($rule.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) -and ($rule.FileSystemRights -band $unsafe)) {
            throw 'Legacy data-root rights exceed Modify; repair those permissions before applying scripts.'
        }
    }
    $storeHandle = $null
    if (Test-Path -LiteralPath $store) {
        Assert-ScoutScriptNoReparsePoint $store
        $storeHandle = [Evac.ScriptStoreCustody]::Child($rootHandle, 'ScriptSets', $null)
        $handles.Add($storeHandle)
        $storeAcl = New-Object Security.AccessControl.DirectorySecurity
        $storeAcl.SetSecurityDescriptorBinaryForm([Evac.ScriptStoreCustody]::ReadSecurity($storeHandle))
        # A writable cache is never repaired into apparent trust.
        Assert-ScoutScriptStoreAcl $store -Acl $storeAcl
    }
    # Preserve effective permissions on existing DATA children before removing
    # permissive inheritance from the parent. Never recurse into their contents.
    foreach ($child in @(Get-ChildItem -LiteralPath $data -Force)) {
        if ($child.Name -ieq 'ScriptSets') { continue }
        if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Data-root migration encountered a reparse point; no script update was applied.' }
        $childHandle = [Evac.ScriptStoreCustody]::Child($rootHandle, $child.Name, $null)
        $handles.Add($childHandle)
        $acl = New-Object Security.AccessControl.DirectorySecurity
        $acl.SetSecurityDescriptorBinaryForm([Evac.ScriptStoreCustody]::ReadSecurity($childHandle))
        $acl.SetAccessRuleProtection($true, $true)
        [Evac.ScriptStoreCustody]::SetDacl($childHandle, $acl.GetSecurityDescriptorBinaryForm())
    }
    Set-ScoutScriptProtectedAcl $data -Handle $rootHandle
    if ($null -eq $storeHandle) {
        $storeHandle = [Evac.ScriptStoreCustody]::Child($rootHandle, 'ScriptSets', (New-ScoutScriptProtectedAcl).GetSecurityDescriptorBinaryForm())
        $handles.Add($storeHandle)
    }
    # Keep a protected, pinned child present before releasing data handles: the
    # root cannot become empty and acquire a reparse point via a legacy handle.
    foreach ($handle in $handles) {
        if ($handle -ne $rootHandle -and $handle -ne $storeHandle) { $handle.Dispose() }
    }
    foreach ($name in @('work', 'wlan-package', 'outputs')) {
        $path = Join-Path $data $name
        Assert-ScoutScriptNoReparsePoint $path
        if (Test-Path -LiteralPath $path) { continue }
        [void][IO.Directory]::CreateDirectory($path)
        $acl = Get-Acl -LiteralPath $path
        $users = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-545')
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($users, 'Modify', 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
        Set-Acl -LiteralPath $path -AclObject $acl -ErrorAction Stop
    }
    # Existing cache contents are trusted only after their OWN ACLs and hashes
    # pass; do not repair an attacker-created payload into apparent trust.
    Assert-ScoutScriptStoreAcl $data
    Assert-ScoutScriptStoreAcl $store
    $store
    }
    finally {
        foreach ($handle in $handles) { $handle.Dispose() }
        if ($privileges) { $privileges.Dispose() }
    }
}

function Get-ScoutScriptState {
    param([Parameter(Mandatory)][string]$StoreRoot)
    foreach ($name in @('state.json', 'state.previous.json')) {
        try {
            $state = Get-Content -LiteralPath (Join-Path $StoreRoot $name) -Raw -ErrorAction Stop | ConvertFrom-Json
            if ($state.SchemaVersion -ne 1) { continue }
            return $state
        }
        catch { continue }
    }
    return $null
}

function Resolve-ScoutScriptSet {
    param([Parameter(Mandatory)][string]$BuilderRoot, [Parameter(Mandatory)][string]$BuilderVersion)
    $baseline = [string](Import-PowerShellDataFile -LiteralPath (Join-Path $BuilderRoot 'launcher/config.psd1')).Platform.Version
    $result = [pscustomobject]@{ Root = $BuilderRoot; Version = $baseline; Source = 'InstalledBaseline'; Warning = $null; Record = $null }
    $store = Get-ScoutScriptStoreRoot
    if (-not (Test-Path -LiteralPath $store)) { return $result }
    try {
        Assert-ScoutScriptStoreAcl (Split-Path $store -Parent)
        Assert-ScoutScriptStoreAcl $store
        if (-not (Test-Path -LiteralPath (Join-Path $store 'state.json') -PathType Leaf) -and
            -not (Test-Path -LiteralPath (Join-Path $store 'state.previous.json') -PathType Leaf)) { return $result }
        Assert-ScoutScriptStoreAcl (Join-Path $store 'sets')
        Assert-ScoutScriptStoreAcl (Join-Path $store 'leases')
        # Try both states, including the backup if a valid JSON state names bad files.
        foreach ($stateName in @('state.json', 'state.previous.json')) {
            try {
                $statePath = Join-Path $store $stateName
                Assert-ScoutScriptStoreAcl $statePath -AllowInheritance
                $state = Get-Content -LiteralPath $statePath -Raw -ErrorAction Stop | ConvertFrom-Json
            }
            catch { continue }
            if ($state.SchemaVersion -ne 1) { continue }
            foreach ($record in @($state.Current, $state.Previous)) {
                if ($null -eq $record) { continue }
                try {
                    if ($record.Directory -cnotmatch '^\d+\.\d+\.\d+(?:\.\d+)?-[a-f0-9]{64}$' -or $record.ManifestSha256 -cnotmatch '^[a-f0-9]{64}$') { throw 'Invalid script selection record.' }
                    $path = Join-Path (Join-Path $store 'sets') $record.Directory
                    Assert-ScoutScriptStoreAcl $path
                    foreach ($item in @(Get-ChildItem -LiteralPath $path -Recurse -Force -ErrorAction Stop)) {
                        Assert-ScoutScriptStoreAcl $item.FullName -AllowInheritance
                    }
                    $manifest = Test-ScoutScriptDirectory $path $record.Version $record.ManifestSha256
                    if (-not (Test-ScoutScriptBuilderCompatibility $manifest $BuilderVersion)) { continue }
                    if ((ConvertTo-ScoutScriptVersion $record.Version) -lt (ConvertTo-ScoutScriptVersion $baseline)) { return $result }
                    return [pscustomobject]@{ Root = $path; Version = $record.Version; Source = 'Downloaded'; Warning = $null; Record = $record }
                }
                catch { $result.Warning = $_.Exception.Message }
            }
        }
    }
    catch { $result.Warning = $_.Exception.Message }
    $result
}

function Write-ScoutScriptState {
    param([Parameter(Mandatory)][string]$StoreRoot, [Parameter(Mandatory)]$State)
    $target = Join-Path $StoreRoot 'state.json'
    $temporary = Join-Path $StoreRoot ([guid]::NewGuid().ToString('N') + '.state.tmp')
    [IO.File]::WriteAllText($temporary, ($State | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
    # Flush data before the same-volume atomic namespace operation.
    $stream = [IO.File]::Open($temporary, 'Open', 'ReadWrite', 'None')
    try { $stream.Flush($true) } finally { $stream.Dispose() }
    if (Test-Path -LiteralPath $target) { [IO.File]::Replace($temporary, $target, (Join-Path $StoreRoot 'state.previous.json')) }
    else { [IO.File]::Move($temporary, $target) }
}

function Install-ScoutScriptSet {
    param([Parameter(Mandatory)][string]$Version, [Parameter(Mandatory)][string]$BuilderRoot)
    [void](ConvertTo-ScoutScriptVersion $Version)
    # Re-read independent version and release facts in the elevated process.
    $builder = [string](Import-PowerShellDataFile -LiteralPath (Join-Path $BuilderRoot 'build/BuilderVersion.psd1')).Version
    $store = Initialize-ScoutScriptStore
    $lock = [IO.File]::Open((Join-Path $store 'update.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
    $cleanupLeases = New-Object 'Collections.Generic.List[IDisposable]'
    try {
        $selected = Resolve-ScoutScriptSet $BuilderRoot $builder
        if ((ConvertTo-ScoutScriptVersion $Version) -le (ConvertTo-ScoutScriptVersion $selected.Version)) { throw 'Only a newer script set may be applied.' }
        $release = ConvertTo-ScoutScriptRelease (Invoke-ScoutScriptReleaseRequest ($script:api + '/tags/scout-v' + $Version))
        if ($null -eq $release -or $release.Version -cne $Version) { throw 'Stable script release is no longer available.' }
        $staging = Join-Path $store ('staging-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($staging)
        $archive = Join-Path $staging 'scripts.zip'
        Save-ScoutScriptArchive $release $archive
        $unpacked = Join-Path $staging 'payload'
        $manifest = Expand-ScoutScriptArchive $archive $release $unpacked
        if (-not (Test-ScoutScriptBuilderCompatibility $manifest $builder)) { throw 'This script set requires a newer Builder.' }
        Set-ScoutScriptProtectedAcl $unpacked
        $sets = Join-Path $store 'sets'
        if (Test-Path -LiteralPath $sets) { Assert-ScoutScriptStoreAcl $sets }
        else { [void][IO.Directory]::CreateDirectory($sets); Set-ScoutScriptProtectedAcl $sets }
        $leases = Join-Path $store 'leases'
        if (Test-Path -LiteralPath $leases) { Assert-ScoutScriptStoreAcl $leases }
        else { [void][IO.Directory]::CreateDirectory($leases); Set-ScoutScriptProtectedAcl $leases }
        $directory = $Version + '-' + $release.Sha256
        $destination = Join-Path $sets $directory
        $record = [pscustomobject]@{ Version = $Version; Directory = $directory; ManifestSha256 = (Get-FileHash (Join-Path $unpacked 'script-set.json') -Algorithm SHA256).Hash.ToLowerInvariant(); ArchiveSha256 = $release.Sha256 }
        $reuse = Test-Path -LiteralPath $destination
        if ($reuse) {
            # A crash after directory publication but before the state commit
            # leaves an unselected directory. Reuse only after renewed consent,
            # a fresh official download and full ACL/manifest/file verification.
            Assert-ScoutScriptStoreAcl $destination
            foreach ($item in @(Get-ChildItem -LiteralPath $destination -Recurse -Force -ErrorAction Stop)) {
                Assert-ScoutScriptStoreAcl $item.FullName -AllowInheritance
            }
            [void](Test-ScoutScriptDirectory $destination $Version $record.ManifestSha256)
        }
        $leasePath = Join-Path $leases ($directory + '.lock')
        if (-not (Test-Path -LiteralPath $leasePath)) { [IO.File]::WriteAllText($leasePath, '') }
        $previous = $null
        if ($selected.Source -eq 'Downloaded') { $previous = $selected.Record }
        $obsolete = @()
        foreach ($folder in @(Get-ChildItem -LiteralPath $sets -Directory)) {
            if ($folder.Name -eq $directory -or ($previous -and $folder.Name -eq $previous.Directory)) { continue }
            Assert-ScoutScriptNoReparsePoint $folder.FullName
            if ($folder.Name -cnotmatch '^\d+\.\d+\.\d+(?:\.\d+)?-[a-f0-9]{64}$') { continue }
            # Refuse activation while a set that would be pruned is in use.
            # Never recursively remove even part of a live build's payload.
            $cleanupLeases.Add([IO.File]::Open((Join-Path $leases ($folder.Name + '.lock')), 'Open', 'ReadWrite', 'None'))
            $obsolete += $folder.FullName
        }
        if (-not $reuse) { [IO.Directory]::Move($unpacked, $destination) }
        Write-ScoutScriptState $store ([pscustomobject]@{ SchemaVersion = 1; Current = $record; Previous = $previous })
        foreach ($folder in $obsolete) { Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction Stop }
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction Stop
        $record
    }
    finally { foreach ($lease in $cleanupLeases) { $lease.Dispose() }; $lock.Dispose() }
}

function Open-ScoutScriptSetLease {
    param([Parameter(Mandatory)][string]$Root)
    $store = Get-ScoutScriptStoreRoot
    $sets = [IO.Path]::GetFullPath((Join-Path $store 'sets')).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    $path = [IO.Path]::GetFullPath($Root)
    if (-not $path.StartsWith($sets, [StringComparison]::OrdinalIgnoreCase)) { return $null }
    Assert-ScoutScriptStoreAcl $store
    [IO.File]::Open((Join-Path (Join-Path $store 'leases') ((Split-Path $path -Leaf) + '.lock')), 'Open', 'Read', 'Read')
}

Export-ModuleMember -Function *-ScoutScript*
