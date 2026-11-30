@{
    SchemaVersion = '1.1'
    Id = 'winpe-recovery-amd64-26100'
    ProfileVersion = '1.0.0'
    Architecture = 'amd64'
    AdkVersion = '10.1.26100.9457'
    ImageVersionPrefix = '10.0.26100.'
    Language = 'en-US'

    RequiredComponents = @(
        'WinPE-WMI'
        'WinPE-NetFX'
        'WinPE-Scripting'
        'WinPE-PowerShell'
        'WinPE-DismCmdlets'
        'WinPE-StorageWMI'
    )

    OptionalComponents = @(
        @{
            Name = 'WinPE-WMI'
            RelativePath = 'WinPE-WMI.cab'
            PackageNamePattern = '*WinPE-WMI-Package*'
            Language = ''
            DependsOn = @()
        }
        @{
            Name = 'WinPE-WMI-en-US'
            RelativePath = 'en-us\WinPE-WMI_en-us.cab'
            PackageNamePattern = '*WinPE-WMI-Package*'
            Language = 'en-US'
            DependsOn = @('WinPE-WMI')
        }
        @{
            Name = 'WinPE-NetFX'
            RelativePath = 'WinPE-NetFX.cab'
            PackageNamePattern = '*WinPE-NetFx-Package*'
            Language = ''
            DependsOn = @('WinPE-WMI')
        }
        @{
            Name = 'WinPE-NetFX-en-US'
            RelativePath = 'en-us\WinPE-NetFX_en-us.cab'
            PackageNamePattern = '*WinPE-NetFx-Package*'
            Language = 'en-US'
            DependsOn = @('WinPE-NetFX')
        }
        @{
            Name = 'WinPE-Scripting'
            RelativePath = 'WinPE-Scripting.cab'
            PackageNamePattern = '*WinPE-Scripting-Package*'
            Language = ''
            DependsOn = @('WinPE-NetFX')
        }
        @{
            Name = 'WinPE-Scripting-en-US'
            RelativePath = 'en-us\WinPE-Scripting_en-us.cab'
            PackageNamePattern = '*WinPE-Scripting-Package*'
            Language = 'en-US'
            DependsOn = @('WinPE-Scripting')
        }
        @{
            Name = 'WinPE-PowerShell'
            RelativePath = 'WinPE-PowerShell.cab'
            PackageNamePattern = '*WinPE-PowerShell-Package*'
            Language = ''
            DependsOn = @('WinPE-Scripting')
        }
        @{
            Name = 'WinPE-PowerShell-en-US'
            RelativePath = 'en-us\WinPE-PowerShell_en-us.cab'
            PackageNamePattern = '*WinPE-PowerShell-Package*'
            Language = 'en-US'
            DependsOn = @('WinPE-PowerShell')
        }
        @{
            Name = 'WinPE-DismCmdlets'
            RelativePath = 'WinPE-DismCmdlets.cab'
            PackageNamePattern = '*WinPE-DismCmdlets-Package*'
            Language = ''
            DependsOn = @('WinPE-PowerShell')
        }
        @{
            Name = 'WinPE-DismCmdlets-en-US'
            RelativePath = 'en-us\WinPE-DismCmdlets_en-us.cab'
            PackageNamePattern = '*WinPE-DismCmdlets-Package*'
            Language = 'en-US'
            DependsOn = @('WinPE-DismCmdlets')
        }
        @{
            Name = 'WinPE-StorageWMI'
            RelativePath = 'WinPE-StorageWMI.cab'
            PackageNamePattern = '*WinPE-StorageWMI-Package*'
            Language = ''
            DependsOn = @('WinPE-PowerShell')
        }
        @{
            Name = 'WinPE-StorageWMI-en-US'
            RelativePath = 'en-us\WinPE-StorageWMI_en-us.cab'
            PackageNamePattern = '*WinPE-StorageWMI-Package*'
            Language = 'en-US'
            DependsOn = @('WinPE-StorageWMI')
        }
        @{
            Name = 'WinPE-SecureStartup'
            RelativePath = 'WinPE-SecureStartup.cab'
            PackageNamePattern = '*WinPE-SecureStartup-Package*'
            Language = ''
            DependsOn = @('WinPE-WMI')
        }
        @{
            Name = 'WinPE-SecureStartup-en-US'
            RelativePath = 'en-us\WinPE-SecureStartup_en-us.cab'
            PackageNamePattern = '*WinPE-SecureStartup-Package*'
            Language = 'en-US'
            DependsOn = @('WinPE-SecureStartup')
        }
    )
}
