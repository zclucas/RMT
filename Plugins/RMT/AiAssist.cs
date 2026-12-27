using System;
using System.Collections.Generic;
using System.IO;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace RMT
{
    /// <summary>
    /// AI 助手 OpenAI 兼容 HTTP（models / chat/completions）。
    /// 由 AHK 经 CLR 调用：CreateInstance("RMT.AiAssist")。
    /// </summary>
    public class AiAssist
    {
        private static readonly HttpClient Client;
        private static readonly HttpClient LocalClient;
        private static string artifactDirectory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RMT", "AiArtifacts");

        public void SetArtifactDirectory(string directory)
        {
            artifactDirectory = Path.GetFullPath(directory);
        }
        // Only accept filled paths, never markup, external resources or executable drawing scripts.
        private static Brush ImageBrush(string color)
        {
            if (!Regex.IsMatch(color, @"^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})(?::#[0-9a-fA-F]{6})?$"))
                throw new FormatException("Expected #RRGGBB, #AARRGGBB or #RRGGBB:#RRGGBB");
            var parts = color.Split(':');
            Color first = (Color)ColorConverter.ConvertFromString(parts[0]);
            if (parts.Length == 1) return new SolidColorBrush(first);
            return new LinearGradientBrush(first, (Color)ColorConverter.ConvertFromString(parts[1]), 90);
        }

        private static Geometry ImageShape(string shape)
        {
            if (Regex.IsMatch(shape, @"^[Mm][MmLlHhVvCcSsQqTtAaZz0-9.,\s+-]+$"))
                return Geometry.Parse(shape);
            var parts = Regex.Split(shape, @"[,\s]+");
            if (parts.Length >= 4 && parts.Length <= 65)
            {
                var values = new double[parts.Length - 1];
                for (int i = 0; i < values.Length; i++)
                {
                    if (!Double.TryParse(parts[i + 1], System.Globalization.NumberStyles.Float,
                        System.Globalization.CultureInfo.InvariantCulture, out values[i]) || !(Math.Abs(values[i]) <= 16384))
                        throw new FormatException("Invalid coordinate");
                }
                if (parts[0] == "pair" && values.Length == 4)
                {
                    if (values[2] <= values[3] || values[3] <= 0)
                        throw new FormatException("Use one pair per two circles, centered on the symmetry axis. Offset must exceed radius.");
                    var twins = new GeometryGroup { FillRule = FillRule.Nonzero };
                    foreach (int sign in new[] { -1, 1 })
                        twins.Children.Add(new EllipseGeometry(new System.Windows.Point(values[0] + sign * values[2], values[1]), values[3], values[3]));
                    return twins;
                }
                if (parts[0] == "arc" && values.Length == 4)
                {
                    // Center of the chord, half-width and signed depth. Positive depth bends down.
                    values = new[] { values[0] - values[2], values[1], values[0], values[1] + 2 * values[3],
                        values[0] + values[2], values[1] };
                    parts[0] = "curve";
                }
                if ((parts[0] == "line" && values.Length == 4) || (parts[0] == "curve" && values.Length == 6))
                {
                    var stroke = new StreamGeometry();
                    using (var ctx = stroke.Open())
                    {
                        ctx.BeginFigure(new System.Windows.Point(values[0], values[1]), false, false);
                        var point = new System.Windows.Point(values[2], values[3]);
                        if (values.Length == 4) ctx.LineTo(point, true, false);
                        else ctx.QuadraticBezierTo(point, new System.Windows.Point(values[4], values[5]), true, false);
                    }
                    return stroke.GetWidenedPathGeometry(new Pen(Brushes.Black, 5) {
                        StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round });
                }
                if (parts[0] == "polygon" && values.Length >= 6 && values.Length % 2 == 0)
                {
                    var polygon = new StreamGeometry();
                    using (var ctx = polygon.Open())
                    {
                        ctx.BeginFigure(new System.Windows.Point(values[0], values[1]), true, true);
                        for (int j = 2; j < values.Length; j += 2)
                            ctx.LineTo(new System.Windows.Point(values[j], values[j + 1]), true, false);
                    }
                    return polygon;
                }
                if (parts[0] == "rect" && values.Length == 4)
                    return new RectangleGeometry(new System.Windows.Rect(values[0], values[1], values[2], values[3]));
                if ((parts[0] == "circle" && values.Length == 3) || (parts[0] == "ellipse" && values.Length == 4))
                    return new EllipseGeometry(new System.Windows.Point(values[0], values[1]), values[2], values[values.Length - 1]);
            }
            throw new FormatException("Expected circle cx cy r, pair cx cy offset r, arc cx cy halfwidth depth, ellipse cx cy rx ry, rect x y w h, polygon x1 y1 ..., line x1 y1 x2 y2, curve x1 y1 cx cy x2 y2 or a path starting with M");
        }

        public string DrawImage(int width, int height, string background, string layersJson)
        {
            if (width < 64 || height < 64 || width > 2048 || height > 2048 || layersJson.Length > 32768)
                throw new ArgumentException("Expected 64–2048 pixels per side and at most 32768 characters");
            var layers = ParseJsonDocument(layersJson).SelectNodes("/root[@type='array']/item");
            if (layers.Count < 1 || layers.Count > 12) throw new ArgumentException("Expected 1–12 layers");
            var visual = new DrawingVisual();
            var canvas = new System.Windows.Rect(0, 0, width, height);
            using (var dc = visual.RenderOpen())
            {
                dc.DrawRectangle(ImageBrush(background), null, canvas);
                bool foreground = false;
                double hiddenArea = 0, visibleArea = 0;
                for (int i = 0; i < layers.Count; i++)
                {
                    var item = layers[i];
                    if (item.Attributes["type"].Value != "string")
                        throw new FormatException("Expected a string for each layer");
                    string layer = item.InnerText.Trim();
                    if (layer.StartsWith("line ", StringComparison.Ordinal) || layer.StartsWith("curve ", StringComparison.Ordinal))
                        layer = "#000000 " + layer;
                    int split = layer.IndexOf(' ');
                    // Some models repeat the background as the first layer.
                    if (i == 0 && split < 0 && layers.Count > 1) {
                        if (layer != background) dc.DrawRectangle(ImageBrush(layer), null, canvas);
                        background = layer;
                        continue;
                    }
                    if (split < 1)
                        throw new FormatException("Expected a color followed by a shape");
                    Geometry shape = ImageShape(layer.Substring(split + 1).Trim());
                    var bounds = shape.Bounds;
                    if (bounds.IsEmpty || !bounds.IntersectsWith(canvas) || bounds.Width <= 0 || bounds.Height <= 0 || bounds.Width > 16384 || bounds.Height > 16384)
                        throw new FormatException("Path outside canvas");
                    string color = layer.Substring(0, split);
                    if (!foreground && String.Equals(color, background, StringComparison.OrdinalIgnoreCase))
                    {
                        // A repeated background is harmless if a later layer actually draws the subject.
                        if (!bounds.Contains(canvas)) hiddenArea = Math.Max(hiddenArea, bounds.Width * bounds.Height);
                        continue;
                    }
                    visibleArea += bounds.Width * bounds.Height;
                    dc.DrawGeometry(ImageBrush(color), null, shape);
                    foreground = true;
                }
                if (!foreground || visibleArea < hiddenArea * 0.25)
                    throw new FormatException("First shape is invisible. Use a different color from the background.");
            }
            var bitmap = new RenderTargetBitmap(width, height, 96, 96, PixelFormats.Pbgra32);
            bitmap.Render(visual);
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(bitmap));
            string directory = artifactDirectory;
            Directory.CreateDirectory(directory);
            string path = Path.Combine(directory, Guid.NewGuid().ToString("N") + ".png");
            using (var stream = new FileStream(path, FileMode.CreateNew, FileAccess.Write))
            {
                try { encoder.Save(stream); }
                catch { stream.Close(); File.Delete(path); throw; }
            }
            return path;
        }

        // Use the installed Windows codec for WebP. Only send the first frame.
        public string VisionFrame(string path, int limit)
        {
            using (var stream = File.OpenRead(path))
            {
                var frame = BitmapDecoder.Create(stream, BitmapCreateOptions.IgnoreColorProfile, BitmapCacheOption.OnDemand).Frames[0];
                double scale = Math.Min(1.0, (double)limit / Math.Max(frame.PixelWidth, frame.PixelHeight));
                BitmapSource source = frame;
                if (scale < 1) source = new TransformedBitmap(frame, new ScaleTransform(scale, scale));
                var encoder = new PngBitmapEncoder();
                encoder.Frames.Add(BitmapFrame.Create(source));
                using (var output = new MemoryStream())
                {
                    encoder.Save(output);
                    return "data:image/png;base64," + Convert.ToBase64String(output.ToArray());
                }
            }
        }

        private readonly LocalAiRuntime localRuntime = new LocalAiRuntime();
        private readonly object _chatLock = new object();
        private readonly object connectionLock = new object();
        private Task<string> connectionTask;
        private CancellationTokenSource connectionCts;
        private bool _chatIsLocal;
        private int _chatState;      // 0=idle 1=running 2=ready 3=error
        private string _chatResult = "";
        private string _chatError = "";
        private readonly StringBuilder _chatPartial = new StringBuilder();
        private string _chatSnapshot = "";
        private int _chatSeq;
        private CancellationTokenSource _chatCts;

        static AiAssist()
        {
            try
            {
                // 兼容旧系统默认协议过低导致 HTTPS 失败
                System.Net.ServicePointManager.SecurityProtocol |=
                    (System.Net.SecurityProtocolType)3072; // Tls12
            }
            catch { }

            Client = new HttpClient();
            Client.Timeout = TimeSpan.FromSeconds(120);
            LocalClient = new HttpClient(new HttpClientHandler { UseProxy = false });
            LocalClient.Timeout = TimeSpan.FromMinutes(10);
        }

        public void PrepareToolRequest()
        {
            lock (_chatLock) {
                if (_chatCts == null || _chatCts.IsCancellationRequested)
                    _chatCts = new CancellationTokenSource();
            }
        }

        // 网页工具使用独立请求，不携带模型 API Key。限制超时和响应大小。
        private string ReadWebResponse(string url, bool search, out string source)
        {
            try { return ReadWebResponseCore(url, search, out source); }
            catch (OperationCanceledException error) { throw new Exception("联网读取超时或已取消，未取得有效网络资料。", error); }
            catch (Exception error) { throw RequestFailure(error); }
        }

        private string ReadWebResponseCore(string url, bool search, out string source)
        {
            Uri uri;
            if (!Uri.TryCreate(url, UriKind.Absolute, out uri)
                || (uri.Scheme != "http" && uri.Scheme != "https") || uri.UserInfo != "")
                throw new Exception("仅支持无账号密码的 HTTP/HTTPS 网页地址。");
            CancellationToken token;
            lock (_chatLock) token = _chatCts == null ? CancellationToken.None : _chatCts.Token;
            using (var timeout = CancellationTokenSource.CreateLinkedTokenSource(token))
            using (var request = new HttpRequestMessage(HttpMethod.Get, uri))
            {
                timeout.CancelAfter(TimeSpan.FromSeconds(search ? 12 : 15));
                request.Headers.UserAgent.ParseAdd("RMT-Bunny/1.0");
                using (var response = (uri.IsLoopback ? LocalClient : Client).SendAsync(request, HttpCompletionOption.ResponseHeadersRead, timeout.Token).GetAwaiter().GetResult())
                {
                    response.EnsureSuccessStatusCode();
                    source = response.RequestMessage.RequestUri.AbsoluteUri;
                    string media = response.Content.Headers.ContentType == null ? "" : response.Content.Headers.ContentType.MediaType;
                    if (media != "text/html" && media != "text/plain" && media != "application/xhtml+xml"
                        && !(search && (media == "text/xml" || media == "application/xml" || media == "application/rss+xml")))
                        throw new Exception("网页未返回支持的文本类型：" + media);
                    const int maxBytes = 2 * 1024 * 1024;
                    if (response.Content.Headers.ContentLength > maxBytes)
                        throw new Exception("网页超过2MB读取上限。");
                    using (var stream = response.Content.ReadAsStreamAsync().GetAwaiter().GetResult())
                    using (var bytes = new MemoryStream())
                    {
                        byte[] buffer = new byte[8192];
                        int count;
                        while (true) {
                            var read = stream.ReadAsync(buffer, 0, buffer.Length, timeout.Token);
                            try { read.Wait(timeout.Token); }
                            catch (OperationCanceledException) {
                                read.ContinueWith(task => GC.KeepAlive(task.Exception), TaskContinuationOptions.OnlyOnFaulted | TaskContinuationOptions.ExecuteSynchronously);
                                throw;
                            }
                            count = read.GetAwaiter().GetResult();
                            if (count <= 0) break;
                            if (bytes.Length + count > maxBytes) throw new Exception("网页超过2MB读取上限。");
                            bytes.Write(buffer, 0, count);
                        }
                        Encoding encoding = Encoding.UTF8;
                        string charset = response.Content.Headers.ContentType.CharSet;
                        if (!string.IsNullOrEmpty(charset))
                            try { encoding = Encoding.GetEncoding(charset.Trim('"', '\'')); } catch (ArgumentException) { }
                        return encoding.GetString(bytes.ToArray());
                    }
                }
            }
        }

        private static string WebText(string html)
        {
            string text = Regex.Replace(html, @"<(script|style|noscript)\b[^>]*>[\s\S]*?</\1\s*>", " ", RegexOptions.IgnoreCase);
            text = Regex.Replace(text, @"<!--[^>]*-->|<[^>]+>", " ");
            return Regex.Replace(System.Net.WebUtility.HtmlDecode(text), @"\s+", " ").Trim();
        }

        public string FetchWeb(string url, int maxChars)
        {
            string source;
            string text = WebText(ReadWebResponse(url, false, out source));
            if (text.Length == 0) throw new Exception("未读取到网页正文，页面可能需要 JavaScript 或登录。");
            int limit = Math.Min(30000, Math.Max(1000, maxChars));
            bool truncated = text.Length > limit;
            return "{\"ok\":true,\"url\":\"" + JsonEsc(source) + "\",\"text\":\""
                + JsonEsc(truncated ? text.Substring(0, limit) : text) + "\",\"truncated\":" + (truncated ? "true" : "false") + "}";
        }

        public string SearchWeb(string query)
        {
            if (string.IsNullOrWhiteSpace(query) || query.Length > 2000) throw new Exception("搜索词不能为空且不能超过2000字符。");
            string source;
            string xml = ReadWebResponse("https://www.bing.com/search?format=rss&q=" + Uri.EscapeDataString(query), true, out source);
            var doc = new System.Xml.XmlDocument { XmlResolver = null };
            using (var reader = System.Xml.XmlReader.Create(new StringReader(xml), new System.Xml.XmlReaderSettings {
                DtdProcessing = System.Xml.DtdProcessing.Prohibit, XmlResolver = null }))
                doc.Load(reader);
            var results = new StringBuilder();
            var terms = new List<string>();
            const string generic = "|please|search|official|documentation|document|latest|today|current|version|about|with|from|that|this|what|where|when|which|will|have|need|site|address|http|https|www|com|org|find|look|explain|check|news|price|the|and|for|are|was|how|why|who|can|you|our|use|not|";
            foreach (Match term in Regex.Matches(query, @"[A-Za-z][A-Za-z0-9_.+-]{2,}")) {
                string value = term.Value.TrimEnd('.').ToLowerInvariant();
                if (generic.IndexOf("|" + value + "|", StringComparison.Ordinal) < 0)
                    terms.Add(value);
            }
            // 中文没有空格分词。没有英文关键词时，用相邻汉字排除完全无关的结果。
            if (terms.Count == 0) {
                string topic = Regex.Replace(query, "今天|今日|最新|实时|官网|官方网站|是什么|怎么样|有哪些|一下", " ");
                foreach (Match part in Regex.Matches(topic, @"[\u3400-\u9fff]{2,}"))
                    for (int i = 0; i + 1 < part.Length; i++)
                        terms.Add(part.Value.Substring(i, 2));
            }
            foreach (System.Xml.XmlNode item in doc.SelectNodes("/rss/channel/item"))
            {
                string title = item["title"] == null ? "" : item["title"].InnerText;
                string link = item["link"] == null ? "" : item["link"].InnerText;
                string description = item["description"] == null ? "" : WebText(item["description"].InnerText);
                bool relevant = terms.Count == 0;
                string candidate = title + " " + link + " " + description;
                foreach (string term in terms)
                    if (candidate.IndexOf(term, StringComparison.OrdinalIgnoreCase) >= 0) { relevant = true; break; }
                if (!relevant) continue;
                if (results.Length > 0) results.Append(',');
                if (description.Length > 1500) description = description.Substring(0, 1500);
                results.Append("{\"title\":\"").Append(JsonEsc(title)).Append("\",\"url\":\"").Append(JsonEsc(link))
                    .Append("\",\"snippet\":\"").Append(JsonEsc(description)).Append("\"}");
            }
            if (results.Length == 0) throw new Exception("搜索未返回与关键词相关的有效结果，请调整关键词或直接读取来源网页。");
            return "{\"ok\":true,\"source\":\"" + JsonEsc(source) + "\",\"results\":[" + results + "]}";
        }

        /// <summary>
        /// GET {baseUrl}/models，返回 JSON 数组字符串：["model-a","model-b"]
        /// 失败时抛出 Exception（AHK catch 可读 Message）。
        /// </summary>
        public string GetModels(string baseUrl, string apiKey)
        {
            baseUrl = NormalizeBaseUrl(baseUrl);
            if (string.IsNullOrEmpty(baseUrl) || string.IsNullOrEmpty(apiKey))
                throw new Exception("请先填写 API Key 与 API URL");

            string body = Request("GET", baseUrl + "/models", apiKey, null);
            string idsJson = ParseModelIdsJson(body);
            if (idsJson == "[]")
                throw new Exception("未解析到可用模型，请检查 API URL 是否指向 OpenAI 兼容接口");
            return idsJson;
        }

        /// <summary>
        /// POST {baseUrl}/chat/completions。
        /// messagesJson 形如 [{"role":"user","content":"..."},...]
        /// 返回助手 content 文本。
        /// </summary>
        public string ChatCompletion(string baseUrl, string apiKey, string model, string messagesJson)
        {
            return ChatCompletion(baseUrl, apiKey, model, messagesJson, 0.4);
        }

        public string ChatCompletion(string baseUrl, string apiKey, string model, string messagesJson, double temperature)
        {
            return ChatCompletion(baseUrl, apiKey, model, messagesJson, temperature, "");
        }

        public string ChatCompletion(string baseUrl, string apiKey, string model, string messagesJson, double temperature, string toolsJson)
        {
            return ChatCompletionCore(baseUrl, apiKey, CloudPayload(model, messagesJson, temperature, toolsJson), CancellationToken.None);
        }

        private static string CloudPayload(string model, string messagesJson, double temperature, string toolsJson, bool requireTool = false)
        {
            if (string.IsNullOrEmpty(model) || string.IsNullOrEmpty(messagesJson))
                throw new ArgumentException("模型和 messages 不能为空");
            string payload = "{\"model\":\"" + JsonEsc(model) + "\",\"messages\":" + messagesJson;
            if (!Regex.IsMatch(model, @"^(?:openai/)?(?:o[134](?:-|$)|gpt-5(?:[.-]|$))", RegexOptions.IgnoreCase))
                payload += ",\"temperature\":" + temperature.ToString(System.Globalization.CultureInfo.InvariantCulture);
            if (!string.IsNullOrEmpty(toolsJson))
                payload += ",\"tools\":" + toolsJson + ",\"tool_choice\":\"" + (requireTool ? "required" : "auto") + "\"";
            return payload + "}";
        }

        private string ChatCompletionCore(string baseUrl, string apiKey, string payload, CancellationToken token)
        {
            baseUrl = NormalizeBaseUrl(baseUrl);
            if (string.IsNullOrEmpty(baseUrl) || string.IsNullOrEmpty(apiKey))
                throw new Exception("请先在 AI 设置中填写 API Key、API URL 与模型");
            string body = RequestCore("POST", baseUrl + "/chat/completions", apiKey, payload, token);
            return ParseChatResult(body, token);
        }

        private string ChatCompletionStream(string baseUrl, string apiKey, string payload, int seq, CancellationToken token, bool local = false)
        {
            baseUrl = NormalizeBaseUrl(baseUrl);
            if (string.IsNullOrEmpty(baseUrl) || string.IsNullOrEmpty(apiKey))
                throw new Exception("请先在 AI 设置中填写 API Key、API URL 与模型");
            string streaming = "{\"stream\":true," + payload.Substring(1);

            try
            {
                using (var req = new HttpRequestMessage(HttpMethod.Post, baseUrl + "/chat/completions"))
                {
                    req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", apiKey ?? "");
                    try { req.Headers.Accept.ParseAdd("text/event-stream"); } catch { }
                    req.Content = new StringContent(streaming, Encoding.UTF8, "application/json");

                    using (HttpResponseMessage resp = SendChatHeaders(req, baseUrl, local, token))
                    using (token.Register(() => resp.Dispose()))
                    {
                    int code = (int)resp.StatusCode;
                    if (code < 200 || code >= 300)
                    {
                        string errText = "";
                        try {
                            var error = resp.Content.ReadAsStringAsync();
                            if (error.Wait(5000, token)) errText = error.GetAwaiter().GetResult() ?? "";
                        } catch { token.ThrowIfCancellationRequested(); }
                        // 只在接口明确拒绝 tool_choice 时重试一次，保留工具和上层的回执校验。
                        const string requiredTail = ",\"tool_choice\":\"required\"}";
                        if ((code == 400 || code == 422) && payload.EndsWith(requiredTail, StringComparison.Ordinal)
                            && Regex.IsMatch(errText, @"tool[_ ]choice", RegexOptions.IgnoreCase))
                        {
                            string compatible = payload.Substring(0, payload.Length - requiredTail.Length) + "}";
                            return ChatCompletionStream(baseUrl, apiKey, compatible, seq, token, local);
                        }
                        // The bundled server supports SSE. Replaying an invalid local prompt only doubles the wait.
                        if (!local && (code == 400 || code == 404 || code == 422))
                            return ChatCompletionCore(baseUrl, apiKey, payload, token);
                        string snippet = ErrorSnippet(errText);
                        throw new Exception("API 请求失败 HTTP " + code + (snippet.Length > 0 ? "\n" + snippet : ""));
                    }

                    using (Stream stream = resp.Content.ReadAsStreamAsync().ConfigureAwait(false).GetAwaiter().GetResult())
                    using (token.Register(() => { try { stream.Dispose(); } catch { } }))
                    using (var reader = new StreamReader(stream, Encoding.UTF8))
                    {
                        var content = new StringBuilder();
                        var reasoning = new StringBuilder();
                        var tools = new Dictionary<int, ToolAcc>();
                        var media = new MediaReply { Token = token };
                        bool sawReply = false, completed = false;
                        string finishReason = null;
                        var idle = System.Diagnostics.Stopwatch.StartNew();
                        string line;
                        while ((line = ReadStreamLine(reader, token, local ? 120000 - (int)idle.ElapsedMilliseconds : 120000)) != null)
                        {
                            token.ThrowIfCancellationRequested();
                            if (CurrentSeq() != seq)
                                break;
                            line = (line ?? "").Trim();
                            if (line.Length == 0)
                                continue;
                            if (line.StartsWith("data:", StringComparison.OrdinalIgnoreCase))
                                line = line.Substring(5).Trim();
                            if (line == "[DONE]") { completed = true; break; }
                            if (!line.StartsWith("{"))
                                continue;
                            if (line.IndexOf("\"chat.completion.chunk\"") < 0
                                && line.IndexOf("\"message\"") >= 0
                                && line.IndexOf("\"choices\"") >= 0)
                                return ParseChatResult(line, token);
                            if (ApplyStreamChunk(line, content, reasoning, tools, seq, media, ref finishReason))
                            {
                                sawReply = true;
                                idle.Restart();
                            }
                        }
                        token.ThrowIfCancellationRequested();
                        // Some cloud endpoints finish with a reason instead of a [DONE] event.
                        // A clean socket EOF alone does not confirm that the final tool call arrived.
                        if (!completed && (local || String.IsNullOrWhiteSpace(finishReason)))
                            throw new IOException(local ? "本地模型响应中断，请重试。" : "模型响应中断，请重试。");
                        if (tools.Count > 0 && (finishReason == "length" || finishReason == "content_filter"))
                            throw new IOException("模型工具调用未完成，请重试。");
                        if (!sawReply)
                            throw new Exception("无法解析模型回复，请检查接口是否兼容 OpenAI Chat Completions");
                        return BuildStreamResult(content, reasoning, tools, media);
                    }
                    }
                }
            }
            catch (TimeoutException) { throw; }
            catch (Exception ex)
            {
                if (ex.Message != null && ex.Message.StartsWith("API 请求失败"))
                    throw;
                throw RequestFailure(ex);
            }
        }

        private int CurrentSeq()
        {
            lock (_chatLock)
                return _chatSeq;
        }

        private static HttpResponseMessage SendChatHeaders(HttpRequestMessage request, string url, bool local, CancellationToken token)
        {
            using (var deadline = CancellationTokenSource.CreateLinkedTokenSource(token))
            {
                if (local) deadline.CancelAfter(TimeSpan.FromMinutes(3));
                try {
                    return HttpClientFor(url).SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token)
                        .ConfigureAwait(false).GetAwaiter().GetResult();
                } catch (OperationCanceledException) {
                    if (local && !token.IsCancellationRequested)
                        throw new TimeoutException("本地模型未能及时开始响应，请缩短输入或换用较小模型。");
                    throw;
                }
            }
        }

        private bool ApplyStreamChunk(string json, StringBuilder content, StringBuilder reasoning, Dictionary<int, ToolAcc> tools, int seq, MediaReply media, ref string finishReason)
        {
            var doc = ParseJsonDocument(json);
            ThrowProviderError(doc);
            var choice = doc.SelectSingleNode("/root/choices/item[1]");
            if (choice == null)
                return false;
            finishReason = ReadJsonString(choice, "finish_reason") ?? finishReason;
            var delta = choice.SelectSingleNode("delta[@type='object']");
            if (delta == null)
                return false;
            string piece = ReadReplyContent(delta, media);
            if (!string.IsNullOrEmpty(piece))
            {
                content.Append(piece);
                lock (_chatLock)
                {
                    if (seq == _chatSeq)
                        _chatPartial.Append(piece);
                }
            }
            reasoning.Append(ReadJsonString(delta, "reasoning_content")
                ?? ReadJsonString(delta, "reasoning") ?? ReadJsonString(delta, "thinking"));
            AccToolNodes(tools, delta.SelectNodes("tool_calls/item"));
            return true;
        }

        // Keep generated artifacts outside transient chat text; history stores local links.
        private sealed class MediaReply
        {
            public readonly Dictionary<string, string> Saved = new Dictionary<string, string>();
            public readonly StringBuilder Audio = new StringBuilder();
            public string AudioFormat = "wav";
            public CancellationToken Token;
        }

        private static string ReadReplyContent(System.Xml.XmlNode message, MediaReply media)
        {
            var text = new StringBuilder(ReadJsonString(message, "content") ?? "");
            foreach (System.Xml.XmlNode part in message.SelectNodes("content[@type='array']/item | images/item | files/item"))
            {
                string type = ReadJsonString(part, "type") ?? "";
                if (type == "text" || type == "output_text")
                {
                    text.Append(ReadJsonString(part, "text"));
                    continue;
                }
                var file = part.SelectSingleNode("file[@type='object']") ?? part;
                string source = ReadJsonString(part, "image_url")
                    ?? ReadJsonString(part.SelectSingleNode("image_url[@type='object']") ?? part, "url")
                    ?? ReadJsonString(file, "file_data") ?? ReadJsonString(file, "file_url")
                    ?? ReadJsonString(part, "b64_json") ?? ReadJsonString(part, "data");
                string mime = ReadJsonString(part, "mime_type") ?? ReadJsonString(file, "mime_type") ?? "";
                if (mime == "" && (type == "image" || type == "output_image")) mime = "image/png";
                if (source == null) continue; // file IDs alone cannot be downloaded without a provider-specific API.
                string name = ReadJsonString(file, "filename") ?? ReadJsonString(file, "name") ?? "";
                text.Append("\n\n").Append(SaveReplyMedia(source, name, mime, media));
            }
            var audio = message.SelectSingleNode("audio[@type='object']");
            if (audio != null)
            {
                string data = ReadJsonString(audio, "data");
                if (data != null)
                {
                    // Streaming audio is split across deltas; decode only after the last chunk.
                    if (media.Audio.Length + data.Length > 140 * 1024 * 1024)
                        throw new Exception("模型音频超过100MB保存上限。");
                    media.Audio.Append(data);
                }
                media.AudioFormat = ReadJsonString(audio, "format") ?? media.AudioFormat;
                text.Append(ReadJsonString(audio, "transcript"));
            }
            return text.ToString();
        }

        private static string FinishReplyMedia(string text, MediaReply media)
        {
            if (media.Audio.Length > 0)
                text += "\n\n" + SaveReplyMedia(media.Audio.ToString(), "audio." + media.AudioFormat,
                    "audio/" + media.AudioFormat, media);
            // Download Markdown artifacts on the request worker, never on the WPF/AHK UI thread.
            return Regex.Replace(text ?? "", @"(!?)\[([^\]\r\n]*)\]\((https?://[^\s)]+|data:[^\s)]+)\)", delegate(Match m) {
                string source = m.Groups[3].Value;
                string name = m.Groups[2].Value;
                string extension = "";
                Uri uri;
                if (Uri.TryCreate(source, UriKind.Absolute, out uri) && uri.Scheme != "data")
                    extension = Path.GetExtension(uri.AbsolutePath);
                if (m.Groups[1].Value != "!" && !source.StartsWith("data:", StringComparison.OrdinalIgnoreCase)
                    && !Regex.IsMatch(extension, @"^\.(png|jpe?g|gif|bmp|webp|tiff?|mp3|wav|ogg|flac|m4a|aac|opus|pdf|txt|csv|json|zip|docx?|xlsx?|pptx?)$", RegexOptions.IgnoreCase))
                    return m.Value;
                return SaveReplyMedia(source, name, "", media);
            });
        }

        private static string MediaExtension(string mime)
        {
            switch ((mime ?? "").Split(';')[0].ToLowerInvariant())
            {
                case "image/png": return ".png";
                case "image/jpeg": return ".jpg";
                case "image/gif": return ".gif";
                case "image/webp": return ".webp";
                case "image/bmp": return ".bmp";
                case "audio/mpeg": case "audio/mp3": return ".mp3";
                case "audio/wav": case "audio/x-wav": return ".wav";
                case "audio/ogg": return ".ogg";
                case "audio/opus": return ".opus";
                case "audio/flac": return ".flac";
                case "audio/aac": return ".aac";
                case "audio/mp4": case "audio/m4a": return ".m4a";
                case "application/pdf": return ".pdf";
                case "text/plain": return ".txt";
                case "application/json": return ".json";
                case "application/zip": return ".zip";
                default: return ".bin";
            }
        }

        private static string SaveReplyMedia(string source, string label, string mime, MediaReply media)
        {
            string cached;
            if (media.Saved.TryGetValue(source, out cached)) return cached;
            media.Token.ThrowIfCancellationRequested();
            string path = null;
            try
            {
                if (media.Saved.Count >= 20) throw new Exception("单次回复附件超过20个。");
                const int maxBytes = 100 * 1024 * 1024;
                byte[] data;
                string suggested = label ?? "";
                if (source.StartsWith("data:", StringComparison.OrdinalIgnoreCase) || !Regex.IsMatch(source, @"^https?://", RegexOptions.IgnoreCase))
                {
                    string encoded = source;
                    if (source.StartsWith("data:", StringComparison.OrdinalIgnoreCase))
                    {
                        int comma = source.IndexOf(',');
                        if (comma < 0 || !source.Substring(0, comma).EndsWith(";base64", StringComparison.OrdinalIgnoreCase))
                            throw new Exception("附件不是有效的 Base64 data URL。");
                        mime = source.Substring(5, comma - 5).Split(';')[0];
                        encoded = source.Substring(comma + 1);
                    }
                    if (encoded.Length > (maxBytes + 2L) / 3 * 4) throw new Exception("附件超过100MB。");
                    data = Convert.FromBase64String(encoded);
                }
                else
                {
                    Uri uri;
                    if (!Uri.TryCreate(source, UriKind.Absolute, out uri) || uri.UserInfo != "")
                        throw new Exception("附件地址无效。");
                    if (string.IsNullOrEmpty(Path.GetExtension(suggested)))
                        suggested = Uri.UnescapeDataString(Path.GetFileName(uri.AbsolutePath));
                    using (var timeout = CancellationTokenSource.CreateLinkedTokenSource(media.Token))
                    using (var request = new HttpRequestMessage(HttpMethod.Get, uri))
                    {
                        timeout.CancelAfter(TimeSpan.FromSeconds(60));
                        // No model API credentials are forwarded to artifact hosts.
                        using (var response = Client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, timeout.Token).GetAwaiter().GetResult())
                        {
                            response.EnsureSuccessStatusCode();
                            if (response.Content.Headers.ContentLength > maxBytes) throw new Exception("附件超过100MB。");
                            if (response.Content.Headers.ContentType != null) mime = response.Content.Headers.ContentType.MediaType;
                            using (var stream = response.Content.ReadAsStreamAsync().GetAwaiter().GetResult())
                            using (var bytes = new MemoryStream())
                            {
                                byte[] buffer = new byte[81920];
                                int count;
                                while ((count = stream.ReadAsync(buffer, 0, buffer.Length, timeout.Token).GetAwaiter().GetResult()) > 0)
                                {
                                    if (bytes.Length + count > maxBytes) throw new Exception("附件超过100MB。");
                                    bytes.Write(buffer, 0, count);
                                }
                                data = bytes.ToArray();
                            }
                        }
                    }
                }
                if (data.Length == 0 || data.Length > maxBytes) throw new Exception("附件为空或超过100MB。");
                suggested = Regex.Replace(Path.GetFileName(suggested), @"[\x00-\x1f<>:""/\\|?*\[\]]", "_");
                if (suggested.Length > 100) suggested = suggested.Substring(suggested.Length - 100);
                string ext = MediaExtension(mime);
                if (string.IsNullOrEmpty(suggested)) suggested = "artifact";
                if (string.IsNullOrEmpty(Path.GetExtension(suggested))) suggested += ext;
                string directory = artifactDirectory;
                Directory.CreateDirectory(directory);
                path = Path.Combine(directory, Guid.NewGuid().ToString("N") + "_" + suggested);
                media.Token.ThrowIfCancellationRequested();
                File.WriteAllBytes(path, data);
                string url = "rmtfile:///" + path.Replace('\\', '/').Replace("%", "%25").Replace("(", "%28").Replace(")", "%29").Replace(" ", "%20");
                string link = "[" + suggested + "](" + url + ")";
                media.Saved[source] = link;
                return link;
            }
            catch (OperationCanceledException) { throw; }
            catch (Exception)
            {
                if (path != null && File.Exists(path)) File.Delete(path);
                // Retain successful text and other attachments when one artifact fails.
                return "[附件保存失败]";
            }
        }


        private static string ReadJsonString(System.Xml.XmlNode node, string key)
        {
            var value = node.SelectSingleNode(key + "[@type='string']");
            return value == null ? null : value.InnerText;
        }

        private static void ThrowProviderError(System.Xml.XmlDocument doc)
        {
            var error = doc.SelectSingleNode("/root/error[not(@type='null')]");
            if (error == null)
                return;
            string message = ReadJsonString(error, "message") ?? error.InnerText;
            if (message.Length > 180)
                message = message.Substring(0, 180);
            throw new Exception("模型服务返回错误：" + message);
        }

        private static string ErrorSnippet(string body)
        {
            string message = (body ?? "").Trim();
            // Gateway error pages may contain an entire HTML document; retain the HTTP status.
            if (message.StartsWith("<", StringComparison.Ordinal))
                return "";
            if (message.StartsWith("{", StringComparison.Ordinal))
            {
                try
                {
                    var doc = ParseJsonDocument(message);
                    var root = doc.DocumentElement;
                    var error = root == null ? null : root.SelectSingleNode("error[@type='object']");
                    message = (error == null ? null : ReadJsonString(error, "message"))
                        ?? (root == null ? null : ReadJsonString(root, "message") ?? ReadJsonString(root, "error"))
                        ?? "";
                }
                catch { return ""; }
            }
            message = message.Replace("\r", " ").Replace("\n", " ").Trim();
            return message.Length > 180 ? message.Substring(0, 180) : message;
        }

        private static string ReadStreamLine(StreamReader reader, CancellationToken token, int remainingMs)
        {
            Task<string> read = reader.ReadLineAsync();
            if (remainingMs <= 0 || !read.Wait(remainingMs, token))
                throw new TimeoutException("模型响应流超时，请重试");
            return read.GetAwaiter().GetResult();
        }

        private static System.Xml.XmlDocument ParseJsonDocument(string json)
        {
            var doc = new System.Xml.XmlDocument();
            using (var reader = System.Runtime.Serialization.Json.JsonReaderWriterFactory.CreateJsonReader(
                Encoding.UTF8.GetBytes(json), System.Xml.XmlDictionaryReaderQuotas.Max))
                doc.Load(reader);
            return doc;
        }

        // Preserve provider continuation metadata without interpreting opaque signatures.
        private static string JsonNode(System.Xml.XmlNode node)
        {
            var doc = new System.Xml.XmlDocument();
            var root = doc.CreateElement("root");
            doc.AppendChild(root);
            foreach (System.Xml.XmlAttribute attribute in node.Attributes)
                root.Attributes.Append((System.Xml.XmlAttribute)doc.ImportNode(attribute, true));
            foreach (System.Xml.XmlNode child in node.ChildNodes)
                root.AppendChild(doc.ImportNode(child, true));
            using (var stream = new MemoryStream())
            {
                using (var writer = System.Runtime.Serialization.Json.JsonReaderWriterFactory.CreateJsonWriter(stream, Encoding.UTF8, false))
                using (var reader = new System.Xml.XmlNodeReader(doc))
                    writer.WriteNode(reader, false);
                return Encoding.UTF8.GetString(stream.ToArray());
            }
        }

        private static string ToolArguments(System.Xml.XmlNode function)
        {
            var obj = function.SelectSingleNode("arguments[@type='object']");
            return obj == null ? ReadJsonString(function, "arguments") : JsonNode(obj);
        }

        private static void AccToolNodes(Dictionary<int, ToolAcc> map, System.Xml.XmlNodeList nodes)
        {
            // Decode every array entry; regex over the whole array loses parallel calls.
            foreach (System.Xml.XmlNode node in nodes)
            {
                int idx;
                var indexNode = node.SelectSingleNode("index");
                // 单个无索引调用按 0 处理。并行分片无法可靠归属时拒绝执行。
                if (indexNode == null && nodes.Count == 1 && (map.Count == 0 || (map.Count == 1 && map.ContainsKey(0))))
                    idx = 0;
                else if (indexNode == null || !int.TryParse(indexNode.InnerText, out idx))
                    throw new InvalidDataException("Missing tool call index");
                ToolAcc acc;
                if (!map.TryGetValue(idx, out acc))
                {
                    acc = new ToolAcc();
                    map[idx] = acc;
                }
                var id = node.SelectSingleNode("id");
                var name = node.SelectSingleNode("function/name");
                var function = node.SelectSingleNode("function");
                if (id != null && id.InnerText.Length > 0) acc.Id = id.InnerText;
                if (name != null && name.InnerText.Length > 0) acc.Name = name.InnerText;
                if (function != null) acc.Args.Append(ToolArguments(function));
                var extra = node.SelectSingleNode("extra_content[@type='object']");
                if (extra != null) acc.ExtraContent = JsonNode(extra);
            }
        }
        private static string BuildStreamResult(StringBuilder content, StringBuilder reasoning, Dictionary<int, ToolAcc> tools, MediaReply media)
        {
            string text = content != null ? content.ToString() : "";
            string think = reasoning != null ? reasoning.ToString() : "";
            string callsJson = "";
            if (tools != null && tools.Count > 0)
            {
                var calls = new StringBuilder();
                List<int> keys = new List<int>(tools.Keys);
                keys.Sort();
                foreach (int k in keys)
                {
                    ToolAcc acc = tools[k];
                    if (calls.Length > 0)
                        calls.Append(',');
                    string id = string.IsNullOrEmpty(acc.Id) ? ("call_" + k) : acc.Id;
                    calls.Append("{\"id\":\"").Append(JsonEsc(id))
                        .Append("\",\"name\":\"").Append(JsonEsc(acc.Name ?? ""))
                        .Append("\",\"arguments\":\"").Append(JsonEsc(acc.Args != null ? acc.Args.ToString() : ""))
                        .Append("\"");
                    if (!string.IsNullOrEmpty(acc.ExtraContent)) calls.Append(",\"extra_content\":").Append(acc.ExtraContent);
                    calls.Append("}");
                }
                callsJson = calls.ToString();
            }
            return WrapChatPayload(FinishReplyMedia(text, media), think, callsJson);
        }

        private static string WrapChatPayload(string content, string reasoning, string callsJson)
        {
            bool hasCalls = !string.IsNullOrEmpty(callsJson);
            bool hasReason = !string.IsNullOrEmpty(reasoning);
            if (!hasCalls && !hasReason)
                return content ?? "";
            return "§TOOLS§{\"content\":\"" + JsonEsc(content ?? "")
                + "\",\"reasoning_content\":\"" + JsonEsc(reasoning ?? "")
                + "\",\"calls\":[" + (callsJson ?? "") + "]}";
        }

        private class ToolAcc
        {
            public string Id = "";
            public string Name = "";
            public string ExtraContent = "";
            public StringBuilder Args = new StringBuilder();
        }

        /// <summary>
        /// 异步发起对话。AHK 经 COM 只能看到一个签名，必须固定 5 个参数（toolsJson 可空串）。
        /// </summary>
        private static HttpClient HttpClientFor(string baseUrl)
        {
            Uri uri;
            return Uri.TryCreate(baseUrl, UriKind.Absolute, out uri) && uri.IsLoopback ? LocalClient : Client;
        }

        public void BeginChatCompletion(string baseUrl, string apiKey, string model, string messagesJson, string toolsJson)
        {
            BeginChatCore(baseUrl, apiKey, model, CloudPayload(model, messagesJson, 0.4, toolsJson), null, null, null);
        }

        // COM 调用保持不同方法名，避免重载歧义。
        public void BeginRequiredToolChat(string baseUrl, string apiKey, string model, string messagesJson, string toolsJson)
        {
            BeginChatCore(baseUrl, apiKey, model, CloudPayload(model, messagesJson, 0.4, toolsJson, true), null, null, null);
        }

        // The policy layer supplies one complete local request, independent of streaming.
        public void BeginLocalChatRequest(string executable, string modelPath, string projector, string model, string payload)
        {
            BeginChatCore("", "", model, payload, executable, modelPath, projector);
        }

        public string LocalChatRequest(string executable, string modelPath, string projector, string model, string payload)
        {
            return localRuntime.Invoke(executable, modelPath, projector, model, CancellationToken.None,
                (url, secret) => ChatCompletionCore(url, secret, payload, CancellationToken.None));
        }

        public bool VerifyLocalRuntimeArchive(string path, string sha256)
        {
            using (var file = File.OpenRead(path))
            using (var hash = System.Security.Cryptography.SHA256.Create())
                return String.Equals(BitConverter.ToString(hash.ComputeHash(file)).Replace("-", ""), sha256, StringComparison.OrdinalIgnoreCase);
        }

        public string GetLocalConnection(string executable, string modelPath, string projector, string model)
        {
            return localRuntime.Invoke(executable, modelPath, projector, model, CancellationToken.None,
                (url, secret) => "{\"url\":\"" + JsonEsc(url) + "\",\"key\":\"" + JsonEsc(secret) + "\"}");
        }

        // Separate state from chat: macro judgments/translations may warm up the
        // same server without overwriting the assistant's streamed result.
        public void BeginLocalConnection(string executable, string modelPath, string projector, string model)
        {
            lock (connectionLock) {
                if (connectionCts != null) connectionCts.Cancel();
                connectionCts = new CancellationTokenSource();
                CancellationToken token = connectionCts.Token;
                connectionTask = Task.Run(() => localRuntime.Invoke(executable, modelPath, projector, model, token,
                    (url, secret) => "{\"url\":\"" + JsonEsc(url) + "\",\"key\":\"" + JsonEsc(secret) + "\"}"));
            }
        }

        public int GetLocalConnectionState()
        {
            lock (connectionLock) {
                if (connectionTask == null) return 0;
                if (!connectionTask.IsCompleted) return 1;
                return connectionTask.IsFaulted || connectionTask.IsCanceled ? 3 : 2;
            }
        }

        public string TakeLocalConnection()
        {
            Task<string> pending;
            lock (connectionLock) { pending = connectionTask; connectionTask = null; }
            if (pending == null) throw new InvalidOperationException("本地模型启动失败，请检查模型文件与运行组件。");
            return pending.GetAwaiter().GetResult();
        }

        public void CancelLocalConnection()
        {
            lock (connectionLock) {
                if (connectionCts != null) connectionCts.Cancel();
                connectionTask = null;
            }
        }

        public bool IsLocalModelLoading() { return localRuntime.Loading; }
        public void StopLocalModel()
        {
            CancelLocalConnection();
            bool cancel;
            lock (_chatLock) cancel = _chatIsLocal && _chatState == 1;
            if (cancel) CancelChat();
            localRuntime.Stop();
        }

        private void BeginChatCore(string baseUrl, string apiKey, string model, string payload,
            string executable, string modelPath, string projector)
        {
            int seq;
            var cts = new CancellationTokenSource();
            CancellationTokenSource previous;
            lock (_chatLock)
            {
                // 始终开新请求：递增 seq 使旧 Task 结果被丢弃，避免 state==1 时静默 return 导致无回复
                _chatIsLocal = executable != null;
                _chatState = 1;
                _chatResult = "";
                _chatError = "";
                _chatPartial.Clear();
                _chatSnapshot = "";
                _chatSeq++;
                seq = _chatSeq;
                previous = _chatCts;
                _chatCts = cts;
            }
            CancelPrevious(previous);
            CancellationToken token = cts.Token;
            Task.Run(() =>
            {
                try
                {
                    if (CurrentSeq() != seq) return;
                    string r = executable == null
                        ? ChatCompletionStream(baseUrl, apiKey, payload, seq, token)
                        : localRuntime.Invoke(executable, modelPath, projector, model, token,
                            (url, secret) => ChatCompletionStream(url, secret, payload, seq, token, true));
                    lock (_chatLock)
                    {
                        if (seq != _chatSeq)
                            return;
                        _chatResult = r ?? "";
                        _chatState = 2;
                    }
                }
                catch (Exception ex)
                {
                    Exception failure = ex.GetBaseException();
                    if (token.IsCancellationRequested)
                    {
                        lock (_chatLock)
                        {
                            if (seq != _chatSeq)
                                return;
                            _chatState = 0;
                            _chatResult = "";
                            _chatError = "";
                        }
                        return;
                    }
                    lock (_chatLock)
                    {
                        if (seq != _chatSeq)
                            return;
                        _chatError = failure is OperationCanceledException
                            ? "模型请求超时，请检查网络或稍后重试。"
                            : ex.Message ?? "请求失败";
                        _chatState = 3;
                    }
                }
            });
        }

        // Network cancellation may synchronously close a stream. Never run those callbacks on the UI thread.
        private static void CancelPrevious(CancellationTokenSource previous)
        {
            if (previous == null) return;
            Task.Run(() => { try { previous.Cancel(); } catch (AggregateException) { } });
        }

        /// <summary>取消进行中的对话请求。休眠/暂停/终止宏不要调用这个。</summary>
        public void CancelChat()
        {
            CancellationTokenSource previous;
            lock (_chatLock)
            {
                _chatSeq++;
                _chatState = 0;
                _chatResult = "";
                _chatError = "";
                _chatPartial.Clear();
                _chatSnapshot = "";
                previous = _chatCts;
                _chatCts = null;
            }
            CancelPrevious(previous);
        }

        /// <summary>0=空闲 1=进行中 2=成功 3=失败</summary>
        public int GetChatState()
        {
            lock (_chatLock)
                return _chatState;
        }

        /// <summary>取走结果并回到 idle。失败时抛出含 API 信息的异常。</summary>
        public string TakeChatResult()
        {
            lock (_chatLock)
            {
                int st = _chatState;
                string r = _chatResult ?? "";
                string err = _chatError ?? "请求失败";
                _chatState = 0;
                _chatResult = "";
                _chatError = "";
                _chatPartial.Clear();
                _chatSnapshot = "";
                if (st == 3)
                    throw new Exception(err);
                return r;
            }
        }

        /// <summary>流式生成中已收到的正文（不含工具标记）。AHK 轮询刷新气泡。</summary>
        public string PeekChatPartial()
        {
            lock (_chatLock)
            {
                if (_chatSnapshot.Length != _chatPartial.Length)
                    _chatSnapshot = _chatPartial.ToString();
                return _chatSnapshot;
            }
        }

        /// <summary>
        /// 通用请求：返回响应正文；非 2xx 抛出含状态码与片段的异常。
        /// </summary>
        public string Request(string method, string url, string apiKey, string jsonBody)
        {
            return RequestCore(method, url, apiKey, jsonBody, CancellationToken.None);
        }

        private string RequestCore(string method, string url, string apiKey, string jsonBody, CancellationToken token)
        {
            try
            {
                using (var req = new HttpRequestMessage(new HttpMethod((method ?? "GET").ToUpperInvariant()), url))
                {
                    req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", apiKey ?? "");
                    if (jsonBody != null && string.Equals(method, "POST", StringComparison.OrdinalIgnoreCase))
                    {
                        req.Content = new StringContent(jsonBody, Encoding.UTF8, "application/json");
                    }

                    using (HttpResponseMessage resp = HttpClientFor(url).SendAsync(req, token).ConfigureAwait(false).GetAwaiter().GetResult())
                    {
                        string text = resp.Content.ReadAsStringAsync().ConfigureAwait(false).GetAwaiter().GetResult() ?? "";
                        int code = (int)resp.StatusCode;
                        if (code < 200 || code >= 300)
                        {
                            string snippet = ErrorSnippet(text);
                            throw new Exception("API 请求失败 HTTP " + code + (snippet.Length > 0 ? "\n" + snippet : ""));
                        }
                        return text;
                    }
                }
            }
            catch (Exception ex)
            {
                if (ex.Message != null && ex.Message.StartsWith("API 请求失败"))
                    throw;
                throw RequestFailure(ex);
            }
        }

        // COM 只显示最外层 Message；保留根因，否则 TLS/DNS/代理失败只剩“发送请求时出错”。
        private static Exception RequestFailure(Exception error)
        {
            if (error is OperationCanceledException)
                return new Exception("模型请求超时，请检查网络或稍后重试。", error);
            var messages = new List<string>();
            for (Exception current = error; current != null; current = current.InnerException)
            {
                string message = (current.Message ?? "").Trim();
                if (message.Length > 0 && !messages.Contains(message))
                    messages.Add(message);
            }
            return new Exception("网络请求失败：" + string.Join(" → ", messages.ToArray()), error);
        }

        public static string NormalizeBaseUrl(string url)
        {
            if (url == null)
                return "";
            url = url.Trim().TrimEnd('/', '\\');
            return url;
        }

        private static string JsonEsc(string s)
        {
            if (s == null)
                return "";
            return s.Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r\n", "\\n")
                .Replace("\n", "\\n")
                .Replace("\r", "\\n")
                .Replace("\t", "\\t");
        }

        private static string ParseModelIdsJson(string body)
        {
            var sb = new StringBuilder();
            sb.Append('[');
            bool first = true;
            foreach (Match m in Regex.Matches(body ?? "", "\"id\"\\s*:\\s*\"([^\"]+)\""))
            {
                if (!first)
                    sb.Append(',');
                first = false;
                sb.Append('"').Append(JsonEsc(m.Groups[1].Value)).Append('"');
            }
            sb.Append(']');
            return sb.ToString();
        }

        private static string ParseChatResult(string body, CancellationToken token = default(CancellationToken))
        {
            if (string.IsNullOrEmpty(body))
                throw new Exception("无法解析模型回复，请检查接口是否兼容 OpenAI Chat Completions");

            var doc = ParseJsonDocument(body);
            ThrowProviderError(doc);
            var message = doc.SelectSingleNode("/root/choices/item[1]/message[@type='object']");
            if (message == null)
                throw new Exception("无法解析模型回复，请检查接口是否兼容 OpenAI Chat Completions");
            var media = new MediaReply { Token = token };
            string content = ReadReplyContent(message, media);
            string reasoning = ReadJsonString(message, "reasoning_content")
                ?? ReadJsonString(message, "reasoning") ?? ReadJsonString(message, "thinking");
            var calls = new StringBuilder();
            foreach (System.Xml.XmlNode node in message.SelectNodes("tool_calls/item"))
            {
                var function = node.SelectSingleNode("function");
                string name = function == null ? null : ReadJsonString(function, "name");
                if (string.IsNullOrEmpty(name))
                    continue;
                if (calls.Length > 0)
                    calls.Append(',');
                string id = ReadJsonString(node, "id") ?? ("call_" + calls.Length);
                calls.Append("{\"id\":\"").Append(JsonEsc(id))
                    .Append("\",\"name\":\"").Append(JsonEsc(name))
                    .Append("\",\"arguments\":\"").Append(JsonEsc(ToolArguments(function) ?? ""))
                    .Append("\"");
                var extra = node.SelectSingleNode("extra_content[@type='object']");
                if (extra != null) calls.Append(",\"extra_content\":").Append(JsonNode(extra));
                calls.Append("}");
            }
            return WrapChatPayload(FinishReplyMedia(content, media), reasoning, calls.ToString());
        }

    }
}
