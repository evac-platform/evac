#Requires -Version 5.1

Describe 'Qualification VM broker guardrails' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $serverPath = Join-Path $root 'broker/VM/Invoke-CodexQualificationVMBroker.ps1'
        $clientPath = Join-Path $root 'broker/VM/Client/Invoke-ElevatedQualificationVM.ps1'
        $installerPath = Join-Path $root 'broker/VM/Install-CodexQualificationVMBroker.ps1'
        $tokens = $null
        $parseErrors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile(
            $serverPath, [ref]$tokens, [ref]$parseErrors)
        if ($parseErrors.Count -gt 0) { throw 'Broker server did not parse.' }
        foreach ($name in @('Wait-CimJobResult', 'Resolve-VolumeRelativePath')) {
            $definition = @($ast.FindAll({
                param($node)
                $node -is [Management.Automation.Language.FunctionDefinitionAst] -and
                    $node.Name -eq $name
            }, $true))
            if ($definition.Count -ne 1) { throw "Expected one $name function." }
            Invoke-Expression $definition[0].Extent.Text
        }
    }

    It 'grants the technician read and execute access to the scheduled task' {
        $installer = [IO.File]::ReadAllText($installerPath)
        $installer | Should -Match 'SetSecurityDescriptor'
        $installer | Should -Match 'GRGX'
        $installer | Should -Match '\$technicianSid\.Value'
    }

    It 'exposes a fixed-slot qualification log export with mandatory restoration' {
        $server = [IO.File]::ReadAllText($serverPath)
        $client = [IO.File]::ReadAllText($clientPath)
        $server | Should -Match "'Export-QualificationLogFiles'"
        $client | Should -Match "'Export-QualificationLogFiles'"
        $server | Should -Match 'ControllerLocation 2'
        $server | Should -Match '(?s)finally\s*\{.*Dismount-VHD.*finally\s*\{.*Add-VMHardDiskDrive'
        $server | Should -Match "DriveLetter -match '\^\[A-Za-z\]\$'"
    }

    It 'accepts the actual CIM method result shape and rejects a failed return code' {
        { Wait-CimJobResult -InvokeResult ([pscustomobject]@{ ReturnValue = 0 }) } |
            Should -Not -Throw
        { Wait-CimJobResult -InvokeResult ([pscustomobject]@{ ReturnValue = 32775 }) } |
            Should -Throw '*32775*'
    }

    It 'rejects parent traversal and alternate data streams within a mounted volume' {
        $volumeRoot = Join-Path $TestDrive 'volume'
        New-Item -ItemType Directory -Path $volumeRoot | Out-Null
        { Resolve-VolumeRelativePath -VolumeRoot $volumeRoot -RelativePath '..\outside.txt' } |
            Should -Throw '*parent-directory*'
        { Resolve-VolumeRelativePath -VolumeRoot $volumeRoot -RelativePath 'log.txt:secret' } |
            Should -Throw '*alternate data stream*'
    }

    It 'rejects client parameters that do not belong to the requested operation' {
        { & $clientPath -Operation Get-VM -IsoPath 'C:\unwanted.iso' } |
            Should -Throw '*does not accept -IsoPath*'
    }
}
