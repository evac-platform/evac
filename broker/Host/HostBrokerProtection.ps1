#Requires -Version 5.1
Set-StrictMode -Version Latest
function Open-HostBrokerEntry([string]$Path,[bool]$Directory) {
    if(-not ('Evac.HostBroker.EntryGuard' -as [type])){Add-Type -Path (Join-Path $PSScriptRoot 'HostBrokerPathGuard.cs') -ErrorAction Stop}
    [Evac.HostBroker.EntryGuard]::new($Path,$Directory)
}
function Assert-HostBrokerSecurity($Acl,[switch]$Queue) {
    $trusted=@('S-1-5-18','S-1-5-32-544')
    if($Acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted){throw 'Broker entry has an untrusted owner; refuse to repair it in place.'}
    $rules=@($Acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
    $grants=@{}
    # Individual write/delete/ACL bits, not Modify (which also includes read bits).
    $writes=2 -bor 4 -bor 16 -bor 64 -bor 256 -bor 65536 -bor 262144 -bor 524288
    if($Queue){$writes=262144 -bor 524288}
    foreach($rule in $rules){
        if($rule.AccessControlType -ne [Security.AccessControl.AccessControlType]::Allow){continue}
        $sid=$rule.IdentityReference.Value
        if($sid -notin $trusted -and ([int]$rule.FileSystemRights -band $writes)){throw 'Broker entry permits untrusted modification; refuse to repair it in place.'}
        if($sid -in $trusted -and ([int]$rule.FileSystemRights -band 2032127) -eq 2032127){$grants[$sid]=$true}
    }
    if($grants.Count -ne 2){throw 'Broker entry must grant SYSTEM and Administrators full control.'}
}
function New-HostBrokerDirectorySecurity($TechnicianSid,[Security.AccessControl.FileSystemRights]$Rights=0) {
    $acl=[Security.AccessControl.DirectorySecurity]::new();$acl.SetAccessRuleProtection($true,$false)
    $acl.SetOwner([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))
    foreach($sid in @('S-1-5-18','S-1-5-32-544')){
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),[Security.AccessControl.FileSystemRights]::FullControl,[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit',[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow))
    }
    if($Rights){$acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($TechnicianSid,$Rights,[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit',[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow))}
    return $acl
}
function Assert-HostBrokerFile([string]$Path) {
    $guard=Open-HostBrokerEntry $Path $false
    try{Assert-HostBrokerSecurity (Get-Acl -LiteralPath $Path -ErrorAction Stop)}finally{$guard.Dispose()}
}
function Lock-HostBrokerTree([string]$Root) {
    $rootFull=[IO.Path]::GetFullPath($Root).TrimEnd('\')
    $guards=[Collections.Generic.List[IDisposable]]::new()
    try{
        $ancestors=[Collections.Generic.List[string]]::new();$probe=[IO.Path]::GetDirectoryName($rootFull)
        while($probe){$ancestors.Insert(0,$probe);$next=[IO.Path]::GetDirectoryName($probe);if($next -eq $probe){break};$probe=$next}
        foreach($ancestor in $ancestors){$guards.Add((Open-HostBrokerEntry $ancestor $true))}
        $rootEntry=Get-Item -LiteralPath $rootFull -Force -ErrorAction SilentlyContinue
        if($null -ne $rootEntry -and ($rootEntry.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Broker root cannot be a reparse point.'}
        if([IO.Directory]::Exists($rootFull)){
            $pending=[Collections.Generic.Stack[string]]::new();$pending.Push($rootFull)
            while($pending.Count){
                $path=$pending.Pop();$guards.Add((Open-HostBrokerEntry $path $true))
                $queue=$path -ieq (Join-Path $rootFull 'Queue')
                Assert-HostBrokerSecurity (Get-Acl -LiteralPath $path -ErrorAction Stop) -Queue:$queue
                # Queue contents belong to the caller; never walk or repair them.
                if($queue){continue}
                foreach($entry in @(Get-ChildItem -LiteralPath $path -Force -ErrorAction Stop)){
                    if($entry.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Broker tree contains a reparse point.'}
                    if($entry.PSIsContainer){$pending.Push($entry.FullName)}else{Assert-HostBrokerFile $entry.FullName}
                }
            }
        }elseif(Test-Path -LiteralPath $rootFull){throw 'Broker root is not an ordinary directory.'}
        return ,$guards
    }catch{for($i=$guards.Count-1;$i -ge 0;$i--){$guards[$i].Dispose()};throw}
}
function Close-HostBrokerGuards($Guards) {if($null -ne $Guards){for($i=$Guards.Count-1;$i -ge 0;$i--){$Guards[$i].Dispose()}}}
function Install-HostBrokerFile([string]$Source,[string]$Destination,$TechnicianSid,[switch]$Readable) {
    if(Test-Path -LiteralPath $Destination){Assert-HostBrokerFile $Destination}
    $parent=[IO.Path]::GetDirectoryName($Destination)
    $temporary=Join-Path $parent ('.deploy-'+[Guid]::NewGuid().ToString('N')+'.tmp')
    try{
        $stream=[IO.File]::Open($temporary,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try{$inputFile=[IO.File]::OpenRead($Source);try{$inputFile.CopyTo($stream);$stream.Flush($true)}finally{$inputFile.Dispose()}}finally{$stream.Dispose()}
        $acl=[Security.AccessControl.FileSecurity]::new();$acl.SetAccessRuleProtection($true,$false);$acl.SetOwner([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))
        foreach($sid in @('S-1-5-18','S-1-5-32-544')){$acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),[Security.AccessControl.FileSystemRights]::FullControl,[Security.AccessControl.AccessControlType]::Allow))}
        if($Readable){$acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($TechnicianSid,[Security.AccessControl.FileSystemRights]::ReadAndExecute,[Security.AccessControl.AccessControlType]::Allow))}
        Set-Acl -LiteralPath $temporary -AclObject $acl
        Assert-HostBrokerFile $temporary
        # Windows PowerShell coerces $null to an empty string for this overload.
        if([IO.File]::Exists($Destination)){[IO.File]::Replace($temporary,$Destination,[NullString]::Value)}else{[IO.File]::Move($temporary,$Destination)}
        # Replace preserves some destination metadata on Windows; explicitly
        # establish and verify the final file descriptor as well.
        Set-Acl -LiteralPath $Destination -AclObject $acl
        Assert-HostBrokerFile $Destination
    }finally{if([IO.File]::Exists($temporary)){[IO.File]::Delete($temporary)}}
}

function Lock-HostBrokerRuntimePaths([string]$Root) {
    $tree=Lock-HostBrokerTree $Root;$runtime=[Collections.Generic.List[IDisposable]]::new()
    try{
        $paths=[Collections.Generic.List[string]]::new();$probe=[IO.Path]::GetFullPath($Root)
        while($probe){$paths.Insert(0,$probe);$next=[IO.Path]::GetDirectoryName($probe);if($next -eq $probe){break};$probe=$next}
        foreach($name in @('Queue','Processing','Results','Logs','Work','Payload','Client')){$paths.Add((Join-Path $Root $name))}
        foreach($path in $paths){$runtime.Add((Open-HostBrokerEntry $path $true))}
        return ,$runtime
    }catch{Close-HostBrokerGuards $runtime;throw}finally{Close-HostBrokerGuards $tree}
}
