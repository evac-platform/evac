// MSI-owned bootstrap: no installed/writable script path is executed as SYSTEM.
using System;
using System.IO;
using System.Reflection;
using System.Management.Automation;
using System.Security.AccessControl;
using System.Security.Principal;

internal static class DataRootInitializer
{
    private static int Main()
    {
        string compilerDirectory = null;
        try
        {
            // Add-Type must not compile predictable sibling files in shared TEMP.
            // The SYSTEM custom action uses the protected Windows Installer cache;
            // ordinary-user bootstrap tests use their private application data.
            var user = WindowsIdentity.GetCurrent().User;
            var parent = user.Value == "S-1-5-18"
                ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "Installer")
                : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"EVAC\InstallerScratch");
            var acl = new DirectorySecurity();
            acl.SetAccessRuleProtection(true, false);
            foreach (var sid in new [] { "S-1-5-18", "S-1-5-32-544", user.Value })
                acl.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(sid), FileSystemRights.FullControl,
                    InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
            Directory.CreateDirectory(parent);
            compilerDirectory = Path.Combine(parent, "EVAC-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(compilerDirectory, acl);
            Environment.SetEnvironmentVariable("TEMP", compilerDirectory);
            Environment.SetEnvironmentVariable("TMP", compilerDirectory);
            // Do not discover modules from the installing user's writable paths.
            Environment.SetEnvironmentVariable("PSModulePath", Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.System),
                @"WindowsPowerShell\v1.0\Modules"));
            string source;
            using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("Evac.ScriptStore.Source"))
            using (var reader = new StreamReader(stream)) source = reader.ReadToEnd();
            using (var shell = PowerShell.Create())
            {
                shell.AddScript("$ErrorActionPreference='Stop'; $module=New-Module -Name EvacDataRootInitializer -ScriptBlock ([scriptblock]::Create($args[0])); Import-Module $module; Initialize-ScoutScriptStore | Out-Null").AddArgument(source);
                shell.Invoke();
                if (shell.HadErrors)
                {
                    foreach (var error in shell.Streams.Error) Console.Error.WriteLine(error.ToString());
                    return 1;
                }
            }
            return 0;
        }
        catch (Exception error) { Console.Error.WriteLine(error.Message); return 1; }
        finally
        {
            if (compilerDirectory != null)
            {
                try { Directory.Delete(compilerDirectory, true); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }
    }
}
