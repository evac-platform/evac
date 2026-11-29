#Requires -Version 5.1

Describe 'Prime.ImageManagement' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/ImageManagement/Prime.ImageManagement.psd1'
        $buildPlanningPath = Join-Path `
            $root `
            'build/Scout.BuildPlanning.psd1'
        $scriptPath = Join-Path $root 'build/New-ScoutBuildPlan.ps1'
    }

    BeforeEach {
        Remove-Module Prime.ImageManagement -ErrorAction SilentlyContinue
        Remove-Module Scout.BuildPlanning -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
        Import-Module $buildPlanningPath -Force

        $platformRoot = Join-Path $TestDrive 'platform'
        [void] (New-Item `
                -Path (Join-Path $platformRoot 'launcher') `
                -ItemType Directory `
                -Force)
        [void] (New-Item `
                -Path (Join-Path $platformRoot 'src/Example') `
                -ItemType Directory `
                -Force)
        $sourceWim = Join-Path $platformRoot 'reference.wim'
        [System.IO.File]::WriteAllText($sourceWim, 'abc')
    }

    AfterEach {
        Remove-Module Prime.ImageManagement -ErrorAction SilentlyContinue
        Remove-Module Scout.BuildPlanning -ErrorAction SilentlyContinue
    }

    It 'uses the runtime version for default WIM and ISO names including minor revisions' {
        Mock -ModuleName Scout.BuildPlanning Get-ScoutBrokerWimMetadata {
            [pscustomobject]@{Path=$sourceWim;SizeBytes=3;Sha256=('a'*64);MetadataAvailable=$false;Images=@();InspectionErrors=@()}
        }
        $versionPlatformRoot=Join-Path $TestDrive 'versioned-platform'
        [void][IO.Directory]::CreateDirectory((Join-Path $versionPlatformRoot 'launcher'))
        [void][IO.Directory]::CreateDirectory((Join-Path $versionPlatformRoot 'src/Example'))
        foreach($version in @('1.1.1','1.1.1.2')) {
            [IO.File]::WriteAllText((Join-Path $versionPlatformRoot 'launcher/config.psd1'),("@{Platform=@{Version='"+$version+"'}}"))
            $plan=New-ScoutImageBuildPlan -SourceWim $sourceWim -ImageIndex 1 -PlatformRoot $versionPlatformRoot -IncludeIso
            [IO.Path]::GetFileName($plan.OutputWim) | Should -Be ('EVAC-Scout-'+$version+'.wim')
            [IO.Path]::GetFileName($plan.OutputIso) | Should -Be ('EVAC-Scout-'+$version+'.iso')
            $plan.BuildIdentity.PlatformVersion | Should -Be $version
        }
    }

    It 'hashes an explicitly supplied WIM without changing it' {
        $before = Get-Item -LiteralPath $sourceWim

        $metadata = Get-PrimeWimMetadata -ImagePath $sourceWim

        $metadata.Path | Should -Be $sourceWim
        $metadata.SizeBytes | Should -Be 3
        $metadata.Sha256 |
            Should -Be 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
        $metadata.MetadataAvailable | Should -BeFalse
        (Get-Item -LiteralPath $sourceWim).LastWriteTimeUtc |
            Should -Be $before.LastWriteTimeUtc
    }

    It 'normalizes image indexes from the Windows image provider' {
        Mock -ModuleName Prime.ImageManagement `
            -CommandName Invoke-PrimeImagingOperation `
            -MockWith {
                [pscustomobject]@{
                    Status = 'Succeeded'
                    ProviderId = 'microsoft.dism'
                    Data = [pscustomobject]@{
                        Images = @([pscustomobject]@{
                                ImageIndex = 1
                                ImageName = 'Windows PE'
                                ImageDescription = 'Test image'
                                ImageSizeBytes = [UInt64]4096
                                Architecture = 9
                                Version = [Version]'10.0.1.0'
                                Languages = @('en-US')
                            })
                    }
                    Errors = @()
                }
            }

        $metadata = Get-PrimeWimMetadata `
            -ImagePath $sourceWim `
            -SkipHash

        $metadata.MetadataAvailable | Should -BeTrue
        $metadata.MetadataProvider | Should -Be 'microsoft.dism'
        ($metadata.Images -is [object[]]) | Should -BeTrue
        $metadata.Images.Count | Should -Be 1
        $metadata.Images[0].ImageIndex | Should -Be 1
        $metadata.Images[0].ImageName | Should -Be 'Windows PE'
        $metadata.Images[0].Languages | Should -Contain 'en-US'
    }

    It 'rejects image paths that are not WIM files' {
        $otherPath = Join-Path $TestDrive 'image.esd'
        [void] (New-Item -Path $otherPath -ItemType File)

        {
            Get-PrimeWimMetadata -ImagePath $otherPath
        } | Should -Throw '*must identify a WIM file*'
    }

    It 'creates a detailed plan without creating or copying anything' {
        $plan = New-ScoutImageBuildPlan `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -PlatformRoot $platformRoot

        $plan.IsReadOnlyPlan | Should -BeTrue
        $plan.SchemaId | Should -Be 'evac.build-plan'
        $plan.SchemaVersion | Should -Be '1.0'
        $plan.RequiresConfirmation | Should -BeTrue
        $plan.SourceMustRemainUnchanged | Should -BeTrue
        $plan.ImageIndex | Should -Be 1
        $plan.ImageIndexValidated | Should -BeFalse
        $plan.SourceWim.Sha256 |
            Should -Be 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
        $plan.PlannedMutations.Action | Should -Contain 'CopySourceWim'
        $plan.PlannedMutations.Action | Should -Contain 'MountStagedWim'
        $plan.PlannedMutations.Action | Should -Contain 'WriteChecksum'
        $plan.ChecksumPath | Should -Be ($plan.OutputWim + '.sha256')
        $plan.OutputIso | Should -BeNullOrEmpty
        Test-Path -LiteralPath $plan.WorkRoot | Should -BeFalse
        Test-Path -LiteralPath $plan.OutputWim | Should -BeFalse
        (Get-Content -LiteralPath $sourceWim -Raw) | Should -Be 'abc'
    }

    It 'discovers Git identity independently of the caller working directory' {
        $originalLocation = Get-Location
        try {
            Set-Location -LiteralPath $TestDrive

            $plan = New-ScoutImageBuildPlan `
                -SourceWim $sourceWim `
                -ImageIndex 1 `
                -PlatformRoot $platformRoot
        }
        finally {
            Set-Location -LiteralPath $originalLocation
        }

        $plan.IsReadOnlyPlan | Should -BeTrue
        $plan.BuildIdentity.GitCommit | Should -Match '^[a-f0-9]{40}$'
        Test-Path -LiteralPath $plan.WorkRoot | Should -BeFalse
    }

    It 'adds ISO output only when explicitly requested' {
        $plan = New-ScoutImageBuildPlan `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -PlatformRoot $platformRoot `
            -IncludeIso

        $plan.OutputIso | Should -Match 'EVAC-Scout\.iso$'
        $plan.PlannedMutations.Action | Should -Contain 'WriteOutputIso'
    }

    It 'hashes explicitly supplied optional-component packages' {
        $componentPath = Join-Path $TestDrive 'WinPE-WMI.cab'
        [System.IO.File]::WriteAllText($componentPath, 'component')

        $plan = New-ScoutImageBuildPlan `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -PlatformRoot $platformRoot `
            -OptionalComponentPath $componentPath

        $plan.OptionalComponents.Count | Should -Be 1
        $plan.OptionalComponents[0].Path | Should -Be $componentPath
        $plan.OptionalComponents[0].StagedPath |
            Should -Match 'components.+001-WinPE-WMI\.cab$'
        $plan.OptionalComponents[0].Sha256 | Should -Not -BeNullOrEmpty
        $plan.PlannedMutations.Action | Should -Contain 'CopyOptionalComponent'
        $plan.PlannedMutations.Action | Should -Contain 'AddOptionalComponent'
    }

    It 'records hashes for every runtime payload file' {
        $launcherFile = Join-Path $platformRoot 'launcher/Start-Prime.ps1'
        $moduleFile = Join-Path $platformRoot 'src/Example/Example.psm1'
        [System.IO.File]::WriteAllText($launcherFile, 'launcher')
        [System.IO.File]::WriteAllText($moduleFile, 'module')

        $payloadPlan = New-ScoutImageBuildPlan `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -PlatformRoot $platformRoot `
            -PlatformVersion '1.2.3' `
            -GitCommit ('a' * 40)

        $payloadPlan.PayloadFiles.RelativePath |
            Should -Contain 'launcher/Start-Prime.ps1'
        $payloadPlan.PayloadFiles.RelativePath |
            Should -Contain 'src/Example/Example.psm1'
        @($payloadPlan.PayloadFiles | Where-Object {
                $_.Sha256 -notmatch '^[a-f0-9]{64}$'
            }).Count | Should -Be 0
        $payloadPlan.BuildIdentity.PlatformVersion | Should -Be '1.2.3'
        $payloadPlan.BuildIdentity.GitCommit | Should -Be ('a' * 40)
    }

    It 'rejects unsafe payload paths before planning startup' {
        {
            New-ScoutImageBuildPlan `
                -SourceWim $sourceWim `
                -ImageIndex 1 `
                -PlatformRoot $platformRoot `
                -PayloadRelativePath '..\outside'
        } | Should -Throw '*must not be empty or contain traversal segments*'
    }

    It 'rejects any plan that would overwrite the source WIM' {
        {
            New-ScoutImageBuildPlan `
                -SourceWim $sourceWim `
                -ImageIndex 1 `
                -PlatformRoot $platformRoot `
                -OutputWim $sourceWim
        } | Should -Throw '*must not overwrite the source WIM*'
    }

    It 'rejects a source WIM located beneath the working root' {
        $workRoot = Join-Path $platformRoot 'reference-work'
        [void] (New-Item -Path $workRoot -ItemType Directory -Force)
        $nestedSource = Join-Path $workRoot 'nested.wim'
        [System.IO.File]::WriteAllText($nestedSource, 'nested')

        {
            New-ScoutImageBuildPlan `
                -SourceWim $nestedSource `
                -ImageIndex 1 `
                -PlatformRoot $platformRoot `
                -WorkRoot $workRoot
        } | Should -Throw '*must not be located beneath the working root*'
    }

    It 'rejects outputs beneath the removable working root' {
        $workRoot = Join-Path $platformRoot 'custom-work'
        $unsafeOutput = Join-Path $workRoot 'output.wim'

        {
            New-ScoutImageBuildPlan `
                -SourceWim $sourceWim `
                -ImageIndex 1 `
                -PlatformRoot $platformRoot `
                -WorkRoot $workRoot `
                -OutputWim $unsafeOutput
        } | Should -Throw '*output WIM must not be located beneath the working root*'
    }

    It 'validates the explicit image index when metadata is available' {
        Mock -ModuleName Scout.BuildPlanning `
            -CommandName Get-ScoutBrokerWimMetadata `
            -MockWith {
                [pscustomobject]@{
                    Path = $sourceWim
                    Sha256 = 'test'
                    MetadataAvailable = $true
                    Images = @(
                        [pscustomobject]@{ ImageIndex = 2 }
                    )
                }
            }

        {
            New-ScoutImageBuildPlan `
                -SourceWim $sourceWim `
                -ImageIndex 1 `
                -PlatformRoot $platformRoot
        } | Should -Throw '*Image index 1 was not found*'
    }

    It 'exposes the plan through the thin build entry script' {
        $json = & $scriptPath `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -PlatformRoot $platformRoot `
            -AsJson
        $plan = $json | ConvertFrom-Json

        $plan.IsReadOnlyPlan | Should -BeTrue
        $plan.ImageIndex | Should -Be 1
        $plan.SourceWim.Path | Should -Be $sourceWim
    }

    It 'contains no WIM or filesystem mutation commands' {
        $forbidden = @(
            'Add-WindowsPackage'
            'Copy-Item'
            'Dismount-WindowsImage'
            'Export-WindowsImage'
            'Mount-WindowsImage'
            'New-Item'
            'Remove-Item'
            'Set-Content'
        )

        foreach ($path in @($modulePath, $scriptPath)) {
            $tokens = $null
            $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile(
                $path,
                [ref]$tokens,
                [ref]$parseErrors
            )
            $commands = $ast.FindAll(
                {
                    param($node)
                    $node -is [System.Management.Automation.Language.CommandAst]
                },
                $true
            ) | ForEach-Object { $_.GetCommandName() }

            $parseErrors.Count | Should -Be 0
            foreach ($command in $forbidden) {
                $commands | Should -Not -Contain $command
            }
        }
    }
}
