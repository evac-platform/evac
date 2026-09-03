@{
    SchemaId = 'winpe-recovery.platform-config'
    SchemaVersion = '1.0'

    Platform = @{
        Name    = 'WinPE Recovery Platform'
        Version = '0.1.0'
    }

    Logging = @{
        Enabled = $true

        # Empty for now. The logging module will determine
        # a writable location dynamically when WinPE boots.
        Path = $null

        MinimumLevel = 'Information'
    }

    Modules = @{
        Environment = @{
            Enabled = $true
        }

        Storage = @{
            Enabled = $true
        }

        Networking = @{
            Enabled = $true
        }

        # These inventories may be slower on some WinPE hardware. They are
        # implemented but remain opt-in during bootstrap.
        DriverLoading = @{
            Enabled = $false
        }

        Diagnostics = @{
            Enabled = $false
        }
    }

    PlatformData = @{
        # Selection/discovery is deliberately deferred. Credentials never
        # belong in this file.
        SelectedIdentity = $null
    }
}
