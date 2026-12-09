// Chat-local media behaviour. No progress events cross the AHK bridge.
using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

public partial class AhkWpfEngine
{
    private static readonly DependencyProperty ChatMediaStateProperty = DependencyProperty.RegisterAttached(
        "ChatMediaState", typeof(object), typeof(AhkWpfEngine), new PropertyMetadata(null));
    private ChatAudioPlayer _activeChatAudio;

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
            image.Loaded += delegate { QueueChatThumbnail(image, path); };
            return;
        }
        var border = element as Border;
        if (border != null && tag.StartsWith("RmtChatAudio|", StringComparison.Ordinal))
        {
            var player = new ChatAudioPlayer(this, border, tag.Substring(13));
            element.SetValue(ChatMediaStateProperty, player);
        }
    }

    private sealed class ChatAudioPlayer
    {
        private readonly AhkWpfEngine _owner;
        private readonly Border _root;
        private readonly Grid _grid;
        private readonly Button _toggle;
        private readonly Slider _seek;
        private readonly TextBlock _time;
        private readonly string _path;
        private readonly DispatcherTimer _timer;
        private MediaElement _media;
        private bool _playing, _dragging, _syncing, _ended;

        public ChatAudioPlayer(AhkWpfEngine owner, Border root, string path)
        {
            _owner = owner; _root = root; _path = path;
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
                if (_owner._activeChatAudio == this) _owner._activeChatAudio = null;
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
                if (_owner._activeChatAudio != null && _owner._activeChatAudio != this)
                    _owner._activeChatAudio.Pause();
                EnsureMedia();
                if (_ended) { _media.Position = TimeSpan.Zero; _ended = false; }
                _media.Play(); _playing = true; _toggle.Content = "Ⅱ";
                _owner._activeChatAudio = this; _timer.Start();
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
            if (_owner._activeChatAudio == this) _owner._activeChatAudio = null;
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
    }
    private static readonly object ChatImageLock = new object();
    private static readonly Queue<ChatImageRequest> ChatImageQueue = new Queue<ChatImageRequest>();
    private static readonly Dictionary<string, BitmapSource> ChatImageCache = new Dictionary<string, BitmapSource>();
    private static readonly Queue<string> ChatImageCacheOrder = new Queue<string>();
    private static int ChatImageWorkers;

    private static void QueueChatThumbnail(Image image, string path)
    {
        if (image.Source != null) return;
        lock (ChatImageLock)
        {
            ChatImageQueue.Enqueue(new ChatImageRequest { Target = new WeakReference(image), Path = path, Dispatcher = image.Dispatcher });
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
            if (!request.Target.IsAlive || request.Dispatcher.HasShutdownStarted) continue;
            BitmapSource bitmap = null;
            try
            {
                var file = new FileInfo(request.Path);
                string key = file.FullName + "|" + file.LastWriteTimeUtc.Ticks + "|" + file.Length;
                lock (ChatImageLock) { ChatImageCache.TryGetValue(key, out bitmap); }
                if (bitmap == null)
                {
                    var decoded = new BitmapImage();
                    using (var input = File.Open(request.Path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    {
                        var metadata = BitmapFrame.Create(input, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None);
                        double scale = Math.Min(1, Math.Min(560.0 / metadata.PixelWidth, 400.0 / metadata.PixelHeight));
                        int width = Math.Max(1, (int)(metadata.PixelWidth * scale));
                        input.Position = 0;
                        decoded.BeginInit(); decoded.CacheOption = BitmapCacheOption.OnLoad;
                        decoded.DecodePixelWidth = width;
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
            catch { continue; } // Caption/file action remains usable for missing or invalid images.
            try
            {
                var ready = bitmap;
                request.Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(delegate
                {
                    var target = request.Target.Target as Image;
                    if (target != null && target.IsLoaded) target.Source = ready;
                }));
            }
            catch (InvalidOperationException) { }
        }
    }
}
