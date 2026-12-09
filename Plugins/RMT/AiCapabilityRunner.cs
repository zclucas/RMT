using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.Serialization.Json;
using System.Text;
using System.Threading.Tasks;

namespace RMT
{
    // Only used after instruction discovery reports a capability gap.
    public sealed class AiCapabilityRunner : IDisposable
    {
        private readonly object gate = new object();
        private Process process;
        private volatile bool cancelled;
        private volatile int state;
        private string result = "";

        public AiCapabilityRunner() { AppDomain.CurrentDomain.ProcessExit += OnExit; }
        private void OnExit(object sender, EventArgs e) { Cancel(); }
        public void Dispose() { Cancel(); AppDomain.CurrentDomain.ProcessExit -= OnExit; }

        public int State { get { return state; } }
        public void Begin(string executable, string arguments, string directory, int timeoutMs)
        {
            BeginWithOutputs(executable, arguments, directory, timeoutMs, "[]");
        }
        public void BeginWithOutputs(string executable, string arguments, string directory, int timeoutMs, string outputPathsJson)
        {
            string[] outputs;
            using (var input = new MemoryStream(Encoding.UTF8.GetBytes(outputPathsJson ?? "[]")))
                outputs = (string[])new DataContractJsonSerializer(typeof(string[])).ReadObject(input) ?? new string[0];
            lock (gate) {
                if (state == 1) throw new InvalidOperationException("补充实现仍在执行。");
                if (state == 0 && cancelled) throw new OperationCanceledException("补充实现已取消。");
                if (timeoutMs < 1000 || timeoutMs > 300000) throw new ArgumentOutOfRangeException("timeoutMs");
                cancelled = false; result = ""; state = 1;
            }
            Task.Run(() => Run(executable, arguments, directory, timeoutMs, outputs, outputPathsJson));
        }
        public void Cancel()
        {
            lock (gate) { cancelled = true; KillTree(process); }
        }
        public string TakeResult()
        {
            lock (gate) { if (state == 1) throw new InvalidOperationException("补充实现尚未结束。"); return result; }
        }
        private static void KillTree(Process target)
        {
            if (target == null) return;
            try {
                if (target.HasExited) return;
                using (var kill = Process.Start(new ProcessStartInfo {
                    FileName = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "taskkill.exe"),
                    Arguments = "/PID " + target.Id + " /T /F", UseShellExecute = false,
                    CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden,
                    RedirectStandardOutput = true, RedirectStandardError = true
                })) { if (kill != null) { kill.BeginOutputReadLine(); kill.BeginErrorReadLine(); kill.WaitForExit(5000); } }
                if (!target.HasExited) target.Kill();
            } catch { try { target.Kill(); } catch { } }
        }
        private void Run(string executable, string arguments, string directory, int timeoutMs, string[] outputs, string outputPathsJson)
        {
            var stdout = new StringBuilder(); var stderr = new StringBuilder();
            bool timedOut = false; int exitCode = -1;
            try {
                var start = new ProcessStartInfo {
                    FileName = executable, Arguments = arguments, WorkingDirectory = directory,
                    UseShellExecute = false, CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden,
                    RedirectStandardOutput = true, RedirectStandardError = true,
                    StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8
                };
                start.EnvironmentVariables["PYTHONIOENCODING"] = "utf-8";
                start.EnvironmentVariables["RMT_WORKSPACE"] = directory;
                start.EnvironmentVariables["RMT_OUTPUT_PATHS"] = outputPathsJson ?? "[]";
                start.EnvironmentVariables["RMT_OUTPUT_1"] = outputs.Length > 0 ? outputs[0] : "";
                for (int i = 0; i < outputs.Length; i++)
                    start.EnvironmentVariables["RMT_OUTPUT_" + (i + 1)] = outputs[i];
                using (var child = new Process { StartInfo = start }) {
                    child.OutputDataReceived += (s, e) => Append(stdout, e.Data, 16000);
                    child.ErrorDataReceived += (s, e) => Append(stderr, e.Data, 8000);
                    lock (gate) {
                        if (cancelled) throw new OperationCanceledException();
                        child.Start(); process = child;
                    }
                    child.BeginOutputReadLine(); child.BeginErrorReadLine();
                    var elapsed = Stopwatch.StartNew();
                    while (!child.WaitForExit(100)) {
                        if (cancelled || elapsed.ElapsedMilliseconds >= timeoutMs) {
                            timedOut = !cancelled; KillTree(child); break;
                        }
                    }
                    if (!child.WaitForExit(5000)) throw new TimeoutException("补充实现进程未能退出。");
                    child.WaitForExit(); // Drain asynchronous output callbacks.
                    exitCode = child.ExitCode;
                }
            } catch (Exception e) { Append(stderr, e.Message, 8000); }
            finally {
                lock (gate) {
                    process = null;
                    var payload = new Dictionary<string, object> {
                        { "ok", exitCode == 0 && !timedOut && !cancelled }, { "exit_code", exitCode },
                        { "stdout", stdout.ToString() }, { "stderr", stderr.ToString() },
                        { "timed_out", timedOut }, { "cancelled", cancelled }
                    };
                    using (var buffer = new MemoryStream()) {
                        var serializer = new DataContractJsonSerializer(typeof(Dictionary<string, object>),
                            new DataContractJsonSerializerSettings { UseSimpleDictionaryFormat = true });
                        serializer.WriteObject(buffer, payload); result = Encoding.UTF8.GetString(buffer.ToArray());
                    }
                    state = 2;
                }
            }
        }
        private static void Append(StringBuilder target, string line, int limit)
        {
            if (line == null) return;
            lock (target) { if (target.Length < limit) target.AppendLine(line.Substring(0, Math.Min(line.Length, limit - target.Length))); }
        }
    }
}
