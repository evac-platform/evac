#Requires -Version 5.1

Describe 'Recovery.Layout.MicrosoftStorage' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path $root `
            'src/Layout/Providers/MicrosoftStorage/Recovery.Layout.MicrosoftStorage.psd1'
        Import-Module $modulePath -Force
        $providerModule = Get-Module Recovery.Layout.MicrosoftStorage
        & $providerModule {
            if (-not (Get-Command Get-Disk -ErrorAction SilentlyContinue)) {
                function script:Get-Disk {
                    param($Number, $ErrorAction)
                    throw 'Test shim must be mocked.'
                }
            }
            if (-not (Get-Command Get-Partition -ErrorAction SilentlyContinue)) {
                function script:Get-Partition {
                    param($DiskNumber, $ErrorAction)
                    throw 'Test shim must be mocked.'
                }
            }
        }
    }

    BeforeEach {
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Get-Disk {
            [pscustomobject]@{ Number = 7; PartitionStyle = 'GPT'; NumberOfPartitions = 3 }
        }
    }

    AfterAll {
        $providerModule = Get-Module Recovery.Layout.MicrosoftStorage
        if ($null -ne $providerModule) {
            & $providerModule {
                if (Test-Path Function:\script:Get-Disk) {
                    Remove-Item Function:\script:Get-Disk
                }
                if ((Test-Path Function:\script:Get-Partition) -and
                    -not (Get-Command Get-Partition -CommandType Cmdlet `
                        -ErrorAction SilentlyContinue)) {
                    Remove-Item Function:\script:Get-Partition
                }
            }
        }
    }

    It 'publishes only the provider factory and declares bounded capabilities' {
        $provider = New-RecoveryMicrosoftStorageLayoutProvider

        $provider.ProviderId | Should -Be 'microsoft.storage'
        $provider.Capabilities.Name | Should -Be @(
            'ClearSelectedDisk'
            'InitializeSelectedDiskGpt'
            'NormalizeInitializedDisk'
            'CreateGptPartition'
            'FormatPlannedPartition'
        )
        @($provider.Capabilities | Where-Object { -not $_.IsMutating }).Count |
            Should -Be 0
        $provider.Constraints.SupportsWinReAttributes | Should -BeFalse
        @(Get-Command -Module Recovery.Layout.MicrosoftStorage).Name |
            Should -Be @('New-RecoveryMicrosoftStorageLayoutProvider')
    }

    It 'passes only an explicit disk number and returned partition object to native commands' {
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Clear-Disk {}
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Initialize-Disk {}
        $automaticMsr = [pscustomobject]@{
            DiskNumber = 7
            PartitionNumber = 1
            GptType = '{e3c9e316-0b5c-4db8-817d-f92df00215ae}'
        }
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Get-Partition {
            $automaticMsr
        }
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Remove-Partition {}
        $createdPartition = [pscustomobject]@{
            DiskNumber = 7
            PartitionNumber = 3
        }
        # Native Storage mocks retain CIM parameter types. Client-only fixtures
        # exercise that binding without creating or querying any real partition.
        # Linux uses the plain objects with its absent-command mock signatures.
        if ($env:OS -eq 'Windows_NT') {
            $automaticMsr = New-CimInstance -ClientOnly -ClassName MSFT_Partition `
                -Namespace root/Microsoft/Windows/Storage -Property @{
                    DiskNumber = [uint32]7
                    PartitionNumber = [uint32]1
                    GptType = '{e3c9e316-0b5c-4db8-817d-f92df00215ae}'
                }
            $createdPartition = New-CimInstance -ClientOnly -ClassName MSFT_Partition `
                -Namespace root/Microsoft/Windows/Storage -Property @{
                    DiskNumber = [uint32]7
                    PartitionNumber = [uint32]3
                }
        }
        Mock -ModuleName Recovery.Layout.MicrosoftStorage New-Partition {
            $createdPartition
        }
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Format-Volume {
            [pscustomobject]@{ FileSystem = $FileSystem }
        }
        $provider = New-RecoveryMicrosoftStorageLayoutProvider

        [void](& $provider.Handlers.ClearSelectedDisk -DiskNumber 7)
        [void](& $provider.Handlers.InitializeSelectedDiskGpt -DiskNumber 7)
        [void](& $provider.Handlers.NormalizeInitializedDisk -DiskNumber 7)
        $partition = & $provider.Handlers.CreateGptPartition `
            -DiskNumber 7 `
            -SizeBytes ([UInt64]100000000) `
            -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
        [void](& $provider.Handlers.FormatPlannedPartition `
            -Partition $partition `
            -FileSystem FAT32)

        Should -Invoke -ModuleName Recovery.Layout.MicrosoftStorage `
            Clear-Disk -Times 1 -ParameterFilter {
                $Number -eq 7 -and $RemoveData -and $RemoveOEM -and
                $Confirm -eq $false
            }
        Should -Invoke -ModuleName Recovery.Layout.MicrosoftStorage `
            Initialize-Disk -Times 1 -ParameterFilter {
                $Number -eq 7 -and $PartitionStyle -eq 'GPT'
            }
        Should -Invoke -ModuleName Recovery.Layout.MicrosoftStorage `
            Get-Partition -Times 1 -ParameterFilter { $DiskNumber -eq 7 }
        Should -Invoke -ModuleName Recovery.Layout.MicrosoftStorage `
            Remove-Partition -Times 1 -ParameterFilter {
                $InputObject -eq $automaticMsr -and $Confirm -eq $false
            }
        Should -Invoke -ModuleName Recovery.Layout.MicrosoftStorage `
            New-Partition -Times 1 -ParameterFilter {
                $DiskNumber -eq 7 -and $Size -eq 100000000
            }
        Should -Invoke -ModuleName Recovery.Layout.MicrosoftStorage `
            Format-Volume -Times 1 -ParameterFilter {
                $Partition -eq $createdPartition -and
                $FileSystem -eq 'FAT32' -and $Force -and
                $Confirm -eq $false
            }
    }

    It 'skips Clear-Disk on an empty RAW disk and continues to explicit GPT initialization' {
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Get-Disk {
            [pscustomobject]@{ Number = 7; PartitionStyle = 'RAW'; NumberOfPartitions = 0 }
        }
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Clear-Disk { throw 'The disk has not been initialized.' }
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Initialize-Disk {}
        $provider = New-RecoveryMicrosoftStorageLayoutProvider
        $result = & $provider.Handlers.ClearSelectedDisk -DiskNumber 7
        [void](& $provider.Handlers.InitializeSelectedDiskGpt -DiskNumber 7)
        $result.AlreadyRaw | Should -BeTrue
        $result.Cleared | Should -BeFalse
        Should -Invoke -ModuleName Recovery.Layout.MicrosoftStorage Get-Disk -Times 1 -Exactly -ParameterFilter { $Number -eq 7 }
        Should -Invoke -ModuleName Recovery.Layout.MicrosoftStorage Clear-Disk -Times 0
        Should -Invoke -ModuleName Recovery.Layout.MicrosoftStorage Initialize-Disk -Times 1 -Exactly -ParameterFilter { $Number -eq 7 -and $PartitionStyle -eq 'GPT' }
    }

    It 'still clears initialized media and propagates native failures' -ForEach @(
        @{ Style = 'GPT' }; @{ Style = 'MBR' }
    ) {
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Get-Disk {
            [pscustomobject]@{ Number = 7; PartitionStyle = $Style; NumberOfPartitions = 0 }
        }
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Clear-Disk { throw 'Native clear failed.' }
        $provider = New-RecoveryMicrosoftStorageLayoutProvider
        { & $provider.Handlers.ClearSelectedDisk -DiskNumber 7 } | Should -Throw '*Native clear failed*'
        Should -Invoke -ModuleName Recovery.Layout.MicrosoftStorage Clear-Disk -Times 1 -Exactly -ParameterFilter { $Number -eq 7 }
    }

    It 'refuses inconsistent RAW state, unknown style or wrong disk before clearing' -ForEach @(
        @{ Disk = @{ Number = 7; PartitionStyle = 'RAW'; NumberOfPartitions = 1 } }
        @{ Disk = @{ Number = 7; PartitionStyle = 'RAW'; NumberOfPartitions = $null } }
        @{ Disk = @{ Number = 7; PartitionStyle = 'Unknown'; NumberOfPartitions = 0 } }
        @{ Disk = @{ Number = 8; PartitionStyle = 'GPT'; NumberOfPartitions = 1 } }
    ) {
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Get-Disk { [pscustomobject]$Disk }
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Clear-Disk {}
        $provider = New-RecoveryMicrosoftStorageLayoutProvider
        { & $provider.Handlers.ClearSelectedDisk -DiskNumber 7 } | Should -Throw
        Should -Invoke -ModuleName Recovery.Layout.MicrosoftStorage Clear-Disk -Times 0
    }

    It 'treats a disk with no partitions as already normalized' {
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Get-Partition {
            throw "No MSFT_Partition objects found with property 'DiskNumber' equal to '7'.  Verify the value of the property and retry."
        }
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Remove-Partition {}
        $provider = New-RecoveryMicrosoftStorageLayoutProvider

        $result = & $provider.Handlers.NormalizeInitializedDisk -DiskNumber 7

        $result.AutomaticMsrRemoved | Should -BeFalse
        Should -Invoke -ModuleName Recovery.Layout.MicrosoftStorage Remove-Partition -Times 0
    }

    It 'still stops on any other failure while normalizing' {
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Get-Partition { throw 'Access denied.' }
        Mock -ModuleName Recovery.Layout.MicrosoftStorage Remove-Partition {}
        $provider = New-RecoveryMicrosoftStorageLayoutProvider

        { & $provider.Handlers.NormalizeInitializedDisk -DiskNumber 7 } | Should -Throw '*Access denied*'
        Should -Invoke -ModuleName Recovery.Layout.MicrosoftStorage Remove-Partition -Times 0
    }
}
