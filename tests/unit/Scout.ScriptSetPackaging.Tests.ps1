#Requires -Version 5.1
Describe 'Script release packaging' {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        Remove-Module Scout.ScriptSetUpdate -Force -ErrorAction SilentlyContinue
        Import-Module (Join-Path $root 'build/Scout.ScriptSetUpdate.psm1') -Force
    }
    AfterEach {
        # Packaging fixtures load copies of the same module name. Do not leave
        # them around to make Pester's later module-scoped mocks ambiguous.
        Remove-Module Scout.ScriptSetUpdate -Force -ErrorAction SilentlyContinue
        Import-Module (Join-Path $root 'build/Scout.ScriptSetUpdate.psm1') -Force
    }
    BeforeEach {
        $repository = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        foreach ($folder in @('build', 'launcher', 'installer')) { [void][IO.Directory]::CreateDirectory((Join-Path $repository $folder)) }
        Copy-Item (Join-Path $root 'build/Scout.ScriptSetUpdate.psm1') (Join-Path $repository 'build')
        Copy-Item (Join-Path $root 'installer/Build-EvacScriptSet.ps1') (Join-Path $repository 'installer')
        Set-Content (Join-Path $repository 'launcher/config.psd1') "@{Platform=@{Version='1.2.1'}}"
        Set-Content (Join-Path $repository 'build/ScriptSet.psd1') "@{MinimumBuilderVersion='1.2.0'}"
        Set-Content (Join-Path $repository 'build/Invoke-ScoutBuild.ps1') '# fixture'
        Set-Content (Join-Path $repository 'build/Scout.BuildValidation.psm1') '# fixture'
        Set-Content (Join-Path $repository 'build/Start-EvacBuilder.ps1') '# shell must never be packaged'
        Set-Content (Join-Path $repository 'LICENSE') 'fixture license'
        Set-Content (Join-Path $repository '.gitignore') "dist/`nwork/"
        & git -C $repository init -b main --quiet
        & git -C $repository -c user.name='EVAC Tests' -c user.email='tests@example.invalid' add .
        & git -C $repository -c user.name='EVAC Tests' -c user.email='tests@example.invalid' commit --quiet -m fixture
        & git -C $repository tag scout-v1.2.1
    }

    It 'packages committed payload files and a verifiable manifest without shell code' {
        $result = & (Join-Path $repository 'installer/Build-EvacScriptSet.ps1')
        $result.Version | Should -Be '1.2.1'
        $release = [pscustomobject]@{Version=$result.Version; Sha256=$result.Sha256}
        $manifest = Get-ScoutScriptArchiveManifest $result.Path $release
        @($manifest.Files.Path) | Should -Contain 'build/Invoke-ScoutBuild.ps1'
        @($manifest.Files.Path) | Should -Not -Contain 'build/Start-EvacBuilder.ps1'
        @($manifest.Files.Path) | Should -Not -Contain 'build/Scout.ScriptSetUpdate.psm1'
        $destination = Join-Path $TestDrive 'extracted-release'
        (Expand-ScoutScriptArchive $result.Path $release $destination).SourceCommit | Should -Be $result.SourceCommit
    }

    It 'refuses dirty sources and untagged branch tips' {
        Set-Content (Join-Path $repository 'LICENSE') 'changed'
        { & (Join-Path $repository 'installer/Build-EvacScriptSet.ps1') } | Should -Throw '*clean committed tree*'
        & git -C $repository restore LICENSE
        & git -C $repository tag -d scout-v1.2.1 | Out-Null
        { & (Join-Path $repository 'installer/Build-EvacScriptSet.ps1') } | Should -Throw
    }

    It 'refuses a tagged feature commit which is not on main' {
        & git -C $repository switch --quiet -c feature/fixture
        Set-Content (Join-Path $repository 'LICENSE') 'feature change'
        & git -C $repository add LICENSE
        & git -C $repository -c user.name='EVAC Tests' -c user.email='tests@example.invalid' commit --quiet -m feature
        & git -C $repository tag -d scout-v1.2.1 | Out-Null
        & git -C $repository tag scout-v1.2.1
        { & (Join-Path $repository 'installer/Build-EvacScriptSet.ps1') } | Should -Throw '*on main*'
    }
}
