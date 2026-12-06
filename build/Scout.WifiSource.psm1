#Requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Scout.BuildElevationBroker.psm1') -ErrorAction Stop

function Get-ScoutWifiSourceLayout {
    [CmdletBinding()]
    param()
    $root = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'EVAC'
    [pscustomobject]@{
        Helper = Join-Path $root 'EVAC-WinreSource.exe'
        Source = Join-Path $root 'WinreSource/source.wim'
    }
}

function Invoke-ScoutWifiSourcePreparation {
    [CmdletBinding()]
    param([switch]$Enabled, [switch]$Review)
    if (-not $Enabled) { return $null }
    if ($Review) {
        return 'Wi-Fi: use the enrolled Scout servicing broker without a per-build prompt to copy this PC''s registered WinRE (or fixed administrator-provisioned WinRE) to protected local staging; service a disposable copy with matching ADK components; verify signed native WLAN; suppress the copied WinRE shell and install Scout startnet. Installed WinRE is unchanged.'
    }
    $layout = Get-ScoutWifiSourceLayout
    if (-not (Test-Path -LiteralPath $layout.Helper -PathType Leaf)) {
        throw 'Wi-Fi requires the MSI-installed EVAC WinRE source helper in the default protected installation. Install the matching Builder package and enroll its servicing broker once as administrator.'
    }
    Assert-ScoutWifiHelperPath -Path $layout.Helper

    [void](Invoke-ScoutElevationBrokerOperation -Operation Prepare-WinreWifiSource -TimeoutSeconds 300)
    if (-not (Test-Path -LiteralPath $layout.Source -PathType Leaf)) { throw 'The broker did not produce the fixed protected WinRE source.' }
    $layout.Source
}

function Assert-ScoutWifiHelperPath {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $expected = (Get-ScoutWifiSourceLayout).Helper
    if ($Path -ne $expected -or $Path.StartsWith('\\')) { throw 'Only the fixed MSI helper is permitted.' }
    if (Test-Path -LiteralPath ($Path + '.config')) { throw 'External helper configuration is refused.' }
    $trusted = @('S-1-5-18', 'S-1-5-32-544',
        'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    $current = $Path
    while ($current) {
        $item = Get-Item -LiteralPath $current -Force -ErrorAction Stop
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Redirected MSI helper path refused.' }
        $acl = Get-Acl -LiteralPath $current -ErrorAction Stop
        $descriptor = New-Object Security.AccessControl.RawSecurityDescriptor($acl.GetSecurityDescriptorBinaryForm(), 0)
        if ($null -eq $descriptor.DiscretionaryAcl) { throw 'Null MSI helper DACL refused.' }
        if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted) { throw 'Untrusted MSI helper owner.' }
        $rights = [Security.AccessControl.FileSystemRights]'Write,Delete,DeleteSubdirectoriesAndFiles,ChangePermissions,TakeOwnership'
        # The executable's parent must also exclude writable config/DLL siblings.
        if ($current -ne $Path -and $current -ne (Split-Path -Parent $Path)) {
            $rights = $rights -band (-bnot [int][Security.AccessControl.FileSystemRights]'WriteData,AppendData')
        }
        foreach ($rule in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
            if ($rule.AccessControlType -eq 'Allow' -and
                -not ($rule.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) -and
                ($rule.FileSystemRights -band $rights) -and $rule.IdentityReference.Value -notin $trusted) {
                throw 'User-writable MSI helper path refused.'
            }
        }
        $parent = Split-Path -Parent $current
        if ($parent -eq $current) { break }
        $current = $parent
    }
}

function Test-ScoutMicrosoftSignature {
    param([object]$Signature)
    return ($null -ne $Signature -and $Signature.Status -eq 'Valid' -and
        $null -ne $Signature.SignerCertificate -and
        $Signature.SignerCertificate.Subject -match '(^|,\s*)O=Microsoft Corporation(,|$)')
}

function Invoke-ScoutWlanCatalogVerification {
    param([string]$Catalog,[string]$Member)
    # Use the locally installed matching Windows SDK, not PATH or a supplied
    # executable. Do not install the catalog into the host trust database.
    $sdkRoot = [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFilesX86)
    $tool = Join-Path $sdkRoot 'Windows Kits/10/bin/10.0.26100.0/x64/signtool.exe'
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) { return $false }
    if (-not (Test-ScoutMicrosoftSignature (Get-AuthenticodeSignature -LiteralPath $tool))) { return $false }
    if (-not (Test-ScoutMicrosoftSignature (Get-AuthenticodeSignature -LiteralPath $Catalog))) { return $false }
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $tool
    $info.Arguments = 'verify /pa /c "{0}" "{1}"' -f $Catalog,$Member
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $proc = [Diagnostics.Process]::Start($info)
    try {
        if (-not $proc.WaitForExit(30000)) { $proc.Kill(); return $false }
        # Exit 2 is a warning, not successful verification.
        return ($proc.ExitCode -eq 0)
    } finally { $proc.Dispose() }
}

function Assert-ScoutNativeWifi {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$MountPath)
    # Verify the native stack in the image, never transplant host service files.
    foreach ($relative in @('Windows/System32/wlanapi.dll', 'Windows/System32/wlansvc.dll',
            'Windows/System32/wlanmsm.dll', 'Windows/System32/drivers/nwifi.sys')) {
        $path = Join-Path $MountPath $relative
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Selected WinRE lacks native WLAN: $relative. Wi-Fi build is unsupported."
        }
        $signature = Get-AuthenticodeSignature -LiteralPath $path
        if (Test-ScoutMicrosoftSignature $signature) { continue }
        # WinPE's core WLAN package can sign these members through its
        # offline catalog rather than an embedded signature. Never allow a
        # catalog attempt to hide an invalid signature or wrong publisher.
        $catalog = Join-Path $MountPath 'Windows/servicing/Packages/WinPE-OneCoreUAP-WiFi-Package~31bf3856ad364e35~amd64~~10.0.26100.1.cat'
        $catalogMembers = @('Windows/System32/wlansvc.dll','Windows/System32/wlanmsm.dll','Windows/System32/drivers/nwifi.sys')
        if ($signature.Status -eq 'NotSigned' -and $relative -in $catalogMembers -and
                (Test-Path -LiteralPath $catalog -PathType Leaf) -and
                (Invoke-ScoutWlanCatalogVerification -Catalog $catalog -Member $path)) { continue }
        throw "Native WLAN signature verification failed: $relative."
    }
}

Export-ModuleMember -Function Get-ScoutWifiSourceLayout, Invoke-ScoutWifiSourcePreparation, Assert-ScoutNativeWifi, Assert-ScoutWifiHelperPath
