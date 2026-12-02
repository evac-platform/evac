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
}
