#Requires -Version 5.1
Describe 'Builder shell and script set boundaries' {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        Import-Module (Join-Path $root 'build/Scout.BuilderModel.psm1') -Force
    }

    It 'selects only the installed baseline without consulting downloaded sets' {
        $builder = Join-Path $TestDrive 'Builder'
        $roots = Get-ScoutBuilderRoots -BuilderRoot $builder
        $roots.BuilderRoot | Should -Be ([IO.Path]::GetFullPath($builder))
        $roots.ScriptSetRoot | Should -Be $roots.BuilderRoot
        $roots.Source | Should -Be 'InstalledBaseline'
    }

    It 'passes one payload root and keeps all external build inputs explicit' {
        $builder = Join-Path $TestDrive 'Builder shell'
        $payload = Join-Path $TestDrive 'Script payload'
        $browser = Join-Path $builder 'bundles/portable-chromium'
        $wireless = Join-Path $TestDrive 'data/wlan-package/bundle'
        $work = Join-Path $TestDrive 'data/work/EVAC-Scout'
        $args = ConvertTo-ScoutBuildArgumentList -BuildScriptPath (Join-Path $payload 'build/Invoke-ScoutBuild.ps1') `
            -PlatformRoot $payload -SourceWim 'input.wim' -OutputFolder 'output' -BaseName 'sample' `
            -ChromiumRoot $browser -WlanRoot $wireless -WorkRoot $work -AdkRoot 'external-adk'
        $args[($args.IndexOf('-File') + 1)] | Should -Be (Join-Path $payload 'build/Invoke-ScoutBuild.ps1')
        $args[($args.IndexOf('-PlatformRoot') + 1)] | Should -Be $payload
        $args[($args.IndexOf('-ChromiumRoot') + 1)] | Should -Be $browser
        $args[($args.IndexOf('-WlanRoot') + 1)] | Should -Be $wireless
        $args[($args.IndexOf('-WorkRoot') + 1)] | Should -Be $work
        $args[($args.IndexOf('-AdkRoot') + 1)] | Should -Be 'external-adk'
    }

    It 'keeps Builder identity independent from payload media identity' {
        $builder = Join-Path $TestDrive 'identity-shell'
        $payload = Join-Path $TestDrive 'identity-payload'
        [void][IO.Directory]::CreateDirectory((Join-Path $builder 'build'))
        [void][IO.Directory]::CreateDirectory((Join-Path $payload 'launcher'))
        Set-Content (Join-Path $builder 'build/BuilderVersion.psd1') "@{Version='1.2.0'}"
        Set-Content (Join-Path $payload 'launcher/config.psd1') "@{Platform=@{Version='9.8.7.6'}}"
        Get-ScoutBuilderVersion -PlatformRoot $builder | Should -Be '1.2.0'
        Get-ScoutBuilderDefaultBaseName -PlatformRoot $payload | Should -Be 'EVAC-Scout-9.8.7.6'
    }

    Context 'Windows inspection process' -Skip:($env:OS -ne 'Windows_NT') {
        BeforeAll {
            $shell = Join-Path $TestDrive 'inspection shell'
            $payload = Join-Path $TestDrive 'inspection payload'
            [void][IO.Directory]::CreateDirectory((Join-Path $shell 'build'))
            [void][IO.Directory]::CreateDirectory((Join-Path $payload 'build'))
            [void][IO.Directory]::CreateDirectory((Join-Path $payload 'launcher'))
            foreach ($file in @('Scout.BuilderModel.psm1', 'Invoke-ScoutBuilderInspection.ps1')) {
                Copy-Item (Join-Path $root ('build/' + $file)) (Join-Path $shell 'build')
            }
            Set-Content (Join-Path $payload 'launcher/config.psd1') "@{Platform=@{Version='7.6.5'}}"
            # Fixture modules deliberately exist only in the payload root.
            Set-Content (Join-Path $payload 'build/Scout.BuildValidation.psm1') @'
function Resolve-ScoutAdkEnvironment {
    param($AdkRoot)
    [pscustomobject]@{BaseWim='payload-worker.wim'; DetectedAdkVersion='fixture'; WorkerPid=$PID; SelectedAdk=$AdkRoot}
}
Export-ModuleMember -Function Resolve-ScoutAdkEnvironment
'@
            Set-Content (Join-Path $payload 'build/Scout.BuildElevationBroker.psm1') @'
function Test-ScoutElevationBrokerAvailable { $true }
Export-ModuleMember -Function Test-ScoutElevationBrokerAvailable
'@
        }

        It 'loads the selected payload in a different process without importing it into the caller' {
            $before = @(Get-Module | Select-Object -ExpandProperty Path)
            $customAdk = Join-Path $TestDrive ('custom ADK ' + [char]0x6F22)
            $result = Invoke-ScoutBuilderInspection -BuilderRoot $shell -ScriptSetRoot $payload -AdkRoot $customAdk
            $result.BaseName | Should -Be 'EVAC-Scout-7.6.5'
            $result.Adk.BaseWim | Should -Be 'payload-worker.wim'
            $result.Adk.WorkerPid | Should -Not -Be $PID
            $result.Adk.SelectedAdk | Should -Be $customAdk
            $result.BrokerReady | Should -BeTrue
            @(Get-Module | Where-Object { $_.Path -like ($payload + '*') }).Count | Should -Be 0
            @(Get-Module | Where-Object { $_.Path -and $_.Path -notin $before -and $_.Path -like '*Scout.BuildValidation*' }).Count | Should -Be 0
        }

        It 'surfaces a worker failure instead of using a different payload' {
            { Invoke-ScoutBuilderInspection -BuilderRoot $shell -ScriptSetRoot (Join-Path $TestDrive 'missing payload') } |
                Should -Throw '*Script inspection failed*'
        }
    }
}
