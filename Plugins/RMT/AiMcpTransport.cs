using System;
using System.Collections.Concurrent;
using System.IO;
using System.Reflection;
using System.Threading;

namespace RMT
{
    // AHK retains schemas, access checks and approval. A background worker calls the DLL.
    public sealed class AiMcpTransport : IDisposable
    {
        private sealed class Session
        {
            internal readonly BlockingCollection<string> Requests = new BlockingCollection<string>(64);
            internal readonly ConcurrentQueue<string> Responses = new ConcurrentQueue<string>();
            internal object Server;
            internal MethodInfo Dispatch;
            internal volatile bool Stopped;
            internal string Error = "";
        }
        private readonly object _sync = new object();
        private Session _session;

        public void Start(string library, string arguments, string directory, string workRoot, string outputRoot)
        {
            Stop();
            string path = Path.GetFullPath(library);
            if (!string.Equals(Path.GetExtension(path), ".dll", StringComparison.OrdinalIgnoreCase))
                throw new ArgumentException("RMT MCP requires RMTMcps.Core.dll");
            if (!File.Exists(path)) throw new FileNotFoundException("RMT MCP library is missing", path);
            // Dependencies resolve beside the DLL; RMT.dll needs no compile-time MCP reference.
            var assembly = Assembly.LoadFrom(path);
            var type = assembly.GetType("RMTMcps.McpServer", true);
            var session = new Session();
            session.Dispatch = type.GetMethod("Dispatch", new[] { typeof(string) });
            if (session.Dispatch == null) throw new MissingMethodException(type.FullName, "Dispatch");
            session.Server = Activator.CreateInstance(type, new object[] { directory, workRoot, outputRoot });
            lock (_sync) _session = session;
            var worker = new Thread(delegate() { Run(session); });
            worker.IsBackground = true;
            worker.Name = "RMT MCP DLL";
            worker.Start();
        }
        private static void Run(Session session)
        {
            try {
                foreach (string request in session.Requests.GetConsumingEnumerable()) {
                    if (session.Stopped) break;
                    string response = (string)session.Dispatch.Invoke(session.Server, new object[] { request });
                    if (session.Stopped || response == null) continue;
                    if (response.Length > 1048576) throw new IOException("MCP response exceeds 1 MB");
                    if (session.Responses.Count >= 64) throw new IOException("MCP response queue overflow");
                    session.Responses.Enqueue(response);
                }
            } catch (Exception e) {
                var cause = e is TargetInvocationException && e.InnerException != null ? e.InnerException : e;
                session.Error = cause.Message.Length > 2000 ? cause.Message.Substring(0, 2000) : cause.Message;
            } finally {
                session.Stopped = true;
                session.Requests.Dispose();
                var disposable = session.Server as IDisposable;
                if (disposable != null) disposable.Dispose();
            }
        }
        public string Error() { lock (_sync) return _session == null ? "" : _session.Error; }
        public bool Running() { lock (_sync) return _session != null && !_session.Stopped; }
        public string TakeLine()
        {
            lock (_sync) {
                string line;
                return _session != null && _session.Responses.TryDequeue(out line) ? line : "";
            }
        }
        public void Send(string json)
        {
            if (json == null || json.IndexOfAny(new[] { '\r', '\n' }) >= 0)
                throw new ArgumentException("MCP message must be a single JSON line");
            lock (_sync) {
                if (_session == null || _session.Stopped) throw new IOException("MCP library is not running");
                if (!_session.Requests.TryAdd(json)) throw new IOException("MCP request queue overflow");
            }
        }
        public void Stop()
        {
            lock (_sync) {
                var session = _session;
                _session = null;
                if (session == null) return;
                session.Stopped = true;
                // An active call may finish in its workspace; queued calls and stale responses are dropped.
                try { session.Requests.CompleteAdding(); } catch (ObjectDisposedException) { }
            }
        }
        public void Dispose() { Stop(); }
    }
}
