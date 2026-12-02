# Shared by the asset downloader and the standalone updater (Windows PowerShell 5.1).
if (!('Rmt.HttpDownload' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Net;
using System.Threading;
using System.Threading.Tasks;
using System.Collections.Generic;

namespace Rmt {
    public static class HttpDownload {
        sealed class RangeUnsupported : IOException { }
        sealed class Transfer {
            public long Done;
            public DateTime Deadline;
            public readonly List<HttpWebRequest> Requests = new List<HttpWebRequest>();
            public bool Stopped;
            public void Stop() {
                lock (Requests) {
                    Stopped = true;
                    foreach (var request in Requests) request.Abort();
                }
            }
        }
        static HttpWebRequest Request(string url, Dictionary<string,string> headers, Transfer state) {
            double remaining = (state.Deadline - DateTime.UtcNow).TotalMilliseconds;
            if (remaining <= 0) throw new TimeoutException("Download timed out.");
            var request = (HttpWebRequest)WebRequest.Create(url);
            request.Timeout = request.ReadWriteTimeout = (int)Math.Min(30000, remaining);
            request.UserAgent = "RMT-Downloader/2";
            request.AutomaticDecompression = DecompressionMethods.None;
            request.ServicePoint.ConnectionLimit = Math.Max(8, request.ServicePoint.ConnectionLimit);
            if (headers != null) foreach (var header in headers) request.Headers[header.Key] = header.Value;
            lock (state.Requests) {
                if (state.Stopped) throw new OperationCanceledException();
                state.Requests.Add(request);
            }
            return request;
        }
        static HttpWebResponse Response(HttpWebRequest request) {
            var response = (HttpWebResponse)request.GetResponse();
            if (request.RequestUri.Scheme == "https" && response.ResponseUri.Scheme != "https") {
                response.Dispose();
                throw new IOException("Invalid download redirect.");
            }
            return response;
        }
        static void Copy(HttpWebResponse response, FileStream file, long expected, Transfer state) {
            using (var stream = response.GetResponseStream()) {
                var buffer = new byte[256 * 1024];
                long copied = 0;
                int count;
                while ((count = stream.Read(buffer, 0, buffer.Length)) != 0) {
                    if (state.Stopped) throw new OperationCanceledException();
                    if (DateTime.UtcNow >= state.Deadline) throw new TimeoutException("Download timed out.");
                    copied += count;
                    if (expected >= 0 && copied > expected) throw new IOException("Unexpected download length.");
                    file.Write(buffer, 0, count);
                    Interlocked.Add(ref state.Done, count);
                }
                if (expected >= 0 && copied != expected) throw new IOException("Incomplete download.");
            }
        }
        static void Wait(Task task, Transfer state, long total, Action<long,long> progress) {
            try {
                while (!task.IsCompleted) {
                    if (DateTime.UtcNow >= state.Deadline) throw new TimeoutException("Download timed out.");
                    if (progress != null) progress(Interlocked.Read(ref state.Done), total);
                    Thread.Sleep(100);
                }
                task.GetAwaiter().GetResult();
                if (progress != null) progress(Interlocked.Read(ref state.Done), total);
            } catch {
                state.Stop();
                try { task.GetAwaiter().GetResult(); } catch { }
                throw;
            }
        }
        public static void Download(string url, string path, DateTime deadline, long expected,
            Dictionary<string,string> headers, Action<long,long> progress) {
            var state = new Transfer { Deadline = deadline };
            try {
                var probe = Request(url, headers, state);
                probe.AddRange(0, 0);
                HttpWebResponse response;
                try { response = Response(probe); }
                catch (WebException ex) {
                    var error = ex.Response as HttpWebResponse;
                    if (error == null || (int)error.StatusCode != 416) throw;
                    error.Dispose();
                    response = Response(Request(url, headers, state));
                }
                long total = response.ContentLength;
                bool ranges = response.StatusCode == HttpStatusCode.PartialContent;
                string validatorHeader = "ETag";
                string validator = response.Headers["ETag"];
                if (String.IsNullOrEmpty(validator) || validator.StartsWith("W/")) {
                    validatorHeader = "Last-Modified";
                    validator = response.Headers[validatorHeader];
                }
                if (ranges) {
                    string range = response.Headers["Content-Range"] ?? "";
                    if (!range.StartsWith("bytes 0-0/") || !Int64.TryParse(range.Substring(10), out total) || total <= 0) {
                        response.Dispose();
                        throw new IOException("Invalid range response.");
                    }
                }
                if (expected > 0 && total >= 0 && total != expected) {
                    response.Dispose();
                    throw new IOException("Unexpected download length.");
                }
                if (progress != null) progress(0, expected > 0 ? expected : total);
                if (ranges && total >= 4 * 1024 * 1024 && !String.IsNullOrEmpty(validator)) {
                    response.Dispose();
                    using (var file = File.Create(path)) { }
                    var tasks = new Task[4];
                    for (int i = 0; i < tasks.Length; i++) {
                        long first = total * i / tasks.Length;
                        long last = total * (i + 1) / tasks.Length - 1;
                        tasks[i] = Task.Factory.StartNew(() => {
                            try {
                                var request = Request(url, headers, state);
                                request.AddRange(first, last);
                                request.Headers["If-Range"] = validator;
                                using (var part = Response(request)) {
                                    if (part.StatusCode != HttpStatusCode.PartialContent ||
                                        part.Headers["Content-Range"] != "bytes " + first + "-" + last + "/" + total ||
                                        part.Headers[validatorHeader] != validator)
                                        throw new RangeUnsupported();
                                    if (part.ContentLength >= 0 && part.ContentLength != last - first + 1)
                                        throw new IOException("Invalid range length.");
                                    using (var file = new FileStream(path, FileMode.Open, FileAccess.Write, FileShare.ReadWrite)) {
                                        file.Position = first;
                                        Copy(part, file, last - first + 1, state);
                                    }
                                }
                            } catch { state.Stop(); throw; }
                        });
                    }
                    var all = Task.WhenAll(tasks);
                    try { Wait(all, state, total, progress); return; }
                    catch {
                        // A server may advertise ranges but return full responses to workers.
                        bool unsupported = false;
                        if (all.Exception != null) foreach (var error in all.Exception.Flatten().InnerExceptions)
                            if (error is RangeUnsupported) unsupported = true;
                        if (!unsupported) throw;
                        state = new Transfer { Deadline = deadline };
                        response = Response(Request(url, headers, state));
                    }
                } else if (ranges) {
                    response.Dispose();
                    response = Response(Request(url, headers, state));
                }
                using (response) {
                    if (response.StatusCode != HttpStatusCode.OK) throw new IOException("Expected full download response.");
                    total = response.ContentLength;
                    if (expected > 0 && total >= 0 && total != expected) throw new IOException("Unexpected download length.");
                    var body = response;
                    var task = Task.Factory.StartNew(() => {
                        using (var file = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.Read))
                            Copy(body, file, expected > 0 ? expected : total, state);
                    });
                    Wait(task, state, expected > 0 ? expected : total, progress);
                }
            } finally { state.Stop(); }
        }
    }
}
'@
}

function Receive-RmtHttpFile {
    param([string]$Address, [string]$Destination, [DateTime]$Deadline, [long]$Expected = -1,
        $ExtraHeaders = $null, [scriptblock]$Progress = {})
    $requestHeaders = New-Object 'Collections.Generic.Dictionary[string,string]'
    if ($ExtraHeaders) {
        foreach ($header in $ExtraHeaders.PSObject.Properties) {
            if ($header.Name -notmatch '^[A-Za-z0-9-]+$' -or $header.Value -isnot [string] -or $header.Value -match '[\r\n]') {
                throw 'Invalid download header.'
            }
            $requestHeaders.Add($header.Name, $header.Value)
        }
    }
    [Rmt.HttpDownload]::Download($Address, $Destination, $Deadline, $Expected, $requestHeaders, $Progress)
}
