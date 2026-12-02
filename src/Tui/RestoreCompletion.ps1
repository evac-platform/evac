function Read-PrimeTuiRestoreConfirmation {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Prompt)

    Write-Host 'After verified success: Y = stay in recovery, R = reboot, S = shut down.'
    Write-Host 'Failure or cancellation always stays in recovery. Windows boot is not verified by the restore.'
    $answer=([string](Read-Host ($Prompt+'? Y/R/S; anything else cancels'))).Trim()
    $action=switch($answer.ToLowerInvariant()) {
        {$_ -in @('y','yes')} {'Stay'}
        {$_ -in @('r','reboot')} {'Reboot'}
        {$_ -in @('s','shutdown')} {'Shutdown'}
        default {''}
    }
    [pscustomobject]@{Confirmed=(-not [string]::IsNullOrEmpty($action));CompletionAction=$(if($action){$action}else{'Stay'})}
}

function Set-PrimeTuiRestoreCompletion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$State,
        [ValidateSet('Stay','Reboot','Shutdown')][string]$CompletionAction='Stay',
        [bool]$Verified=$false
    )
    if(-not $Verified -or $CompletionAction -eq 'Stay'){return}
    $environment=Get-PrimeTuiPropertyValue $State.PlatformContext 'Environment' $null
    if((Get-PrimeTuiPropertyValue $environment 'IsWinPE' $false) -ne $true){
        $State.CurrentViewModel.Lines+= 'Automatic reboot/shutdown requires WinPE; staying in recovery.'
        return
    }
    $State.CurrentViewModel.Lines+=('Verified restore complete. Selected completion action: '+$CompletionAction+'.')
    # Queue for the launcher: outer restore finally blocks release custody and
    # the TUI stops its workers before the host performs the power action.
    Set-PrimeTuiStateValue $State 'ExitAction' $CompletionAction
    Set-PrimeTuiStateValue $State 'IsRunning' $false
}
