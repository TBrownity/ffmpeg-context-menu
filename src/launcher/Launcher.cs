// Launcher for the FFmpeg context menu (Windows application without a window).
//
// Explorer starts a separate process for every selected file. This launcher
// puts each call into a queue; whoever gets the action's mutex waits until no
// new calls arrive and then starts exactly one visible PowerShell window for
// all collected files.
//
// Compiled at install time with the csc.exe of the .NET Framework: use C# 5
// language features only (no $-strings, no ?., no =>).
//
// Usage: FFmpegContextMenu.exe -Action <id> [-Folder] <path> [<path> ...]
//        FFmpegContextMenu.exe -Settings   (settings window, no console)

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace FFmpegContextMenu
{
    public sealed class Request
    {
        public string Action;
        public bool Folder;
        public bool Settings;
        public List<string> Paths = new List<string>();
    }

    public static class Launcher
    {
        // How long to wait after the last new call.
        public static int QuietMilliseconds = 1200;
        // Start with whatever was collected after this at the latest.
        public static int MaxWaitMilliseconds = 15000;
        private const int PollMilliseconds = 100;

        private static readonly UTF8Encoding Utf8 = new UTF8Encoding(false);

        [STAThread]
        public static int Main(string[] args)
        {
            try
            {
                Request request = ParseArguments(args);
                if (request.Settings)
                {
                    StartSettings();
                    return 0;
                }
                if (request.Paths.Count == 0) return 0;
                string root = Path.Combine(Path.GetTempPath(), "FFmpegContextMenu");
                foreach (string job in EnqueueAndCollect(request, root))
                {
                    StartWorker(job);
                }
                return 0;
            }
            catch (Exception e)
            {
                MessageBoxW(IntPtr.Zero, e.Message, "FFmpeg Context Menu", 0x10);
                return 1;
            }
        }

        public static Request ParseArguments(string[] args)
        {
            Request request = new Request();
            for (int i = 0; i < args.Length; i++)
            {
                string arg = args[i];
                if (string.Equals(arg, "-Action", StringComparison.OrdinalIgnoreCase))
                {
                    if (i + 1 >= args.Length) throw new ArgumentException("-Action needs a value.");
                    request.Action = args[++i];
                }
                else if (string.Equals(arg, "-Folder", StringComparison.OrdinalIgnoreCase))
                {
                    request.Folder = true;
                }
                else if (string.Equals(arg, "-Settings", StringComparison.OrdinalIgnoreCase))
                {
                    request.Settings = true;
                }
                else if (arg.Length > 0)
                {
                    request.Paths.Add(FixTrailingQuote(arg));
                }
            }
            if (request.Settings) return request;
            if (request.Action == null || !Regex.IsMatch(request.Action, "^[a-z0-9-]+$"))
            {
                throw new ArgumentException("Missing or invalid action.");
            }
            return request;
        }

        // Explorer passes a drive root as "D:\", which the command line rules
        // turn into D:" . Repair it here.
        public static string FixTrailingQuote(string path)
        {
            if (path.EndsWith("\"")) return path.TrimEnd('"') + "\\";
            return path;
        }

        public static List<string> EnqueueAndCollect(Request request, string root)
        {
            string queueDir = Path.Combine(Path.Combine(root, "queue"), request.Action);
            string jobDir = Path.Combine(root, "jobs");
            Directory.CreateDirectory(queueDir);
            Directory.CreateDirectory(jobDir);
            WriteEntry(queueDir, request);

            List<string> jobs = new List<string>();
            using (Mutex mutex = new Mutex(false, "Local\\FFmpegContextMenu-" + request.Action))
            {
                // Enqueue first, then try the mutex; the holder checks the queue
                // again after releasing it. This way no call gets lost.
                while (TryAcquire(mutex))
                {
                    List<string> lines;
                    try
                    {
                        WaitForQuiet(queueDir);
                        lines = TakeEntries(queueDir);
                    }
                    finally
                    {
                        mutex.ReleaseMutex();
                    }
                    if (lines.Count > 0) jobs.Add(WriteJob(jobDir, request.Action, lines));
                    if (Directory.GetFiles(queueDir, "*.entry").Length == 0) break;
                }
            }
            return jobs;
        }

        private static bool TryAcquire(Mutex mutex)
        {
            try
            {
                return mutex.WaitOne(0);
            }
            catch (AbandonedMutexException)
            {
                return true; // an earlier launcher crashed; the mutex is ours now
            }
        }

        private static void WriteEntry(string queueDir, Request request)
        {
            string kind = request.Folder ? "D|" : "F|";
            StringBuilder content = new StringBuilder();
            foreach (string path in request.Paths)
            {
                content.Append(kind).Append(path).Append('\n');
            }
            string name = DateTime.UtcNow.Ticks.ToString("D20") + "-" + Guid.NewGuid().ToString("N");
            string temporary = Path.Combine(queueDir, name + ".tmp");
            File.WriteAllText(temporary, content.ToString(), Utf8);
            File.Move(temporary, Path.Combine(queueDir, name + ".entry"));
        }

        private static void WaitForQuiet(string queueDir)
        {
            Stopwatch clock = Stopwatch.StartNew();
            int lastCount = -1;
            long lastChange = 0;
            while (clock.ElapsedMilliseconds < MaxWaitMilliseconds)
            {
                int count = Directory.GetFiles(queueDir, "*.entry").Length;
                if (count != lastCount)
                {
                    lastCount = count;
                    lastChange = clock.ElapsedMilliseconds;
                }
                else if (clock.ElapsedMilliseconds - lastChange >= QuietMilliseconds)
                {
                    return;
                }
                Thread.Sleep(PollMilliseconds);
            }
        }

        private static List<string> TakeEntries(string queueDir)
        {
            string[] files = Directory.GetFiles(queueDir, "*.entry");
            Array.Sort(files, StringComparer.Ordinal);
            List<string> lines = new List<string>();
            foreach (string file in files)
            {
                foreach (string line in File.ReadAllLines(file, Utf8))
                {
                    if (line.Length > 0) lines.Add(line);
                }
                File.Delete(file);
            }
            return lines;
        }

        private static string WriteJob(string jobDir, string action, List<string> lines)
        {
            string job = Path.Combine(jobDir, Guid.NewGuid().ToString("N") + ".job");
            StringBuilder content = new StringBuilder(action).Append('\n');
            foreach (string line in lines) content.Append(line).Append('\n');
            File.WriteAllText(job, content.ToString(), Utf8);
            return job;
        }

        private static string PowerShellPath()
        {
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),
                "WindowsPowerShell\\v1.0\\powershell.exe");
        }

        private static string ScriptPath(string name)
        {
            return Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "scripts\\" + name);
        }

        private static void StartWorker(string job)
        {
            ProcessStartInfo info = new ProcessStartInfo(PowerShellPath(),
                "-NoProfile -ExecutionPolicy Bypass -File " + Quote(ScriptPath("Start-FFmpegJob.ps1")) + " -JobFile " + Quote(job));
            info.UseShellExecute = false; // gets its own console, since the launcher has none
            Process.Start(info);
        }

        // The settings window needs no console at all.
        private static void StartSettings()
        {
            ProcessStartInfo info = new ProcessStartInfo(PowerShellPath(),
                "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File " + Quote(ScriptPath("Show-Settings.ps1")));
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            Process.Start(info);
        }

        // Quotes an argument following the Windows command line rules.
        public static string Quote(string argument)
        {
            if (argument.Length > 0 && argument.IndexOfAny(new char[] { ' ', '\t', '"' }) < 0) return argument;
            StringBuilder result = new StringBuilder("\"");
            int backslashes = 0;
            foreach (char c in argument)
            {
                if (c == '\\')
                {
                    backslashes++;
                    continue;
                }
                if (c == '"')
                {
                    result.Append('\\', backslashes * 2 + 1);
                }
                else
                {
                    result.Append('\\', backslashes);
                }
                result.Append(c);
                backslashes = 0;
            }
            result.Append('\\', backslashes * 2).Append('"');
            return result.ToString();
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int MessageBoxW(IntPtr owner, string text, string caption, uint type);
    }
}
