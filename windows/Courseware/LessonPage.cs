using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.Web.WebView2.Core;
using Windows.Media.Core;
using Windows.Media.Playback;

namespace Courseware.App;

/// The lecture and its slides on the left, your notes on the right.
public sealed class LessonPage : UserControl, ILeave
{
    private readonly MainWindow main;
    private readonly Lesson lesson;
    private readonly MediaPlayer? player;
    private readonly MediaPlayerElement view = new() { AreTransportControlsEnabled = true };
    private readonly WebView2 slides = new(), editor = new();
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(400) };
    private readonly TextBlock caption = Ui.Body("");
    private List<Cue> cues = [];
    private Border? captionStrip;
    private readonly Note note;
    private readonly TaskCompletionSource<bool> noteShown = new(), videoOpened = new(), slidesShown = new();
    private double from, last;
    private bool gone;

    public Task<bool> NoteShown => noteShown.Task;
    public Task<bool> VideoOpened => videoOpened.Task;
    public Task<bool> SlidesShown => slidesShown.Task;
    public string NotePath => note.Path;
    public bool HasVideo => player is not null;
    public bool HasSlides { get; }

    public LessonPage(MainWindow main, Course course, Lesson lesson, double? time, string? doc, int? page)
    {
        this.main = main;
        this.lesson = lesson;
        note = Note.Open(Places.Vault, course, lesson);

        var left = new Grid { RowSpacing = 8 };
        var right = editor;
        var whole = new Grid { Padding = new Thickness(20, 12, 20, 16), RowSpacing = 12, ColumnSpacing = 16 };
        whole.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        whole.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        whole.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(3, GridUnitType.Star) });
        whole.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(2, GridUnitType.Star) });

        var done = new ToggleButton { Content = "Done", IsChecked = main.Library.Progress.Done(lesson.Id) };
        done.Click += (_, _) => { main.Library.Progress.SetDone(lesson.Id, done.IsChecked == true); main.Library.Progress.Save(); };
        var tools = Ui.Row(8, done);
        var head = Ui.Column(4, Ui.Quiet(course.Title), Ui.Heading(lesson.Title), tools);
        whole.Children.Add(head);
        Grid.SetColumnSpan(head, 2);
        Grid.SetRow(left, 1);
        Grid.SetRow(right, 1);
        Grid.SetColumn(right, 1);
        whole.Children.Add(left);
        whole.Children.Add(right);

        void Row(FrameworkElement e, double stars)
        {
            left.RowDefinitions.Add(new RowDefinition { Height = stars == 0 ? GridLength.Auto : new GridLength(stars, GridUnitType.Star) });
            Grid.SetRow(e, left.RowDefinitions.Count - 1);
            left.Children.Add(e);
        }

        var pdfs = lesson.Docs.Where(d => d.Kind == "pdf" && File.Exists(Places.File(d.File))).ToList();
        HasSlides = pdfs.Count > 0;
        if (lesson.Video is { } v)
        {
            from = v.Start;
            var at = time ?? main.Library.Progress.Position(lesson.Id);
            if (at < v.Start || (v.End is { } end && at > end - 5)) at = v.Start;
            var local = v.File is { } f && File.Exists(Places.File(f));
            player = new MediaPlayer { AutoPlay = false };
            view.SetMediaPlayer(player);
            player.MediaOpened += (s, _) => { s.PlaybackSession.Position = TimeSpan.FromSeconds(at); videoOpened.TrySetResult(true); };
            player.MediaFailed += (_, a) => { Places.Log("Video: " + a.ErrorMessage); videoOpened.TrySetResult(false); };
            player.Source = MediaSource.CreateFromUri(new Uri(local ? Places.File(v.File!) : v.Url));
            var screen = new Grid();
            screen.Children.Add(view);
            caption.TextAlignment = TextAlignment.Center;
            caption.Foreground = new SolidColorBrush(Microsoft.UI.Colors.White);
            var strip = new Border
            {
                Child = caption, Background = new SolidColorBrush(Windows.UI.Color.FromArgb(190, 0, 0, 0)), CornerRadius = new CornerRadius(6),
                Padding = new Thickness(10, 4, 10, 4), Margin = new Thickness(12, 0, 12, 10), HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Bottom, Visibility = Visibility.Collapsed, IsHitTestVisible = false,
            };
            captionStrip = strip;
            screen.Children.Add(strip);
            Row(screen, 3);
            if (v.Captions is { } c && File.Exists(Places.File(c))) cues = Text.Captions(File.ReadAllText(Places.File(c)), v.Start, v.End);
            tools.Children.Add(Ui.Button("Add time to notes", async () =>
            {
                var t = player.PlaybackSession.Position.TotalSeconds;
                await Script($"note.stamp({Quote(Text.Clock(t))},{Quote($"courseware://lesson/{lesson.Id}?t={(int)t}")})");
            }));
        }
        else videoOpened.TrySetResult(false);

        if (pdfs.Count > 0)
        {
            var chosen = pdfs.FirstOrDefault(d => d.Id == doc) ?? pdfs[0];
            void Show(Doc d, int? p) => slides.Source = new Uri(new Uri(Places.File(d.File)).AbsoluteUri + (p is { } n ? $"#page={n + 1}" : ""));
            if (pdfs.Count > 1)
            {
                var pick = new ComboBox { ItemsSource = pdfs.Select(d => d.Title).ToList(), SelectedIndex = pdfs.IndexOf(chosen), MaxWidth = 420 };
                pick.SelectionChanged += (_, _) => Show(pdfs[pick.SelectedIndex], null);
                tools.Children.Add(pick);
            }
            slides.NavigationCompleted += (_, a) => slidesShown.TrySetResult(a.IsSuccess);
            Row(slides, lesson.Video is null ? 1 : 4);
            Show(chosen, page);
        }
        else
        {
            slidesShown.TrySetResult(false);
            if (lesson.Video is null) Row(Ui.Body(lesson.Summary.Length > 0 ? lesson.Summary : "There's nothing to show for this lesson."), 1);
        }

        timer.Tick += (_, _) => Tick();
        timer.Start();
        Content = whole;
        _ = Editor();
    }

    private void Tick()
    {
        if (player is null || lesson.Video is not { } v) return;
        var t = player.PlaybackSession.Position.TotalSeconds;
        var playing = player.PlaybackSession.PlaybackState == MediaPlaybackState.Playing;
        var line = cues.LastOrDefault(c => c.Time <= t && t < c.End + 0.3)?.Line ?? "";
        if (caption.Text != line) caption.Text = line;
        if (captionStrip is not null) captionStrip.Visibility = line.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (v.End is { } end && t >= end && playing) { player.Pause(); playing = false; }
        if (playing && t > last && t - last < 3) main.Library.Progress.AddSeconds(t - last);
        if (playing)
        {
            var natural = player.PlaybackSession.NaturalDuration.TotalSeconds;
            var length = (v.End ?? (natural > 0 ? natural : (double?)null)) - v.Start;
            main.Library.Progress.Watch(lesson.Id, t, length);
        }
        last = t;
    }

    private async Task Editor()
    {
        try
        {
            await editor.EnsureCoreWebView2Async();
            var core = editor.CoreWebView2;
            core.SetVirtualHostNameToFolderMapping("editor.courseware", Path.Combine(Places.App, "web", "editor"), CoreWebView2HostResourceAccessKind.Allow);
            Directory.CreateDirectory(Places.Vault);
            core.SetVirtualHostNameToFolderMapping("vault.courseware", Places.Vault, CoreWebView2HostResourceAccessKind.Allow);
            // The editor is the Mac app's. This gives it the same way to talk to us as it has there.
            await core.AddScriptToExecuteOnDocumentCreatedAsync(
                "window.notePictures='https://vault.courseware/';window.webkit={messageHandlers:{note:{postMessage:m=>window.chrome.webview.postMessage(JSON.stringify(m))}}};");
            core.WebMessageReceived += (_, a) => Message(a.TryGetWebMessageAsString());
            core.NewWindowRequested += (_, a) => a.Handled = true;
            editor.Source = new Uri("https://editor.courseware/index.html");
        }
        catch (Exception e) { Places.Log("Notes: " + e); noteShown.TrySetResult(false); }
    }

    private async void Message(string json)
    {
        using var m = JsonDocument.Parse(json);
        var r = m.RootElement;
        if (r.TryGetProperty("loaded", out _))
        {
            var folder = Path.GetRelativePath(Places.Vault, Path.GetDirectoryName(note.Path)!).Replace('\\', '/');
            await Script($"note.open('lesson',{Quote(note.Body)},{Quote(folder == "." ? "" : folder)})");
        }
        else if (r.TryGetProperty("ready", out _)) noteShown.TrySetResult(true);
        else if (r.TryGetProperty("text", out var text)) Save(text.GetString() ?? "");
        else if (r.TryGetProperty("image", out var n)) await Script($"note.image({n.GetInt32()},'')"); // pictures can't be added here yet
        else if (r.TryGetProperty("link", out var link) && link.GetString() is { } href) Follow(href);
    }

    private void Follow(string href)
    {
        var here = $"courseware://lesson/{lesson.Id}?t=";
        if (player is not null && href.StartsWith(here, StringComparison.Ordinal) && double.TryParse(href[here.Length..], out var t))
            player.PlaybackSession.Position = TimeSpan.FromSeconds(t);
        else if (href.StartsWith("https://", StringComparison.Ordinal)) _ = Windows.System.Launcher.LaunchUriAsync(new Uri(href));
    }

    private void Save(string text)
    {
        try { note.Save(text); }
        catch (IOException e) { Places.Log("This note couldn't be saved: " + e.Message); main.Notice.Title = "This note couldn't be saved"; main.Notice.Message = e.Message; main.Notice.Severity = InfoBarSeverity.Error; main.Notice.IsOpen = true; }
    }

    private static string Quote(string s) => JsonSerializer.Serialize(s);
    public async Task<string> Script(string js) => editor.CoreWebView2 is { } c ? await c.ExecuteScriptAsync(js) : "null";

    public void Play() => player?.Play();

    public async Task Leave()
    {
        if (gone) return;
        gone = true;
        timer.Stop();
        try
        {
            // what was typed in the last moment
            var typed = await Script("window.note&&window.note.save()");
            if (typed != "null" && JsonSerializer.Deserialize<string>(typed) is { } text) Save(text);
        }
        catch (Exception e) { Places.Log("Saving on the way out: " + e.Message); }
        player?.Pause();
    }

    public void Release()
    {
        view.SetMediaPlayer(null);
        player?.Dispose();
        editor.Close();
        slides.Close();
    }
}
