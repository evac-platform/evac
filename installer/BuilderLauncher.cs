using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;
using System.Windows.Forms;

internal static class BuilderLauncher
{
    private sealed class ErrorTail
    {
        private readonly StringBuilder text = new StringBuilder();
        public void Append(string line)
        {
            if (line == null) return;
            lock (text)
            {
                text.AppendLine(line);
                if (text.Length > 8192) text.Remove(0, text.Length - 8192);
            }
        }
        public override string ToString() { lock (text) { return text.ToString(); } }
    }

    [STAThread]
    private static int Main(string[] args)
    {
        try
        {
            if (args.Length != 0)
                throw new ArgumentException("Builder does not accept launcher arguments. Use the installed EVAC Builder shortcut.");
            string root = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
            string script = Path.Combine(root, "build", "Start-EvacBuilder.ps1");
            if (!File.Exists(script))
                throw new FileNotFoundException("The Builder startup script is missing. Repair or reinstall EVAC Builder.", script);

            string shell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),
                "WindowsPowerShell", "v1.0", "powershell.exe");
            ProcessStartInfo start = new ProcessStartInfo(shell,
                "-NoLogo -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File \"" + script + "\"");
            start.WorkingDirectory = root;
            start.UseShellExecute = false;
            start.CreateNoWindow = true;
            start.RedirectStandardOutput = true;
            start.RedirectStandardError = true;
            // Let Windows PowerShell construct its own module search path,
            // rather than inherit incompatible paths from a PowerShell 7 parent.
            start.EnvironmentVariables.Remove("PSModulePath");
            ErrorTail errors = new ErrorTail();
            using (Process child = new Process())
            {
                child.StartInfo = start;
                // Drain both pipes throughout the UI lifetime. Only a bounded
                // error tail is retained, and only failures are written to disk.
                child.OutputDataReceived += delegate(object sender, DataReceivedEventArgs e) { };
                child.ErrorDataReceived += delegate(object sender, DataReceivedEventArgs e) { errors.Append(e.Data); };
                if (!child.Start()) throw new InvalidOperationException("Windows could not start the Builder.");
                child.BeginOutputReadLine();
                child.BeginErrorReadLine();
                child.WaitForExit();
                int code = child.ExitCode;
                if (code != 0)
                    ShowFailure("Builder stopped with exit code " + code + ".\r\n" + errors.ToString());
                return code;
            }
        }
        catch (Exception error)
        {
            ShowFailure(error.Message);
            return 1;
        }
    }

    private static void ShowFailure(string detail)
    {
        string message = "EVAC Builder could not start or stopped unexpectedly.";
        try
        {
            string folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "EVAC", "Logs");
            Directory.CreateDirectory(folder);
            string log = Path.Combine(folder, "Builder-startup-" + Process.GetCurrentProcess().Id + "-" + Guid.NewGuid().ToString("N") + ".log");
            File.WriteAllText(log, "Launcher: " + Assembly.GetExecutingAssembly().Location + "\r\n" + detail,
                new UTF8Encoding(false));
            message += "\r\n\r\nDetails were saved to:\r\n" + log;
        }
        catch { /* A log failure must not hide the startup error. */ }
        if (detail.Length > 1200) detail = detail.Substring(detail.Length - 1200);
        MessageBox.Show(message + "\r\n\r\n" + detail, "EVAC Builder startup error",
            MessageBoxButtons.OK, MessageBoxIcon.Error);
    }
}
