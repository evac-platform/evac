@{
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
    }
}
