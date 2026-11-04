#Requires -Version 5.1
Describe 'Build baseline with additional declared components' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../../build/Recovery.ImageBuild.psm1') -Force
    }
    It 'accepts appended required packages but still rejects missing baseline language packages' {
        & (Get-Module Recovery.ImageBuild) {
            $required=@('WinPE-WMI','WinPE-NetFX','WinPE-Scripting','WinPE-PowerShell','WinPE-DismCmdlets','WinPE-StorageWMI')
            $components=@(foreach($name in $required+@('WinPE-SecureStartup')) {
                [pscustomobject]@{IsProfileComponent=$true;IsRequired=$true;ProfileName=$name}
                [pscustomobject]@{IsProfileComponent=$true;IsRequired=$true;ProfileName=($name+'-en-US')}
            })
            $plan=[pscustomobject]@{BuildProfile=[pscustomobject]@{RequiredComponents=$required;Language='en-US'};OptionalComponents=$components}
            {Assert-RecoveryPowerShellBaselinePlan $plan} | Should -Not -Throw
            $plan.OptionalComponents=@($components | Where-Object ProfileName -ne 'WinPE-PowerShell-en-US')
            {Assert-RecoveryPowerShellBaselinePlan $plan} | Should -Throw '*baseline*'
        }
    }
}
