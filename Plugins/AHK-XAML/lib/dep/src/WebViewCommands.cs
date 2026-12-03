// =============================================================================
// WebView2 commands (ENABLE_WEBVIEW)
// =============================================================================
#if ENABLE_WEBVIEW

using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Runtime.InteropServices;
using System.Text;
using System.Xml;
using System.Reflection;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Markup;
using Color = System.Windows.Media.Color;

#if ENABLE_WEBVIEW
using Microsoft.Web.WebView2.Wpf;
using Microsoft.Web.WebView2.Core;
#endif
public partial class AhkWpfEngine
{
    private System.Collections.Generic.Dictionary<string, string> _initialWebViewSources = new System.Collections.Generic.Dictionary<string, string>();

    private void PreprocessXamlAndExtractWebViewSources(ref string xaml)
    {
        if (string.IsNullOrEmpty(xaml)) return;
        try
        {
            LogLine("debug", "Engine:WebView", "PreprocessXamlAndExtractWebViewSources called. XAML Length: " + xaml.Length);
            
            var regex = new System.Text.RegularExpressions.Regex(@"<wv2:WebView2\b[^>]*>", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
            xaml = regex.Replace(xaml, (System.Text.RegularExpressions.Match match) =>
            {
                string tag = match.Value;
                LogLine("debug", "Engine:WebView", "Found tag: " + tag);
                
                var nameMatch = System.Text.RegularExpressions.Regex.Match(tag, @"\b(?:x:)?Name\s*=\s*""([^""]*)""", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
                var sourceMatch = System.Text.RegularExpressions.Regex.Match(tag, @"\bSource\s*=\s*""([^""]*)""", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
                
                if (nameMatch.Success && sourceMatch.Success)
                {
                    string name = nameMatch.Groups[1].Value;
                    string source = sourceMatch.Groups[1].Value;
                    
                    _initialWebViewSources[name] = source;
                    LogLine("debug", "Engine:WebView", "Successfully extracted Name='" + name + "', Source='" + source + "'");
                    
                    tag = System.Text.RegularExpressions.Regex.Replace(tag, @"\bSource\s*=\s*""[^""]*""\s*", "", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
                }
                else
                {
                    LogLine("debug", "Engine:WebView", "Tag mismatch: NameMatch=" + nameMatch.Success + ", SourceMatch=" + sourceMatch.Success);
                }
                return tag;
            });
        }
        catch (Exception ex)
        {
            try { LogLine("error", "Engine:WebView", "Regex Error: " + ex.ToString()); } catch {}
        }
    }

    private void ConfigureWebView2CreationProperties(Window win)
    {
        try
        {
            string customDir = Environment.GetEnvironmentVariable("AHK_XAML_WEBVIEW_DIR");
            string wvDataDir = !string.IsNullOrEmpty(customDir) ? customDir : System.IO.Path.Combine(GetLogDir(), "WebView2Data");
            
            WalkLogicalOrVisualTree(win, (DependencyObject d) =>
            {
                if (d is Microsoft.Web.WebView2.Wpf.WebView2)
                {
                    var wv = (Microsoft.Web.WebView2.Wpf.WebView2)d;
                    if (wv.CreationProperties == null)
                    {
                        wv.CreationProperties = new Microsoft.Web.WebView2.Wpf.CoreWebView2CreationProperties
                        {
                            UserDataFolder = wvDataDir
                        };
                    }
                }
            });
        }
        catch { }
    }

    private async void InitializeWebView2IfPresent(Window win)
    {
        try
        {
            var webViews = new System.Collections.Generic.List<WebView2>();
            WalkVisualTree(win, (obj) => {
                if (obj is WebView2) {
                    webViews.Add((WebView2)obj);
                }
            });
            if (webViews.Count == 0) return;

            string customDir = Environment.GetEnvironmentVariable("AHK_XAML_WEBVIEW_DIR");
            string wvDataDir = !string.IsNullOrEmpty(customDir) ? customDir : System.IO.Path.Combine(GetLogDir(), "WebView2Data");
            LogLine("debug", "Engine:WebView", "InitializeWebView2IfPresent called. Found " + webViews.Count + " WebViews. wvDataDir: " + wvDataDir);
            
            foreach (var wv in webViews) {
                try {
                    LogLine("debug", "Engine:WebView", "Initializing WebView with Name: '" + wv.Name + "'");
                    wv.WebMessageReceived += (ws, we) => {
                        string debugMsg = we.WebMessageAsJson;
                        try { LogLine("debug", "Engine:WebView", "C# WebMessageReceived: " + debugMsg); } catch {}
                        SendToAhk("EVENT|" + winId + "|" + wv.Name + "|WebMessageReceived|" + BridgeUtil.LengthPrefix(debugMsg) + "\n");
                    };
                    wv.NavigationCompleted += (ws, we) => {
                        SendToAhk("EVENT|" + winId + "|" + wv.Name + "|NavigationCompleted|" + BridgeUtil.LengthPrefix(wv.Source != null ? wv.Source.ToString() : "") + "\n");
                    };
                    
                    var env = await CoreWebView2Environment.CreateAsync(null, wvDataDir);
                    await wv.EnsureCoreWebView2Async(env);
                    LogLine("debug", "Engine:WebView", "EnsureCoreWebView2Async completed successfully.");

                    if (!string.IsNullOrEmpty(wv.Name) && _initialWebViewSources.ContainsKey(wv.Name))
                    {
                        LogLine("debug", "Engine:WebView", "Navigating to extracted Source URL: " + _initialWebViewSources[wv.Name]);
                        wv.Source = new Uri(_initialWebViewSources[wv.Name]);
                    }
                    else
                    {
                        LogLine("warn", "Engine:WebView", "No extracted source URL found in _initialWebViewSources (Name='" + wv.Name + "', keyExists=" + _initialWebViewSources.ContainsKey(wv.Name ?? "") + ")");
                    }
                } catch (Exception ex) {
                    LogLine("error", "Engine:WebView", "WebView Init Exception: " + ex.ToString());
                    System.Windows.MessageBox.Show("WebView Init Error:\n" + ex.ToString(), "AHK-XAML WebView Error");
                }
            }
        }
        catch (Exception ex)
        {
            try { LogLine("error", "Engine:WebView", "InitializeWebView2IfPresent outer Exception: " + ex.ToString()); } catch {}
        }
    }
}
#endif
