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
        if ($signature.Status -ne 'Valid' -or $null -eq $signature.SignerCertificate -or
            $signature.SignerCertificate.Subject -notmatch '(^|,\s*)O=Microsoft Corporation(,|$)') {
            throw "Native WLAN signature verification failed: $relative."
        }
    }
}

Export-ModuleMember -Function Get-ScoutWifiSourceLayout, Invoke-ScoutWifiSourcePreparation, Assert-ScoutNativeWifi, Assert-ScoutWifiHelperPath
