using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;

namespace Courseware.App;

/// MIT's own pages from the library, offline. Links that leave the library open in the browser.
public sealed class LocalPage : UserControl, ILeave
{
    private const string Host = "library.courseware";
    private readonly WebView2 web = new()
    {
        DefaultBackgroundColor = Microsoft.UI.Colors.White, Opacity = 0,
        OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(200) },
    };
    private readonly Button back, forward;
    private bool gone;

    /// `path` is inside the library, as in catalog.json: a course's `home`, or one of its `pages`.
    public LocalPage(MainWindow main, string title, string path)
    {
        back = Ui.Icon(Symbol.Back, "Back", () => { if (web.CoreWebView2 is { CanGoBack: true } c) c.GoBack(); });
        forward = Ui.Icon(Symbol.Forward, "Forward", () => { if (web.CoreWebView2 is { CanGoForward: true } c) c.GoForward(); });
        back.IsEnabled = forward.IsEnabled = false;

        var whole = new Grid { Padding = new Thickness(20, 12, 20, 16), RowSpacing = 12 };
        whole.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        whole.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        whole.Children.Add(Ui.Head(title, "From MIT OpenCourseWare, kept on this PC", back, forward));
        FrameworkElement below = web;
        if (!File.Exists(Places.File(path))) below = Ui.Quiet("This page isn't in the library.");
        Grid.SetRow(below, 1);
        whole.Children.Add(below);
        Content = whole;
        if (below == web) _ = Show(path);
    }

    private static string Address(string path) => $"https://{Host}/" + string.Join("/", path.Split('/').Select(s => Uri.EscapeDataString(s)));

    private async Task Show(string path)
    {
        try
        {
            await web.EnsureCoreWebView2Async();
            if (gone) return;
            var core = web.CoreWebView2;
            core.SetVirtualHostNameToFolderMapping(Host, Path.GetFullPath(Places.Library), CoreWebView2HostResourceAccessKind.Allow);
            core.NavigationStarting += (_, e) =>
            {
                if (!Uri.TryCreate(e.Uri, UriKind.Absolute, out var to)) return;
                if (to.Host == Host)
                {
                    if (!to.AbsolutePath.EndsWith('/')) return;
                    e.Cancel = true;
                    core.Navigate($"https://{Host}{to.AbsolutePath}index.html");
                }
                else if (to.Scheme is "http" or "https" or "mailto")
                {
                    e.Cancel = true;
                    if (e.IsUserInitiated) Out(to);
                }
            };
            core.NewWindowRequested += (_, e) =>
            {
                e.Handled = true;
                if (!Uri.TryCreate(e.Uri, UriKind.Absolute, out var to)) return;
                if (to.Host == Host) core.Navigate(to.AbsoluteUri);
                else if (to.Scheme is "http" or "https" or "mailto") Out(to);
            };
            core.HistoryChanged += (_, _) => { back.IsEnabled = core.CanGoBack; forward.IsEnabled = core.CanGoForward; };
            web.NavigationCompleted += (_, _) => web.Opacity = 1;
            core.Navigate(Address(path));
        }
        catch (Exception e) { Places.Log("MIT's page: " + e); web.Opacity = 1; }
    }

    private static void Out(Uri to) => _ = Windows.System.Launcher.LaunchUriAsync(to);

    public Task Leave() => Task.CompletedTask;
    public void Release()
    {
        gone = true;
        web.Close();
    }
}
