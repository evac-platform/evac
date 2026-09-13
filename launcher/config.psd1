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

    Time = @{
        # Dependency-free SNTP is attempted only with a usable network. A
        # validated delta of at most seven days may correct the runtime clock.
        NetworkSynchronizationEnabled = $true
        NetworkTimeServers = @(
            'time.cloudflare.com'
            'time.google.com'
            'time.windows.com'
        )
        NetworkTimeTimeoutMilliseconds = 1500
        ValidationToleranceSeconds = 5
        MaximumAutomaticCorrectionDays = 7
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

        # Driver loading is enabled for ranked, hash-checked offline Driver
        # Store recovery and explicit external-INF fallback.
        DriverLoading = @{
            Enabled = $true
        }

        # Extended diagnostics inventory remains opt-in because it can be
        # slower on some WinPE hardware.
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
