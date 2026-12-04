#Requires -Version 5.1
Describe 'Copied WinRE startup servicing' {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        $ast = [Management.Automation.Language.Parser]::ParseFile(
            (Join-Path $root 'broker/Invoke-EvacScoutElevationBroker.ps1'), [ref]$null, [ref]$null)
        foreach ($name in @('Disable-ScoutCopiedWinreShell', 'Assert-RequestShape', 'Get-RequiredRequestString')) {
            $definition = $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name}, $true)
            Invoke-Expression $definition[0].Extent.Text
        }
        $AllowedOperations = @('Set-ScoutStartnet', 'Get-Packages')
        $AllowedRequestProperties = @('Id','Operation','MountPath','CreatedAt','SuppressWinreShell')
        function Assert-ScoutStartnetTarget { param($LiteralPath) }
        function Repair-ScoutStartnetAcl { param($LiteralPath) }
        function New-StartupRequest($Operation = 'Set-ScoutStartnet', $Flag = $true) {
            [pscustomobject]@{Id=[guid]::NewGuid().ToString('D');Operation=$Operation;MountPath='fixture';
                CreatedAt=[DateTimeOffset]::UtcNow.ToString('o');SuppressWinreShell=$Flag}
        }
    }
    BeforeEach {
        Mock Assert-ScoutStartnetTarget {}
        Mock Repair-ScoutStartnetAcl { throw 'No host ACL repair in tests' }
        Mock Remove-Item {}
    }
    It 'accepts only a Boolean startup option and refuses it on other operations' {
        $r = New-StartupRequest
        Assert-RequestShape -Request $r -FileRequestId $r.Id | Should -Be 'Set-ScoutStartnet'
        $r = New-StartupRequest -Flag 'true'
        { Assert-RequestShape -Request $r -FileRequestId $r.Id } | Should -Throw '*Boolean*'
        $r = New-StartupRequest -Operation 'Get-Packages'
        { Assert-RequestShape -Request $r -FileRequestId $r.Id } | Should -Throw '*startup only*'
    }
    It 'does nothing when the copied shell is absent' {
        Mock Test-Path { $false }
        Disable-ScoutCopiedWinreShell -System32Path $TestDrive
        Should -Invoke Remove-Item -Times 0
    }
    It 'validates only the fixed shell and fails if deletion did not take effect' {
        Mock Test-Path { $true }
        { Disable-ScoutCopiedWinreShell -System32Path $TestDrive } | Should -Throw '*suppression failed*'
        Should -Invoke Assert-ScoutStartnetTarget -Times 1 -ParameterFilter { $LiteralPath -eq (Join-Path $TestDrive 'winpeshl.ini') }
        Should -Invoke Remove-Item -Times 1 -ParameterFilter { $LiteralPath -eq (Join-Path $TestDrive 'winpeshl.ini') }
    }
    It 'refuses redirected copied shell files before any mutation' {
        Mock Test-Path { $true }
        Mock Assert-ScoutStartnetTarget { throw 'unapproved reparse tag' }
        { Disable-ScoutCopiedWinreShell -System32Path $TestDrive } | Should -Throw '*reparse*'
        Should -Invoke Remove-Item -Times 0
    }
}

Describe 'Builder fixed startup client' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../../build/Scout.ImageBuild.psm1') -Force
    }
    BeforeEach {
        $script:startup = Join-Path $TestDrive 'startnet.cmd'
        [IO.File]::WriteAllText($startup, 'fixture', [Text.Encoding]::ASCII)
        Mock Invoke-ScoutElevationBrokerOperation -ModuleName Scout.ImageBuild {}
    }
    It 'does not request shell suppression on the ADK path' {
        InModuleScope Scout.ImageBuild -Parameters @{Directory=$TestDrive;Startup=$startup} {
            param($Directory,$Startup)
            Set-ScoutMountedStartnet -Plan ([pscustomobject]@{PayloadRelativePath='EVAC';MountPath=$Directory;StartnetPath=$Startup}) -ExpectedContent 'fixture'
            Should -Invoke Invoke-ScoutElevationBrokerOperation -Times 1 -ParameterFilter {
                $Operation -eq 'Set-ScoutStartnet' -and -not $SuppressWinreShell
            }
        }
    }
    It 'requests only fixed shell suppression for native Wi-Fi' {
        InModuleScope Scout.ImageBuild -Parameters @{Directory=$TestDrive;Startup=$startup} {
            param($Directory,$Startup)
            Set-ScoutMountedStartnet -Plan ([pscustomobject]@{PayloadRelativePath='EVAC';MountPath=$Directory;StartnetPath=$Startup;IncludeWifi=$true}) -ExpectedContent 'fixture'
            Should -Invoke Invoke-ScoutElevationBrokerOperation -Times 1 -ParameterFilter {
                $Operation -eq 'Set-ScoutStartnet' -and $SuppressWinreShell
            }
        }
    }
    It 'refuses publication when the copied original shell remains' {
        [void][IO.Directory]::CreateDirectory((Join-Path $TestDrive 'Windows/System32'))
        Set-Content (Join-Path $TestDrive 'Windows/System32/winpeshl.ini') 'fixture'
        InModuleScope Scout.ImageBuild -Parameters @{Directory=$TestDrive;Startup=$startup} {
            param($Directory,$Startup)
            { Set-ScoutMountedStartnet -Plan ([pscustomobject]@{PayloadRelativePath='EVAC';MountPath=$Directory;StartnetPath=$Startup;IncludeWifi=$true}) -ExpectedContent 'fixture' } |
                Should -Throw '*not suppressed*'
        }
    }
}
