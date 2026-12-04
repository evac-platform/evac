#Requires -Version 5.1

Describe 'WinPE recovery build profile' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path $root 'build/Scout.BuildPlanning.psd1'
        $profilePath = Join-Path `
            $root `
            'build/profiles/EVAC-Scout.amd64.psd1'
        $planScriptPath = Join-Path $root 'build/New-ScoutBuildPlan.ps1'
        $buildScriptPath = Join-Path $root 'build/Invoke-ScoutBuild.ps1'

        function New-TestOptionalComponentRoot {
            param (
                [Parameter(Mandatory)]
                [string]$Path,

                [Parameter(Mandatory)]
                [object[]]$Declarations
            )

            foreach ($declaration in $Declarations) {
                $segments = @($declaration.RelativePath -split '[\\/]')
                $relativePath = $segments -join `
                    [System.IO.Path]::DirectorySeparatorChar
                $componentPath = Join-Path $Path $relativePath
                [void] [System.IO.Directory]::CreateDirectory(
                    [System.IO.Path]::GetDirectoryName($componentPath)
                )
                [System.IO.File]::WriteAllText(
                    $componentPath,
                    "package:$($declaration.Name)"
                )
            }
        }
    }

    BeforeEach {
        Remove-Module Scout.BuildPlanning -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
        $profileData = Import-PowerShellDataFile -Path $profilePath
        $componentRoot = Join-Path `
            $TestDrive `
            ('components-{0}' -f [Guid]::NewGuid())
        New-TestOptionalComponentRoot `
            -Path $componentRoot `
            -Declarations @($profileData.OptionalComponents)
    }

    AfterEach {
        Remove-Module Scout.BuildPlanning -ErrorAction SilentlyContinue
    }

    It 'resolves the ordered AMD64 profile and hashes every required CAB' {
        $profile = Import-ScoutWinPEBuildProfile `
            -ProfilePath $profilePath `
            -OptionalComponentRoot $componentRoot

        $profile.Id | Should -Be 'winpe-recovery-amd64-26100'
        $profile.ProfileVersion | Should -Be '1.0.0'
        $profile.Architecture | Should -Be 'amd64'
        $profile.AdkVersion | Should -Be '10.1.26100.9457'
        $profile.Language | Should -Be 'en-US'
        $profile.OptionalComponents.Count | Should -Be 14
        $profile.OptionalComponents.Name | Should -Be @(
            'WinPE-WMI'
            'WinPE-WMI-en-US'
            'WinPE-NetFX'
            'WinPE-NetFX-en-US'
            'WinPE-Scripting'
            'WinPE-Scripting-en-US'
            'WinPE-PowerShell'
            'WinPE-PowerShell-en-US'
            'WinPE-DismCmdlets'
            'WinPE-DismCmdlets-en-US'
            'WinPE-StorageWMI'
            'WinPE-StorageWMI-en-US'
            'WinPE-SecureStartup'
            'WinPE-SecureStartup-en-US'
        )
        $profile.RequiredComponents | Should -Be @(
            'WinPE-WMI'
            'WinPE-NetFX'
            'WinPE-Scripting'
            'WinPE-PowerShell'
            'WinPE-DismCmdlets'
            'WinPE-StorageWMI'
        )
        foreach ($component in $profile.OptionalComponents) {
            $component.Sha256 | Should -Match '^[a-f0-9]{64}$'
        }
    }

    It 'captures trustworthy bounded source-tree status at plan time' {
        $identity = InModuleScope Scout.BuildPlanning `
            -Parameters @{ TestRoot = [string]$root } {
            param($TestRoot)

            Get-ScoutBuildIdentity -PlatformPath $TestRoot
        }

        $identity.SourceTreeStatus.StatusAvailable | Should -BeOfType ([bool])
        if ($identity.SourceTreeStatus.StatusAvailable) {
            $identity.SourceTreeDirty | Should -Be `
                (($identity.SourceTreeStatus.ModifiedTrackedCount +
                    $identity.SourceTreeStatus.UntrackedCount) -gt 0)
            $identity.SourceTreeStatus.ChangedPaths.Count |
                Should -BeLessOrEqual 50
        }
    }

    It 'rejects a profile root missing any required component' {
        $incompleteRoot = Join-Path $TestDrive 'incomplete-components'
        New-TestOptionalComponentRoot `
            -Path $incompleteRoot `
            -Declarations @($profileData.OptionalComponents)[0..10]

        {
            Import-ScoutWinPEBuildProfile `
                -ProfilePath $profilePath `
                -OptionalComponentRoot $incompleteRoot
        } | Should -Throw '*Required WinPE optional component was not found*'
    }

    It 'rejects a profile root missing the mandatory PowerShell CAB' {
        $incompleteRoot = Join-Path $TestDrive 'missing-powershell'
        New-TestOptionalComponentRoot `
            -Path $incompleteRoot `
            -Declarations @($profileData.OptionalComponents | Where-Object {
                    $_.Name -ne 'WinPE-PowerShell'
                })

        {
            Import-ScoutWinPEBuildProfile `
                -ProfilePath $profilePath `
                -OptionalComponentRoot $incompleteRoot
        } | Should -Throw '*WinPE-PowerShell.cab*'
    }

    It 'rejects a profile root missing a mandatory dependency CAB' {
        $incompleteRoot = Join-Path $TestDrive 'missing-wmi'
        New-TestOptionalComponentRoot `
            -Path $incompleteRoot `
            -Declarations @($profileData.OptionalComponents | Where-Object {
                    $_.Name -ne 'WinPE-WMI'
                })

        {
            Import-ScoutWinPEBuildProfile `
                -ProfilePath $profilePath `
                -OptionalComponentRoot $incompleteRoot
        } | Should -Throw '*WinPE-WMI.cab*'
    }

    It 'rejects a component declared before its dependency' {
        $invalidProfile = Join-Path $TestDrive 'invalid-order.psd1'
        $emptyRoot = Join-Path $TestDrive 'invalid-order-components'
        [void] [System.IO.Directory]::CreateDirectory($emptyRoot)
        [System.IO.File]::WriteAllText($invalidProfile, @'
@{
    SchemaVersion = '1.1'
    Id = 'invalid-order'
    ProfileVersion = '1.0.0'
    Architecture = 'amd64'
    AdkVersion = '10.1.26100.9457'
    ImageVersionPrefix = '10.0.26100.'
    Language = 'en-US'
    RequiredComponents = @(
        'WinPE-WMI'
        'WinPE-NetFX'
        'WinPE-Scripting'
        'WinPE-PowerShell'
        'WinPE-DismCmdlets'
        'WinPE-StorageWMI'
    )
    OptionalComponents = @(
        @{
            Name = 'WinPE-PowerShell'
            RelativePath = 'WinPE-PowerShell.cab'
            PackageNamePattern = '*WinPE-PowerShell-Package*'
            Language = ''
            DependsOn = @('WinPE-Scripting')
        }
    )
}
'@)

        {
            Import-ScoutWinPEBuildProfile `
                -ProfilePath $invalidProfile `
                -OptionalComponentRoot $emptyRoot
        } | Should -Throw '*must follow dependency*'
    }

    It 'does not allow a profile to make PowerShell optional' {
        $invalidProfile = Join-Path $TestDrive 'powerShell-optional.psd1'
        $profileText = Get-Content -LiteralPath $profilePath -Raw
        $profileText = $profileText.Replace(
            "        'WinPE-PowerShell'`r`n",
            ''
        ).Replace(
            "        'WinPE-PowerShell'`n",
            ''
        )
        [System.IO.File]::WriteAllText($invalidProfile, $profileText)

        {
            Import-ScoutWinPEBuildProfile `
                -ProfilePath $invalidProfile `
                -OptionalComponentRoot $componentRoot
        } | Should -Throw '*complete mandatory PowerShell component baseline*'
    }

    It 'validates selected WIM architecture version and language' {
        $profile = Import-ScoutWinPEBuildProfile `
            -ProfilePath $profilePath `
            -OptionalComponentRoot $componentRoot
        $image = [pscustomobject]@{
            Architecture = 9
            Version = [Version]'10.0.26100.1'
            Languages = @('en-US')
        }

        {
            Assert-ScoutBuildProfileImage `
                -BuildProfile $profile `
                -Image $image
        } | Should -Not -Throw

        $image.Architecture = 12
        {
            Assert-ScoutBuildProfileImage `
                -BuildProfile $profile `
                -Image $image
        } | Should -Throw '*architecture*does not match*'

        $image.Architecture = 9
        $image.Version = [Version]'10.0.25398.1'
        {
            Assert-ScoutBuildProfileImage `
                -BuildProfile $profile `
                -Image $image
        } | Should -Throw '*version*does not match*'
    }

    It 'rejects a selected image that conflicts with the build profile' {
        $profile = Import-ScoutWinPEBuildProfile `
            -ProfilePath $profilePath `
            -OptionalComponentRoot $componentRoot
        $platformRoot = Join-Path $TestDrive 'platform'
        [void] [System.IO.Directory]::CreateDirectory(
            (Join-Path $platformRoot 'launcher')
        )
        [void] [System.IO.Directory]::CreateDirectory(
            (Join-Path $platformRoot 'src/Example')
        )
        $sourceWim = Join-Path $platformRoot 'source.wim'
        [System.IO.File]::WriteAllText($sourceWim, 'source')
        Mock -ModuleName Scout.BuildPlanning Get-ScoutBrokerWimMetadata {
            [pscustomobject]@{
                Path = $sourceWim
                Sha256 = 'source-hash'
                MetadataAvailable = $true
                Images = @([pscustomobject]@{
                        ImageIndex = 1
                        Architecture = 12
                        Version = [Version]'10.0.26100.1'
                        Languages = @('en-US')
                    })
            }
        }

        {
            New-ScoutImageBuildPlan `
                -SourceWim $sourceWim `
                -ImageIndex 1 `
                -PlatformRoot $platformRoot `
                -BuildProfile $profile
        } | Should -Throw '*architecture*does not match*'
    }

    It 'adds required profile packages to a read-only build plan in order' {
        $profile = Import-ScoutWinPEBuildProfile `
            -ProfilePath $profilePath `
            -OptionalComponentRoot $componentRoot
        $platformRoot = Join-Path $TestDrive 'matching-platform'
        [void] [System.IO.Directory]::CreateDirectory(
            (Join-Path $platformRoot 'launcher')
        )
        [void] [System.IO.Directory]::CreateDirectory(
            (Join-Path $platformRoot 'src/Example')
        )
        $sourceWim = Join-Path $platformRoot 'source.wim'
        [System.IO.File]::WriteAllText($sourceWim, 'source')
        Mock -ModuleName Scout.BuildPlanning Get-ScoutBrokerWimMetadata {
            [pscustomobject]@{
                Path = $sourceWim
                Sha256 = 'source-hash'
                MetadataAvailable = $true
                Images = @([pscustomobject]@{
                        ImageIndex = 1
                        Architecture = 9
                        Version = [Version]'10.0.26100.1'
                        Languages = @('en-US')
                    })
            }
        }

        $plan = New-ScoutImageBuildPlan `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -PlatformRoot $platformRoot `
            -BuildProfile $profile

        $plan.BuildProfile.Id | Should -Be $profile.Id
        $plan.OptionalComponents.Count | Should -Be 14
        $plan.OptionalComponents[0].ProfileName | Should -Be 'WinPE-WMI'
        $plan.OptionalComponents[-1].ProfileName |
            Should -Be 'WinPE-SecureStartup-en-US'
        @($plan.OptionalComponents | Where-Object {
                -not $_.IsProfileComponent
            }).Count | Should -Be 0
        Test-Path -LiteralPath $plan.WorkRoot | Should -BeFalse
    }

    It 'wires the default profile through planning and never downloads Explorer++ on WhatIf' {
        $platformRoot = Join-Path $TestDrive 'entry-platform'
        [void] [System.IO.Directory]::CreateDirectory(
            (Join-Path $platformRoot 'launcher')
        )
        [void] [System.IO.Directory]::CreateDirectory(
            (Join-Path $platformRoot 'src/Example')
        )
        $sourceWim = Join-Path $platformRoot 'source.wim'
        [System.IO.File]::WriteAllText($sourceWim, 'source')

        $planJson = & $planScriptPath `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -PlatformRoot $platformRoot `
            -OptionalComponentRoot $componentRoot `
            -AsJson
        $publicPlan = $planJson | ConvertFrom-Json
        $publicPlan.BuildProfile.Id |
            Should -Be 'winpe-recovery-amd64-26100'
        $publicPlan.OptionalComponents.Count | Should -Be 14

        Mock Invoke-RestMethod { throw "WhatIf must not contact upstream" }
        $whatIfResult = & $buildScriptPath `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -PlatformRoot $platformRoot `
            -WorkRoot (Join-Path $TestDrive 'entry-work') `
            -OutputWim (Join-Path $TestDrive 'entry-output.wim') `
            -IncludeIso `
            -OutputIso (Join-Path $TestDrive 'entry-output.iso') `
            -OptionalComponentRoot $componentRoot `
            -ConfirmBuild -WhatIf
        Should -Invoke Invoke-RestMethod -Exactly -Times 0
        $whatIfResult.Status | Should -Be 'WhatIf'
        $whatIfResult.OutputWim | Should -Be `
            (Join-Path $TestDrive 'entry-output.wim')
        $whatIfResult.OutputIso | Should -Be `
            (Join-Path $TestDrive 'entry-output.iso')
        Test-Path -LiteralPath (Join-Path $TestDrive 'entry-work') |
            Should -BeFalse
    }
}
