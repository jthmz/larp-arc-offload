using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("Joe Dash Setup")]
[assembly: AssemblyProduct("Joe Dash")]
[assembly: AssemblyDescription("Verified one-click launcher for Joe Dash")]

internal static class JoeDashSetup
{
    private const string EntryPoint = "JoeDash.ps1";
    private static readonly StringComparer Names = StringComparer.OrdinalIgnoreCase;

    [STAThread]
    private static int Main()
    {
        try
        {
            return Run(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                Environment.GetFolderPath(Environment.SpecialFolder.Programs));
        }
        catch (Exception error)
        {
            MessageBox.Show(error.Message, "Joe Dash Setup", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    internal static int Run(string localData, string programs)
    {
        if (String.IsNullOrWhiteSpace(localData) || !Path.IsPathRooted(localData))
            throw new IOException("Your local application data folder is unavailable.");
        var assembly = Assembly.GetExecutingAssembly();
        string version, digest;
        using (var metadata = new StreamReader(assembly.GetManifestResourceStream("JoeDash.Release")))
        {
            version = metadata.ReadLine() ?? "";
            digest = metadata.ReadLine() ?? "";
        }
        if (!Regex.IsMatch(version, @"\A[A-Za-z0-9][A-Za-z0-9._-]{0,39}\z") ||
            !Regex.IsMatch(digest, @"\A[0-9a-f]{64}\z")) throw new InvalidDataException("Invalid Joe Dash release metadata.");

        using (var mutex = new Mutex(false, @"Local\JoeDash-Setup-" + digest))
        {
            try { if (!mutex.WaitOne(0)) return 0; } // Another copy is already starting the dashboard.
            catch (AbandonedMutexException) { /* The previous launcher exited. */ }
            try
            {
                using (var stream = assembly.GetManifestResourceStream("JoeDash.Package.zip"))
                {
                    if (stream == null || Hash(stream) != digest) throw new InvalidDataException("The embedded Joe Dash release failed its SHA-256 check. Download the setup again.");
                    stream.Position = 0;
                    using (var zip = new ZipArchive(stream, ZipArchiveMode.Read))
                    {
                        var files = new Dictionary<string, ZipArchiveEntry>(Names);
                        var directories = new HashSet<string>(Names);
                        Index(zip, files, directories);
                        var home = EnsureDirectory(localData, "JoeDash");
                        var releases = EnsureDirectory(home, "Releases");
                        var release = version + "-" + digest;
                        var cache = Path.Combine(releases, release);
                        // Hold all verified program files read-only until the dashboard exits.
                        // PowerShell loads sibling scripts after creating the child process.
                        var locks = new List<FileStream>();
                        try
                        {
                            if (!Directory.Exists(cache) || !Validate(cache, files, directories, locks))
                            {
                                Close(locks);
                                Publish(releases, cache, files, directories);
                                if (!Validate(cache, files, directories, locks)) throw new IOException("The newly extracted Joe Dash release failed verification.");
                            }
                            InstallShortcut(home, programs, release, assembly.Location);
                            return Launch(cache);
                        }
                        finally { Close(locks); }
                    }
                }
            }
            finally { mutex.ReleaseMutex(); }
        }
    }

    private static string Hash(Stream stream)
    {
        using (var sha = SHA256.Create()) return BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "").ToLowerInvariant();
    }

    private static void Close(List<FileStream> files)
    {
        foreach (var file in files) file.Dispose();
        files.Clear();
    }

    private static void RejectLink(string path)
    {
        if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
            throw new IOException("Joe Dash cannot use a linked file or folder here:\n" + path);
    }

    private static string EnsureDirectory(string parent, string name)
    {
        var path = Path.Combine(parent, name);
        Directory.CreateDirectory(path);
        RejectLink(path);
        return path;
    }

    private static void Index(ZipArchive zip, Dictionary<string, ZipArchiveEntry> files, HashSet<string> directories)
    {
        var entries = new HashSet<string>(Names);
        foreach (var entry in zip.Entries)
        {
            var name = entry.FullName;
            bool directory = name.EndsWith("/", StringComparison.Ordinal);
            int type = (entry.ExternalAttributes >> 16) & 0xf000;
            if ((entry.ExternalAttributes & (int)FileAttributes.ReparsePoint) != 0 ||
                (type != 0 && type != (directory ? 0x4000 : 0x8000))) throw new InvalidDataException("Unsupported ZIP entry type: " + name);
            if (directory) name = name.Substring(0, name.Length - 1);
            var parts = name.Split('/');
            var relative = "";
            for (int i = 0; i < parts.Length; i++)
            {
                var part = parts[i];
                if (part.Length == 0 || part.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0 ||
                    part.EndsWith(".", StringComparison.Ordinal) || part.EndsWith(" ", StringComparison.Ordinal) ||
                    Regex.IsMatch(part, @"\A(?:CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|\z)", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant))
                    throw new InvalidDataException("Invalid ZIP path: " + name);
                relative = Path.Combine(relative, part);
                if (i < parts.Length - 1 || directory)
                {
                    if (files.ContainsKey(relative)) throw new InvalidDataException("ZIP path conflict: " + name);
                    directories.Add(relative);
                }
            }
            if (!entries.Add(relative) || (!directory && directories.Contains(relative))) throw new InvalidDataException("Duplicate ZIP path: " + name);
            if (!directory) files.Add(relative, entry);
        }
        if (!files.ContainsKey(EntryPoint)) throw new InvalidDataException("JoeDash.ps1 is missing from the release package.");
    }

    private static bool Validate(string root, Dictionary<string, ZipArchiveEntry> files, HashSet<string> directories, List<FileStream> locks)
    {
        RejectLink(root);
        var pending = new Stack<DirectoryInfo>();
        pending.Push(new DirectoryInfo(root));
        int checkedFiles = 0, checkedDirectories = 0;
        while (pending.Count > 0)
        {
            foreach (var item in pending.Pop().GetFileSystemInfos())
            {
                RejectLink(item.FullName);
                var relative = item.FullName.Substring(root.Length + 1);
                var directory = item as DirectoryInfo;
                if (directory != null)
                {
                    if (!directories.Contains(relative)) return false;
                    checkedDirectories++;
                    pending.Push(directory);
                    continue;
                }
                ZipArchiveEntry expected;
                if (!files.TryGetValue(relative, out expected)) return false;
                var actual = new FileStream(item.FullName, FileMode.Open, FileAccess.Read, FileShare.Read);
                locks.Add(actual);
                if (actual.Length != expected.Length) return false;
                using (var original = expected.Open()) if (Hash(actual) != Hash(original)) return false;
                checkedFiles++;
            }
        }
        return checkedFiles == files.Count && checkedDirectories == directories.Count;
    }

    private static void Publish(string releases, string cache, Dictionary<string, ZipArchiveEntry> files, HashSet<string> directories)
    {
        var stage = EnsureDirectory(releases, ".stage-" + Guid.NewGuid().ToString("N"));
        try
        {
            foreach (var directory in directories) Directory.CreateDirectory(Path.Combine(stage, directory));
            foreach (var pair in files)
            {
                var path = Path.Combine(stage, pair.Key);
                using (var output = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                using (var input = pair.Value.Open()) input.CopyTo(output);
            }
            if (Directory.Exists(cache))
            {
                RejectLink(cache);
                // Preserve unexpected or edited files for the user instead of deleting them.
                Directory.Move(cache, Path.Combine(releases, ".preserved-" + Guid.NewGuid().ToString("N")));
            }
            Directory.Move(stage, cache);
        }
        finally
        {
            // This unique unpublished directory contains only files extracted above.
            if (Directory.Exists(stage)) { RejectLink(stage); Directory.Delete(stage, true); }
        }
    }

    private const string ShortcutDescription = "Joe Dash verified community launcher";

    private static void InstallShortcut(string home, string programs, string release, string ownExe)
    {
        if (String.IsNullOrEmpty(programs) || !Path.IsPathRooted(programs))
            throw new IOException("Your Start menu Programs folder is unavailable.");
        Directory.CreateDirectory(programs);
        var launchers = EnsureDirectory(home, "Launchers");
        var folder = EnsureDirectory(launchers, release);
        var target = Path.Combine(folder, "JoeDash.exe");
        using (var original = File.Open(ownExe, FileMode.Open, FileAccess.Read, FileShare.Read))
        {
            var expected = Hash(original);
            bool matching = false;
            if (File.Exists(target))
            {
                RejectLink(target);
                using (var previous = File.OpenRead(target)) matching = Hash(previous) == expected;
            }
            if (!matching)
            {
                var temp = Path.Combine(folder, ".stage-" + Guid.NewGuid().ToString("N"));
                try
                {
                    original.Position = 0;
                    using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                        original.CopyTo(file);
                    using (var file = File.OpenRead(temp))
                        if (Hash(file) != expected) throw new IOException("The Start menu launcher's copied bytes failed verification.");
                    if (File.Exists(target)) File.Replace(temp, target, Path.Combine(folder, ".preserved-" + Guid.NewGuid().ToString("N")));
                    else File.Move(temp, target);
                }
                finally { if (File.Exists(temp)) File.Delete(temp); }
            }
        }

        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell", true));
        try
        {
            foreach (var name in new[] { "Joe Dash.lnk", "Joe Dash (Community).lnk" })
            {
                var link = Path.Combine(programs, name);
                bool owned = false;
                if (File.Exists(link))
                {
                    RejectLink(link);
                    dynamic existing = shell.CreateShortcut(link);
                    try
                    {
                        string old = existing.TargetPath;
                        owned = (string)existing.Description == ShortcutDescription && !String.IsNullOrEmpty(old) &&
                            Names.Equals(Path.GetFileName(old), "JoeDash.exe") &&
                            Names.Equals(Path.GetDirectoryName(Path.GetDirectoryName(old)), launchers);
                        if (owned && Names.Equals(old, target) && String.IsNullOrEmpty((string)existing.Arguments) &&
                            Names.Equals((string)existing.WorkingDirectory, folder)) return;
                    }
                    finally { Marshal.FinalReleaseComObject(existing); }
                    if (!owned) continue;
                }
                var scratch = Path.Combine(programs, ".JoeDash-" + Guid.NewGuid().ToString("N") + ".lnk");
                try
                {
                    dynamic shortcut = shell.CreateShortcut(scratch);
                    try
                    {
                        shortcut.TargetPath = target;
                        shortcut.WorkingDirectory = folder;
                        shortcut.Description = ShortcutDescription;
                        shortcut.IconLocation = target + ",0";
                        shortcut.Save();
                    }
                    finally { Marshal.FinalReleaseComObject(shortcut); }
                    if (owned) File.Replace(scratch, link, null);
                    else File.Move(scratch, link);
                    return;
                }
                finally { if (File.Exists(scratch)) File.Delete(scratch); }
            }
        }
        finally { Marshal.FinalReleaseComObject(shell); }
    }

    private static int Launch(string cache)
    {
        var ps = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        var start = new ProcessStartInfo(ps, "-NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File \"" + Path.Combine(cache, EntryPoint) + "\"");
        start.WorkingDirectory = cache;
        start.UseShellExecute = false;
        // Let Windows PowerShell 5.1 discover its own inbox modules when launched from PowerShell 7.
        start.EnvironmentVariables.Remove("PSModulePath");
        start.CreateNoWindow = true;
        start.RedirectStandardError = true;
        using (var child = Process.Start(start))
        {
            var error = child.StandardError.ReadToEnd().Trim();
            child.WaitForExit();
            if (child.ExitCode == 0 || child.ExitCode == 1223) return 0;
            if (error.Length > 1600) error = error.Substring(error.Length - 1600);
            throw new IOException("Joe Dash exited with code " + child.ExitCode + ".\n" + error);
        }
    }
}
