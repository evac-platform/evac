#Requires -Version 5.1
Describe 'VHDX restore command facade' {
    BeforeAll {Import-Module (Join-Path $PSScriptRoot '../../src/Commands/Prime.Commands.psd1') -Force}
    It 'catalogs discovery and planning separately from execution' {
        $catalog=@(Get-PrimeCommandCatalog)
        foreach($name in @('restore.vhdx.images','restore.vhdx.sources','restore.vhdx.targets','restore.vhdx.plan')){($catalog | Where-Object Name -eq $name).IsMutating | Should -BeFalse}
        ($catalog | Where-Object Name -eq 'restore.vhdx.execute').IsMutating | Should -BeTrue
    }
    It 'refuses execution outside WinPE before calling the writer service' {
        InModuleScope Prime.Commands {
            Mock Assert-PrimeCommandContext {}
            Mock Invoke-PrimeVhdxRestore {throw 'Writer must not be invoked'}
            $result=Invoke-PrimeCommand -Name restore.vhdx.execute -Context ([pscustomobject]@{Environment=[pscustomobject]@{IsWinPE=$false}}) -Parameters @{Plan=[pscustomobject]@{};Challenge=[pscustomobject]@{};ConfirmedPlanId=[Guid]::NewGuid();ConfirmationText='Y'}
            $result.Status | Should -Be Failed
            $result.Errors.Message | Should -Match 'WinPE'
            Should -Invoke Invoke-PrimeVhdxRestore -Times 0
        }
    }
    It 'finds only direct capture sets in the standard top-level folder' {
        Import-Module (Join-Path $PSScriptRoot '../../src/Restore/Prime.VhdxRestore.psd1')
        $letter = @('J','K','L','M','N','O','P','Q','R','S','T','U','V','W','Y' |
            Where-Object { -not (Get-PSDrive -Name $_ -ErrorAction SilentlyContinue) })[0]
        $fixture = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'DriveRoot')
        foreach ($name in @('EvacVhdxCaptures\VhdxCapture-published',
                'EvacVhdxCaptures\.vhdx-unpublished.partial',
                'EvacVhdxCaptures\unrelated\nested-set', 'OtherFolder\Elsewhere')) {
            $folder = New-Item -ItemType Directory -Path (Join-Path $fixture.FullName $name)
            Set-Content -LiteralPath (Join-Path $folder.FullName 'capture-set.json') -Value '{}'
        }
        [void](New-PSDrive -Name $letter -PSProvider FileSystem -Root $fixture.FullName -Scope Global -ErrorAction Stop)
        try {
            $root = $letter + ':\'
            $inventory = [pscustomobject]@{ Partitions = @(
                [pscustomobject]@{ AccessPaths = @($root, $root.ToLowerInvariant()) },
                [pscustomobject]@{ AccessPaths = @($root, ($root+'mount\')) }
            ) }
            $sets = @(Prime.VhdxRestore\Get-PrimeVhdxRestoreImages -Inventory $inventory)
            $sets.Count | Should -Be 1
            $sets[0].Name | Should -Be 'VhdxCapture-published'
        }
        finally { Remove-PSDrive -Name $letter -Scope Global }
    }
}
