#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

# Experimental, unqualified prototype. The stock WinPE image has no WLAN
# service. An explicitly prepared, hash-verified bundle (copied from a licensed
# Windows install by tools/Prepare-ScoutWlan.ps1) is carried in the payload
# and staged into the offline WinPE image before boot. The service starts on demand.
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

function Get-PrimeWlanPackage {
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
    if($manifest.SchemaId -notin @('evac.wlan-package','winpe-recovery.wlan-package') -or $manifest.SchemaVersion -ne '1.0' -or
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

function Get-PrimeWlanSystemRoot {[Environment]::GetEnvironmentVariable('SystemRoot')}

function Test-PrimeWlanServiceRegistered {
    param([string]$Name,[Parameter(Mandatory)][string]$ServicesKey)
    Test-Path -LiteralPath ('Registry::HKEY_LOCAL_MACHINE\{0}\{1}' -f $ServicesKey,$Name)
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

function Set-PrimeWlanServiceKey {
    <# Writes one allowlisted service definition in the offline WinPE registry.
       Never replaces a service that already exists; filters DependOnService to
       services that exist on this image. #>
    param([object]$Service,[string]$ServicesKey,[string[]]$PackageNames)
    $path='{0}\{1}' -f $ServicesKey,$Service.Name
    if(Test-PrimeWlanServiceRegistered $Service.Name $ServicesKey) {return $false}
    foreach($key in @($Service.Keys)) {
        $subKey=if([string]::IsNullOrEmpty([string]$key.SubKey)) {$path} else {$path+'\'+[string]$key.SubKey}
        if($subKey -notmatch '^[A-Za-z0-9_. \\-]+$' -or $subKey -match '(^|\\)\.\.?(\\|$)') {throw 'WLAN manifest contains an unsafe registry key name.'}
        $handle=[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey($subKey)
        try {
            foreach($value in @($key.Values)) {
                $converted=ConvertTo-WlanRegistryValue $value
                $data=$converted.Data
                if([string]$value.Name -eq 'DependOnService' -and [string]::IsNullOrEmpty([string]$key.SubKey)) {
                    $data=[string[]]@(@($data) | Where-Object {$_ -in $PackageNames -or (Test-PrimeWlanServiceRegistered $_ $ServicesKey)})
                }
                if ($service.Name -in @('WlanSvc','EapHost') -and $key.SubKey -eq '' -and $value.Name -eq 'Start') {
                    $data=3 # User-mode services start only when requested.
                }
                $handle.SetValue([string]$value.Name,$data,[Microsoft.Win32.RegistryValueKind]$converted.Kind)
            }
        }
        finally {$handle.Dispose()}
    }
    return $true
}

function Set-PrimeWlanSvchostGroup {
    param([string]$Group,[string]$Service,[string]$SoftwareKey)
    if($Group -notmatch '^[A-Za-z0-9_.-]{1,64}$') {throw 'WLAN manifest contains an unsafe svchost group name.'}
    $handle=[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey("$SoftwareKey\Microsoft\Windows NT\CurrentVersion\Svchost")
    try {
        $current=@($handle.GetValue($Group,@(),[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames))
        if($current -icontains $Service) {return $false}
        $handle.SetValue($Group,[string[]]($current+$Service),[Microsoft.Win32.RegistryValueKind]::MultiString)
        return $true
    }
    finally {$handle.Dispose()}
}

function Set-PrimeWlanNetshHelper {
    param([string]$SoftwareKey)
    # netsh needs its wlan helper registered before 'netsh wlan' works.
    $handle=[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey("$SoftwareKey\Microsoft\NetSh")
    try {
        if($null -ne $handle.GetValue('wlancfg')) {return $false}
        $handle.SetValue('wlancfg','wlancfg.dll',[Microsoft.Win32.RegistryValueKind]::String)
        return $true
    }
    finally {$handle.Dispose()}
}

function Copy-PrimeWlanFile {
    param([string]$Source,[string]$Destination)
    if(Test-Path -LiteralPath $Destination) {return $false}
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $Destination))
    Copy-Item -LiteralPath $Source -Destination $Destination -ErrorAction Stop
    return $true
}

function Start-PrimeWlanService {
    param([string]$Name)
    $service=Get-Service -Name $Name -ErrorAction Stop
    if($service.Status -ne 'Running') {
        Start-Service -Name $Name -ErrorAction Stop
        $service.WaitForStatus('Running',[TimeSpan]::FromSeconds(15))
    }
}

function Invoke-PrimeWlanHiveCommand {
    param([ValidateSet('LOAD','UNLOAD')][string]$Action,[string]$Name,[string]$HivePath)
    $reg=(Get-Command reg.exe -CommandType Application -ErrorAction Stop).Source
    $arguments=@($Action,"HKLM\$Name")
    if ($Action -eq 'LOAD') { $arguments+= $HivePath }
    $output=@(& $reg @arguments 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "Cannot $Action offline Wi-Fi hive $($Name): $($output -join ' ')" }
}

function Get-PrimeWlanOfflineServicesKey {
    param([string]$SystemHiveName)
    $select=Get-ItemProperty -LiteralPath "Registry::HKEY_LOCAL_MACHINE\$SystemHiveName\Select" -Name Default -ErrorAction Stop
    $controlSet='ControlSet{0:D3}' -f [int]$select.Default
    $servicesKey="$SystemHiveName\$controlSet\Services"
    if (-not (Test-Path -LiteralPath "Registry::HKEY_LOCAL_MACHINE\$servicesKey")) {
        throw "The offline WinPE SYSTEM hive has no $controlSet services key."
    }
    $servicesKey
}

function Add-PrimeWlanToOfflineImage {
    <# Stage into the disposable DISM mount, never the host's active hives. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$MountPath,[Parameter(Mandatory)][string]$PackageRoot)
    Assert-WlanPlainPath $MountPath
    $mount=(Get-Item -LiteralPath $MountPath -ErrorAction Stop).FullName
    $windows=Join-Path $mount 'Windows'
    $live=(Get-Item -LiteralPath (Get-PrimeWlanSystemRoot) -ErrorAction Stop).FullName
    if ($windows -eq $live -or $mount -eq [IO.Path]::GetPathRoot($mount)) {
        throw 'Wi-Fi staging requires an offline WinPE image, not the running Windows installation.'
    }
    $config=Join-Path $windows 'System32/config'
    foreach ($hive in 'SYSTEM','SOFTWARE') { Assert-WlanPlainPath (Join-Path $config $hive) }
    $package=Get-PrimeWlanPackage -Root $PackageRoot
    foreach ($file in $package.Files) {
        $source=Join-Path $package.Root (([string]$file.Path) -replace '/', '\')
        $destination=Join-Path $windows (([string]$file.Target) -replace '/', '\')
        $parent=Split-Path -Parent $destination
        if (Test-Path -LiteralPath $parent) { Assert-WlanPlainPath $parent }
        [void](Copy-PrimeWlanFile -Source $source -Destination $destination)
    }
    $prefix='EVAC_WLAN_' + [Guid]::NewGuid().ToString('N')
    $system=$prefix + '_SYSTEM'
    $software=$prefix + '_SOFTWARE'
    $loaded=[System.Collections.Generic.List[string]]::new()
    try {
        Invoke-PrimeWlanHiveCommand -Action LOAD -Name $system -HivePath (Join-Path $config 'SYSTEM')
        $loaded.Insert(0,$system)
        Invoke-PrimeWlanHiveCommand -Action LOAD -Name $software -HivePath (Join-Path $config 'SOFTWARE')
        $loaded.Insert(0,$software)
        $servicesKey=Get-PrimeWlanOfflineServicesKey -SystemHiveName $system
        $names=[string[]]@($package.Services | ForEach-Object Name)
        foreach ($service in $package.Services) {
            [void](Set-PrimeWlanServiceKey -Service $service -ServicesKey $servicesKey -PackageNames $names)
        }
        if (-not (Test-PrimeWlanServiceRegistered 'WlanSvc' $servicesKey)) { throw 'WlanSvc did not stage into the WinPE image.' }
        foreach ($group in $package.SvchostGroups) {
            [void](Set-PrimeWlanSvchostGroup -Group ([string]$group.Group) -Service ([string]$group.Service) -SoftwareKey $software)
        }
        if (Test-Path -LiteralPath (Join-Path $windows 'System32/wlancfg.dll') -PathType Leaf) {
            [void](Set-PrimeWlanNetshHelper -SoftwareKey $software)
        }
    } finally {
        $unloadErrors=@(foreach ($name in $loaded) {
            try { Invoke-PrimeWlanHiveCommand -Action UNLOAD -Name $name }
            catch { $_.Exception.Message }
        })
        if ($unloadErrors.Count) { throw ($unloadErrors -join '; ') }
    }
}

function Install-PrimeWlanStack {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$PlatformContext)
    $result=[pscustomobject][ordered]@{State='NotWinPE';Copied=@();Skipped=@();ServicesRegistered=@();ServicesStarted=@();Warnings=@()}
    $environment=$PlatformContext.PSObject.Properties['Environment']
    $platformRoot=$PlatformContext.PSObject.Properties['PlatformRoot']
    if ($null -eq $environment -or $null -eq $environment.Value -or $environment.Value.IsWinPE -ne $true) { return $result }
    $result.State='NotIncluded'
    if ($null -eq $platformRoot -or [string]::IsNullOrWhiteSpace([string]$platformRoot.Value)) { return $result }
    $root=Join-Path ([string]$platformRoot.Value) 'tools/wlan'
    if (-not (Test-Path -LiteralPath (Join-Path $root $script:WlanManifestName) -PathType Leaf)) { return $result }
    $service=Get-Service -Name WlanSvc -ErrorAction SilentlyContinue
    if ($null -eq $service) {
        $result.State='NotRegistered'
        $result.Warnings=@('The Wi-Fi bundle is present, but WinPE cannot see WlanSvc. Rebuild Scout with Wi-Fi support using the updated scripts.')
        return $result
    }
    if ($service.Status -eq 'Running') { $result.State='AlreadyInstalled'; return $result }
    $package=Get-PrimeWlanPackage -Root $root
    foreach ($name in $package.StartOrder) {
        try { Start-PrimeWlanService -Name ([string]$name); $result.ServicesStarted+= [string]$name }
        catch { $result.Warnings+= ('Service {0} did not start: {1}' -f $name,$_.Exception.Message) }
    }
    $result.State=if ($result.ServicesStarted -contains 'WlanSvc') { 'Installed' } else { 'InstalledNotStarted' }
    $result
}

Export-ModuleMember -Function Get-PrimeWlanPackage,Add-PrimeWlanToOfflineImage,Install-PrimeWlanStack
