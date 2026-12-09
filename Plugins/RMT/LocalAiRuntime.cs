using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace RMT
{
    // One owned server per CLR host. No shell, public listener, persistent key or log file.
    internal sealed class LocalAiRuntime
    {
        private readonly SemaphoreSlim gate = new SemaphoreSlim(1, 1);
        private readonly object sync = new object();
        private readonly Queue<string> diagnostics = new Queue<string>();
        private Process process;
        private IntPtr job;
        private string identity = "", endpoint = "", key = "";
        private volatile bool ready;
        internal bool Loading { get { return process != null && !ready; } }

        internal LocalAiRuntime()
        {
            AppDomain.CurrentDomain.ProcessExit += delegate { Stop(); };
            AppDomain.CurrentDomain.DomainUnload += delegate { Stop(); };
        }

        internal T Invoke<T>(string executable, string modelPath, string projector, string model,
            CancellationToken token, Func<string, string, T> action)
        {
            gate.Wait(token);
            try
            {
                string wanted = Path.GetFullPath(modelPath) + "|" + projector + "|" + model;
                bool alive;
                lock (sync) alive = process != null && !process.HasExited;
                if (!alive || identity != wanted || !ready)
                {
                    Stop();
                    if (!File.Exists(executable) || !File.Exists(modelPath))
                        throw new InvalidOperationException("本地推理组件或模型文件缺失，请重新下载。");
                    if (!String.IsNullOrEmpty(projector) && !File.Exists(projector))
                        throw new InvalidOperationException("本地视觉模型未下载。");
                    try { Start(executable, modelPath, projector, model, wanted, token, false); }
                    catch (InvalidOperationException error)
                    {
                        // A competing application can consume VRAM after --fit measures it.
                        // Retry only allocation failures, once, without any GPU allocations.
                        string detail = error.Message ?? "";
                        if (detail.IndexOf("ErrorOutOfDeviceMemory", StringComparison.OrdinalIgnoreCase) < 0
                            && detail.IndexOf("out of device memory", StringComparison.OrdinalIgnoreCase) < 0
                            && detail.IndexOf("unable to allocate Vulkan", StringComparison.OrdinalIgnoreCase) < 0)
                            throw;
                        token.ThrowIfCancellationRequested();
                        Start(executable, modelPath, projector, model, wanted, token, true);
                    }
                }
                token.ThrowIfCancellationRequested();
                return action(endpoint, key);
            }
            finally { gate.Release(); }
        }

        private void Start(string executable, string modelPath, string projector, string model,
            string wanted, CancellationToken token, bool cpuFallback)
        {
            int port;
            var listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            try { port = ((IPEndPoint)listener.LocalEndpoint).Port; }
            finally { listener.Stop(); }
            string secret = Guid.NewGuid().ToString("N");
            var args = new List<string> {
                "--model", modelPath, "--alias", model, "--host", "127.0.0.1", "--port", port.ToString(),
                "--api-key", secret, "--ctx-size", "32768", "--parallel", "1", "--n-gpu-layers", cpuFallback ? "0" : "auto",
                "--fit", "on", "--fit-target", "1024", "--batch-size", "512", "--ubatch-size", "128",
                "--jinja", "--reasoning-budget", "0", "--chat-template-kwargs", "{\"enable_thinking\":false}",
                "--n-predict", "4096", "--no-webui", "--no-context-shift"
            };
            if (cpuFallback) { args.Add("--device"); args.Add("none"); args.Add("--no-op-offload"); }
            if (!String.IsNullOrEmpty(projector)) {
                args.Add("--mmproj"); args.Add(projector);
                if (cpuFallback) args.Add("--no-mmproj-offload");
            }
            var command = new StringBuilder();
            foreach (string arg in args) command.Append(Quote(arg)).Append(' ');
            var start = new ProcessStartInfo(Path.GetFullPath(executable), command.ToString()) {
                WorkingDirectory = Path.GetDirectoryName(Path.GetFullPath(executable)),
                UseShellExecute = false, CreateNoWindow = true,
                RedirectStandardOutput = true, RedirectStandardError = true,
                WindowStyle = ProcessWindowStyle.Hidden
            };
            var child = new Process { StartInfo = start };
            child.OutputDataReceived += delegate { }; // Drain pipes; runtime logs belong to RMT's log centre.
            child.ErrorDataReceived += delegate(object sender, DataReceivedEventArgs e) {
                if (String.IsNullOrEmpty(e.Data)) return;
                lock (diagnostics) {
                    diagnostics.Enqueue(e.Data);
                    while (diagnostics.Count > 16) diagnostics.Dequeue();
                }
            };
            lock (diagnostics) diagnostics.Clear();
            lock (sync)
            {
                child.Start();
                process = child;
                identity = wanted;
                endpoint = "http://127.0.0.1:" + port + "/v1";
                key = secret;
                ready = false;
                job = CreateKillJob(child);
            }
            child.BeginOutputReadLine(); child.BeginErrorReadLine();
            try
            {
                using (var handler = new HttpClientHandler { UseProxy = false })
                using (var health = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(2) })
                {
                    var watch = Stopwatch.StartNew();
                    while (watch.Elapsed < TimeSpan.FromMinutes(3))
                    {
                        token.ThrowIfCancellationRequested();
                        if (child.HasExited) { child.WaitForExit(); throw Failure(); }
                        try
                        {
                            using (var req = new HttpRequestMessage(HttpMethod.Get, "http://127.0.0.1:" + port + "/health"))
                            {
                                req.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", secret);
                                using (var response = health.SendAsync(req, token).GetAwaiter().GetResult())
                                    if (response.IsSuccessStatusCode) { ready = true; return; }
                            }
                        }
                        catch (HttpRequestException) { }
                        catch (OperationCanceledException) { token.ThrowIfCancellationRequested(); }
                        if (token.WaitHandle.WaitOne(200)) token.ThrowIfCancellationRequested();
                    }
                    throw new InvalidOperationException("本地模型加载超时，请检查可用内存和显存。");
                }
            }
            catch { Stop(); throw; }
        }

        private Exception Failure()
        {
            string details;
            lock (diagnostics) details = String.Join("\n", diagnostics.ToArray());
            return new InvalidOperationException("本地模型启动失败，请检查模型文件与运行组件。\n" + details);
        }

        internal void Stop()
        {
            lock (sync)
            {
                ready = false;
                if (process != null)
                {
                    try { if (!process.HasExited) process.Kill(); } catch { }
                    try { process.Dispose(); } catch { }
                    process = null;
                }
                if (job != IntPtr.Zero) { CloseHandle(job); job = IntPtr.Zero; }
                identity = endpoint = key = "";
            }
        }

        // Windows command-line quoting, including embedded quotes and trailing backslashes.
        internal static string Quote(string value)
        {
            var text = new StringBuilder("\""); int slashes = 0;
            foreach (char c in value)
            {
                if (c == '\\') { slashes++; continue; }
                if (c == '"') { text.Append('\\', slashes * 2 + 1).Append(c); slashes = 0; continue; }
                text.Append('\\', slashes).Append(c); slashes = 0;
            }
            return text.Append('\\', slashes * 2).Append('"').ToString();
        }

        [StructLayout(LayoutKind.Sequential)] private struct BasicLimits {
            public long ProcessTime, JobTime; public uint Flags;
            public UIntPtr MinWorkingSet, MaxWorkingSet; public uint ActiveProcesses;
            public UIntPtr Affinity; public uint Priority, Scheduling;
        }
        [StructLayout(LayoutKind.Sequential)] private struct IoCounters { public ulong A, B, C, D, E, F; }
        [StructLayout(LayoutKind.Sequential)] private struct ExtendedLimits {
            public BasicLimits Basic; public IoCounters Io;
            public UIntPtr ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
        }
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr CreateJobObject(IntPtr attr, string name);
        [DllImport("kernel32.dll")] private static extern bool SetInformationJobObject(IntPtr job, int info, ref ExtendedLimits limits, uint size);
        [DllImport("kernel32.dll")] private static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
        [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr handle);
        private static IntPtr CreateKillJob(Process process)
        {
            IntPtr handle = CreateJobObject(IntPtr.Zero, null);
            if (handle == IntPtr.Zero) return handle;
            var limits = new ExtendedLimits(); limits.Basic.Flags = 0x2000; // KILL_ON_JOB_CLOSE
            if (!SetInformationJobObject(handle, 9, ref limits, (uint)Marshal.SizeOf(limits))
                || !AssignProcessToJobObject(handle, process.Handle)) { CloseHandle(handle); return IntPtr.Zero; }
            return handle;
        }
    }
}
