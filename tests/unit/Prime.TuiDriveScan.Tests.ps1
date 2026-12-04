#Requires -Version 5.1
Describe 'Scout deployment drive snapshot' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Prime.Tui.psd1') -Force
        $tui = Get-Module Prime.Tui
    }

    It 'does not collect or dispose a pending scan when opening a discovery menu' {
        & $tui {
            $state = New-PrimeTuiState -PlatformContext ([pscustomobject]@{})
            $state.DriveScanStatus = 'Scanning'
            $state.DriveScan = [pscustomobject]@{ Handle = [pscustomobject]@{ IsCompleted = $false } }
            { Get-PrimeTuiDeploymentDiscoveryParameters -State $state } | Should -Throw '*Detecting disks*'
            $state.DriveScanStatus | Should -Be 'Scanning'
            $state.DriveScan | Should -Not -BeNullOrEmpty
        }
    }

    It 'passes the same completed snapshot to successive discovery operations' {
        & $tui {
            $state = New-PrimeTuiState -PlatformContext ([pscustomobject]@{})
            $state.DriveScanStatus = 'Ready'
            $state.DriveInventory = [pscustomobject]@{ Disks = @(); Partitions = @() }
            $first = Get-PrimeTuiDeploymentDiscoveryParameters -State $state
            $second = Get-PrimeTuiDeploymentDiscoveryParameters -State $state
            [object]::ReferenceEquals($first.Inventory, $state.DriveInventory) | Should -BeTrue
            [object]::ReferenceEquals($first.Inventory, $second.Inventory) | Should -BeTrue
        }
    }

    It 'fails closed after a scan error rather than using stale inventory' {
        & $tui {
            $state = New-PrimeTuiState -PlatformContext ([pscustomobject]@{})
            $state.DriveScanStatus = 'Failed'
            $state.DriveInventory = [pscustomobject]@{ Disks = @(); Partitions = @() }
            { Get-PrimeTuiDeploymentDiscoveryParameters -State $state } | Should -Throw '*Press S to retry*'
        }
    }

    It 'maps S from console key names, virtual key codes, or typed characters' {
        & $tui {
            ConvertFrom-PrimeTuiKey ([pscustomobject]@{ Key = 'S' }) | Should -Be 'ScanDrives'
            ConvertFrom-PrimeTuiKey ([pscustomobject]@{ VirtualKeyCode = 83 }) | Should -Be 'ScanDrives'
            ConvertFrom-PrimeTuiKey ([pscustomobject]@{ Character = 's' }) | Should -Be 'ScanDrives'
            ConvertFrom-PrimeTuiKey ([pscustomobject]@{ Key = 'R' }) | Should -Be 'Refresh'
        }
    }

    It 'advertises S in Deployment and does not rescan with R' {
        $state = New-PrimeTuiState -PlatformContext ([pscustomobject]@{})
        $state.MenuId = 'menu-deployment'
        Mock -ModuleName Prime.Tui Start-PrimeTuiDriveScan {}
        Invoke-PrimeTuiAction -State $state -Action Refresh | Out-Null
        Should -Invoke -ModuleName Prime.Tui Start-PrimeTuiDriveScan -Times 0 -Exactly
        $state.LastMessage | Should -Match 'Press S'
        (Format-PrimeTuiScreen -State $state -Width 100 -Height 30) -join ' ' | Should -Match 'S rescan drives'
        $state.MenuId = 'root'
        Invoke-PrimeTuiAction -State $state -Action ScanDrives | Out-Null
        Should -Invoke -ModuleName Prime.Tui Start-PrimeTuiDriveScan -Times 0 -Exactly
        (Format-PrimeTuiScreen -State $state -Width 100 -Height 30) -join ' ' | Should -Match 'R refresh'
    }


    It 'restarts a scan on S in Deployment and leaves the user in Deployment' {
        $state = New-PrimeTuiState -PlatformContext ([pscustomobject]@{})
        $state.MenuId = 'menu-deployment'
        Mock -ModuleName Prime.Tui Start-PrimeTuiDriveScan {}
        $result = Invoke-PrimeTuiAction -State $state -Action ScanDrives
        $result.MenuId | Should -Be 'menu-deployment'
        Should -Invoke -ModuleName Prime.Tui Start-PrimeTuiDriveScan -Times 1 -Exactly
    }

    It 'does not prompt or fall back to another scan while drives are being detected' {
        $state = New-PrimeTuiState -PlatformContext ([pscustomobject]@{})
        $state.DriveScanStatus = 'Scanning'
        Mock -ModuleName Prime.Tui Read-Host { '' }
        Mock -ModuleName Prime.Tui Write-Host {}
        Mock -ModuleName Prime.Tui Invoke-PrimeCommand { throw 'Unexpected discovery fallback' }
        $result = & $tui { param($state) Invoke-PrimeTuiVhdxRestore -State $state } $state
        $result.CurrentViewModel.Status | Should -Be 'Failed'
        $result.CurrentViewModel.Lines -join ' ' | Should -Match 'Detecting disks'
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 0 -Exactly
        Should -Invoke -ModuleName Prime.Tui Read-Host -Times 0 -Exactly
    }
}
