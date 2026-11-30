#Requires -Version 5.1

Describe 'Prime.Commands' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Commands/Prime.Commands.psd1') -Force
        Import-Module `
            (Join-Path $root 'src/Core/Operations/Prime.Core.psd1') `
            -Force
        Import-Module `
            (Join-Path $root 'src/Core/Confirmation/Prime.Confirmation.psd1') `
            -Force
        function New-TestPlatformContext {
            return [pscustomobject][ordered]@{
                ContextVersion = '1.0'; SessionId = [Guid]::NewGuid()
                Environment = [pscustomobject]@{ IsWinPE = $true }
                Storage = [pscustomobject]@{ Disks = @([pscustomobject]@{ StableId = 'disk-id' }) }
                Networking = [pscustomobject]@{ Adapters = @([pscustomobject]@{ Name = 'Ethernet' }) }
                Diagnostics = $null
                DriverLoading = $null
                Providers = @([pscustomobject]@{ ProviderId = 'microsoft.dism'; Name = 'Microsoft DISM'; Version = '1.0'; Capabilities = @([pscustomobject]@{ Name = 'InspectWim'; IsMutating = $false }); Constraints = [pscustomobject]@{ Available = $true }; Handlers = @{ InspectWim = { throw 'not exposed' } } })
                RuntimeIdentity = [pscustomobject]@{ SchemaId = 'evac.runtime-build'; PlatformVersion = '0.1.0'; GitCommit = $null }
                Modules = [pscustomobject]@{ Environment = [pscustomobject]@{}; Storage = [pscustomobject]@{}; Networking = [pscustomobject]@{}; DriverLoading = $null; Diagnostics = $null }
                ModuleStates = [pscustomobject]@{
                    Environment = [pscustomobject]@{ State='Available'; Reason='Initialized' }
                    Storage = [pscustomobject]@{ State='Available'; Reason='Initialized' }
                    Networking = [pscustomobject]@{ State='Available'; Reason='Initialized' }
                    DriverLoading = [pscustomobject]@{ State='DisabledByProfile'; Reason='ConfigurationDisabled' }
                    Diagnostics = [pscustomobject]@{ State='DisabledByProfile'; Reason='ConfigurationDisabled' }
                }
            }
        }
    }

    It 'routes Macrium image restore commands and keeps only execution mutating' {
        $catalog = @(Get-PrimeCommandCatalog)
        foreach ($name in 'restore.macrium.images', 'restore.macrium.inspect', 'restore.macrium.targets', 'restore.macrium.plan') {
            @($catalog | Where-Object Name -eq $name)[0].IsMutating | Should -BeFalse
        }
        @($catalog | Where-Object Name -eq 'restore.macrium.execute')[0].IsMutating | Should -BeTrue
        Mock -ModuleName Prime.Commands Get-PrimeFreshStorageInventory { [pscustomobject]@{ Disks = @(); Partitions = @() } }
        Mock -ModuleName Prime.Commands New-PrimeMacriumRestorePlan { [pscustomobject]@{ OperationType = 'RestoreMacriumDiskImage' } }
        Mock -ModuleName Prime.Commands Test-PrimeMacriumImage { [pscustomobject]@{ FullVerification = 'Passed' } }
        Mock -ModuleName Prime.Commands Invoke-PrimeMacriumRestore { [pscustomobject]@{ WrittenBytes = 1 } }
        $plan = Invoke-PrimeCommand -Name restore.macrium.plan -Context (New-TestPlatformContext) -Parameters @{ ImagePath = 'E:\a.mrimg'; TargetDiskStableId = 'disk-id' }
        $plan.Status | Should -Be Succeeded
        Should -Invoke -ModuleName Prime.Commands New-PrimeMacriumRestorePlan -Times 1 -ParameterFilter { $ImagePath -eq 'E:\a.mrimg' -and $TargetDiskStableId -eq 'disk-id' }
        (Invoke-PrimeCommand -Name restore.macrium.inspect -Context (New-TestPlatformContext) -Parameters @{ ImagePath = 'E:\a.mrimg'; Full = $true }).Data.FullVerification | Should -Be Passed
        $context = New-TestPlatformContext; $context.Environment.IsWinPE = $false
        $refused = Invoke-PrimeCommand -Name restore.macrium.execute -Context $context -Parameters @{ Plan = [pscustomobject]@{}; Challenge = [pscustomobject]@{}; ConfirmedPlanId = [Guid]::NewGuid(); ConfirmationText = 'Y' }
        $refused.Status | Should -Be Failed
        $refused.Errors[0].Code | Should -Be 'MacriumRestore.Rejected'
        Should -Invoke -ModuleName Prime.Commands Invoke-PrimeMacriumRestore -Times 0
    }

    It 'plans VHDX capture through its independent explicit-selection boundary' {
        Mock -ModuleName Prime.Commands New-PrimeVhdxCapturePlan {[pscustomobject]@{OperationType='CaptureWholeDisksVhdx'}}
        $result=Invoke-PrimeCommand -Name capture.vhdx.plan -Context (New-TestPlatformContext) -Parameters @{
            SourceDiskStableId=@('os','data');DestinationDiskStableId='usb';DestinationPartitionStableId='usb-part';DestinationRoot='E:\Vhdx';Name='Server'
        }
        $result.Status | Should -Be Succeeded
        Should -Invoke -ModuleName Prime.Commands New-PrimeVhdxCapturePlan -Times 1 -ParameterFilter {$SourceDiskStableId.Count -eq 2 -and $DestinationDiskStableId -eq 'usb'}
    }
    It 'refuses the VHDX execution command outside WinPE' {
        Mock -ModuleName Prime.Commands Invoke-PrimeVhdxCapture {}
        $context=New-TestPlatformContext;$context.Environment.IsWinPE=$false
        $result=Invoke-PrimeCommand -Name capture.vhdx.execute -Context $context -Parameters @{
            Plan=@{};Challenge=@{};ConfirmedPlanId=[Guid]::NewGuid();ConfirmationText='Y';CleanShutdownConfirmed=$true
        }
        $result.Status | Should -Be Failed
        Should -Invoke -ModuleName Prime.Commands Invoke-PrimeVhdxCapture -Times 0
    }
    It 'opens the browser through its independent capability boundary' {
        Mock -ModuleName Prime.Commands Start-PrimeChromium {[pscustomobject]@{Tool='Chromium';ReturnedToTui=$true}}
        $result=Invoke-PrimeCommand -Name tools.browser -Context (New-TestPlatformContext)
        $result.Status | Should -Be Succeeded
        $result.Data.ReturnedToTui | Should -BeTrue
        Should -Invoke -ModuleName Prime.Commands Start-PrimeChromium -Times 1
    }
    It 'reports browser failures without affecting storage workflows' {
        Mock -ModuleName Prime.Commands Start-PrimeChromium {throw 'No optional browser package.'}
        $result=Invoke-PrimeCommand -Name tools.browser -Context (New-TestPlatformContext)
        $result.Status | Should -Be Failed
        $result.Errors[0].Code | Should -Be Browser.LaunchFailed
    }
    It 'passes only an explicit saved profile to the browser' {
        Mock -ModuleName Prime.Commands Start-PrimeChromium {[pscustomobject]@{Tool='Chromium';ReturnedToTui=$true}}
        $result=Invoke-PrimeCommand -Name tools.browser -Context (New-TestPlatformContext) -Parameters @{ProfileRoot='E:\EvacBrowser'}
        $result.Status | Should -Be Succeeded
        Should -Invoke -ModuleName Prime.Commands Start-PrimeChromium -Times 1 -ParameterFilter {$ProfileRoot -eq 'E:\EvacBrowser'}
    }
    It 'creates browser profiles only on a freshly listed eligible drive' {
        Mock -ModuleName Prime.Commands Get-PrimeFreshStorageInventory {
            [pscustomobject]@{Disks=@();Partitions=@(
                [pscustomobject]@{AccessPaths=@('E:\');DiskNumber=1;PartitionNumber=1;IsReadOnly=$false;IsSystem=$false;IsBoot=$false
                    FileSystem='exFAT';FileSystemLabel='VENTOY';SizeRemainingBytes=8GB},
                [pscustomobject]@{AccessPaths=@('F:\');DiskNumber=2;PartitionNumber=1;IsReadOnly=$null;IsSystem=$false;IsBoot=$false
                    FileSystem='NTFS';FileSystemLabel='DATA';SizeRemainingBytes=8GB})}
        }
        Mock -ModuleName Prime.Commands Find-PrimeBrowserProfile {}
        Mock -ModuleName Prime.Commands New-PrimeBrowserProfile {[pscustomobject]@{ProfileRoot='E:\EvacBrowser';State='Available'}}
        $listing=Invoke-PrimeCommand -Name tools.browser.profiles -Context (New-TestPlatformContext)
        @($listing.Data.Drives | Where-Object CanCreate).Root | Should -Be 'E:\'
        $rejected=Invoke-PrimeCommand -Name tools.browser.profile.create -Context (New-TestPlatformContext) -Parameters @{Root='F:\';FriendlyName='Data'}
        $rejected.Status | Should -Be Failed
        $rejected.Errors[0].Code | Should -Be Browser.ProfileCreateFailed
        Should -Invoke -ModuleName Prime.Commands New-PrimeBrowserProfile -Times 0
        $created=Invoke-PrimeCommand -Name tools.browser.profile.create -Context (New-TestPlatformContext) -Parameters @{Root='E:\';FriendlyName='Tech'}
        $created.Status | Should -Be Succeeded
        Should -Invoke -ModuleName Prime.Commands New-PrimeBrowserProfile -Times 1 -ParameterFilter {$Root -eq 'E:\' -and $FriendlyName -eq 'Tech'}
    }
    It 'routes disk wipe commands with fresh inventory and a WinPE execution guard' {
        Mock -ModuleName Prime.Commands Get-PrimeFreshStorageInventory { [pscustomobject]@{Disks=@();Partitions=@()} }
        Mock -ModuleName Prime.Commands Get-PrimeDiskWipeTargets { [pscustomobject]@{Disks=@();ExcludedDisks=@()} }
        Mock -ModuleName Prime.Commands New-PrimeDiskWipePlan { [pscustomobject]@{Selected=$TargetDiskStableId} }
        Mock -ModuleName Prime.Commands Invoke-PrimeDiskWipe { throw 'Must not run on host.' }
        $context=New-TestPlatformContext
        $context.Environment.IsWinPE=$false
        (Invoke-PrimeCommand -Name storage.wipe.targets -Context $context).Status | Should -Be Succeeded
        (Invoke-PrimeCommand -Name storage.wipe.plan -Context $context -Parameters @{TargetDiskStableId='selected'}).Data.Selected | Should -Be 'selected'
        $result=Invoke-PrimeCommand -Name storage.wipe.execute -Context $context -Parameters @{Plan=[pscustomobject]@{};Challenge=[pscustomobject]@{};ConfirmedPlanId=[Guid]::NewGuid();ConfirmationText='Y'}
        $result.Status | Should -Be Failed
        Should -Invoke -ModuleName Prime.Commands Invoke-PrimeDiskWipe -Times 0
        Should -Invoke -ModuleName Prime.Commands Get-PrimeFreshStorageInventory -Times 2 -Exactly
    }
    It 'publishes framework-neutral commands with explicit mutation metadata' {
        $catalog = @(Get-PrimeCommandCatalog)
        $catalog.Count | Should -Be 68
        @($catalog | Where-Object IsMutating).Count | Should -Be 18
        $catalog.Name | Should -Contain 'platform.status'
        $catalog.Name | Should -Contain 'platform.preflight'
        $catalog.Name | Should -Contain 'platform.diagnostic-shell'
        $catalog.Name | Should -Contain 'platform.command-shell'
        $catalog.Name | Should -Contain 'analytics.destinations'
        $catalog.Name | Should -Contain 'analytics.dump'
        $catalog.Name | Should -Contain 'images.catalog'
        $catalog.Name | Should -Contain 'images.layout'
        $catalog.Name | Should -Contain 'drivers.inventory'
        $catalog.Name | Should -Contain 'drivers.offline.discover'
        $catalog.Name | Should -Contain 'drivers.auto.recover'
        $catalog.Name | Should -Contain 'drivers.load.simulate'
        $catalog.Name | Should -Contain 'drivers.load.execute'
        $catalog.Name | Should -Contain 'network.recover'
        $catalog.Name | Should -Contain 'network.wifi.discover'
        @($catalog | Where-Object Phase -eq 'Validation').Count | Should -Be 3
        $catalog.Name | Should -Contain 'operation.confirmation'
        $catalog.Name | Should -Contain 'boot-repair.diagnose'
        @($catalog | Where-Object Phase -eq 'Simulation').Count | Should -Be 13
        $catalog.Name | Should -Contain 'capture.verify'
        @($catalog | Where-Object Phase -eq 'Verification').Count | Should -Be 5
        @($catalog | Where-Object Phase -eq 'Execution').Count | Should -Be 17
        $catalog.Name | Should -Contain 'restore.efi.simulate'
        $catalog.Name | Should -Contain 'restore.efi.execute'
        @($catalog | Where-Object {
                'OperationId' -in @($_.Parameters)
            }).Count | Should -Be 0
        @($catalog | Where-Object {
                'RuntimeIdentity' -in @($_.Parameters)
            }).Count | Should -Be 0
    }

    It 'assesses an explicitly selected machine from fresh protected inventory and Windows discovery' {
        $fresh = [pscustomobject]@{ Disks=@(); Partitions=@() }
        Mock -ModuleName Prime.Commands Get-PrimeFreshStorageInventory { $fresh }
        Mock -ModuleName Prime.Commands Get-PrimeWindowsInstallation {
            [pscustomobject]@{PartitionStableId='selected-windows';DiskStableId='selected-source'}
        }
        Mock -ModuleName Prime.Commands Get-PrimeMachineCaptureAssessment {
            [pscustomobject]@{AuthorizesMutation=$false;ExecutionSupported=$false;Partitions=@();Blockers=@()}
        }
        $result = Invoke-PrimeCommand -Name machine.capture.assess -Context (New-TestPlatformContext) `
            -Parameters @{SourceDiskStableId='selected-source';WindowsPartitionStableId='selected-windows'}
        $result.Status | Should -Be Succeeded
        $result.Data.AuthorizesMutation | Should -BeFalse
        Should -Invoke -ModuleName Prime.Commands Get-PrimeFreshStorageInventory -Times 1 `
            -ParameterFilter { $IncludeProtectionAssessment }
        Should -Invoke -ModuleName Prime.Commands Get-PrimeWindowsInstallation -Times 1 `
            -ParameterFilter { $Inventory -eq $fresh }
        Should -Invoke -ModuleName Prime.Commands Get-PrimeMachineCaptureAssessment -Times 1 `
            -ParameterFilter { $Inventory -eq $fresh -and $SourceDiskStableId -eq 'selected-source' -and
                $WindowsPartitionStableId -eq 'selected-windows' -and $WindowsInstallations.Count -eq 1 }
    }

    It 'normalizes machine assessment rejection and exposes no machine executor' {
        Mock -ModuleName Prime.Commands Get-PrimeFreshStorageInventory { throw 'fresh discovery failed' }
        Mock -ModuleName Prime.Commands Get-PrimeMachineCaptureAssessment { throw 'must not assess stale data' }
        $result = Invoke-PrimeCommand -Name machine.capture.assess -Context (New-TestPlatformContext) `
            -Parameters @{SourceDiskStableId='selected-source';WindowsPartitionStableId='selected-windows'}
        $result.Status | Should -Be Failed
        $result.Errors[0].Code | Should -Be 'MachineRecovery.AssessmentRejected'
        $result.Errors[0].TechnicalDetails | Should -Match 'fresh discovery failed'
        Should -Invoke -ModuleName Prime.Commands Get-PrimeMachineCaptureAssessment -Times 0
        @((Get-PrimeCommandCatalog) | Where-Object { $_.Category -eq 'MachineRecovery' -and $_.IsMutating }).Count | Should -Be 0
    }

    It 'delegates GPT metadata inspection using only the explicit stable identity' {
        Mock -ModuleName Prime.Commands Get-PrimeGptDiskLayout {
            [pscustomobject]@{SchemaId='evac.gpt-disk-layout';AuthorizesMutation=$false;Partitions=@()}
        }
        $result=Invoke-PrimeCommand -Name storage.gpt-layout -Context (New-TestPlatformContext) `
            -Parameters @{DiskStableId='explicit-disk'}
        $result.Status | Should -Be Succeeded
        $result.Data.AuthorizesMutation | Should -BeFalse
        Should -Invoke -ModuleName Prime.Commands Get-PrimeGptDiskLayout -Times 1 `
            -ParameterFilter {$DiskStableId -eq 'explicit-disk'}
    }
    It 'normalizes native GPT query rejection without substituting cached inventory' {
        Mock -ModuleName Prime.Commands Get-PrimeGptDiskLayout { throw 'native disk GUID changed' }
        $result=Invoke-PrimeCommand -Name storage.gpt-layout -Context (New-TestPlatformContext) `
            -Parameters @{DiskStableId='explicit-disk'}
        $result.Status | Should -Be Failed
        $result.Errors[0].Code | Should -Be 'Storage.GptLayoutRejected'
        $result.Errors[0].TechnicalDetails | Should -Match 'native disk GUID changed'
    }

    It 'prepares machine capture only from explicit source and repository identities' {
        Mock -ModuleName Prime.Commands Get-PrimeMachineCapturePreparation {
            [pscustomobject]@{PrerequisitesBound=$true;AuthorizesMutation=$false;ExecutionSupported=$false}
        }
        $repo=[Guid]::NewGuid()
        $result=Invoke-PrimeCommand -Name machine.capture.prepare -Context (New-TestPlatformContext) `
            -Parameters @{SourceDiskStableId='source';WindowsPartitionStableId='windows';RepositoryId=$repo
                RepositoryPath='R:\EvacImages';RepositoryDiskStableId='repository';RepositoryPartitionStableId='destination'}
        $result.Status | Should -Be Succeeded
        $result.Data.AuthorizesMutation | Should -BeFalse
        Should -Invoke -ModuleName Prime.Commands Get-PrimeMachineCapturePreparation -Times 1 -ParameterFilter {
            $SourceDiskStableId -eq 'source' -and $WindowsPartitionStableId -eq 'windows' -and $RepositoryId -eq $repo -and
                $RepositoryPath -eq 'R:\EvacImages' -and $RepositoryDiskStableId -eq 'repository' -and $RepositoryPartitionStableId -eq 'destination'
        }
    }
    It 'reports machine preparation failures without authorizing or falling back to volume capture' {
        Mock -ModuleName Prime.Commands Get-PrimeMachineCapturePreparation { throw 'repository capacity changed' }
        $result=Invoke-PrimeCommand -Name machine.capture.prepare -Context (New-TestPlatformContext) `
            -Parameters @{SourceDiskStableId='source';WindowsPartitionStableId='windows';RepositoryId=[Guid]::NewGuid()
                RepositoryPath='R:\EvacImages';RepositoryDiskStableId='repository';RepositoryPartitionStableId='destination'}
        $result.Status | Should -Be Failed
        $result.Errors[0].Code | Should -Be 'MachineRecovery.PreparationRejected'
        $result.Errors[0].TechnicalDetails | Should -Match 'repository capacity changed'
        @((Get-PrimeCommandCatalog) | Where-Object {$_.Name -eq 'machine.capture.prepare' -and $_.IsMutating}).Count | Should -Be 0
    }

    It 'returns normalized status from explicit context' {
        $context = New-TestPlatformContext
        $result = Invoke-PrimeCommand -Name 'platform.status' -Context $context
        $result.Status | Should -Be 'Succeeded'
        $result.Data.SessionId | Should -Be ([string]$context.SessionId)
        $result.Data.Modules.Storage.State | Should -Be 'Available'
        $result.Data.Modules.Diagnostics.State | Should -Be 'DisabledByProfile'
        $result.Data.ModuleStates.Storage.State | Should -Be 'Available'
        $result.Data.ModuleStates.Diagnostics.State | Should -Be 'DisabledByProfile'
    }

    It 'delegates bounded boot diagnosis with the exact explicit pairing' {
        $layout = [pscustomobject]@{
            DiskStableId='disk-id'; PartitionStyle='GPT'; BootMode='UEFI'
            Partitions=@()
        }
        Mock -ModuleName Prime.Commands Get-PrimeBootDiagnosis {
            [pscustomobject]@{
                SchemaId='evac.boot-diagnosis'
                State='Repairable'
                RecommendedAction='RebuildUefiBootFiles'
            }
        }

        $result = Invoke-PrimeCommand -Name boot-repair.diagnose `
            -Context (New-TestPlatformContext) `
            -Parameters @{
                DiskStableId='disk-id'
                WindowsPartitionStableId='windows-partition-id'
                WindowsRoot='D:\'
                SystemPartitionStableId='system-partition-id'
                SystemRoot='S:\'
                LayoutSnapshot=$layout
            }

        $result.Status | Should -Be 'Succeeded'
        $result.Data.State | Should -Be 'Repairable'
        Should -Invoke -ModuleName Prime.Commands `
            Get-PrimeBootDiagnosis -Times 1 -ParameterFilter {
                $DiskStableId -eq 'disk-id' -and
                $WindowsPartitionStableId -eq 'windows-partition-id' -and
                $WindowsRoot -eq 'D:\' -and
                $SystemPartitionStableId -eq 'system-partition-id' -and
                $SystemRoot -eq 'S:\' -and
                $LayoutSnapshot -eq $layout
            }
    }

    It 'normalizes rejected boot-diagnosis input without planning repair' {
        Mock -ModuleName Prime.Commands Get-PrimeBootDiagnosis {
            throw 'layout does not bind the selected disk'
        }
        Mock -ModuleName Prime.Commands New-PrimeBootRepairPlan {}

        $result = Invoke-PrimeCommand -Name boot-repair.diagnose `
            -Context (New-TestPlatformContext) `
            -Parameters @{
                DiskStableId='disk-id'
                WindowsPartitionStableId='windows-partition-id'
                WindowsRoot='D:\'
                SystemPartitionStableId='system-partition-id'
                SystemRoot='S:\'
                LayoutSnapshot=[pscustomobject]@{}
            }

        $result.Status | Should -Be 'Failed'
        $result.Errors[0].Code | Should -Be 'BootRepair.DiagnosisRejected'
        $result.Errors[0].TechnicalDetails | Should -Match 'does not bind'
        Should -Invoke -ModuleName Prime.Commands `
            New-PrimeBootRepairPlan -Times 0
    }

    It 'catalogs only the explicitly selected image repository' {
        $expected = [pscustomobject]@{
            RepositoryId = [Guid]::NewGuid()
            RepositoryPath = 'E:\EvacImages'
            Entries = @([pscustomobject]@{
                    ImageSetId = [Guid]::NewGuid()
                    State = 'Available'
                })
        }
        Mock -ModuleName Prime.Commands Get-PrimeImageCatalog {
            $expected
        }

        $result = Invoke-PrimeCommand -Name images.catalog `
            -Context (New-TestPlatformContext) `
            -Parameters @{ RepositoryPath = 'E:\EvacImages' }

        $result.Status | Should -Be 'Succeeded'
        $result.Data.RepositoryPath | Should -Be 'E:\EvacImages'
        @($result.Data.Entries).Count | Should -Be 1
        Should -Invoke -ModuleName Prime.Commands `
            Get-PrimeImageCatalog -Times 1 -ParameterFilter {
                $RepositoryPath -eq 'E:\EvacImages'
            }
    }

    It 'reads one explicit available Image Set layout' {
        $imageSetId = [Guid]::NewGuid()
        $expected = [pscustomobject]@{
            SchemaId='evac.image-set-layout'
            SchemaVersion='1.0'
            ImageSetId=$imageSetId.ToString()
            LayoutKind='SemanticDisk'
        }
        Mock -ModuleName Prime.Commands Get-PrimeImageSetLayout {
            $expected
        }

        $result = Invoke-PrimeCommand -Name images.layout `
            -Context (New-TestPlatformContext) `
            -Parameters @{
                RepositoryPath='E:\EvacImages'
                ImageSetId=$imageSetId
            }

        $result.Status | Should -Be 'Succeeded'
        $result.Data.ImageSetId | Should -Be $imageSetId.ToString()
        Should -Invoke -ModuleName Prime.Commands `
            Get-PrimeImageSetLayout -Times 1 -ParameterFilter {
                $RepositoryPath -eq 'E:\EvacImages' -and
                $ImageSetId -eq $imageSetId
            }
    }

    It 'normalizes rejected Image Set layout selection' {
        Mock -ModuleName Prime.Commands Get-PrimeImageSetLayout {
            throw 'Image Set is unavailable'
        }

        $result = Invoke-PrimeCommand -Name images.layout `
            -Context (New-TestPlatformContext) `
            -Parameters @{
                RepositoryPath='E:\EvacImages'
                ImageSetId=[Guid]::NewGuid()
            }

        $result.Status | Should -Be 'Failed'
        $result.Errors[0].Code | Should -Be 'Images.LayoutRejected'
        $result.Errors[0].TechnicalDetails | Should -Match 'unavailable'
    }

    It 'normalizes an unusable image repository selection' {
        Mock -ModuleName Prime.Commands Get-PrimeImageCatalog {
            throw 'marker is invalid'
        }

        $result = Invoke-PrimeCommand -Name images.catalog `
            -Context (New-TestPlatformContext) `
            -Parameters @{ RepositoryPath = 'E:\EvacImages' }

        $result.Status | Should -Be 'Failed'
        $result.Errors[0].Code | Should -Be 'Images.CatalogFailed'
        $result.Errors[0].TechnicalDetails | Should -Match 'marker is invalid'
    }

    It 'separates successful inventory commands from unavailable capabilities' {
        $context = New-TestPlatformContext
        $context.Networking | Add-Member -NotePropertyName CommandStatus -NotePropertyValue Succeeded
        $context.Networking | Add-Member -NotePropertyName CapabilityState -NotePropertyValue Unavailable
        $context.Networking | Add-Member -NotePropertyName CapabilityReason -NotePropertyValue NoAdaptersDetected

        $network = Invoke-PrimeCommand -Name network.inventory -Context $context
        $drivers = Invoke-PrimeCommand -Name drivers.inventory -Context $context
        $diagnostics = Invoke-PrimeCommand -Name diagnostics.inventory -Context $context

        $network.Status | Should -Be 'Succeeded'
        $network.Data.CommandStatus | Should -Be 'Succeeded'
        $network.Data.Inventory.CapabilityReason | Should -Be 'NoAdaptersDetected'
        $drivers.Data.ModuleState.State | Should -Be 'DisabledByProfile'
        $diagnostics.Data.ModuleState.State | Should -Be 'DisabledByProfile'
    }

    It 'exposes the explicit post-driver-load NIC recovery workflow' {
        Mock -ModuleName Prime.Commands Invoke-PrimeCommandNicRecovery {
            [pscustomobject]@{
                DriverLoadStatus='Succeeded'
                TimestampConfidenceUpgraded=$true
                Time=[pscustomobject]@{ TimeSource='NetworkTime' }
            }
        }
        $driverResult = [pscustomobject]@{ Status='Succeeded' }

        $result = Invoke-PrimeCommand -Name 'network.recover' `
            -Context (New-TestPlatformContext) -Parameters @{
                DriverLoadResult=$driverResult
                ConnectivityTarget='192.0.2.1'
                DnsName='time.example'
            }

        $result.Status | Should -Be 'Succeeded'
        $result.Data.TimestampConfidenceUpgraded | Should -BeTrue
        $result.Data.Time.TimeSource | Should -Be 'NetworkTime'
        Should -Invoke -ModuleName Prime.Commands `
            Invoke-PrimeCommandNicRecovery -Times 1 -ParameterFilter {
                $DriverLoadResult -eq $driverResult -and
                $ConnectivityTarget -eq '192.0.2.1' -and
                $DnsName -eq 'time.example'
            }
    }

    It 'runs automatic driver recovery without a confirmation challenge' {
        $context=New-TestPlatformContext
        $context.ModuleStates.DriverLoading=[pscustomobject]@{State='Available';Reason='Initialized'}
        $context.RuntimeIdentity | Add-Member -NotePropertyName ProcessArchitecture `
            -NotePropertyValue x64
        Mock -ModuleName Prime.Commands Invoke-PrimeAutomaticDriverRecovery {
            [pscustomobject]@{Status='Succeeded';TargetCount=1;RecoveredCount=1;FailedCount=0;Devices=@()}
        }
        $windows=[pscustomobject]@{WindowsPath='C:\Windows';IsAccessible=$true}
        $result=Invoke-PrimeCommand -Name drivers.auto.recover -Context $context `
            -Parameters @{WindowsInstallation=$windows}
        $result.Status | Should -Be 'Succeeded'
        $result.Data.RecoveredCount | Should -Be 1
        Should -Invoke -ModuleName Prime.Commands Invoke-PrimeAutomaticDriverRecovery -Times 1 -ParameterFilter {
            $Architecture -eq 'amd64' -and $WindowsInstallation[0] -eq $windows
        }
    }

    Context 'external driver sources' {
        BeforeEach {
            $script:usbRoot=Join-Path $TestDrive 'usb'
            [void](New-Item (Join-Path $script:usbRoot 'Drivers') -ItemType Directory -Force)
            Mock -ModuleName Prime.Commands Get-PrimeCommandAccessRoot {'X:\'}
            Mock -ModuleName Prime.Commands Get-PrimeCommandAccessRoot {'E:\'} -ParameterFilter {$Path -like '*usb*'}
            Mock -ModuleName Prime.Commands Get-PrimeFreshStorageInventory {
                [pscustomobject]@{
                    Disks=@(
                        [pscustomobject]@{DiskNumber=0;BusType='NVMe';IsExternal=$false},
                        [pscustomobject]@{DiskNumber=1;BusType='USB';IsExternal=$true})
                    Partitions=@(
                        [pscustomobject]@{AccessPaths=@('C:\');DiskNumber=0;PartitionNumber=1;FileSystem='NTFS';FileSystemLabel='OS';Size=100GB},
                        [pscustomobject]@{AccessPaths=@('E:\');DiskNumber=1;PartitionNumber=1;FileSystem='exFAT';FileSystemLabel='VENTOY';Size=32GB})
                }
            }
        }
        It 'lists lettered drives with external media first and never selects one' {
            $result=Invoke-PrimeCommand -Name drivers.external.sources -Context (New-TestPlatformContext)
            $result.Status | Should -Be Succeeded
            $result.Data.Sources[0].Root | Should -Be 'E:\'
            $result.Data.Sources[0].IsExternal | Should -BeTrue
            $result.Data.Sources[1].IsExternal | Should -BeFalse
        }
        It 'searches only a freshly listed drive and returns ranked matches without loading' {
            Mock -ModuleName Prime.Commands Get-PrimeDriverRecoveryTarget {
                [pscustomobject]@{InstanceId='PCI\STORAGE';FriendlyName='Storage Controller';Category='Storage';Priority=2;HardwareIds=@('PCI\X');CompatibleIds=@()}
            }
            Mock -ModuleName Prime.Commands Find-PrimeExternalDriver {
                [pscustomobject]@{DeviceTargets=@();Matches=@();MatchCount=0;SearchRoots=@();InfFilesScanned=3;Truncated=$false;Warnings=@()}
            }
            Mock -ModuleName Prime.Commands Invoke-PrimeAutomaticDriverRecovery {}
            $result=Invoke-PrimeCommand -Name drivers.external.search -Context (New-TestPlatformContext) `
                -Parameters @{SearchRoot=(Join-Path $script:usbRoot 'Drivers')}
            $result.Status | Should -Be Succeeded
            $result.Data.InfFilesScanned | Should -Be 3
            Should -Invoke -ModuleName Prime.Commands Find-PrimeExternalDriver -Times 1
            Should -Invoke -ModuleName Prime.Commands Invoke-PrimeAutomaticDriverRecovery -Times 0
            $rejected=Invoke-PrimeCommand -Name drivers.external.search -Context (New-TestPlatformContext) `
                -Parameters @{SearchRoot='Z:\Drivers'}
            $rejected.Status | Should -Be Failed
            $rejected.Errors[0].Code | Should -Be Drivers.ExternalSearchFailed
        }
        It 'searches every listed drive when SearchAllDrives is requested' {
            Mock -ModuleName Prime.Commands Get-PrimeDriverRecoveryTarget {
                [pscustomobject]@{InstanceId='PCI\STORAGE';FriendlyName='Storage Controller';Category='Storage';Priority=2;HardwareIds=@('PCI\X');CompatibleIds=@()}
            }
            Mock -ModuleName Prime.Commands Find-PrimeExternalDriver {
                [pscustomobject]@{DeviceTargets=@();Matches=@();MatchCount=0;SearchRoots=@();InfFilesScanned=3;Truncated=$false;Warnings=@()}
            }
            $result=Invoke-PrimeCommand -Name drivers.external.search -Context (New-TestPlatformContext) `
                -Parameters @{SearchAllDrives=$true}
            $result.Status | Should -Be Succeeded
            Should -Invoke -ModuleName Prime.Commands Find-PrimeExternalDriver -Times 1 -ParameterFilter {
                @($SearchRoot).Count -eq 2 -and $SearchRoot -contains 'E:\' -and $SearchRoot -contains 'C:\'
            }
        }
        It 'tries the computer first, then every other connected drive for what remains unresolved' {
            $context=New-TestPlatformContext
            $context.ModuleStates.DriverLoading=[pscustomobject]@{State='Available';Reason='Initialized'}
            $context.Networking=[pscustomobject]@{Adapters=@();IPConfigurations=@()}
            $target=[pscustomobject]@{InstanceId='PCI\STORAGE';FriendlyName='Storage Controller';Category='Storage';Priority=2;HardwareIds=@('PCI\X');CompatibleIds=@()}
            Mock -ModuleName Prime.Commands Get-PrimeDriverRecoveryTarget { $target }.GetNewClosure()
            Mock -ModuleName Prime.Commands Get-PrimeWindowsInstallation {
                [pscustomobject]@{WindowsPath='C:\Windows';IsAccessible=$true}
            }
            Mock -ModuleName Prime.Commands Get-PrimeCommandAccessRoot {'C:\'} -ParameterFilter {$Path -like 'C:*'}
            $script:passCount=0
            Mock -ModuleName Prime.Commands Invoke-PrimeAutomaticDriverRecovery {
                $script:passCount++
                $state=if ($SearchRoot) {'Recovered'} else {'NoCompatibleDriver'}
                [pscustomobject]@{SchemaId='s';SchemaVersion='1.0';StartedAtUtc=1;CompletedAtUtc=2;Status='x'
                    TargetCount=1;RecoveredCount=0;AlreadyFunctionalCount=0;FailedCount=0;Search=$null
                    Devices=@([pscustomobject]@{State=$state;Target=@($DeviceTarget)[0]})}
            }
            $result=Invoke-PrimeCommand -Name drivers.auto.recover -Context $context -Parameters @{IncludeConnectedDrives=$true}
            ($result.Errors | ForEach-Object { $_.TechnicalDetails }) -join ' ' | Should -BeNullOrEmpty
            $result.Status | Should -Be Succeeded
            $result.Data.RecoveredCount | Should -Be 1
            $result.Data.FailedCount | Should -Be 0
            Should -Invoke -ModuleName Prime.Commands Invoke-PrimeAutomaticDriverRecovery -Times 1 -ParameterFilter {
                @($WindowsInstallation).Count -eq 1 -and -not $SearchRoot
            }
            Should -Invoke -ModuleName Prime.Commands Invoke-PrimeAutomaticDriverRecovery -Times 1 -ParameterFilter {
                $SearchRoot -contains 'E:\' -and $SearchRoot -notcontains 'C:\'
            }
        }
        It 'goes straight to connected drives when no offline Windows can be read' {
            $context=New-TestPlatformContext
            $context.ModuleStates.DriverLoading=[pscustomobject]@{State='Available';Reason='Initialized'}
            $context.Networking=[pscustomobject]@{Adapters=@();IPConfigurations=@()}
            Mock -ModuleName Prime.Commands Get-PrimeDriverRecoveryTarget {
                [pscustomobject]@{InstanceId='PCI\STORAGE';FriendlyName='Storage Controller';Category='Storage';Priority=2;HardwareIds=@('PCI\X');CompatibleIds=@()}
            }
            Mock -ModuleName Prime.Commands Get-PrimeWindowsInstallation { throw 'storage unavailable' }
            Mock -ModuleName Prime.Commands Invoke-PrimeAutomaticDriverRecovery {
                [pscustomobject]@{Status='Succeeded';TargetCount=1;RecoveredCount=1;FailedCount=0;Devices=@()}
            }
            $result=Invoke-PrimeCommand -Name drivers.auto.recover -Context $context -Parameters @{IncludeConnectedDrives=$true}
            ($result.Errors | ForEach-Object { $_.TechnicalDetails }) -join ' ' | Should -BeNullOrEmpty
            $result.Status | Should -Be Succeeded
            Should -Invoke -ModuleName Prime.Commands Invoke-PrimeAutomaticDriverRecovery -Times 1 -ParameterFilter {
                $SearchRoot.Count -eq 2 -and -not $WindowsInstallation
            }
        }
        It 'falls back to the OS drive list when the storage inventory fails' {
            Mock -ModuleName Prime.Commands Get-PrimeFreshStorageInventory { throw 'inventory failed' }
            Mock -ModuleName Prime.Commands Get-PrimeCommandDriveInfo {
                [pscustomobject]@{Root='E:\';Label='USB';FileSystem='FAT32';SizeBytes=8GB;IsExternal=$true}
            }
            $result=Invoke-PrimeCommand -Name drivers.external.sources -Context (New-TestPlatformContext)
            $result.Status | Should -Be Succeeded
            @($result.Data.Sources).Count | Should -Be 1
            $result.Data.Sources[0].Root | Should -Be 'E:\'
        }
        It 'prepares the optional Wi-Fi stack before loading drivers for a network target' {
            $context=New-TestPlatformContext
            $context.ModuleStates.DriverLoading=[pscustomobject]@{State='Available';Reason='Initialized'}
            $context.Networking=[pscustomobject]@{Adapters=@();IPConfigurations=@()}
            Mock -ModuleName Prime.Commands Get-PrimeDriverRecoveryTarget {
                [pscustomobject]@{InstanceId='PCI\NET';FriendlyName='Network Controller';Category='Network';Priority=1;HardwareIds=@('PCI\X');CompatibleIds=@()}
            }
            Mock -ModuleName Prime.Commands Install-PrimeWlanStack {[pscustomobject]@{State='Installed'}}
            Mock -ModuleName Prime.Commands Invoke-PrimeAutomaticDriverRecovery {
                [pscustomobject]@{Status='Succeeded';TargetCount=1;RecoveredCount=1;FailedCount=0;Devices=@()}
            }
            $result=Invoke-PrimeCommand -Name drivers.auto.recover -Context $context -Parameters @{SearchRoot=(Join-Path $script:usbRoot 'Drivers')}
            $result.Status | Should -Be Succeeded
            Should -Invoke -ModuleName Prime.Commands Install-PrimeWlanStack -Times 1
        }
        It 'recovers drivers from an external root without touching offline Windows discovery' {
            $context=New-TestPlatformContext
            $context.ModuleStates.DriverLoading=[pscustomobject]@{State='Available';Reason='Initialized'}
            $context.RuntimeIdentity | Add-Member -NotePropertyName ProcessArchitecture -NotePropertyValue x64
            $context.Networking=[pscustomobject]@{Adapters=@();IPConfigurations=@()}
            Mock -ModuleName Prime.Commands Get-PrimeDriverRecoveryTarget {
                [pscustomobject]@{InstanceId='PCI\STORAGE';FriendlyName='Storage Controller';Category='Storage';Priority=2;HardwareIds=@('PCI\X');CompatibleIds=@()}
            }
            Mock -ModuleName Prime.Commands Invoke-PrimeAutomaticDriverRecovery {
                [pscustomobject]@{Status='Succeeded';TargetCount=1;RecoveredCount=1;FailedCount=0;Devices=@()}
            }
            $drivers=Join-Path $script:usbRoot 'Drivers'
            $result=Invoke-PrimeCommand -Name drivers.auto.recover -Context $context -Parameters @{SearchRoot=$drivers}
            ($result.Errors | ForEach-Object { $_.TechnicalDetails }) -join ' ' | Should -BeNullOrEmpty
            $result.Status | Should -Be Succeeded
            Should -Invoke -ModuleName Prime.Commands Invoke-PrimeAutomaticDriverRecovery -Times 1 -ParameterFilter {
                $SearchRoot[0] -eq $drivers -and -not $WindowsInstallation
            }
        }
    }

    It 'does not misclassify a driver-present inactive Wi-Fi interface as missing-driver recovery' {
        $context=New-TestPlatformContext
        $context.ModuleStates.DriverLoading=[pscustomobject]@{State='Available';Reason='Initialized'}
        $context.Networking=[pscustomobject]@{Adapters=@([pscustomobject]@{
            Name='Intel Wi-Fi';PnPDeviceId='PCI\VEN_8086&DEV_2725\1';DriverPresent=$true
            Status=4;InterfaceIndex=4});IPConfigurations=@()}
        Mock -ModuleName Prime.Commands Get-PrimeDriverRecoveryTarget {
            [pscustomobject]@{InstanceId='PCI\VEN_8086&DEV_2725\1';FriendlyName='Network Controller'
                Category='Network';Priority=1;ProblemCode=28;HardwareIds=@('PCI\VEN_8086&DEV_2725');CompatibleIds=@()}
        }
        Mock -ModuleName Prime.Commands Invoke-PrimeAutomaticDriverRecovery {
            [pscustomobject]@{Status='NothingToDo';TargetCount=0;RecoveredCount=0;FailedCount=0;Devices=@()}
        }
        $result=Invoke-PrimeCommand -Name drivers.auto.recover -Context $context `
            -Parameters @{WindowsInstallation=[pscustomobject]@{WindowsPath='C:\Windows';IsAccessible=$true}}
        $result.Status | Should -Be 'Succeeded'
        $result.Data.ExcludedTargets[0].Reason | Should -Be 'DriverLoadedInterfaceInactive'
        Should -Invoke -ModuleName Prime.Commands Invoke-PrimeAutomaticDriverRecovery -Times 1 -ParameterFilter {
            @($DeviceTarget).Count -eq 0
        }
    }

    It 'cannot report network recovery success when device initialization failed' {
        Mock -ModuleName Prime.Commands Invoke-PrimeCommandNicRecovery {
            [pscustomobject]@{
                DriverLoadStatus='Succeeded';DriverPackageLoaded=$true
                DeviceFunctional=$false;NetworkConnected=$false
                PrimeState='DRIVER_LOADED_DEVICE_FAILED'
                Device='Intel Wi-Fi 6E AX210';PnPCode=37
            }
        }

        $result = Invoke-PrimeCommand -Name 'network.recover' `
            -Context (New-TestPlatformContext) -Parameters @{
                DriverLoadResult=[pscustomobject]@{Status='Succeeded'}
                ConnectivityTarget='1.1.1.1';DnsName='www.microsoft.com'
            }

        $result.Status | Should -Be 'Failed'
        $result.Data.DeviceFunctional | Should -BeFalse
        $result.Errors[0].Code | Should -Be 'DRIVER_LOADED_DEVICE_FAILED'
        $result.Errors[0].TechnicalDetails | Should -Match 'PnPCode=37'
    }

    It 'returns a detached fresh inventory instead of the bootstrap snapshot' {
        Mock -ModuleName Prime.Commands Get-PrimeFreshStorageInventory {
            [pscustomobject]@{ Disks = @([pscustomobject]@{ StableId = 'fresh-disk-id' }); Partitions = @() }
        }
        $context = New-TestPlatformContext
        $result = Invoke-PrimeCommand -Name 'storage.inventory' -Context $context
        $result.Data.Disks[0].StableId = 'changed-copy'
        $context.Storage.Disks[0].StableId | Should -Be 'disk-id'
        Should -Invoke -ModuleName Prime.Commands Get-PrimeFreshStorageInventory -Times 1
    }

    It 'detaches command data without losing DateTimeOffset context' {
        InModuleScope Prime.Commands {
            $source = [pscustomobject]@{
                Before = [DateTimeOffset]'2026-09-11T19:38:26-08:00'
                Nested = [pscustomobject]@{ Value = 'original' }
            }

            $copy = Copy-PrimeCommandData $source
            $copy.Nested.Value = 'changed'

            $copy.Before | Should -BeOfType DateTimeOffset
            $copy.Before.Offset.TotalHours | Should -Be -8
            $source.Nested.Value | Should -Be 'original'
        }
    }

    It 'discovers external and non-system VM analytics destinations through stable storage identities' {
        Mock -ModuleName Prime.Commands Get-PrimeFreshStorageInventory {
            [pscustomobject]@{
                DetectedAtUtc = [DateTime]'2026-09-06T04:34:17Z'
                Disks = @(
                    [pscustomobject]@{ DiskNumber=0; StableId='internal'; BusType='NVMe'; IsBoot=$true; IsSystem=$true }
                    [pscustomobject]@{ DiskNumber=4; StableId='usb-stable'; BusType='USB'; IsBoot=$false; IsSystem=$false }
                    [pscustomobject]@{ DiskNumber=5; StableId='hyperv-logs'; BusType='SAS'; IsBoot=$false; IsSystem=$false }
                    [pscustomobject]@{ DiskNumber=6; StableId='sas-system'; BusType='SAS'; IsBoot=$false; IsSystem=$true }
                )
                Partitions = @(
                    [pscustomobject]@{ DiskNumber=0; StableId='internal-part'; AccessPaths=@('C:\'); FileSystem='NTFS'; SizeRemainingBytes=[UInt64]1GB; IsBoot=$true; IsSystem=$true }
                    [pscustomobject]@{ DiskNumber=4; StableId='usb-part'; AccessPaths=@('E:\'); FileSystem='exFAT'; SizeRemainingBytes=[UInt64]10GB; IsBoot=$false; IsSystem=$false }
                    [pscustomobject]@{ DiskNumber=5; StableId='hyperv-part'; AccessPaths=@('\\?\Volume{2a3e5b2c-8ccb-491d-ac8d-802b4be3532b}\', 'F:\'); FileSystem='NTFS'; SizeRemainingBytes=[UInt64]4GB; IsBoot=$false; IsSystem=$false }
                    [pscustomobject]@{ DiskNumber=6; StableId='sas-system-part'; AccessPaths=@('G:\'); FileSystem='NTFS'; SizeRemainingBytes=[UInt64]4GB; IsBoot=$false; IsSystem=$true }
                )
            }
        }

        $result = Invoke-PrimeCommand `
            -Name analytics.destinations `
            -Context (New-TestPlatformContext)

        $result.Status | Should -Be 'Succeeded'
        @($result.Data.Candidates).Count | Should -Be 2
        $result.Data.Candidates[0].SuggestedDirectory | Should -Be 'E:\EvacEvidence\PrimeAnalytics'
        $result.Data.Candidates[0].DiskStableId | Should -Be 'usb-stable'
        $result.Data.Candidates[1].SuggestedDirectory | Should -Be 'F:\EvacEvidence\PrimeAnalytics'
        $result.Data.Candidates[1].DiskStableId | Should -Be 'hyperv-logs'
        @($result.Data.Candidates | Where-Object DiskStableId -eq 'sas-system').Count |
            Should -Be 0
    }

    It 'does not expose provider handlers' {
        $result = Invoke-PrimeCommand -Name 'imaging.providers' -Context (New-TestPlatformContext)
        $result.Data[0].ProviderId | Should -Be 'microsoft.dism'
        $result.Data[0].PSObject.Properties.Name | Should -Not -Contain 'Handlers'
    }

    It 'rejects unknown commands and invalid contexts' {
        { Invoke-PrimeCommand -Name unknown -Context (New-TestPlatformContext) } | Should -Throw '*Unknown recovery command*'
        { Invoke-PrimeCommand -Name platform.status -Context ([pscustomobject]@{}) } | Should -Throw '*supported PlatformContext*'
    }

    It 'returns a successful runtime preflight from cached context' {
        $context = New-TestPlatformContext
        $context.Environment | Add-Member `
            -NotePropertyName PowerShellVersion `
            -NotePropertyValue '5.1.26100.1'
        $result = Invoke-PrimeCommand `
            -Name 'platform.preflight' `
            -Context $context

        $result.Status | Should -Be 'Succeeded'
        $result.Data.SchemaId | Should -Be 'evac.preflight-report'
        $result.Data.Passed | Should -BeTrue
        $result.Errors.Count | Should -Be 0
    }

    It 'normalizes failed preflight checks as operation errors' {
        $context = New-TestPlatformContext
        $context.Environment.IsWinPE = $false
        $context.Environment | Add-Member `
            -NotePropertyName PowerShellVersion `
            -NotePropertyValue '4.0'
        $context.Storage = $null
        $context.Providers = @()
        $result = Invoke-PrimeCommand `
            -Name 'platform.preflight' `
            -Context $context

        $result.Status | Should -Be 'Failed'
        $result.Data.Passed | Should -BeFalse
        $result.Errors.Count | Should -Be 4
        $result.Errors.Code | Should -Contain 'Preflight.StorageInventory'
    }

    It 'rejects undeclared command parameters' {
        {
            Invoke-PrimeCommand `
                -Name platform.status `
                -Context (New-TestPlatformContext) `
                -Parameters @{ Unexpected = $true }
        } | Should -Throw '*received undeclared parameters*'
    }

    It 'rejects missing simulation parameters before calling a planner' {
        {
            Invoke-PrimeCommand `
                -Name layout.simulate `
                -Context (New-TestPlatformContext) `
                -Parameters @{ TargetDiskStableId = 'stable-disk-id' }
        } | Should -Throw '*requires parameters*'
    }

    It 'returns an immutable destructive plan without executing it' {
        $imageSetId = [Guid]::NewGuid()
        $snapshot = [pscustomobject]@{
            StableId = 'target-disk-unique-id'
            SizeBytes = [UInt64]1000000000
            PartitionStyle = 'RAW'
            IsBoot = $false
            IsSystem = $false
            IsReadOnly = $false
            IsOffline = $false
            Partitions = @()
        }
        $layout = [pscustomobject]@{
            SchemaId = 'evac.image-set-layout'
            SchemaVersion = '1.0'
            ImageSetId = $imageSetId.ToString()
            LayoutKind = 'SemanticDisk'
            BootMode = 'UEFI'
            PartitionStyle = 'GPT'
            Partitions = @(
                [pscustomobject]@{ Order = 1; Role = 'EFI'; SizeBytes = [UInt64]100000000; Filesystem = 'FAT32' }
                [pscustomobject]@{ Order = 2; Role = 'MSR'; SizeBytes = [UInt64]16000000; Filesystem = $null }
                [pscustomobject]@{ Order = 3; Role = 'Windows'; SizeBytes = [UInt64]700000000; Filesystem = 'NTFS' }
            )
        }
        $result = Invoke-PrimeCommand `
            -Name layout.simulate `
            -Context (New-TestPlatformContext) `
            -Parameters @{
                TargetDiskStableId = 'target-disk-unique-id'
                TargetDiskSnapshot = $snapshot
                ImageSetId = $imageSetId
                DesiredLayout = $layout
                ProviderId = 'microsoft.storage'
            }

        $result.Status | Should -Be 'Succeeded'
        $result.OperationId | Should -Be $result.Data.OperationId
        $result.Data.IsMutating | Should -BeTrue
        $result.Data.PlannedMutations[0].Action | Should -Be 'ClearSelectedDisk'
        $snapshot.PartitionStyle | Should -Be 'RAW'
    }

    It 'normalizes planner rejection without exposing an executor' {
        $result = Invoke-PrimeCommand `
            -Name layout.simulate `
            -Context (New-TestPlatformContext) `
            -Parameters @{
                TargetDiskStableId = '0'
                TargetDiskSnapshot = [pscustomobject]@{}
                ImageSetId = [Guid]::NewGuid()
                DesiredLayout = [pscustomobject]@{}
                ProviderId = 'microsoft.storage'
            }

        $result.Status | Should -Be 'Failed'
        $result.Errors[0].Code | Should -Be 'Simulation.InputRejected'
        $result.Errors[0].TechnicalDetails | Should -Match 'stable identity'
    }

    It 'creates a detached content-bound confirmation challenge' {
        $plan = New-PrimeOperationPlan `
            -OperationType CaptureOfflineWindows `
            -IsMutating $true `
            -ProviderId test.capture `
            -Parameters @{ RequiredConfirmation = 'CONFIRM CAPTURE' } `
            -PlannedMutations @([pscustomobject]@{
                    Sequence = 1
                    Action = 'CaptureSourceVolumeToWim'
                    Target = 'staging-path'
                })
        $result = Invoke-PrimeCommand `
            -Name operation.confirmation `
            -Context (New-TestPlatformContext) `
            -Parameters @{ Plan = $plan }

        $result.Status | Should -Be 'Succeeded'
        $result.Data.OperationId | Should -Be $plan.OperationId
        $result.Data.RequiredPhrase | Should -Be 'CONFIRM CAPTURE'
        $result.Data.PlanFingerprint |
            Should -Be (Get-PrimeOperationPlanFingerprint $plan)
    }

    It 'rejects a non-mutating plan for confirmation' {
        $plan = New-PrimeOperationPlan `
            -OperationType ReadOnly `
            -IsMutating $false
        $result = Invoke-PrimeCommand `
            -Name operation.confirmation `
            -Context (New-TestPlatformContext) `
            -Parameters @{ Plan = $plan }

        $result.Status | Should -Be 'Failed'
        $result.Errors[0].Code | Should -Be 'Confirmation.PlanRejected'
    }

    It 'delegates capture verification without exposing filesystem behavior' {
        $verificationPlan = New-PrimeOperationPlan `
            -OperationType VerifyCapturedImageSet `
            -IsMutating $false `
            -ProviderId microsoft.dism
        Mock -ModuleName Prime.Commands Test-PrimeCapturedImageSet {
            New-PrimeOperationResult `
                -OperationId $Plan.OperationId `
                -OperationType VerifyCapturedImageSet `
                -Status Succeeded `
                -ProviderId microsoft.dism `
                -Data ([pscustomobject]@{ Passed = $true })
        }

        $result = Invoke-PrimeCommand `
            -Name capture.verify `
            -Context (New-TestPlatformContext) `
            -Parameters @{ VerificationPlan = $verificationPlan }

        $result.Status | Should -Be 'Succeeded'
        $result.Data.Passed | Should -BeTrue
        Should -Invoke -ModuleName Prime.Commands `
            -CommandName Test-PrimeCapturedImageSet `
            -Times 1 `
            -ParameterFilter { $Plan -eq $verificationPlan }
    }

    It 'normalizes a rejected capture verification request' {
        Mock -ModuleName Prime.Commands Test-PrimeCapturedImageSet {
            throw 'wrong verification plan'
        }

        $result = Invoke-PrimeCommand `
            -Name capture.verify `
            -Context (New-TestPlatformContext) `
            -Parameters @{ VerificationPlan = [pscustomobject]@{} }

        $result.Status | Should -Be 'Failed'
        $result.Errors[0].Code | Should -Be 'Verification.RequestRejected'
        $result.Errors[0].TechnicalDetails | Should -Match 'wrong verification plan'
    }

    It 'delegates deployment verification through the read-only service' {
        $verificationPlan = New-PrimeOperationPlan `
            -OperationType VerifyOfflineDeployment `
            -IsMutating $false `
            -ProviderId microsoft.dism
        Mock -ModuleName Prime.Commands Test-PrimeOfflineDeployment {
            New-PrimeOperationResult `
                -OperationId $Plan.OperationId `
                -OperationType VerifyOfflineDeployment `
                -Status Succeeded `
                -ProviderId microsoft.dism `
                -Data ([pscustomobject]@{ Passed = $true })
        }

        $result = Invoke-PrimeCommand `
            -Name deployment.verify `
            -Context (New-TestPlatformContext) `
            -Parameters @{ VerificationPlan = $verificationPlan }

        $result.Status | Should -Be 'Succeeded'
        Should -Invoke -ModuleName Prime.Commands `
            Test-PrimeOfflineDeployment -Times 1 -ParameterFilter {
                $Plan -eq $verificationPlan
            }
    }

    It 'delegates exactly confirmed deployment execution' {
        $plan = New-PrimeOperationPlan `
            -OperationType DeployOfflineWindows `
            -IsMutating $true `
            -ProviderId microsoft.dism `
            -Parameters @{ RequiredConfirmation = 'DEPLOY stable-disk-id' } `
            -PlannedMutations @([pscustomobject]@{
                    Sequence = 1; Action = 'Apply'; Target = 'stable-disk-id'
                })
        $challenge = New-PrimeOperationConfirmationChallenge $plan
        Mock -ModuleName Prime.Commands Invoke-PrimeOfflineDeployment {
            New-PrimeOperationResult `
                -OperationId $Plan.OperationId `
                -OperationType DeployOfflineWindows `
                -Status Succeeded `
                -ProviderId $Plan.ProviderId
        }

        $result = Invoke-PrimeCommand `
            -Name deployment.execute `
            -Context (New-TestPlatformContext) `
            -Parameters @{
                Plan = $plan
                Challenge = $challenge
                ConfirmedPlanId = $plan.OperationId
                ConfirmationText = $challenge.RequiredPhrase
            }

        $result.Status | Should -Be 'Succeeded'
        Should -Invoke -ModuleName Prime.Commands `
            Invoke-PrimeOfflineDeployment -Times 1 -ParameterFilter {
                $Plan -eq $plan -and $ConfirmedPlanId -eq $plan.OperationId
            }
    }

    It 'delegates boot-repair verification and exactly confirmed execution' {
        $verificationPlan = New-PrimeOperationPlan `
            -OperationType VerifyUefiBootRepair `
            -IsMutating $false `
            -ProviderId microsoft.bcdboot
        Mock -ModuleName Prime.Commands Test-PrimeUefiBootRepair {
            New-PrimeOperationResult `
                -OperationId $Plan.OperationId `
                -OperationType VerifyUefiBootRepair `
                -Status Succeeded `
                -ProviderId microsoft.bcdboot
        }
        $verification = Invoke-PrimeCommand `
            -Name boot-repair.verify `
            -Context (New-TestPlatformContext) `
            -Parameters @{ VerificationPlan = $verificationPlan }
        $verification.Status | Should -Be 'Succeeded'

        $plan = New-PrimeOperationPlan `
            -OperationType RepairUefiBootFiles `
            -IsMutating $true `
            -ProviderId microsoft.bcdboot `
            -Parameters @{ RequiredConfirmation = 'REPAIR BOOT disk-id' } `
            -PlannedMutations @([pscustomobject]@{
                    Sequence = 1; Action = 'CreateOrReplaceUefiBootFiles'
                })
        $challenge = New-PrimeOperationConfirmationChallenge $plan
        Mock -ModuleName Prime.Commands Invoke-PrimeUefiBootRepair {
            New-PrimeOperationResult `
                -OperationId $Plan.OperationId `
                -OperationType RepairUefiBootFiles `
                -Status Succeeded `
                -ProviderId microsoft.bcdboot
        }
        $execution = Invoke-PrimeCommand `
            -Name boot-repair.execute `
            -Context (New-TestPlatformContext) `
            -Parameters @{
                Plan = $plan; Challenge = $challenge
                ConfirmedPlanId = $plan.OperationId
                ConfirmationText = $challenge.RequiredPhrase
            }
        $execution.Status | Should -Be 'Succeeded'
        Should -Invoke -ModuleName Prime.Commands `
            Test-PrimeUefiBootRepair -Times 1
        Should -Invoke -ModuleName Prime.Commands `
            Invoke-PrimeUefiBootRepair -Times 1
    }

    It 'delegates layout verification without exposing storage commands' {
        $verificationPlan = New-PrimeOperationPlan `
            -OperationType VerifyGptDiskLayout `
            -IsMutating $false `
            -ProviderId microsoft.storage
        Mock -ModuleName Prime.Commands Test-PrimeGptDiskLayout {
            New-PrimeOperationResult `
                -OperationId $Plan.OperationId `
                -OperationType VerifyGptDiskLayout `
                -Status Succeeded `
                -ProviderId microsoft.storage
        }
        $result = Invoke-PrimeCommand `
            -Name layout.verify `
            -Context (New-TestPlatformContext) `
            -Parameters @{ VerificationPlan = $verificationPlan }
        $result.Status | Should -Be 'Succeeded'
        Should -Invoke -ModuleName Prime.Commands `
            Test-PrimeGptDiskLayout -Times 1
    }

    It 'delegates exactly confirmed layout execution to its guarded service' {
        $plan = New-PrimeOperationPlan `
            -OperationType ReconstructGptDiskLayout `
            -IsMutating $true `
            -ProviderId microsoft.storage `
            -Parameters @{ RequiredConfirmation = 'ERASE disk-id' } `
            -PlannedMutations @([pscustomobject]@{
                    Sequence = 1; Action = 'ClearSelectedDisk'; Target = 'disk-id'
                })
        $challenge = New-PrimeOperationConfirmationChallenge $plan
        Mock -ModuleName Prime.Commands Invoke-PrimeGptLayoutReconstruction {
            New-PrimeOperationResult `
                -OperationId $Plan.OperationId `
                -OperationType ReconstructGptDiskLayout `
                -Status Succeeded `
                -ProviderId microsoft.storage
        }

        $result = Invoke-PrimeCommand `
            -Name layout.execute `
            -Context (New-TestPlatformContext) `
            -Parameters @{
                Plan = $plan; Challenge = $challenge
                ConfirmedPlanId = $plan.OperationId
                ConfirmationText = $challenge.RequiredPhrase
            }

        $result.Status | Should -Be 'Succeeded'
        Should -Invoke -ModuleName Prime.Commands `
            Invoke-PrimeGptLayoutReconstruction -Times 1
    }

    It 'requires every explicit execution confirmation field' {
        {
            Invoke-PrimeCommand `
                -Name capture.publish.execute `
                -Context (New-TestPlatformContext) `
                -Parameters @{ Plan = [pscustomobject]@{} }
        } | Should -Throw '*requires parameters*'
    }

    It 'passes an optional cancellation token only to capture execution' {
        $plan = New-PrimeOperationPlan `
            -OperationType CaptureOfflineWindows `
            -IsMutating $true `
            -ProviderId test.capture `
            -PlannedMutations @([pscustomobject]@{
                    Sequence = 1
                    Action = 'Capture'
                    Target = 'staging'
                })
        $challenge = New-PrimeOperationConfirmationChallenge $plan
        $cancellation = New-Object System.Threading.CancellationTokenSource
        $cancellation.Cancel()
        Mock -ModuleName Prime.Commands Invoke-PrimeOfflineCapture {
            New-PrimeOperationResult `
                -OperationId $Plan.OperationId `
                -OperationType CaptureOfflineWindows `
                -Status Cancelled `
                -ProviderId $Plan.ProviderId
        }

        $result = Invoke-PrimeCommand `
            -Name capture.execute `
            -Context (New-TestPlatformContext) `
            -Parameters @{
                Plan = $plan
                Challenge = $challenge
                ConfirmedPlanId = $plan.OperationId
                ConfirmationText = $challenge.RequiredPhrase
                CancellationToken = $cancellation.Token
            }

        $result.Status | Should -Be 'Cancelled'
        Should -Invoke -ModuleName Prime.Commands `
            Invoke-PrimeOfflineCapture -Times 1 -ParameterFilter {
                $CancellationToken.IsCancellationRequested
            }
    }

    It 'validates publication confirmation before delegating execution' {
        $plan = New-PrimeOperationPlan `
            -OperationType PublishImageSet `
            -IsMutating $true `
            -ProviderId builtin.repository-filesystem `
            -PlannedMutations @([pscustomobject]@{
                    Sequence = 1
                    Action = 'AtomicRenameStagedImageSet'
                    Target = 'destination'
                })
        $challenge = New-PrimeOperationConfirmationChallenge $plan
        Mock -ModuleName Prime.Commands Invoke-PrimeImageSetPublication {
            New-PrimeOperationResult `
                -OperationId $Plan.OperationId `
                -OperationType PublishImageSet `
                -Status Succeeded `
                -ProviderId builtin.repository-filesystem
        }

        $rejected = Invoke-PrimeCommand `
            -Name capture.publish.execute `
            -Context (New-TestPlatformContext) `
            -Parameters @{
                Plan = $plan
                Challenge = $challenge
                ConfirmedPlanId = $plan.OperationId
                ConfirmationText = 'wrong'
            }
        $rejected.Status | Should -Be 'Failed'
        $rejected.Errors[0].Code | Should -Be 'Execution.RequestRejected'
        Should -Invoke -ModuleName Prime.Commands `
            Invoke-PrimeImageSetPublication -Times 0

        $result = Invoke-PrimeCommand `
            -Name capture.publish.execute `
            -Context (New-TestPlatformContext) `
            -Parameters @{
                Plan = $plan
                Challenge = $challenge
                ConfirmedPlanId = $plan.OperationId
                ConfirmationText = $challenge.RequiredPhrase
            }
        $result.Status | Should -Be 'Succeeded'
        Should -Invoke -ModuleName Prime.Commands `
            Invoke-PrimeImageSetPublication -Times 1
    }

    It 'contains no host discovery or mutation commands' {
        $source = Get-Content (Join-Path $root 'src/Commands/Prime.Commands.psm1') -Raw
        foreach ($command in @('Get-Disk','Get-Partition','Get-Volume','Get-WindowsImage','Mount-WindowsImage','Add-WindowsPackage','Clear-Disk','Format-Volume','New-Partition','net use','Invoke-PrimeImageSetTrash','Invoke-PrimeImageSetRestore')) {
            $source | Should -Not -Match ([regex]::Escape($command))
        }
    }

    It 'declares the restore preparation commands and marks only the destructive ones as mutating' {
        $catalog = @(Get-PrimeCommandCatalog)
        foreach ($name in 'restore.inspect', 'restore.targets', 'restore.reformat.simulate') {
            @($catalog | Where-Object Name -eq $name)[0].IsMutating | Should -BeFalse
        }
        foreach ($name in 'restore.reformat.execute', 'restore.target.access-paths') {
            @($catalog | Where-Object Name -eq $name)[0].IsMutating | Should -BeTrue
        }
    }
    It 'inspects an image and reports the space its restore needs' {
        Mock -ModuleName Prime.Commands Get-PrimeWindowsVolumeRestoreSource { [pscustomobject]@{ ImagePath = 'image.wim'; Sha256 = 'abc'; FriendlyName = 'Image' } }
        Mock -ModuleName Prime.Commands Get-PrimeVolumeRestoreRequirements { [pscustomobject]@{ NativeImageSizeBytes = [UInt64]10GB; RequiredFreeBytes = [UInt64]11GB } }
        $result = Invoke-PrimeCommand -Name restore.inspect -Context (New-TestPlatformContext) -Parameters @{
            RepositoryId = [Guid]::NewGuid(); RepositoryPath = 'EvacImages'; ImageSetId = [Guid]::NewGuid(); ProviderId = 'microsoft.dism' }
        $result.Status | Should -Be 'Succeeded'
        $result.Data.Requirements.RequiredFreeBytes | Should -Be ([UInt64]11GB)
        $result.Data.Source.Sha256 | Should -Be 'abc'
    }
    It 'reports an image that cannot be verified as a failed inspection' {
        Mock -ModuleName Prime.Commands Get-PrimeWindowsVolumeRestoreSource { throw 'Restore source SHA-256 mismatch.' }
        $result = Invoke-PrimeCommand -Name restore.inspect -Context (New-TestPlatformContext) -Parameters @{
            RepositoryId = [Guid]::NewGuid(); RepositoryPath = 'EvacImages'; ImageSetId = [Guid]::NewGuid(); ProviderId = 'microsoft.dism' }
        $result.Status | Should -Be 'Failed'
        $result.Errors[0].Code | Should -Be 'Restore.InspectionFailed'
        $result.Errors[0].TechnicalDetails | Should -Match 'SHA-256 mismatch'
    }
    It 'lists restore targets from a fresh inventory without selecting one' {
        Mock -ModuleName Prime.Commands Get-PrimeFreshStorageInventory { [pscustomobject]@{ Disks = @(); Partitions = @() } }
        Mock -ModuleName Prime.Commands Get-PrimeRestoreTargetCandidates {
            [pscustomobject]@{ Disks = @(); ExcludedDisks = @([pscustomobject]@{ DiskNumber = 0; Reason = 'it holds the image repository' }); WindowsPartitions = @(); ExcludedPartitions = @() } }
        $result = Invoke-PrimeCommand -Name restore.targets -Context (New-TestPlatformContext) -Parameters @{
            RepositoryDiskStableId = 'repo-disk'; RepositoryPartitionStableId = 'repo-part'; RequiredWindowsBytes = [UInt64]10GB; ImageSetId = [Guid]::NewGuid() }
        $result.Status | Should -Be 'Succeeded'
        @($result.Data.ExcludedDisks)[0].Reason | Should -Match 'repository'
        Should -Invoke Get-PrimeRestoreTargetCandidates -ModuleName Prime.Commands -Times 1 -ParameterFilter { $RepositoryDiskStableId -eq 'repo-disk' -and $RequiredWindowsBytes -eq [UInt64]10GB }
    }
    It 'routes the reformat and drive-letter commands to their guarded functions' {
        Mock -ModuleName Prime.Commands Invoke-PrimeWindowsPartitionReformat { [pscustomobject]@{ Status = 'Succeeded'; Routed = 'reformat' } }
        Mock -ModuleName Prime.Commands Set-PrimeRestoreTargetAccessPaths { [pscustomobject]@{ WindowsRoot = 'W:\'; SystemRoot = 'S:\'; Assigned = @() } }
        $plan = [pscustomobject]@{ OperationId = [Guid]::NewGuid() }
        $reformat = Invoke-PrimeCommand -Name restore.reformat.execute -Context (New-TestPlatformContext) -Parameters @{
            Plan = $plan; Challenge = [pscustomobject]@{}; ConfirmedPlanId = $plan.OperationId; ConfirmationText = 'ERASE x' }
        $reformat.Routed | Should -Be 'reformat'
        Should -Invoke Invoke-PrimeWindowsPartitionReformat -ModuleName Prime.Commands -Times 1 -ParameterFilter { $ConfirmationText -ceq 'ERASE x' -and -not $Confirm }
        $paths = Invoke-PrimeCommand -Name restore.target.access-paths -Context (New-TestPlatformContext) -Parameters @{
            DiskStableId = 'd'; WindowsPartitionStableId = 'w'; SystemPartitionStableId = 'e' }
        $paths.Data.SystemRoot | Should -Be 'S:\'
    }
    It 'rejects undeclared parameters on the new commands' {
        { Invoke-PrimeCommand -Name restore.targets -Context (New-TestPlatformContext) -Parameters @{
                RepositoryDiskStableId = 'a'; RepositoryPartitionStableId = 'b'; RequiredWindowsBytes = 1; ImageSetId = [Guid]::NewGuid(); DiskNumber = 2 } } | Should -Throw '*undeclared*'
    }
}
