#Requires AutoHotkey v2.0
#Include ..\..\Plugins\CLR\CLR.ahk

; 更新器不能锁住正在替换的 DLL，环境自检和引擎错误也不能依赖主引擎。
; 仅加载系统 WPF。消息、文件路径和按钮文字通过属性传入，不拼入 XAML。
class StandaloneXaml {
    static OnError := 0
    static Fallback := 0
    static Labels := ["是", "否", "确定"]
    static Icon := ""

    static Create() {
        static assembly := 0
        if (!assembly) {
            dir := RmtPaths.Windows("Microsoft.NET\Framework" (A_PtrSize == 8 ? "64" : "") "\v4.0.30319\WPF\")
            if (!FileExist(dir "PresentationFramework.dll"))
                throw Error("缺少 WPF 运行库 " dir "PresentationFramework.dll")
            refs := ["System.dll", "System.Xaml.dll", dir "WindowsBase.dll", dir "PresentationCore.dll", dir "PresentationFramework.dll"]
            build := RmtPaths.Cache("Build")
            DirCreate(build)
            assembly := CLR_CompileAssembly(this.Source(), refs, "System", "Microsoft.CSharp.CSharpCodeProvider", 0, "", "", build)
        }
        window := CLR_CreateObject(assembly, "RmtStandaloneWindow")
        window.IconPath := this.Icon != "" ? this.Icon : RmtPaths.Image("Soft\rabbit.ico")
        return window
    }

    static Choose(message, title, labels, defaultIndex := 0) {
        window := this.Create()
        for label in labels
            window.AddButton(label)
        window.Open(title, message, defaultIndex, false, true)
        while (window.Result < 0)
            Sleep(30)
        return window.Result
    }

    static Message(message, title := "RMT", options := "") {
        question := InStr(options, "YesNo")
        try {
            labels := question ? [this.Labels[1], this.Labels[2]] : [this.Labels[3]]
            index := this.Choose(message, title, labels, InStr(options, "Default2") ? 2 : 1)
            return question ? (index == 1 ? "Yes" : "No") : "OK"
        } catch as err {
            try StandaloneXaml.OnError.Call(err)
            if (StandaloneXaml.Fallback)
                return StandaloneXaml.Fallback.Call(message, title, options)
            return question ? "No" : "Cancel"
        }
    }

    __New(title, message, cancel := false) {
        this.window := 0
        try {
            view := StandaloneXaml.Create()
            view.Open(title, message, 0, true, cancel)
            this.window := view
        } catch as err {
            try StandaloneXaml.OnError.Call(err)
        }
    }

    Cancelled => this.window && this.window.Result == 0
    percent := 0

    Report(message, percent := "") {
        this.percent := percent
        if (this.window)
            this.window.Report(message, percent == "" ? -1 : Round(percent))
    }

    Close() {
        if (this.window)
            this.window.Finish()
        this.window := 0
    }

    static Source() {
        return '
(
using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Markup;
using System.Threading;

public class RmtStandaloneWindow {
    readonly List<string> labels = new List<string>();
    volatile int result = -1;
    volatile bool finished;
    Window view;
    TextBox body;
    ProgressBar bar;
    public string IconPath { get; set; }
    public int Result { get { return result; } }
    public void AddButton(string label) { labels.Add(label); }

    public void Open(string title, string message, int primary, bool progress, bool cancel) {
        Exception failure = null;
        var ready = new ManualResetEventSlim(false);
        var thread = new Thread(new ThreadStart(delegate {
            try {
                view = (Window)XamlReader.Parse(@"<Window xmlns=""http://schemas.microsoft.com/winfx/2006/xaml/presentation""
                    WindowStartupLocation=""CenterScreen"" ResizeMode=""NoResize"" Width=""500"" SizeToContent=""Height""
                    FontFamily=""Segoe UI, Microsoft YaHei UI"" FontSize=""15"" Background=""#F6F7FA"">
                    <StackPanel Margin=""20"">
                        <TextBox Name=""Body"" Background=""Transparent"" BorderThickness=""0"" IsReadOnly=""True""
                            TextWrapping=""Wrap"" VerticalScrollBarVisibility=""Auto"" MaxHeight=""360""/>
                        <ProgressBar Name=""Progress"" Height=""10"" Margin=""0,16,0,0"" IsIndeterminate=""True""/>
                        <WrapPanel Name=""Actions"" HorizontalAlignment=""Center""/>
                    </StackPanel></Window>");
                view.Title = title;
                // 更新时不能锁定待替换的图标文件。
                if (System.IO.File.Exists(IconPath)) {
                    try {
                        using (var stream = System.IO.File.OpenRead(IconPath)) {
                            var icon = new System.Windows.Media.Imaging.IconBitmapDecoder(stream,
                                System.Windows.Media.Imaging.BitmapCreateOptions.None,
                                System.Windows.Media.Imaging.BitmapCacheOption.OnLoad);
                            view.Icon = icon.Frames[0];
                        }
                    } catch (System.IO.IOException) { }
                      catch (NotSupportedException) { }
                      catch (System.IO.FileFormatException) { }
                }
                view.MaxWidth = SystemParameters.WorkArea.Width;
                view.PreviewKeyDown += delegate(object sender, System.Windows.Input.KeyEventArgs e) {
                    if (cancel && e.Key == System.Windows.Input.Key.Escape) view.Close();
                };
                body = (TextBox)view.FindName("Body");
                body.MaxHeight = Math.Max(60, Math.Min(360, SystemParameters.WorkArea.Height - 180));
                body.Text = message;
                bar = (ProgressBar)view.FindName("Progress");
                if (!progress) bar.Visibility = Visibility.Collapsed;
                var buttons = (WrapPanel)view.FindName("Actions");
                for (int i = 0; i < labels.Count; i++) {
                    int id = i + 1;
                    var button = new Button { Content = labels[i], MinWidth = 86, Padding = new Thickness(12,5,12,5),
                        Margin = new Thickness(5,16,5,0), IsDefault = id == primary };
                    button.Click += delegate { result = id; view.Close(); };
                    buttons.Children.Add(button);
                }
                view.Closing += delegate(object sender, System.ComponentModel.CancelEventArgs e) {
                    e.Cancel = !cancel && !finished;
                };
                view.Loaded += delegate { ready.Set(); };
                if (!finished) view.ShowDialog();
            } catch (Exception ex) { failure = ex; }
            finally {
                if (result < 0) result = 0;
                ready.Set();
                System.Windows.Threading.Dispatcher.CurrentDispatcher.InvokeShutdown();
            }
        }));
        thread.IsBackground = true;
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        if (!ready.Wait(15000)) {
            Finish();
            throw new TimeoutException("WPF window startup timeout");
        }
        if (failure != null) throw failure;
    }
    public void Report(string text, int value) {
        if (result >= 0) return;
        view.Dispatcher.BeginInvoke(new Action(delegate {
            body.Text = text;
            bar.IsIndeterminate = value < 0;
            if (value >= 0) bar.Value = value;
        }));
    }
    public void Finish() {
        finished = true;
        if (view != null && result < 0) view.Dispatcher.BeginInvoke(new Action(view.Close));
    }
}
)'
    }
}
