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
        # Dependency-free SNTP validates and corrects runtime UTC after a usable
        # network interface is recovered. Failure warns and does not block work.
        NetworkSynchronizationEnabled = $true
        NetworkTimeServers = @('time.cloudflare.com','time.google.com','time.windows.com')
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

        # Driver loading is enabled so a technician can explicitly load a
        # reviewed INF directory when WinPE lacks NIC or storage support.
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
