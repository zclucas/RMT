// Chat-local media behaviour. No progress events cross the AHK bridge.
using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

public partial class AhkWpfEngine
{
    // 窄小窗口中给历史和工具栏留出空间，长文本在输入框内部滚动。
    private static readonly DependencyProperty ChatInputFitProperty =
        DependencyProperty.RegisterAttached("ChatInputFit", typeof(bool), typeof(AhkWpfEngine), new PropertyMetadata(false));

    private void FitChatInput(Grid wrap, string tab)
    {
        var header = win.FindName("AiHeader_" + tab) as FrameworkElement;
        var foot = win.FindName("SideAiFoot_" + tab) as FrameworkElement;
        var inner = win.FindName("AiInputInner_" + tab) as Grid;
        if (header == null || foot == null || inner == null || (bool)inner.GetValue(ChatInputFitProperty)) return;
        inner.SetValue(ChatInputFitProperty, true);
        Action fit = () => {
            if (!wrap.IsVisible || !foot.IsVisible || inner.ActualHeight <= 0) return;
            double chrome = foot.ActualHeight - inner.ActualHeight;
            double available = wrap.ActualHeight - header.ActualHeight - chrome - 10;
            double limit = Math.Max(inner.MinHeight, Math.Floor(available * 0.6));
            if (inner.MaxHeight != limit) inner.MaxHeight = limit;
        };
        SizeChangedEventHandler resize = (sender, e) => { if (e.HeightChanged) fit(); };
        wrap.SizeChanged += resize;
        header.SizeChanged += resize;
        foot.SizeChanged += resize;
        inner.SizeChanged += resize;
        foot.IsVisibleChanged += (sender, e) => fit();
        fit();
    }

    private static readonly DependencyProperty ChatMediaStateProperty = DependencyProperty.RegisterAttached(
        "ChatMediaState", typeof(object), typeof(AhkWpfEngine), new PropertyMetadata(null));
    private ChatMediaPlayer _activeChatMedia;

    // History slots start empty and long replies may grow over several frames.
    // Preserve the visible row, combining all changes from the same layout pass.
    private static readonly DependencyProperty PendingChatHeight = DependencyProperty.RegisterAttached(
        "PendingChatHeight", typeof(double), typeof(AhkWpfEngine), new PropertyMetadata(0.0));

    private static void AnchorOlderChatRow(ItemsControl items, FrameworkElement row)
    {
        if (row == null) return;
        row.SizeChanged += delegate(object sender, SizeChangedEventArgs e)
        {
            if (!e.HeightChanged || e.NewSize.Height <= e.PreviousSize.Height) return;
            DependencyObject parent = items;
            while (parent != null && !(parent is ScrollViewer))
                parent = VisualTreeHelper.GetParent(parent);
            var scroll = parent as ScrollViewer;
            if (scroll == null) return;
            if (e.PreviousSize.Height > 0 && row.TranslatePoint(new Point(), scroll).Y + e.PreviousSize.Height > 1)
                return;
            double pending = (double)scroll.GetValue(PendingChatHeight);
            scroll.SetValue(PendingChatHeight, pending + e.NewSize.Height - e.PreviousSize.Height);
            if (pending > 0) return;
            scroll.Dispatcher.BeginInvoke(DispatcherPriority.Loaded, new Action(delegate
            {
                double height = (double)scroll.GetValue(PendingChatHeight);
                scroll.ClearValue(PendingChatHeight);
                if (items.Items.Contains(row))
                    scroll.ScrollToVerticalOffset(scroll.VerticalOffset + height);
            }));
        };
    }

    // One WPF text layout slice per dispatcher turn. Keep a single selectable
    // document and append inside the original run to preserve its formatting.
    private const int ChatSlice = 1024;
    private readonly Queue<Func<bool>> _chatSlices = new Queue<Func<bool>>();
    private bool _chatSlicePosted;

    private void ScheduleChatSlice(Dispatcher dispatcher)
    {
        if (_chatSlicePosted || _chatSlices.Count == 0) return;
        _chatSlicePosted = true;
        dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(delegate
        {
            try
            {
                var slice = _chatSlices.Dequeue();
                if (slice()) _chatSlices.Enqueue(slice);
            }
            finally
            {
                _chatSlicePosted = false;
                ScheduleChatSlice(dispatcher);
            }
        }));
    }

    // Dragging the splitter otherwise reflows every off-screen document for
    // every mouse move. Keep the last layout until the width settles.
    private void DeferChatResize(Border card, RichTextBox box)
    {
        var settle = new DispatcherTimer(DispatcherPriority.Background, card.Dispatcher);
        settle.Interval = TimeSpan.FromMilliseconds(120);
        bool queued = false;
        card.ClipToBounds = true;
        box.HorizontalAlignment = HorizontalAlignment.Left;
        Action resize = delegate
        {
            if (!card.IsLoaded || card.ActualWidth <= 0) return;
            var padding = card.Padding;
            var stroke = card.BorderThickness;
            double width = card.ActualWidth - padding.Left - padding.Right - stroke.Left - stroke.Right;
            if (width > 0 && (Double.IsNaN(box.Width) || Math.Abs(width - box.Width) >= 0.5))
                box.Width = width;
        };
        card.Loaded += delegate { resize(); };
        card.Unloaded += delegate { settle.Stop(); };
        card.SizeChanged += delegate(object sender, SizeChangedEventArgs e)
        {
            if (!e.WidthChanged || !card.IsLoaded) return;
            settle.Stop();
            settle.Start();
        };
        settle.Tick += delegate
        {
            settle.Stop();
            if (queued) return;
            queued = true;
            _chatSlices.Enqueue(delegate
            {
                queued = false;
                if (!settle.IsEnabled) resize();
                return false;
            });
            ScheduleChatSlice(card.Dispatcher);
        };
    }

    private void PrepareChatText(Border card, RichTextBox box)
    {
        // Never detach named links, controls or formatted spans from the live tree.
        var paragraphs = new Queue<Paragraph>();
        int length = 0;
        foreach (Block block in box.Document.Blocks)
        {
            var paragraph = block as Paragraph;
            if (paragraph == null || paragraph.Inlines.Count != 1) return;
            var run = paragraph.Inlines.FirstInline as Run;
            if (run == null) return;
            length += run.Text.Length;
            paragraphs.Enqueue(paragraph);
        }
        if (length <= ChatSlice * 2) return;
        DeferChatResize(card, box);
        box.Document.Blocks.Clear();
        Paragraph current = null;
        string text = null;
        int offset = 0;
        Func<bool> append = delegate
        {
            int budget = ChatSlice;
            while (budget > 0 && (current != null || paragraphs.Count > 0))
            {
                if (current == null)
                {
                    current = paragraphs.Dequeue();
                    text = ((Run)current.Inlines.FirstInline).Text;
                    offset = 0;
                }
                int end = Math.Min(text.Length, offset + budget);
                if (end < text.Length && char.IsHighSurrogate(text[end - 1])) end++;
                if (offset == 0)
                {
                    if (end < text.Length)
                        ((Run)current.Inlines.FirstInline).Text = text.Substring(0, end);
                    box.Document.Blocks.Add(current);
                }
                else current.Inlines.FirstInline.ContentEnd.InsertTextInRun(text.Substring(offset, end - offset));
                budget -= end - offset;
                offset = end;
                if (offset == text.Length) current = null;
            }
            return current != null || paragraphs.Count != 0;
        };
        append();
        bool scheduled = false, finished = false;
        box.Loaded += delegate
        {
            if (scheduled || finished) return;
            scheduled = true;
            _chatSlices.Enqueue(delegate
            {
                if (!box.IsLoaded)
                {
                    scheduled = false;
                    return false;
                }
                DependencyObject parent = box;
                do { parent = VisualTreeHelper.GetParent(parent); }
                while (parent != null && !(parent is ScrollViewer));
                var scroll = parent as ScrollViewer;
                bool follow = scroll != null && scroll.ScrollableHeight - scroll.VerticalOffset <= 12;
                finished = !append();
                if (follow) scroll.ScrollToEnd();
                return !finished;
            });
            ScheduleChatSlice(box.Dispatcher);
        };
    }

    private void InitChatMediaElement(FrameworkElement element)
    {
        string tag = element.Tag as string;
        if (tag == null || element.GetValue(ChatMediaStateProperty) != null) return;
        var image = element as Image;
        if (image != null && tag.StartsWith("RmtChatImage|", StringComparison.Ordinal))
        {
            element.SetValue(ChatMediaStateProperty, true);
            string path = tag.Substring(13);
            // Reserve geometry in XAML; decode a thumbnail on a bounded worker queue.
            ChatImageRequest request = null;
            image.Loaded += delegate
            {
                if (image.Source == null)
                    QueueChatThumbnail(request = new ChatImageRequest(image, path));
            };
            image.Unloaded += delegate { if (request != null) request.Cancelled = true; };
            return;
        }
        var border = element as Border;
        if (border != null && tag == "AiMessageReady" && border.Child is RichTextBox)
        {
            PrepareChatText(border, (RichTextBox)border.Child);
            return;
        }
        bool video = tag.StartsWith("RmtChatVideo|", StringComparison.Ordinal);
        if (border != null && (video || tag.StartsWith("RmtChatAudio|", StringComparison.Ordinal)))
        {
            var player = new ChatMediaPlayer(this, border, tag.Substring(13), video);
            element.SetValue(ChatMediaStateProperty, player);
        }
    }

    private sealed class ChatMediaPlayer
    {
        private readonly AhkWpfEngine _owner;
        private readonly Border _root;
        private readonly Grid _grid;
        private readonly Button _toggle;
        private readonly Slider _seek;
        private readonly TextBlock _time;
        private readonly string _path;
        private readonly bool _video;
        private readonly DispatcherTimer _timer;
        private MediaElement _media;
        private bool _playing, _dragging, _syncing, _ended;

        public ChatMediaPlayer(AhkWpfEngine owner, Border root, string path, bool video)
        {
            _owner = owner; _root = root; _path = path; _video = video;
            _grid = root.Child as Grid;
            if (_grid == null) return;
            foreach (UIElement child in _grid.Children)
            {
                if (child is Button) _toggle = (Button)child;
                else if (child is Slider) _seek = (Slider)child;
                else if (child is TextBlock && (string)((TextBlock)child).Tag == "ChatAudioTime") _time = (TextBlock)child;
            }
            if (_toggle == null || _seek == null || _time == null) return;
            _timer = new DispatcherTimer(DispatcherPriority.Background, root.Dispatcher);
            _timer.Interval = TimeSpan.FromMilliseconds(200);
            _timer.Tick += delegate { SyncPosition(); };
            _toggle.Click += delegate { if (_playing) Pause(); else Play(); };
            _seek.AddHandler(Thumb.DragStartedEvent, new DragStartedEventHandler(delegate { _dragging = true; }));
            _seek.AddHandler(Thumb.DragCompletedEvent, new DragCompletedEventHandler(delegate { _dragging = false; Seek(); }));
            _seek.ValueChanged += delegate
            {
                if (!_syncing)
                {
                    _time.Text = FormatTime(_seek.Value) + " / " + FormatTime(_seek.Maximum);
                    if (!_dragging) Seek();
                }
            };
            root.Unloaded += delegate { Close(); };
            root.IsVisibleChanged += delegate { if (!root.IsVisible) Pause(); };
        }

        private void EnsureMedia()
        {
            if (_media != null) return;
            // No decoder or file handle is created for unplayed history cards.
            var media = new MediaElement { LoadedBehavior = MediaState.Manual, UnloadedBehavior = MediaState.Close,
                Width = 0, Height = 0, IsHitTestVisible = false };
            if (_video)
            {
                media.Width = Double.NaN;
                media.Height = 136;
                media.Stretch = Stretch.Uniform;
                Grid.SetRow(media, 3);
                Grid.SetColumnSpan(media, 2);
            }
            _media = media;
            media.MediaOpened += delegate
            {
                if (_media != media) return;
                if (media.NaturalDuration.HasTimeSpan && media.NaturalDuration.TimeSpan.TotalSeconds > 0)
                {
                    _seek.Maximum = media.NaturalDuration.TimeSpan.TotalSeconds;
                    _seek.IsEnabled = true;
                }
                SyncPosition();
            };
            media.MediaEnded += delegate
            {
                if (_media != media) return;
                _ended = true; _playing = false; _timer.Stop(); _toggle.Content = "▶";
                _syncing = true; _seek.Value = _seek.Maximum; _syncing = false;
                _time.Text = FormatTime(_seek.Maximum) + " / " + FormatTime(_seek.Maximum);
                if (_owner._activeChatMedia == this) _owner._activeChatMedia = null;
            };
            media.MediaFailed += delegate(object sender, ExceptionRoutedEventArgs args)
            {
                if (_media != media) return;
                Close();
                _time.Text = "--:-- / --:--";
                _root.ToolTip = args.ErrorException == null ? _path : args.ErrorException.Message;
            };
            _grid.Children.Add(media);
            media.Source = new Uri(Path.GetFullPath(_path), UriKind.Absolute);
        }

        private void Play()
        {
            try
            {
                if (_owner._activeChatMedia != null && _owner._activeChatMedia != this)
                    _owner._activeChatMedia.Pause();
                EnsureMedia();
                if (_ended) { _media.Position = TimeSpan.Zero; _ended = false; }
                _media.Play(); _playing = true; _toggle.Content = "Ⅱ";
                _owner._activeChatMedia = this; _timer.Start();
            }
            catch (Exception error)
            {
                Close(); _time.Text = "--:-- / --:--"; _root.ToolTip = error.Message;
            }
        }

        private void Pause()
        {
            if (_timer == null) return;
            _timer.Stop();
            if (_media != null) { try { _media.Pause(); } catch { } }
            _playing = false; _toggle.Content = "▶";
            if (_owner._activeChatMedia == this) _owner._activeChatMedia = null;
        }

        private void Close()
        {
            Pause();
            if (_media != null)
            {
                var media = _media; _media = null;
                try { media.Close(); media.Source = null; } catch { }
                _grid.Children.Remove(media);
            }
            _ended = false;
            if (_seek != null)
            {
                _syncing = true; _seek.Value = 0; _seek.IsEnabled = false; _syncing = false;
            }
        }

        private void Seek()
        {
            if (_media == null || !_seek.IsEnabled) return;
            try { _media.Position = TimeSpan.FromSeconds(_seek.Value); _ended = false; } catch { }
        }

        private void SyncPosition()
        {
            if (_media == null || _dragging) return;
            double seconds = _media.Position.TotalSeconds;
            _syncing = true; _seek.Value = seconds; _syncing = false;
            _time.Text = FormatTime(seconds) + " / " + (_seek.IsEnabled ? FormatTime(_seek.Maximum) : "--:--");
        }

        private static string FormatTime(double seconds)
        {
            var value = TimeSpan.FromSeconds(Math.Max(0, seconds));
            return value.TotalHours >= 1 ? value.ToString(@"h\:mm\:ss") : ((int)value.TotalMinutes).ToString("00") + ":" + value.Seconds.ToString("00");
        }
    }

    private sealed class ChatImageRequest
    {
        public WeakReference Target;
        public string Path;
        public Dispatcher Dispatcher;
        public volatile bool Cancelled;
        public bool Chip;

        public ChatImageRequest(Image image, string path)
        {
            Target = new WeakReference(image);
            Path = path;
            Dispatcher = image.Dispatcher;
            Chip = image.Width <= 64;
        }
    }
    private static readonly object ChatImageLock = new object();
    private static readonly Queue<ChatImageRequest> ChatImageQueue = new Queue<ChatImageRequest>();
    private static readonly Dictionary<string, BitmapSource> ChatImageCache = new Dictionary<string, BitmapSource>();
    private static readonly Queue<string> ChatImageCacheOrder = new Queue<string>();
    private static int ChatImageWorkers;

    private static void QueueChatThumbnail(ChatImageRequest request)
    {
        lock (ChatImageLock)
        {
            while (ChatImageQueue.Count > 0 && ChatImageQueue.Peek().Cancelled) ChatImageQueue.Dequeue();
            ChatImageQueue.Enqueue(request);
            if (ChatImageWorkers < 2)
            {
                ChatImageWorkers++;
                ThreadPool.QueueUserWorkItem(delegate { ChatImageWorker(); });
            }
        }
    }

    private static void ChatImageWorker()
    {
        while (true)
        {
            ChatImageRequest request;
            lock (ChatImageLock)
            {
                if (ChatImageQueue.Count == 0) { ChatImageWorkers--; return; }
                request = ChatImageQueue.Dequeue();
            }
            if (request.Cancelled || !request.Target.IsAlive || request.Dispatcher.HasShutdownStarted) continue;
            BitmapSource bitmap = null;
            try
            {
                var file = new FileInfo(request.Path);
                string key = file.FullName + "|" + file.LastWriteTimeUtc.Ticks + "|" + file.Length + (request.Chip ? "|chip" : "");
                lock (ChatImageLock) { ChatImageCache.TryGetValue(key, out bitmap); }
                if (bitmap == null)
                {
                    var decoded = new BitmapImage();
                    using (var input = File.Open(request.Path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    {
                        var metadata = BitmapFrame.Create(input, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None);
                        double scale = Math.Min(1, Math.Min((request.Chip ? 72.0 : 560.0) / metadata.PixelWidth,
                            (request.Chip ? 72.0 : 400.0) / metadata.PixelHeight));
                        int width = Math.Max(1, (int)(metadata.PixelWidth * scale));
                        int height = Math.Max(1, (int)(metadata.PixelHeight * scale));
                        if (request.Cancelled) continue;
                        input.Position = 0;
                        decoded.BeginInit(); decoded.CacheOption = BitmapCacheOption.OnLoad;
                        decoded.DecodePixelWidth = width;
                        decoded.DecodePixelHeight = height;
                        decoded.StreamSource = input; decoded.EndInit(); decoded.Freeze();
                    }
                    bitmap = decoded;
                    lock (ChatImageLock)
                    {
                        if (!ChatImageCache.ContainsKey(key))
                        {
                            while (ChatImageCache.Count >= 24) ChatImageCache.Remove(ChatImageCacheOrder.Dequeue());
                            ChatImageCache.Add(key, bitmap); ChatImageCacheOrder.Enqueue(key);
                        }
                    }
                }
            }
            catch { bitmap = null; } // Keep the caption or chip extension on decode failure.
            if (request.Cancelled) continue;
            try
            {
                var ready = bitmap;
                request.Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(delegate
                {
                    var target = request.Target.Target as Image;
                    if (request.Cancelled || target == null || !target.IsLoaded) return;
                    if (ready == null)
                    {
                        target.Visibility = Visibility.Collapsed;
                        return;
                    }
                    target.Visibility = Visibility.Visible;
                    target.Source = ready;
                    var chip = target.Parent as Grid;
                    if (request.Chip && chip != null && chip.Children.Count == 2 && chip.Children[0] is TextBlock)
                        chip.Children[0].Visibility = Visibility.Collapsed;
                }));
            }
            catch (InvalidOperationException) { }
        }
    }
}
