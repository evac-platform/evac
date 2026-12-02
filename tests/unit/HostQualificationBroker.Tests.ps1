#Requires -Version 5.1

Describe 'Host qualification broker guardrails' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $hostRoot = Join-Path $root 'broker/Host'
        $script:serverPath = Join-Path $hostRoot 'Invoke-EvacHostQualificationBroker.ps1'
        $script:installerPath = Join-Path $hostRoot 'Install-EvacHostQualificationBroker.ps1'
        $script:clientPath = Join-Path $hostRoot 'Client/Invoke-ElevatedHostQualification.ps1'
        $script:payloadPath = Join-Path $hostRoot 'Invoke-VhdxReaderQualification.ps1'
        $script:repositoryRoot = $root.Path
        foreach ($path in @($serverPath, $installerPath, $clientPath, $payloadPath)) {
            $tokens = $null; $errors = $null
            [void][Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
            if ($errors.Count -gt 0) { throw "Did not parse: $path" }
        }
        $ast = [Management.Automation.Language.Parser]::ParseFile($serverPath, [ref]$null, [ref]$null)
        $AllowedOperations = @('Test-VhdxReader')
        $AllowedRequestProperties = @('Id', 'Operation', 'CreatedAt')
        foreach ($name in @('Assert-HostRequestShape', 'Test-HostPayloadIntegrity', 'Read-HostBrokerRequest', 'Protect-ClaimedRequest', 'Get-NextHostRequest')) {
            $definition = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true))
            if ($definition.Count -ne 1) { throw "Expected one $name function." }
            Invoke-Expression $definition[0].Extent.Text
        }
        function New-Request([hashtable]$Override = @{}) {
            $id = [guid]::NewGuid().ToString('D')
            $request = [ordered]@{ Id = $id; Operation = 'Test-VhdxReader'; CreatedAt = [DateTimeOffset]::UtcNow.ToString('o') }
            foreach ($key in $Override.Keys) { if ($null -eq $Override[$key]) { $request.Remove($key) } else { $request[$key] = $Override[$key] } }
            [pscustomobject]@{ Request = [pscustomobject]$request; Id = $id }
        }
    }

    Context 'request validation' {
        It 'accepts the one fixed operation' {
            $r = New-Request
            Assert-HostRequestShape -Request $r.Request -FileRequestId $r.Id | Should -Be 'Test-VhdxReader'
        }
        It 'rejects any caller-supplied script, path, disk or other property' {
            foreach ($extra in @('Script', 'Path', 'DiskNumber', 'ImagePath', 'Command', 'FileName')) {
                $r = New-Request @{ $extra = 'x' }
                { Assert-HostRequestShape -Request $r.Request -FileRequestId $r.Id } | Should -Throw "*'$extra' is not accepted*"
            }
        }
        It 'rejects missing properties, other operations, id mismatch and stale or future requests' {
            $r = New-Request @{ CreatedAt = $null }; { Assert-HostRequestShape -Request $r.Request -FileRequestId $r.Id } | Should -Throw '*missing*'
            foreach ($operation in @('Restore-Vhdx', 'Start-VM', 'test-vhdxreader', 'Test-VhdxReader ')) {
                $r = New-Request @{ Operation = $operation }; { Assert-HostRequestShape -Request $r.Request -FileRequestId $r.Id } | Should -Throw '*not allowlisted*'
            }
            $r = New-Request; { Assert-HostRequestShape -Request $r.Request -FileRequestId ([guid]::NewGuid().ToString('D')) } | Should -Throw '*does not match*'
            $r = New-Request @{ CreatedAt = [DateTimeOffset]::UtcNow.AddHours(-2).ToString('o') }; { Assert-HostRequestShape -Request $r.Request -FileRequestId $r.Id } | Should -Throw '*stale*'
            $r = New-Request @{ CreatedAt = [DateTimeOffset]::UtcNow.AddHours(2).ToString('o') }; { Assert-HostRequestShape -Request $r.Request -FileRequestId $r.Id } | Should -Throw '*future*'
        }
    }

    Context 'queued file custody' -Skip:($env:OS -ne 'Windows_NT') {
        BeforeAll {
            . (Join-Path $script:repositoryRoot 'broker/Host/HostBrokerProtection.ps1')
        }
        It 'rejects linked requests before changing any file ACL' {
            Mock Open-HostBrokerEntry {throw 'Request is a reparse point or hard link'}
            Mock Protect-ClaimedRequest {throw 'Must not change a linked file ACL'}
            {Read-HostBrokerRequest -Path (Join-Path $TestDrive 'linked.request.json')} | Should -Throw '*hard link*'
            Should -Invoke Protect-ClaimedRequest -Times 0
        }
        It 'refuses a request with an existing writer before changing its ACL' {
            $requestPath=Join-Path $TestDrive 'held.request.json';[IO.File]::WriteAllText($requestPath,'{}')
            Mock Protect-ClaimedRequest {throw 'Must not change a file held by a writer'}
            $writer=[IO.File]::Open($requestPath,[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::ReadWrite)
            try{{Read-HostBrokerRequest -Path $requestPath} | Should -Throw;Should -Invoke Protect-ClaimedRequest -Times 0}finally{$writer.Dispose()}
        }
    }
    It 'does not repeatedly select a failed or replayed filename during one drain' {
        $entry=[pscustomobject]@{Name='fixture.request.json';Attributes=[IO.FileAttributes]::Normal;CreationTimeUtc=[DateTime]::UtcNow}
        Mock Get-ChildItem {$entry}
        $attempted=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        (Get-NextHostRequest -Root $TestDrive -Attempted $attempted).Name | Should -Be $entry.Name
        [void]$attempted.Add($entry.Name.ToUpperInvariant())
        Get-NextHostRequest -Root $TestDrive -Attempted $attempted | Should -BeNullOrEmpty
    }
    Context 'payload integrity' {
        BeforeEach {
            $script:payload = Join-Path $TestDrive ('payload-' + [guid]::NewGuid().ToString('N'))
            [void](New-Item -ItemType Directory -Path $script:payload)
            'a' | Set-Content (Join-Path $script:payload 'one.cs'); 'b' | Set-Content (Join-Path $script:payload 'two.ps1')
            $files = Get-ChildItem $script:payload -File | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Sha256 = (Get-FileHash $_.FullName).Hash.ToLowerInvariant() } }
            ([ordered]@{ SchemaVersion = 1; Files = @($files) } | ConvertTo-Json -Depth 4) | Set-Content (Join-Path $script:payload 'payload.manifest.json')
        }
        It 'passes an intact payload' { { Test-HostPayloadIntegrity -Root $script:payload } | Should -Not -Throw }
        It 'rejects a modified file' { 'tampered' | Set-Content (Join-Path $script:payload 'one.cs'); { Test-HostPayloadIntegrity -Root $script:payload } | Should -Throw '*changed*' }
        It 'rejects an extra file' { 'x' | Set-Content (Join-Path $script:payload 'extra.ps1'); { Test-HostPayloadIntegrity -Root $script:payload } | Should -Throw '*differs*' }
        It 'rejects a removed file' { Remove-Item (Join-Path $script:payload 'two.ps1'); { Test-HostPayloadIntegrity -Root $script:payload } | Should -Throw '*differs*' }
        It 'rejects a nested folder' { [void](New-Item -ItemType Directory -Path (Join-Path $script:payload 'sub')); { Test-HostPayloadIntegrity -Root $script:payload } | Should -Throw '*folders*' }
    }

    Context 'privilege boundary' {
        It 'never touches physical disks or restores, in any broker file' {
            foreach ($path in @($serverPath, $installerPath, $clientPath, $payloadPath)) {
                # Code only: strip block and line comments, which name the DISM broker.
                $text = [regex]::Replace([IO.File]::ReadAllText($path), '(?s)<#.*?#>', '')
                $text = ($text -split "`r?`n" | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
                $text | Should -Not -Match '(?i)PhysicalDrive|Get-Disk|Set-Disk|Clear-Disk|Initialize-Disk|Invoke-PrimeVhdxRestore|OpenTarget|Invoke-Expression|\biex\b|\bdism(\.exe)?\b'
            }
        }
        It 'is independent of the DISM and qualification-VM brokers' {
            $installer = [IO.File]::ReadAllText($installerPath)
            $installer | Should -Match 'EvacHostQualification'
            $installer | Should -Match "EVAC Host Qualification Broker"
            $installer | Should -Not -Match 'EvacQualificationVM|EVAC Qualification VM Broker|ScoutElevation'
        }
        It 'client accepts no script, path or disk parameters' {
            $ast = [Management.Automation.Language.Parser]::ParseFile($clientPath, [ref]$null, [ref]$null)
            @($ast.ParamBlock.Parameters.Name.VariablePath.UserPath) | Should -Be @('Operation', 'TimeoutSeconds')
        }
        It 'payload compiles exactly the sources the installer deploys and the reader test uses' {
            $installer = [IO.File]::ReadAllText($installerPath); $payload = [IO.File]::ReadAllText($payloadPath)
            foreach ($file in @('VhdxRestoreNative.cs', 'VhdxNative.cs', 'VhdxNtfsAllocation.cs', 'VhdxSparseWriter.cs')) {
                $installer | Should -Match ([regex]::Escape($file)); $payload | Should -Match ([regex]::Escape($file))
                (Get-ChildItem (Join-Path $repositoryRoot 'src') -Recurse -Filter $file).Count | Should -Be 1
            }
        }
    }

    Context 'fixed payload script' -Skip:($env:OS -ne 'Windows_NT') {
        It 'reports only a disposable fixture, never a physical disk, and cleans up' {
            $payloadRoot = Join-Path $TestDrive 'payload'; $work = Join-Path $TestDrive 'work'
            [void](New-Item -ItemType Directory -Path $payloadRoot, $work)
            foreach ($file in @('src/Restore/VhdxRestoreNative.cs', 'src/Capture/VhdxNative.cs', 'src/Capture/VhdxNtfsAllocation.cs', 'src/Capture/VhdxSparseWriter.cs')) { Copy-Item (Join-Path $repositoryRoot $file) $payloadRoot }
            $text = & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $payloadPath -PayloadRoot $payloadRoot -WorkRoot $work
            $result = $text | ConvertFrom-Json
            $result.Test | Should -Be 'Test-VhdxReader'
            $result.TouchedPhysicalDisk | Should -BeFalse
            @(Get-ChildItem $work -Force).Count | Should -Be 0
            $isAdmin = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
            if ($isAdmin) { $result.Passed | Should -BeTrue } else { $result.Passed | Should -BeFalse; ($result.Checks | Where-Object Name -eq 'Fixture').Detail | Should -Match 'administrator' }
        }
    }
}
