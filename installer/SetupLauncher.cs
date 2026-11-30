using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Windows.Forms;

internal static class SetupLauncher
{
    static string Quote(string text) { return "\"" + text.Replace("\"", "\\\"").TrimEnd('\\') + "\""; }
    [STAThread]
    static int Main(string[] args)
    {
        try
        {
            bool apply = args.Length == 2 && args[0] == "--apply";
            if (args.Length != 0 && !apply) throw new ArgumentException("Invalid setup arguments.");
            if (apply && !new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator))
                throw new InvalidOperationException("Administrator approval is required to install.");
            string parent = apply ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "EVAC Setup")
                                  : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "EVAC", "Setup");
            string root = Path.Combine(parent, Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(parent);
            if (apply)
            {
                if ((File.GetAttributes(parent) & FileAttributes.ReparsePoint) != 0) throw new IOException("Invalid setup staging folder.");
                DirectorySecurity acl = new DirectorySecurity();
                acl.SetAccessRuleProtection(true, false);
                foreach (WellKnownSidType sid in new[] { WellKnownSidType.BuiltinAdministratorsSid, WellKnownSidType.LocalSystemSid })
                    acl.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(sid, null), FileSystemRights.FullControl,
                        InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
                Directory.CreateDirectory(root, acl);
            }
            else Directory.CreateDirectory(root);
            using (Stream data = Assembly.GetExecutingAssembly().GetManifestResourceStream("SetupPayload"))
            using (ZipArchive zip = new ZipArchive(data, ZipArchiveMode.Read))
            {
                foreach (ZipArchiveEntry entry in zip.Entries)
                {
                    string destination = Path.GetFullPath(Path.Combine(root, entry.FullName));
                    if (!destination.StartsWith(root + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)) throw new IOException("Invalid setup payload path.");
                    Directory.CreateDirectory(Path.GetDirectoryName(destination));
                    entry.ExtractToFile(destination);
                }
            }
            string script = Path.Combine(root, apply ? "Invoke-EvacSetup.ps1" : "Start-EvacSetup.ps1");
            string arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File " + Quote(script) + " -PayloadRoot " + Quote(root);
            arguments += apply ? " -SessionRoot " + Quote(Path.GetFullPath(args[1])) : " -LauncherPath " + Quote(Assembly.GetExecutingAssembly().Location);
            ProcessStartInfo start = new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "WindowsPowerShell", "v1.0", "powershell.exe"), arguments);
            start.UseShellExecute = false; start.CreateNoWindow = true;
            if (apply)
            {
                // Elevated setup uses Windows tooling and machine modules,
                // independently of the caller's per-user environment overrides.
                start.EnvironmentVariables["SystemRoot"] = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
                start.EnvironmentVariables["windir"] = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
                start.EnvironmentVariables["PATH"] = Environment.GetFolderPath(Environment.SpecialFolder.System) + ";" + Environment.GetFolderPath(Environment.SpecialFolder.Windows) + ";" + Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "Wbem");
                start.EnvironmentVariables["PSModulePath"] = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "WindowsPowerShell", "v1.0", "Modules");
            }
            using (Process process = Process.Start(start)) { process.WaitForExit(); return process.ExitCode; }
        }
        catch (Exception error) { MessageBox.Show(error.Message, "EVAC Setup", MessageBoxButtons.OK, MessageBoxIcon.Error); return 1; }
    }
}
