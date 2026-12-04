@{
    SchemaId = 'evac.platform-config'
    SchemaVersion = '1.0'

    Platform = @{
        Name    = 'EVAC'
        Version = '1.3.1.3'
        ScoutToolsBar = $true
    }

    Logging = @{
        Enabled = $true

        # Empty for now. The logging module will determine
        # a writable location dynamically when WinPE boots.
        Path = $null

        MinimumLevel = 'Information'
    }

    Time = @{
        # Used only when no single offline Windows installation supplies a zone and
        # the network cannot report one. Priority: offline Windows, then network
        # location, then this default.
        DefaultTimeZoneId = 'Eastern Standard Time'
        # Ask a public IP-location service which time zone this connection is in.
        # Display context only; it never adjusts the clock. The service sees the
        # connection's public IP address and nothing from this machine.
        NetworkTimeZoneLookupEnabled = $true
        NetworkTimeZoneLookupTimeoutMilliseconds = 3000
        NetworkTimeZoneEndpoints = @(
            'https://ipwho.is/?fields=success,timezone'
            'https://ipinfo.io/timezone'
        )
        # Synchronize immediately when boot networking is detected, without a prompt.
        # A validated network response can correct a stale firmware date too.
        NetworkSynchronizationEnabled = $true
        NetworkSynchronizationAttempts = 2
        AllowLargeAutomaticClockCorrection = $true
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
