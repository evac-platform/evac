// SPDX-License-Identifier: GPL-3.0-or-later
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text.RegularExpressions;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Evac.Winre {
    // No command line, scripts, plugins, environment overrides or request files.
    // Fail closed on unsupported recovery layouts and ACLs. Never repair host ACLs.
    public static class SourceBroker {
        sealed class UnsupportedWinre : Exception { }
        static readonly string[] Trusted = { "S-1-5-18", "S-1-5-32-544",
            "S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464" };
        public static bool TrustedSid(string sid) { return Array.IndexOf(Trusted, sid) >= 0; }
        public static void CheckAcl(FileSystemSecurity acl, bool ancestor) {
            if(new RawSecurityDescriptor(acl.GetSecurityDescriptorBinaryForm(),0).DiscretionaryAcl==null)
                throw new IOException("Null privileged DACL refused.");
            if (!TrustedSid(acl.GetOwner(typeof(SecurityIdentifier)).Value))
                throw new IOException("Untrusted owner; source preparation refused.");
            FileSystemRights changes = FileSystemRights.Write | FileSystemRights.Delete |
                FileSystemRights.DeleteSubdirectoriesAndFiles | FileSystemRights.ChangePermissions |
                FileSystemRights.TakeOwnership;
            // Ancestors may permit creating unrelated siblings, but never replacing
            // the protected child. Target directories/files may not permit any writes.
            if (ancestor) changes &= ~(FileSystemRights.WriteData | FileSystemRights.AppendData);
            foreach (FileSystemAccessRule rule in acl.GetAccessRules(true, true, typeof(SecurityIdentifier))) {
                if (rule.AccessControlType == AccessControlType.Allow &&
                    (rule.PropagationFlags & PropagationFlags.InheritOnly) == 0 &&
                    (rule.FileSystemRights & changes) != 0 && !TrustedSid(rule.IdentityReference.Value))
                    throw new IOException("User-writable privileged path; source preparation refused.");
            }
        }
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern SafeFileHandle CreateFile(string path, uint access, uint share, IntPtr security,
            uint creation, uint flags, IntPtr template);
        [StructLayout(LayoutKind.Sequential)] struct Info {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME Creation, Access, Write;
            public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
        }
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool GetFileInformationByHandle(SafeFileHandle handle, out Info info);
        [DllImport("advapi32.dll", SetLastError=true)]
        static extern uint GetSecurityInfo(SafeFileHandle handle, int type, uint information,
            out IntPtr owner, out IntPtr group, out IntPtr dacl, out IntPtr sacl, out IntPtr descriptor);
        [DllImport("advapi32.dll")] static extern uint GetSecurityDescriptorLength(IntPtr descriptor);
        [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr memory);
        internal static bool AllowsFileLinks(string path, uint links, string owner) {
            if (links == 1) return true;
            // Windows component servicing hard-links this exact system binary.
            // Every caller still pins it and verifies reparse, owner and DACL.
            return links > 1 && String.Equals(owner, Trusted[2], StringComparison.Ordinal) &&
                String.Equals(path, Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "reagentc.exe"),
                    StringComparison.OrdinalIgnoreCase);
        }
        static SafeFileHandle Guard(string path, bool directory, bool ancestor, List<IDisposable> held) {
            // Pin directory identity without delete sharing while allowing
            // protected child creation. Files also deny write sharing.
            var handle = CreateFile(path, 0x80000000, directory ? 3u : 1u, IntPtr.Zero, 3, 0x02200000, IntPtr.Zero);
            held.Add(handle);
            Info info;
            if (handle.IsInvalid || !GetFileInformationByHandle(handle, out info) ||
                (info.Attributes & 0x400) != 0 || ((info.Attributes & 0x10) != 0) != directory) throw new IOException("Redirected or unavailable privileged path.");
            // Read the ACL from the pinned object, including hidden recovery
            // partitions. Do not send GLOBALROOT paths through .NET Framework's
            // legacy path normalizer, or re-resolve an ACL by filename.
            IntPtr owner,group,dacl,sacl,descriptor;
            if(GetSecurityInfo(handle,1,5,out owner,out group,out dacl,out sacl,out descriptor)!=0)
                throw new IOException("Privileged ACL inspection failed.");
            try {
                if(dacl==IntPtr.Zero) throw new IOException("Null privileged DACL refused.");
                byte[] bytes=new byte[GetSecurityDescriptorLength(descriptor)];
                Marshal.Copy(descriptor,bytes,0,bytes.Length);
                FileSystemSecurity acl=directory ? (FileSystemSecurity)new DirectorySecurity() : new FileSecurity();
                acl.SetSecurityDescriptorBinaryForm(bytes);
                CheckAcl(acl,ancestor);
                if (!directory && !AllowsFileLinks(path, info.Links, acl.GetOwner(typeof(SecurityIdentifier)).Value))
                    throw new IOException("Multiple links on a privileged non-serviced file refused.");
            } finally { LocalFree(descriptor); }
            return handle;
        }
        static void GuardTree(string path, bool directory, List<IDisposable> held) {
            string root = Path.GetPathRoot(path);
            if (root.Length != 3 || new DriveInfo(root).DriveType != DriveType.Fixed)
                throw new IOException("A local fixed volume is required.");
            Guard(root, true, true, held);
            string current = root;
            string[] parts = path.Substring(root.Length).Split('\\');
            for (int i=0; i<parts.Length; i++) {
                current = Path.Combine(current, parts[i]);
                Guard(current, i < parts.Length-1 || directory, i < parts.Length-1, held);
            }
        }
        public static string RegisteredLocation(string text) {
            var matches = Regex.Matches(text, @"^[^\r\n]*?:[ \t]*(\\\\\?\\GLOBALROOT\\device\\harddisk\d+\\partition\d+\\(?:[A-Za-z0-9_-]+\\)*[A-Za-z0-9_-]+)[ \t]*\r?$", RegexOptions.IgnoreCase | RegexOptions.Multiline);
            if (matches.Count != 1) throw new UnsupportedWinre();
            return matches[0].Groups[1].Value;
        }
        static SafeFileHandle OpenRegistered(List<IDisposable> held, ref int phase) {
            phase=11;
            string system = Environment.GetFolderPath(Environment.SpecialFolder.System);
            string reagent = Path.Combine(system, "reagentc.exe");
            if(!File.Exists(reagent) || !File.Exists(Path.Combine(system,@"Recovery\ReAgent.xml")))
                throw new UnsupportedWinre();
            GuardTree(reagent, false, held);
            Guard(system,true,false,held);
            // Guard registration as well as the trusted native reader. No /enable,
            // /setreimage or other host recovery configuration command exists here.
            GuardTree(Path.Combine(system, @"Recovery\ReAgent.xml"), false, held);
            var start = new ProcessStartInfo(reagent, "/info");
            start.UseShellExecute=false; start.CreateNoWindow=true;
            start.RedirectStandardOutput=true; start.RedirectStandardError=true;
            start.WorkingDirectory=system;
            string text;
            using (var process = Process.Start(start)) {
                var output=process.StandardOutput.ReadToEndAsync();
                var error=process.StandardError.ReadToEndAsync();
                if (!process.WaitForExit(30000)) { process.Kill(); throw new UnsupportedWinre(); }
                text=output.Result;
                if(process.ExitCode!=0) throw new UnsupportedWinre();
                // Observe/drain errors without recording machine information.
                string ignored=error.Result;
            }
            string location=RegisteredLocation(text);
            phase=12;
            // Only native harddisk/partition device names from trusted reagentc.
            // Inspect and pin every component without following reparse points.
            var match=Regex.Match(location, @"^(\\\\\?\\GLOBALROOT\\device\\harddisk\d+\\partition\d+)(.*)$", RegexOptions.IgnoreCase);
            string current=match.Groups[1].Value;
            Guard(current+"\\", true, true, held);
            foreach(string part in match.Groups[2].Value.TrimStart('\\').Split('\\')) {
                current += "\\"+part; Guard(current,true,false,held);
            }
            string source=location+@"\winre.wim";
            return Guard(source,false,false,held);
        }
        internal static string ProvisionedInputDirectory() {
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
                @"EVAC\WinreInput");
        }
        static SafeFileHandle TryOpenProvisioned(List<IDisposable> held, ref int phase) {
            // This is an administrator-provisioned source, not a user request field.
            // Do not accept a loose WIM, a CLI path, mounted media or Downloads.
            phase=14;
            string directory=ProvisionedInputDirectory();
            try { File.GetAttributes(directory); }
            catch(FileNotFoundException) { return null; }
            catch(DirectoryNotFoundException) { return null; }
            // An existing input directory is explicit opt-in. Missing images,
            // unexpected ACLs and redirected paths fail rather than falling back.
            GuardTree(directory,true,held);
            return Guard(Path.Combine(directory,"source.wim"),false,false,held);
        }
        static void CopyToStage(SafeFileHandle sourceHandle, List<IDisposable> held, string install, ref int phase) {
            phase=13;
            string stage=Path.Combine(install,"WinreSource");
            if (!Directory.Exists(stage)) {
                var acl=new DirectorySecurity(); acl.SetAccessRuleProtection(true,false);
                acl.SetOwner(new SecurityIdentifier("S-1-5-32-544"));
                foreach(string sid in new[]{"S-1-5-18","S-1-5-32-544"})
                    acl.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(sid), FileSystemRights.FullControl,
                        InheritanceFlags.ContainerInherit|InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
                acl.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier("S-1-5-32-545"), FileSystemRights.ReadAndExecute,
                    InheritanceFlags.ContainerInherit|InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
                Directory.CreateDirectory(stage,acl);
            }
            Guard(stage,true,false,held);
            string target=Path.Combine(stage,"source.wim");
            if (File.Exists(target)) {
                Guard(target,false,false,held);
                held[held.Count-1].Dispose(); held.RemoveAt(held.Count-1);
            }
            string temp=Path.Combine(stage,Guid.NewGuid().ToString("N")+".tmp");
            try {
                var outputAcl=new FileSecurity(); outputAcl.SetAccessRuleProtection(true,false);
                outputAcl.SetOwner(new SecurityIdentifier("S-1-5-32-544"));
                foreach(string sid in new[]{"S-1-5-18","S-1-5-32-544"})
                    outputAcl.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(sid),FileSystemRights.FullControl,AccessControlType.Allow));
                outputAcl.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier("S-1-5-32-545"),FileSystemRights.ReadAndExecute,AccessControlType.Allow));
                using(var input=new FileStream(sourceHandle,FileAccess.Read))
                using(var output=new FileStream(temp,FileMode.CreateNew,FileSystemRights.Write,FileShare.None,4096,FileOptions.None,outputAcl)) {
                    input.CopyTo(output); output.Flush(true);
                }
                if(File.Exists(target)) {
                    string backup=Path.Combine(stage,Guid.NewGuid().ToString("N")+".replaced");
                    File.Replace(temp,target,backup);
                    File.Delete(backup);
                } else File.Move(temp,target);
            } finally { if(File.Exists(temp)) File.Delete(temp); }
        }
        public static int Main(string[] args) {
            var held=new List<IDisposable>();
            int phase=10;
            try {
                if(args.Length!=0) throw new IOException("This helper accepts no arguments.");
                if(!new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator))
                    throw new IOException("Normal administrator approval is required.");
                string install=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),"EVAC");
                string exe=Path.Combine(install,"EVAC-WinreSource.exe");
                if(!String.Equals(Assembly.GetExecutingAssembly().Location,exe,StringComparison.OrdinalIgnoreCase))
                    throw new IOException("Use the protected MSI-installed source helper.");
                GuardTree(exe,false,held);
                Guard(install,true,false,held);
                if(File.Exists(exe+".config")) throw new IOException("External helper configuration refused.");
                SafeFileHandle source=TryOpenProvisioned(held,ref phase);
                if(source==null) source=OpenRegistered(held,ref phase);
                CopyToStage(source,held,install,ref phase);
                return 0;
            } catch(UnsupportedWinre) { return 2;
            } catch(IOException) { return phase;
            } catch(Exception) {
                // Exit codes are deliberately nonsensitive; no host paths/profile data.
                return phase;
            } finally { for(int i=held.Count-1;i>=0;i--) held[i].Dispose(); }
        }
    }
}
