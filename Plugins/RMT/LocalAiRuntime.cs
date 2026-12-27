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
        private string identity = "", activeProjector = "", endpoint = "", key = "";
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
                string wanted = Path.GetFullPath(modelPath) + "|" + model;
                bool reusable;
                lock (sync)
                    reusable = process != null && !process.HasExited && ready && identity == wanted
                        && (String.IsNullOrEmpty(projector) || projector == activeProjector);
                if (!reusable)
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
                        // Avoid paging an entire multi-shard model after a GPU allocation failure.
                        long bytes = ModelBytes(modelPath) + (String.IsNullOrEmpty(projector) ? 0 : new FileInfo(projector).Length);
                        var memory = new MemoryStatus { Length = (uint)Marshal.SizeOf(typeof(MemoryStatus)) };
                        if (GlobalMemoryStatusEx(ref memory) && memory.AvailablePhysical < (ulong)bytes + 1024UL * 1024 * 1024)
                            throw new InvalidOperationException("显存不足，剩余内存无法安全加载模型。请释放内存或改用较小模型。");
                        Start(executable, modelPath, projector, model, wanted, token, true);
                    }
                }
                token.ThrowIfCancellationRequested();
                try { return action(endpoint, key); }
                catch (TimeoutException) {
                    // A stalled single-slot server must not block every later request.
                    if (!token.IsCancellationRequested) Stop();
                    throw;
                }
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
            bool sparse = HasExperts(modelPath);
            var status = new MemoryStatus { Length = (uint)Marshal.SizeOf(typeof(MemoryStatus)) };
            bool lowMemory = GlobalMemoryStatusEx(ref status) && status.AvailablePhysical < (ulong)ModelBytes(modelPath);
            var args = new List<string> {
                "--model", modelPath, "--alias", model, "--host", "127.0.0.1", "--port", port.ToString(),
                "--api-key", secret, "--ctx-size", "32768", "--parallel", "1", "--n-gpu-layers", cpuFallback ? "0" : "auto",
                "--fit", "on", "--fit-target", "1024", "--batch-size", "512", "--ubatch-size", sparse && !lowMemory ? "512" : "128",
                "--jinja", "--reasoning", "auto", "--reasoning-budget", "96",
                "--n-predict", "4096", "--no-webui", "--no-context-shift",
                // Keep the active slot's prompt reuse, but bound cached sessions (upstream default is 8 GiB).
                "--cache-ram", lowMemory ? "0" : "512", "--threads-http", "2", "--poll", "0", "--poll-batch", "0"
            };
            // Avoid copying or warming all experts when the weights exceed available RAM.
            if (lowMemory) args.AddRange(new[] { "--no-repack", "--lazy-mode", "on", "--no-warmup" });
            if (sparse && !cpuFallback) ConfigureHybridGpu(executable, modelPath, args, token);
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
                activeProjector = projector;
                endpoint = "http://127.0.0.1:" + port + "/v1";
                key = secret;
                ready = false;
                job = CreateKillJob(child);
            }
            try
            {
                child.BeginOutputReadLine(); child.BeginErrorReadLine();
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

        // Vulkan counts shared iGPU memory as available memory. On a mixed-adapter PC this
        // can place a large MoE model on the iGPU and cause very slow transfers. Keep genuine
        // multi-discrete-GPU systems on automatic placement; only select the sole discrete GPU.
        private static void ConfigureHybridGpu(string executable, string modelPath, List<string> args, CancellationToken token)
        {
            try
            {
                var adapters = DedicatedAdapters();
                if (adapters.Count != 1) return;
                var selected = adapters[0];
                var output = new StringBuilder();
                var info = new ProcessStartInfo(executable, "--list-devices") {
                    UseShellExecute = false, CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden,
                    RedirectStandardOutput = true, RedirectStandardError = true
                };
                using (var probe = new Process { StartInfo = info }) {
                    DataReceivedEventHandler collect = delegate(object sender, DataReceivedEventArgs e) {
                        if (e.Data != null) lock (output) output.AppendLine(e.Data);
                    };
                    probe.OutputDataReceived += collect; probe.ErrorDataReceived += collect;
                    probe.Start(); probe.BeginOutputReadLine(); probe.BeginErrorReadLine();
                    try {
                        var watch = Stopwatch.StartNew();
                        while (!probe.WaitForExit(100)) {
                            token.ThrowIfCancellationRequested();
                            if (watch.ElapsedMilliseconds >= 3000) return;
                        }
                        probe.WaitForExit();
                    } finally { if (!probe.HasExited) probe.Kill(); }
                }
                string device = ""; int deviceCount = 0; ulong memory = selected.Value, freeMiB = 0;
                foreach (string line in output.ToString().Split('\n')) {
                    var match = System.Text.RegularExpressions.Regex.Match(line, @"^\s*(Vulkan\d+):\s*(.*?)\s*\((\d+)\s*MiB,(?:\s*(\d+)\s*MiB free)?");
                    if (!match.Success) continue;
                    deviceCount++;
                    if (String.Equals(match.Groups[2].Value.Trim(), selected.Key, StringComparison.OrdinalIgnoreCase))
                    {
                        device = match.Groups[1].Value;
                        // DXGI's SIZE_T memory field is truncated in a 32-bit host.
                        memory = UInt64.Parse(match.Groups[3].Value) * 1024 * 1024;
                        UInt64.TryParse(match.Groups[4].Value, out freeMiB);
                    }
                }
                if (deviceCount < 2 || device.Length == 0) return;
                args.Add("--device"); args.Add(device);
                // CPU experts avoid allocating their entire sparse weight set in scarce VRAM.
                // Leave full-GPU loading available when dedicated memory can hold the model.
                long bytes = ModelBytes(modelPath);
                if (memory < (ulong)bytes + 1024UL * 1024 * 1024) {
                    args.Add("--cpu-moe");
                    // Larger prompt batches reduce repeated expert reads on hybrid systems.
                    // Keep the conservative default if the device cannot report its free budget.
                    if (freeMiB >= 12 * 1024) args[args.IndexOf("--ubatch-size") + 1] = "512";
                }
            }
            catch (OperationCanceledException) { throw; }
            catch { /* Unknown hardware keeps the existing runtime auto-fit behaviour. */ }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MemoryStatus {
            public uint Length, Load;
            public ulong TotalPhysical, AvailablePhysical, TotalPage, AvailablePage, TotalVirtual, AvailableVirtual, Extended;
        }
        [DllImport("kernel32.dll")] private static extern bool GlobalMemoryStatusEx(ref MemoryStatus status);

        // GGUF stores <architecture>.expert_count as a uint32 near the start of the metadata.
        // Unknown layouts retain the runtime's automatic device placement.
        private static bool HasExperts(string modelPath)
        {
            using (var file = File.OpenRead(modelPath))
            using (var reader = new BinaryReader(file))
            {
                byte[] header = reader.ReadBytes(65536);
                if (header.Length < 24 || Encoding.ASCII.GetString(header, 0, 4) != "GGUF") return false;
                const string suffix = ".expert_count";
                string keys = Encoding.ASCII.GetString(header);
                int pos = keys.IndexOf(suffix, 24, StringComparison.Ordinal);
                if (pos < 0) return false;
                int value = pos + suffix.Length;
                return value + 8 <= header.Length && BitConverter.ToUInt32(header, value) == 4
                    && BitConverter.ToUInt32(header, value + 4) > 1;
            }
        }

        private static long ModelBytes(string modelPath)
        {
            var shard = System.Text.RegularExpressions.Regex.Match(Path.GetFileName(modelPath), @"^(.+)-\d{5}-of-(\d{5})\.gguf$");
            if (!shard.Success) return new FileInfo(modelPath).Length;
            long bytes = 0;
            int count = Int32.Parse(shard.Groups[2].Value);
            for (int i = 1; i <= count; i++)
                bytes += new FileInfo(Path.Combine(Path.GetDirectoryName(modelPath), shard.Groups[1].Value
                    + "-" + i.ToString("D5") + "-of-" + count.ToString("D5") + ".gguf")).Length;
            return bytes;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct AdapterDescription {
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Name;
            public uint Vendor, Device, Subsystem, Revision;
            public UIntPtr DedicatedVideo, DedicatedSystem, SharedSystem;
            public uint LuidLow; public int LuidHigh; public uint Flags;
        }
        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        private delegate int EnumAdapter(IntPtr factory, uint index, out IntPtr adapter);
        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        private delegate int DescribeAdapter(IntPtr adapter, out AdapterDescription description);
        [DllImport("dxgi.dll", ExactSpelling = true)]
        private static extern int CreateDXGIFactory1(ref Guid iid, out IntPtr factory);

        private static List<KeyValuePair<string, ulong>> DedicatedAdapters()
        {
            var result = new List<KeyValuePair<string, ulong>>();
            Guid iid = new Guid("770aae78-f26f-4dba-a829-253c83d1b387");
            IntPtr factory;
            if (CreateDXGIFactory1(ref iid, out factory) < 0) return result;
            try {
                var enumerate = (EnumAdapter)Marshal.GetDelegateForFunctionPointer(
                    Marshal.ReadIntPtr(Marshal.ReadIntPtr(factory), 12 * IntPtr.Size), typeof(EnumAdapter));
                for (uint i = 0; i < 32; i++) {
                    IntPtr adapter;
                    if (enumerate(factory, i, out adapter) < 0) break;
                    try {
                        var describe = (DescribeAdapter)Marshal.GetDelegateForFunctionPointer(
                            Marshal.ReadIntPtr(Marshal.ReadIntPtr(adapter), 10 * IntPtr.Size), typeof(DescribeAdapter));
                        AdapterDescription desc;
                        if (describe(adapter, out desc) >= 0 && (desc.Flags & 2) == 0
                            && desc.DedicatedVideo.ToUInt64() >= 2UL * 1024 * 1024 * 1024)
                            result.Add(new KeyValuePair<string, ulong>(desc.Name.Trim(), desc.DedicatedVideo.ToUInt64()));
                    } finally { Marshal.Release(adapter); }
                }
            } finally { Marshal.Release(factory); }
            return result;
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
                identity = activeProjector = endpoint = key = "";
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
