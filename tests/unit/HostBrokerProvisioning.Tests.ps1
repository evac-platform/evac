#Requires -Version 5.1
Describe 'Host broker secure provisioning' -Skip:($env:OS -ne 'Windows_NT') {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../../broker/Host/HostBrokerProtection.ps1')
        $script:technician=[Security.Principal.SecurityIdentifier]::new('S-1-5-21-100-200-300-1001')
        function New-GuardTestAcl {
            param([Security.AccessControl.FileSystemRights]$Rights=[Security.AccessControl.FileSystemRights]::ReadAndExecute)
            New-HostBrokerDirectorySecurity $script:technician $Rights
        }
        if(-not ('EvacGuardTestPin' -as [type])){Add-Type -TypeDefinition 'public sealed class EvacGuardTestPin : System.IDisposable { public bool Closed; public void Dispose(){Closed=true;} }'}
    }
    It 'creates a protected Admin/SYSTEM descriptor with technician read-only access' {
        $acl=New-GuardTestAcl
        $acl.AreAccessRulesProtected | Should -BeTrue
        $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value | Should -Be 'S-1-5-32-544'
        {Assert-HostBrokerSecurity $acl} | Should -Not -Throw
    }
    It 'allows technician modification only for the request queue' {
        $acl=New-GuardTestAcl -Rights ([Security.AccessControl.FileSystemRights]::Modify)
        {Assert-HostBrokerSecurity $acl} | Should -Throw '*untrusted modification*'
        {Assert-HostBrokerSecurity $acl -Queue} | Should -Not -Throw
    }
    It 'rejects a caller-owned tree even when its DACL grants administrators access' {
        $acl=New-GuardTestAcl;$acl.SetOwner($script:technician)
        {Assert-HostBrokerSecurity $acl} | Should -Throw '*untrusted owner*'
    }
    It 'never accepts caller ACL or ownership control on the queue' {
        foreach($right in @([Security.AccessControl.FileSystemRights]::ChangePermissions,[Security.AccessControl.FileSystemRights]::TakeOwnership)){
            $acl=New-GuardTestAcl -Rights $right
            {Assert-HostBrokerSecurity $acl -Queue} | Should -Throw '*untrusted modification*'
        }
    }
    It 'rejects descriptors without the required privileged grants' {
        $acl=[Security.AccessControl.DirectorySecurity]::new();$acl.SetOwner([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))
        {Assert-HostBrokerSecurity $acl} | Should -Throw '*full control*'
    }
    It 'refuses a pre-created caller-owned task script before changing its bytes or ACL' {
        $source=Join-Path $TestDrive 'source.ps1';$destination=Join-Path $TestDrive 'server.ps1'
        [IO.File]::WriteAllText($source,'trusted code');[IO.File]::WriteAllText($destination,'pre-created code')
        $user=[Security.Principal.WindowsIdentity]::GetCurrent().User
        $acl=[Security.AccessControl.FileSecurity]::new();$acl.SetOwner($user);$acl.SetAccessRuleProtection($true,$false)
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($user,[Security.AccessControl.FileSystemRights]::FullControl,[Security.AccessControl.AccessControlType]::Allow))
        Set-Acl -LiteralPath $destination -AclObject $acl
        $before=(Get-Acl -LiteralPath $destination).Sddl
        {Install-HostBrokerFile $source $destination $user} | Should -Throw '*untrusted owner*'
        [IO.File]::ReadAllText($destination) | Should -Be 'pre-created code'
        (Get-Acl -LiteralPath $destination).Sddl | Should -Be $before
    }
    It 'atomically replaces an existing file on Windows PowerShell without a backup path' {
        $source=Join-Path $TestDrive 'replacement-source.ps1';$destination=Join-Path $TestDrive 'replacement-destination.ps1'
        [IO.File]::WriteAllText($source,'new content');[IO.File]::WriteAllText($destination,'old content')
        # Isolate replacement semantics from privileged owner/ACL assignment.
        Mock Assert-HostBrokerFile {}
        Mock Set-Acl {}
        Install-HostBrokerFile $source $destination $script:technician
        [IO.File]::ReadAllText($destination) | Should -Be 'new content'
        @(Get-ChildItem $TestDrive -Filter '.deploy-*.tmp' -Force).Count | Should -Be 0
    }
    It 'pins ordinary directories against rename until the guard is released' {
        $path=Join-Path $TestDrive 'pinned';$moved=Join-Path $TestDrive 'renamed'
        [void][IO.Directory]::CreateDirectory($path)
        $guard=Open-HostBrokerEntry $path $true
        try{{[IO.Directory]::Move($path,$moved)} | Should -Throw}finally{$guard.Dispose()}
        [IO.Directory]::Move($path,$moved)
        [IO.Directory]::Exists($moved) | Should -BeTrue
    }
    It 'rejects a pre-created root junction before enumerating children or reading its ACL' {
        $root=Join-Path $TestDrive 'junction-root';[void][IO.Directory]::CreateDirectory($root)
        Mock Open-HostBrokerEntry {[EvacGuardTestPin]::new()}
        Mock Get-Item -ParameterFilter {$LiteralPath -eq $root} {[pscustomobject]@{Attributes=[IO.FileAttributes]'Directory,ReparsePoint'}}
        Mock Get-ChildItem {throw 'Must not enumerate a junction'}
        Mock Get-Acl {throw 'Must not follow a junction to its security descriptor'}
        {Lock-HostBrokerTree $root} | Should -Throw '*reparse point*'
        Should -Invoke Get-ChildItem -Times 0
        Should -Invoke Get-Acl -Times 0
    }
    It 'rejects a nested payload junction before descending into it' {
        $root=Join-Path $TestDrive 'trusted-root';[void][IO.Directory]::CreateDirectory($root)
        $trusted=New-GuardTestAcl
        Mock Open-HostBrokerEntry {[EvacGuardTestPin]::new()}
        Mock Get-Acl {$trusted}
        Mock Get-ChildItem -ParameterFilter {$LiteralPath -eq $root} {[pscustomobject]@{FullName=(Join-Path $root 'Payload');PSIsContainer=$true;Attributes=[IO.FileAttributes]'Directory,ReparsePoint'}}
        {Lock-HostBrokerTree $root} | Should -Throw '*reparse point*'
        Should -Invoke Get-ChildItem -Exactly 1
    }
    It 'does not enumerate untrusted queue contents while validating a trusted installation' {
        $fixtureRoot=Join-Path $TestDrive 'trusted-queue';$fixtureQueue=Join-Path $fixtureRoot 'Queue';[void][IO.Directory]::CreateDirectory($fixtureQueue)
        $trusted=New-GuardTestAcl;$queueAcl=New-GuardTestAcl -Rights ([Security.AccessControl.FileSystemRights]::Modify)
        Mock Open-HostBrokerEntry {[EvacGuardTestPin]::new()}
        Mock Get-Acl {if($LiteralPath -eq $fixtureQueue){$queueAcl}else{$trusted}}
        Mock Get-ChildItem -ParameterFilter {$LiteralPath -eq $fixtureRoot} {Get-Item -LiteralPath $fixtureQueue}
        Mock Get-ChildItem -ParameterFilter {$LiteralPath -eq $fixtureQueue} {throw 'Untrusted queue contents must not be traversed'}
        $guards=Lock-HostBrokerTree $fixtureRoot
        try{Should -Invoke Get-ChildItem -Times 0 -ParameterFilter {$LiteralPath -eq $fixtureQueue}}finally{Close-HostBrokerGuards $guards}
    }
}
