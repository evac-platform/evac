#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

# Experimental, unqualified prototype. The stock WinPE image has no WLAN
# service. An explicitly prepared, hash-verified bundle (copied from a licensed
# Windows install by tools/Prepare-RecoveryWlan.ps1) is carried in the payload
# and, only when a technician starts Wi-Fi discovery or association, copied into
# the WinPE RAM disk and registered there. Nothing is written to a disk volume.
$script:WlanManifestName='wlan-package.json'
# WifiCx, NetAdapterCx and WdiWiFi are demand-start driver services that
# WifiCx/WDI Wi-Fi adapter drivers (for example Intel AX210) depend on.
$script:WlanAllowedServices=@('WlanSvc','NativeWifiP','EapHost','WifiCx','NetAdapterCx','WdiWiFi')
$script:WlanTargetPattern='^(System32|System32/drivers|System32/en-US)/[A-Za-z0-9_.-]+$'

function Assert-WlanPlainPath {
    param([string]$Path)
    $cursor=[IO.Path]::GetFullPath($Path)
    while(-not [string]::IsNullOrWhiteSpace($cursor)) {
        $item=Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
        if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {throw 'WLAN package paths must not traverse reparse points.'}
        $parent=Split-Path -Parent $cursor
        if($parent -eq $cursor) {break};$cursor=$parent
    }
}

function Get-WlanPackageFiles {
    param([string]$Root)
    $pending=New-Object 'System.Collections.Generic.Queue[string]'
    $pending.Enqueue($Root)
    while($pending.Count -gt 0) {
        foreach($item in @(Get-ChildItem -LiteralPath $pending.Dequeue() -Force -ErrorAction Stop)) {
            if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {throw 'WLAN packages must not contain reparse points.'}
            if($item.PSIsContainer) {$pending.Enqueue($item.FullName)} else {$item}
        }
    }
}

function Get-RecoveryWlanPackage {
    <# Validates an explicitly prepared bundle; never reads the host Windows install. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Root)
    $rootPath=[IO.Path]::GetFullPath($Root).TrimEnd('\','/')
    $manifestPath=Join-Path $rootPath $script:WlanManifestName
    if(-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw 'Wi-Fi support is not included in this recovery image. Include a prepared WLAN package when rebuilding.'
    }
    Assert-WlanPlainPath $rootPath
    Assert-WlanPlainPath $manifestPath
    if((Get-Item -LiteralPath $manifestPath).Length -gt 4MB) {throw 'WLAN manifest exceeds its size limit.'}
    $manifest=Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json -ErrorAction Stop
    if($manifest.SchemaId -ne 'winpe-recovery.wlan-package' -or $manifest.SchemaVersion -ne '1.0' -or
            $manifest.Architecture -ne 'amd64' -or [string]$manifest.SourceBuild -notmatch '^\d+\.\d+\.\d+(\.\d+)?$') {
        throw 'Unsupported WLAN package manifest.'
    }
    $seen=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $targets=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach($file in @($manifest.Files)) {
        $relative=[string]$file.Path
        if($relative -notmatch '^files/[A-Za-z0-9_. -]+(?:/[A-Za-z0-9_. -]+)*$' -or $relative -match '(^|/)\.\.?(/|$)' -or
                -not $seen.Add($relative) -or [string]$file.Target -notmatch $script:WlanTargetPattern -or
                -not $targets.Add([string]$file.Target) -or $file.Sha256 -notmatch '^[a-f0-9]{64}$') {
            throw 'WLAN manifest contains an unsafe, duplicate or invalid file record.'
        }
        $path=Join-Path $rootPath ($relative -replace '/', [IO.Path]::DirectorySeparatorChar)
        Assert-WlanPlainPath $path
        $item=Get-Item -LiteralPath $path -Force -ErrorAction Stop
        if($item.PSIsContainer -or [UInt64]$item.Length -ne [UInt64]$file.SizeBytes -or
                (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ine $file.Sha256) {
            throw "WLAN package file failed verification: $relative"
        }
    }
    foreach($required in @('System32/wlansvc.dll','System32/wlanapi.dll','System32/wlanmsm.dll','System32/drivers/nwifi.sys')) {
        if(-not $targets.Contains($required)) {throw 'WLAN package is missing required Wi-Fi components.'}
    }
    foreach($service in @($manifest.Services)) {
        if($script:WlanAllowedServices -notcontains [string]$service.Name -or
                @('Service','Driver') -notcontains [string]$service.Kind) {
            throw 'WLAN manifest registers a service outside the allowlist.'
        }
    }
    if(@($manifest.Services | Where-Object {$_.Name -eq 'WlanSvc'}).Count -ne 1) {throw 'WLAN manifest must register WlanSvc.'}
    foreach($name in @($manifest.StartOrder)) {
        if($script:WlanAllowedServices -notcontains [string]$name) {throw 'WLAN manifest starts a service outside the allowlist.'}
    }
    if((@(Get-WlanPackageFiles $rootPath)).Count -ne ($seen.Count+1)) {throw 'WLAN package contains unlisted files.'}
    return [pscustomobject]@{Root=$rootPath;SourceBuild=[string]$manifest.SourceBuild;Files=@($manifest.Files)
        Services=@($manifest.Services);SvchostGroups=@($manifest.SvchostGroups);StartOrder=@($manifest.StartOrder)}
}

function Get-RecoveryWlanSystemRoot {[Environment]::GetEnvironmentVariable('SystemRoot')}

function Test-RecoveryWlanServiceRegistered {
    param([string]$Name)
    Test-Path -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\{0}' -f $Name)
}

function ConvertTo-WlanRegistryValue {
    param([object]$Value)
    switch([string]$Value.Kind) {
        'String' {return @{Data=[string]$Value.Data;Kind='String'}}
        'ExpandString' {return @{Data=[string]$Value.Data;Kind='ExpandString'}}
        'MultiString' {return @{Data=[string[]]@($Value.Data);Kind='MultiString'}}
        'DWord' {return @{Data=[BitConverter]::ToInt32([BitConverter]::GetBytes([UInt32][Int64]$Value.Data),0);Kind='DWord'}}
        'QWord' {return @{Data=[BitConverter]::ToInt64([BitConverter]::GetBytes([UInt64][string]$Value.Data),0);Kind='QWord'}}
        'Binary' {return @{Data=[Convert]::FromBase64String([string]$Value.Data);Kind='Binary'}}
        default {throw 'WLAN manifest contains an unsupported registry value kind.'}
    }
}

function Set-RecoveryWlanServiceKey {
    <# Writes one allowlisted service definition under the running WinPE registry.
       Never replaces a service that already exists; filters DependOnService to
       services that exist on this image. #>
    param([object]$Service)
    $path='SYSTEM\CurrentControlSet\Services\{0}' -f $Service.Name
    if(Test-RecoveryWlanServiceRegistered $Service.Name) {return $false}
    foreach($key in @($Service.Keys)) {
        $subKey=if([string]::IsNullOrEmpty([string]$key.SubKey)) {$path} else {$path+'\'+[string]$key.SubKey}
        if($subKey -notmatch '^[A-Za-z0-9_. \\-]+$' -or $subKey -match '(^|\\)\.\.?(\\|$)') {throw 'WLAN manifest contains an unsafe registry key name.'}
        $handle=[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey($subKey)
        try {
            foreach($value in @($key.Values)) {
                $converted=ConvertTo-WlanRegistryValue $value
                $data=$converted.Data
                if([string]$value.Name -eq 'DependOnService' -and [string]::IsNullOrEmpty([string]$key.SubKey)) {
                    $data=[string[]]@(@($data) | Where-Object {Test-RecoveryWlanServiceRegistered $_ -or $_ -eq $Service.Name})
                }
                $handle.SetValue([string]$value.Name,$data,[Microsoft.Win32.RegistryValueKind]$converted.Kind)
            }
        }
        finally {$handle.Dispose()}
    }
    return $true
}

function Set-RecoveryWlanSvchostGroup {
    param([string]$Group,[string]$Service)
    if($Group -notmatch '^[A-Za-z0-9_.-]{1,64}$') {throw 'WLAN manifest contains an unsafe svchost group name.'}
    $handle=[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SOFTWARE\Microsoft\Windows NT\CurrentVersion\Svchost')
    try {
        $current=@($handle.GetValue($Group,@(),[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames))
        if($current -icontains $Service) {return $false}
        $handle.SetValue($Group,[string[]]($current+$Service),[Microsoft.Win32.RegistryValueKind]::MultiString)
        return $true
    }
    finally {$handle.Dispose()}
}

function Set-RecoveryWlanNetshHelper {
    # netsh needs its wlan helper registered before 'netsh wlan' works.
    $handle=[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SOFTWARE\Microsoft\NetSh')
    try {
        if($null -ne $handle.GetValue('wlancfg')) {return $false}
        $handle.SetValue('wlancfg','wlancfg.dll',[Microsoft.Win32.RegistryValueKind]::String)
        return $true
    }
    finally {$handle.Dispose()}
}

function Copy-RecoveryWlanFile {
    param([string]$Source,[string]$Destination)
    if(Test-Path -LiteralPath $Destination) {return $false}
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $Destination))
    Copy-Item -LiteralPath $Source -Destination $Destination -ErrorAction Stop
    return $true
}

function Start-RecoveryWlanService {
    param([string]$Name)
    $service=Get-Service -Name $Name -ErrorAction Stop
    if($service.Status -ne 'Running') {
        Start-Service -Name $Name -ErrorAction Stop
        $service.WaitForStatus('Running',[TimeSpan]::FromSeconds(15))
    }
}

function Install-RecoveryWlanStack {
    <# Copies the verified bundle into this WinPE session's RAM disk and starts the
       WLAN service. Idempotent; does nothing when no bundle is included. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$PlatformContext)
    $none={param($state) [pscustomobject][ordered]@{State=$state;Copied=@();Skipped=@();ServicesRegistered=@();ServicesStarted=@();Warnings=@()}}
    $environment=$PlatformContext.PSObject.Properties['Environment']
    $platformRoot=$PlatformContext.PSObject.Properties['PlatformRoot']
    if($null -eq $environment -or $null -eq $environment.Value -or $environment.Value.IsWinPE -ne $true) {return (& $none 'NotWinPE')}
    if($null -eq $platformRoot -or [string]::IsNullOrWhiteSpace([string]$platformRoot.Value)) {return (& $none 'NotIncluded')}
    $root=Join-Path ([string]$platformRoot.Value) 'tools/wlan'
    if(-not (Test-Path -LiteralPath (Join-Path $root $script:WlanManifestName) -PathType Leaf)) {
        return [pscustomobject][ordered]@{State='NotIncluded';Copied=@();Skipped=@();ServicesRegistered=@();ServicesStarted=@();Warnings=@()}
    }
    $systemRoot=Get-RecoveryWlanSystemRoot
    if([string]::IsNullOrWhiteSpace($systemRoot)) {throw 'The WinPE system root is unavailable.'}
    if((Test-RecoveryWlanServiceRegistered 'WlanSvc') -and (Test-Path -LiteralPath (Join-Path $systemRoot 'System32\wlansvc.dll'))) {
        return [pscustomobject][ordered]@{State='AlreadyInstalled';Copied=@();Skipped=@();ServicesRegistered=@();ServicesStarted=@();Warnings=@()}
    }
    $package=Get-RecoveryWlanPackage -Root $root
    $copied=New-Object 'System.Collections.Generic.List[string]'
    $skipped=New-Object 'System.Collections.Generic.List[string]'
    $registered=New-Object 'System.Collections.Generic.List[string]'
    $started=New-Object 'System.Collections.Generic.List[string]'
    $warnings=New-Object 'System.Collections.Generic.List[string]'
    foreach($file in $package.Files) {
        $source=Join-Path $package.Root (([string]$file.Path) -replace '/', '\')
        $destination=Join-Path $systemRoot (([string]$file.Target) -replace '/', '\')
        if(Copy-RecoveryWlanFile -Source $source -Destination $destination) {$copied.Add([string]$file.Target)} else {$skipped.Add([string]$file.Target)}
    }
    foreach($service in $package.Services) {
        if(Set-RecoveryWlanServiceKey -Service $service) {$registered.Add([string]$service.Name)}
    }
    foreach($group in $package.SvchostGroups) {
        [void](Set-RecoveryWlanSvchostGroup -Group ([string]$group.Group) -Service ([string]$group.Service))
    }
    [void](Set-RecoveryWlanNetshHelper)
    foreach($name in $package.StartOrder) {
        try {Start-RecoveryWlanService -Name ([string]$name); $started.Add([string]$name)}
        catch {$warnings.Add(('Service {0} did not start: {1}' -f $name,$_.Exception.Message))}
    }
    $state=if($started -contains 'WlanSvc') {'Installed'} else {'InstalledNotStarted'}
    [pscustomobject][ordered]@{State=$state;Copied=$copied.ToArray();Skipped=$skipped.ToArray()
        ServicesRegistered=$registered.ToArray();ServicesStarted=$started.ToArray();Warnings=$warnings.ToArray()}
}

Export-ModuleMember -Function Get-RecoveryWlanPackage,Install-RecoveryWlanStack
