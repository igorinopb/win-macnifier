// Tiny launcher: extracts the embedded copy of this repository to a temp
// folder and starts Install.cmd. It does not change what the installer does.
using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;

static class Launcher
{
    [STAThread]
    static int Main()
    {
        string dir = Path.Combine(Path.GetTempPath(), "win-macnifier-" + Guid.NewGuid().ToString("N").Substring(0, 8));
        Directory.CreateDirectory(dir);
        using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"))
        using (ZipArchive z = new ZipArchive(s))
        {
            foreach (ZipArchiveEntry e in z.Entries)
            {
                if (e.FullName.EndsWith("/")) continue;
                string target = Path.GetFullPath(Path.Combine(dir, e.FullName));
                if (!target.StartsWith(dir, StringComparison.OrdinalIgnoreCase)) continue;
                Directory.CreateDirectory(Path.GetDirectoryName(target));
                using (Stream o = File.Create(target)) e.Open().CopyTo(o);
            }
        }
        ProcessStartInfo psi = new ProcessStartInfo(Path.Combine(dir, "Install.cmd"));
        psi.WorkingDirectory = dir;
        psi.UseShellExecute = true;
        Process.Start(psi);
        return 0;
    }
}
