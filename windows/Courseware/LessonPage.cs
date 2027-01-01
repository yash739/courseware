using System.Diagnostics;
using System.Globalization;
using System.Text.Json;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.Web.WebView2.Core;
using Windows.Foundation;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.Storage.Streams;
using Windows.System;

namespace Courseware.App;

/// A lecture beside its slides, with the transcript and notes below it.
///
/// Another part of the app can add a tab next to Notes: write, in its own file,
///   public sealed partial class LessonPage { partial void AddExtraPanels() => AddPanel("Write", () => new MyPane(main, Course, Lesson)); }
/// A panel that is also ILeave is saved and let go with the page.
public sealed partial class LessonPage : UserControl, ILeave, ISearch
{
    private static bool presenting;
    // opening one of these would run it, so they are only ever shown in their folder
    private static readonly string[] Runs = [".exe", ".com", ".bat", ".cmd", ".ps1", ".py", ".pyw", ".js", ".jse", ".vbs", ".vbe", ".wsf", ".wsh", ".msi", ".jar", ".scr", ".lnk", ".hta", ".reg"];

    private readonly MainWindow main;
    private readonly Progress progress;
    private readonly Settings settings;
    private readonly List<Doc> docs;
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(250) };
    private readonly DispatcherTimer fading = new() { Interval = TimeSpan.FromSeconds(2.2) };
    private readonly TaskCompletionSource<bool> noteShown = new(), videoOpened = new(), slidesShown = new();

    // the whole page
    private readonly Grid whole = new() { Padding = new Thickness(20, 12, 20, 16), RowSpacing = 12 };
    private readonly Grid head = new() { ColumnSpacing = 16 };
    private readonly Grid stage = new();
    private readonly Border results = new() { Visibility = Visibility.Collapsed };
    private readonly TextBlock toastText = new() { TextWrapping = TextWrapping.Wrap, Foreground = new SolidColorBrush(Microsoft.UI.Colors.White) };
    private readonly Border toast;
    private Button? presentButton;

    // the video side
    private readonly LecturePlayer? player;
    private readonly Transcript? transcript;
    private Canvas? left;          // the video side's space
    private readonly StackPanel under = new() { Spacing = 4 };
    private readonly Grid controls = new() { ColumnSpacing = 8, RowSpacing = 6, Padding = new Thickness(0, 8, 0, 4) };
    private readonly Border captionStrip = new() { Height = 54, Background = new SolidColorBrush(Microsoft.UI.Colors.Black), Padding = new Thickness(16, 0, 16, 0) };
    private readonly TextBlock caption = new() { FontSize = 18, TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap, MaxLines = 2, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center, Foreground = new SolidColorBrush(Microsoft.UI.Colors.White) };
    private readonly Grip videoGrip = new(false);
    private Button? marks, leaveFull;
    private FrameworkElement? below;
    private Split? split;
    private DispatcherTimer? captionMove, heightMove;
    private double dragFrom, kept, last;
    private double? dragHeight;
    private bool captionsOn, full, wasMaximized, finished;

    // tabs under the video, or beside the document
    private readonly List<(string Name, Func<UIElement> Make)> panels = [];
    private readonly Dictionary<string, FrameworkElement> made = [];
    private readonly SelectorBar tabBar = new();
    private readonly Grid tabBody = new();
    private string tab = "";
    private bool choosing, tabsBuilt;

    // notes
    private readonly WebView2 editor = new() { Opacity = 0, OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(250) } };
    private readonly ProgressRing editorRing = new() { Width = 32, Height = 32, IsActive = true, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly List<string> waiting = [];
    private readonly List<(string Path, string Title, string Low)> linked = [];
    private Note? note;
    private DateTime noteWritten;
    private Button? linkedButton, addPage;
    private bool editorOpen, gone, reading;
    private int ticks;
    private string command = "";
    private long commandAt;

    // documents
    private readonly PdfView pdf = new();
    private readonly Grid docBody = new();
    private readonly StackPanel docTools = Ui.Row(6), docBars = new();
    private readonly StackPanel docInfo = new() { Spacing = 10, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Padding = new Thickness(20) };
    private WebView2? web;
    private Button? pageMark;
    private Doc? shownDoc;

    public Course Course { get; }
    public Lesson Lesson { get; }
    public Task<bool> NoteShown => noteShown.Task;
    public Task<bool> VideoOpened => videoOpened.Task;
    public Task<bool> SlidesShown => slidesShown.Task;
    public string NotePath => note?.Path ?? "";
    public bool HasVideo => player is not null;
    public bool HasSlides => docs.Any(d => d.Kind == "pdf");

    // for study rooms, and for anything that works on the document on show
    public double Time => player?.Time ?? 0;
    public bool Playing => player?.Playing ?? false;
    public double Rate => player?.Rate ?? 1;
    public void SetRate(double rate) { if (player is not null) player.Rate = rate; }
    public PdfView Slides => pdf;
    public Doc? Document => shownDoc;
    public event Action<Doc>? DocumentShown;
    /// A button in the bar above the document.
    public void AddDocumentTool(UIElement tool) => docTools.Children.Add(tool);
    /// A whole strip under that bar, such as pens.
    public void AddDocumentBar(UIElement bar) => docBars.Children.Add(bar);

    public string Hint => "Search this lesson";

    partial void AddExtraPanels();

    public LessonPage(MainWindow main, Course course, Lesson lesson, double? time, string? doc, int? page)
    {
        this.main = main;
        Course = course;
        Lesson = lesson;
        progress = main.Library.Progress;
        settings = main.Library.Settings;
        progress.SetDone(lesson.Id, progress.Done(lesson.Id));   // it's been looked at now
        docs = [.. lesson.Docs];
        if (lesson.Video?.Transcript is { } script) docs.Add(new Doc(lesson.Id + "/transcript", "Transcript (PDF)", script, "pdf"));

        if (lesson.Video is null && presenting)
        {
            presenting = false;
            main.Present(false);
        }

        Head();
        whole.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        whole.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        whole.Children.Add(head);
        Grid.SetRow(stage, 1);
        whole.Children.Add(stage);

        if (lesson.Video is { } video)
        {
            var start = progress.Position(lesson.Id);
            if (video.End is { } end && start >= end - 5) start = video.Start;
            start = Math.Max(time ?? start, video.Start);
            kept = last = start;

            player = new LecturePlayer(video, settings.Number("speed", 1));
            transcript = new Transcript(settings, video.Captions is not null, t => Seek(t), Quote, c => NewCard(c.Time));
            panels.Add(("Transcript", () => transcript!));
            panels.Add(("Notes", NotesPanel));
            AddExtraPanels();
            if (lesson.Summary.Length > 0 || lesson.Readings is { Count: > 0 }) panels.Add(("Summary", Summary));
            var side = VideoSide(video);
            if (docs.Count == 0) stage.Children.Add(side);
            else
            {
                split = new Split(settings, "video", 0.5, 400, 320, side, DocPane(doc, page));
                stage.Children.Add(split);
            }
            Open(video, start, time is not null);
        }
        else
        {
            videoOpened.TrySetResult(false);
            if (lesson.Docs.Count == 0)
            {
                var about = Ui.Column(12, Ui.Heading(lesson.Title), Ui.Quiet(lesson.By), Ui.Body(lesson.Summary.Length > 0 ? lesson.Summary : "MIT hasn't published any material for this class."));
                about.HorizontalAlignment = HorizontalAlignment.Center;
                about.VerticalAlignment = VerticalAlignment.Center;
                about.MaxWidth = 620;
                stage.Children.Add(about);
                noteShown.TrySetResult(false);
            }
            else
            {
                panels.Add(("Notes", NotesPanel));
                AddExtraPanels();
                split = new Split(settings, "document", 0.62, 380, 340, DocPane(doc, page), Tabs("Notes"));
                stage.Children.Add(split);
            }
        }
        if (docs.Count == 0) slidesShown.TrySetResult(false);

        stage.Children.Add(results);
        toast = new Border
        {
            Child = toastText, Background = new SolidColorBrush(Windows.UI.Color.FromArgb(225, 30, 30, 34)), CornerRadius = new CornerRadius(8),
            Padding = new Thickness(14, 8, 14, 8), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom,
            Margin = new Thickness(0, 0, 0, 14), Opacity = 0, IsHitTestVisible = false,
            OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(220) },
        };
        stage.Children.Add(toast);
        fading.Tick += (_, _) => { fading.Stop(); toast.Opacity = 0; };

        Shortcuts();
        timer.Tick += (_, _) => Tick();
        timer.Start();
        Content = whole;
        if (presenting) Dress();
    }

    // ---- the head of the page

    private void Head()
    {
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var about = string.Join(", ", new[] { Lesson.When, Course.Title, Lesson.By }.Where(s => !string.IsNullOrEmpty(s)));
        var name = Ui.Heading(Lesson.Title);
        name.MaxLines = 2;
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        var under = Ui.Quiet(about);
        under.MaxLines = 1;
        under.TextTrimming = TextTrimming.CharacterEllipsis;
        var words = new StackPanel();
        words.Children.Add(name);
        words.Children.Add(under);
        head.Children.Add(words);

        var before = Ui.Icon(Symbol.Previous, "Previous lesson (Ctrl+Alt+Left)", () => Step(-1));
        var after = Ui.Icon(Symbol.Next, "Next lesson (Ctrl+Alt+Right)", () => Step(1));
        before.IsEnabled = main.Library.Neighbour(Course, Lesson, -1) is not null;
        after.IsEnabled = main.Library.Neighbour(Course, Lesson, 1) is not null;
        var row = Ui.Row(8, before, after);
        if (Lesson.Video is not null)
        {
            presentButton = Ui.Button(presenting ? "Stop Presenting" : "Present", () => Present(!presenting));
            ToolTipService.SetToolTip(presentButton, "Show only the lecture and slides, for sharing on a call (Ctrl+Alt+P)");
            row.Children.Add(presentButton);
        }
        var done = new ToggleButton();
        void Say()
        {
            var is_ = progress.Done(Lesson.Id);
            done.IsChecked = is_;
            done.Content = is_ ? "✓ Done" : "Mark as Done";
        }
        Say();
        done.Click += (_, _) =>
        {
            progress.SetDone(Lesson.Id, done.IsChecked == true);
            progress.Save();
            Say();
            main.Courses();
        };
        finishedChanged = Say;
        row.Children.Add(done);
        row.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(row, 1);
        head.Children.Add(row);
    }
    private Action finishedChanged = () => { };
    private Action<string>? downloaded;

    private void Step(int by)
    {
        if (main.Library.Neighbour(Course, Lesson, by) is { } other) main.Open(Course, other);
    }

    // ---- the video side

    private Canvas VideoSide(Video video)
    {
        // A canvas takes exactly the space it's given, whatever is on it. The layout is sized to match.
        var space = new Canvas();
        var side = new Grid();
        space.Children.Add(side);
        left = space;
        for (var i = 0; i < 5; i++) side.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        side.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        void Row(FrameworkElement e, int row) { Grid.SetRow(e, row); side.Children.Add(e); }

        var screen = new Grid { VerticalAlignment = VerticalAlignment.Top, Height = 240, Background = new SolidColorBrush(Microsoft.UI.Colors.Black) };
        screen.Children.Add(player!);
        leaveFull = Ui.Icon(Symbol.BackToWindow, "Leave full screen (Esc)", () => Full(false));
        leaveFull.HorizontalAlignment = HorizontalAlignment.Right;
        leaveFull.VerticalAlignment = VerticalAlignment.Top;
        leaveFull.Margin = new Thickness(12);
        leaveFull.Visibility = Visibility.Collapsed;
        screen.Children.Add(leaveFull);
        this.screen = screen;
        Row(screen, 0);

        var published = video.Captions is { } c && File.Exists(Places.File(c));
        captionsOn = published && settings.On("captions", true);
        captionStrip.Child = caption;
        captionStrip.Height = captionsOn ? 54 : 0;
        Row(captionStrip, 1);
        if (published) _ = Captions(video);
        else transcript!.Set([]);

        // the controls, in two groups that stack when the pane is narrow
        var playing = Ui.Row(6,
            Small("−10 s", "Back 10 seconds (Ctrl+J)", () => Nudge(-10)),
            Small("+10 s", "Forward 10 seconds (Ctrl+L)", () => Nudge(10)));

        double[] speeds = [0.75, 1, 1.25, 1.5, 1.75, 2];
        var speed = new ComboBox { ItemsSource = speeds.Select(s => s.ToString(CultureInfo.InvariantCulture) + "×").ToList(), MinWidth = 76 };
        speed.SelectedIndex = Math.Max(0, Array.FindIndex(speeds, s => Math.Abs(s - player!.Rate) < 0.01));
        var setting = false;
        speed.SelectionChanged += (_, _) =>
        {
            if (setting || speed.SelectedIndex < 0) return;
            player!.Rate = speeds[speed.SelectedIndex];
            settings.Set("speed", speeds[speed.SelectedIndex]);
        };
        player!.Speed += r =>
        {
            setting = true;
            speed.SelectedIndex = Array.FindIndex(speeds, s => Math.Abs(s - r) < 0.01);
            setting = false;
            settings.Set("speed", r);
        };
        ToolTipService.SetToolTip(speed, "Speed");
        playing.Children.Add(speed);

        var sources = new List<LecturePlayer.Source>();
        var source = new ComboBox();
        ToolTipService.SetToolTip(source, "Play from");
        var syncing = false;
        void Sources()
        {
            var list = new List<LecturePlayer.Source>();
            if (Library.Has(video)) list.Add(LecturePlayer.Source.File);
            if (video.Url.Length > 0) list.Add(LecturePlayer.Source.Stream);
            if (video.Youtube.Length > 0) list.Add(LecturePlayer.Source.YouTube);
            if (list.SequenceEqual(sources)) return;
            sources = list;
            syncing = true;
            source.ItemsSource = list.Select(s => s switch { LecturePlayer.Source.File => "This PC", LecturePlayer.Source.Stream => "Online", _ => "YouTube" }).ToList();
            source.SelectedIndex = list.IndexOf(player!.From);
            source.IsEnabled = list.Count > 1;
            syncing = false;
        }
        Sources();
        source.SelectionChanged += (_, _) =>
        {
            if (syncing || source.SelectedIndex < 0) return;
            var chosen = sources[source.SelectedIndex];
            settings.Set("prefersYouTube", chosen == LecturePlayer.Source.YouTube);
            Trouble("");
            player.Load(chosen, player.Time, true);
        };
        player.Changed += () =>
        {
            syncing = true;
            source.SelectedIndex = sources.IndexOf(player.From);
            syncing = false;
        };
        playing.Children.Add(source);
        // a recording that arrives can be chosen; one that's removed while playing is swapped for another
        downloaded = file =>
        {
            if (file.Length > 0 && file != video.File) return;
            Sources();
            if (player.From == LecturePlayer.Source.File && !Library.Has(video))
                player.Load(video.Url.Length > 0 ? LecturePlayer.Source.Stream : LecturePlayer.Source.YouTube, player.Time, false);
        };
        Downloads.Changed += downloaded;
        under.Children.Add(Downloads.Status(video));

        var more = Ui.Row(6);
        if (published)
        {
            var captions = new CheckBox { Content = "Captions", IsChecked = captionsOn, MinWidth = 0 };
            captions.Click += (_, _) =>
            {
                captionsOn = captions.IsChecked == true;
                settings.Set("captions", captionsOn);
                captionMove?.Stop();
                captionMove = PaneMotion.Tween(captionStrip.Height, captionsOn ? 54 : 0, h => { captionStrip.Height = h; Fit(); });
            };
            more.Children.Add(captions);
        }
        Button? mark = null;
        mark = Ui.Icon(Symbol.Favorite, "Bookmark this moment (Ctrl+B)", () => Mark(mark!, true));
        momentMark = mark;
        more.Children.Add(mark);

        var count = new Button();
        var list = new MenuFlyout();
        list.Opening += (_, _) =>
        {
            list.Items.Clear();
            foreach (var b in progress.Bookmarks.Where(b => b.Lesson == Lesson.Id).OrderBy(b => b.Time ?? 0))
            {
                var item = new MenuFlyoutItem { Text = $"{Place(b)}   {b.Label}" };
                item.Click += (_, _) => GoToMark(b);
                list.Items.Add(item);
            }
        };
        count.Flyout = list;
        ToolTipService.SetToolTip(count, "This lesson's bookmarks");
        marks = count;
        more.Children.Add(count);
        Marks();

        more.Children.Add(Ui.Icon(Symbol.FullScreen, "Full screen", () => Full(true)));
        if (video.Youtube.Length > 0)
            more.Children.Add(Ui.Icon(Symbol.Globe, "Open on youtube.com at this point", () =>
            {
                player.Pause();
                _ = Launcher.LaunchUriAsync(new Uri($"https://www.youtube.com/watch?v={Uri.EscapeDataString(video.Youtube)}&t={(int)player.Time}s"));
            }));

        controls.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        controls.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        controls.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        controls.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        controls.Children.Add(playing);
        controls.Children.Add(more);
        void Arrange()
        {
            var narrow = controls.ActualWidth < 620;
            Grid.SetColumn(more, narrow ? 0 : 1);
            Grid.SetRow(more, narrow ? 1 : 0);
        }
        Grid.SetColumn(more, 1);
        controls.SizeChanged += (_, _) => { Arrange(); Fit(); };
        Row(controls, 2);

        if (video.Start > 0 || video.End is not null)
            under.Children.Add(Ui.Quiet($"This lesson is {Text.Clock(video.Start)} to {(video.End is { } e ? Text.Clock(e) : "the end")} of the recording."));
        trouble.Visibility = Visibility.Collapsed;
        under.Children.Add(trouble);
        under.SizeChanged += (_, _) => Fit();
        Row(under, 3);
        player.Trouble += Trouble;
        player.Settled += ok => videoOpened.TrySetResult(ok);

        videoGrip.Began += () => { heightMove?.Stop(); dragFrom = screen.Height; dragHeight = null; };
        videoGrip.Moved += d => { dragHeight = Math.Max(150, dragFrom + d); Fit(); };
        videoGrip.Done += () =>
        {
            if (dragHeight is not { }) return;
            dragHeight = null;
            settings.Set("videoHeight", screen.Height);   // where it stopped, after the limits
        };
        videoGrip.Reset += () =>
        {
            settings.Set("videoHeight", 0d);
            var was = screen.Height;
            var to = VideoHeight(0);
            heightMove?.Stop();
            heightMove = PaneMotion.Tween(was, to, h => screen.Height = h);
        };
        Row(videoGrip, 4);

        below = Tabs(settings.Text("tab", "Transcript"));
        Row(below, 5);
        space.SizeChanged += (_, size) =>
        {
            side.Width = size.NewSize.Width;
            side.Height = size.NewSize.Height;
            Fit();
        };
        return space;
    }

    private Grid? screen;
    private Button? momentMark;
    private readonly TextBlock trouble = Ui.Quiet("");

    private void Trouble(string what)
    {
        trouble.Text = what;
        trouble.Visibility = what.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private static Button Small(string label, string tip, Action click)
    {
        var b = Ui.Button(label, click);
        ToolTipService.SetToolTip(b, tip);
        return b;
    }

    /// The video's height: as tall as its width asks, leaving room below, or where the divider was left.
    private double VideoHeight(double chosen)
    {
        if (left is null) return 240;
        double w = left.ActualWidth, h = left.ActualHeight;
        var cap = captionStrip.Height;
        var notes = under.Visibility == Visibility.Visible ? under.ActualHeight : 0;
        if (presenting || full) return Math.Max(100, full ? h - cap : Math.Min(h - cap - notes, w * 9 / 16));
        var chrome = cap + controls.ActualHeight + notes + Grip.Wide;
        if (chosen > 0) return Math.Clamp(chosen, 150, Math.Max(150, h - chrome - 80));
        return Math.Max(120, Math.Min(w * 9 / 16, Math.Max(150, h - chrome - 220)));
    }

    private void Fit()
    {
        if (screen is null || left is null || left.ActualWidth <= 0 || left.ActualHeight <= 0) return;
        var tall = VideoHeight(dragHeight ?? settings.Number("videoHeight", 0));
        screen.Height = tall;
        var spare = presenting && !full ? Math.Max(0, (left.ActualHeight - tall - captionStrip.Height - under.ActualHeight) / 2) : 0;
        screen.Margin = new Thickness(0, spare, 0, 0);
    }

    private async Task Captions(Video video)
    {
        try
        {
            var path = Places.File(video.Captions!);
            var cues = await Task.Run(() => Text.Captions(File.ReadAllText(path), video.Start, video.End));
            if (!gone) transcript!.Set(cues);
        }
        catch (Exception e) { Places.Log("Captions: " + e.Message); }
    }

    /// The downloaded copy, or else MIT's recording online; YouTube if that was the last choice, or if they fail.
    private void Open(Video video, double at, bool play)
    {
        var source = video.Youtube.Length > 0 && settings.On("prefersYouTube", false) ? LecturePlayer.Source.YouTube
            : Library.Has(video) ? LecturePlayer.Source.File
            : video.Url.Length > 0 ? LecturePlayer.Source.Stream : LecturePlayer.Source.YouTube;
        player!.Load(source, at, play);
    }

    public void Play() => player?.Play();
    public void Pause() => player?.Pause();
    public void Seek(double t, bool play = true)
    {
        if (player is null) return;
        finished = false;
        player.Seek(t, play);
    }
    private void Nudge(double by)
    {
        if (player is null || Lesson.Video is not { } v) return;
        Seek(Math.Clamp(player.Time + by, v.Start, Math.Max(v.Start, v.End ?? player.Length ?? double.MaxValue)), false);
    }

    private void Tick()
    {
        if (++ticks % 8 == 0) _ = Reread();
        if (player is null || Lesson.Video is not { } v) return;
        player.Refresh();
        var t = player.Time;
        transcript!.Now(t);
        var line = captionsOn ? transcript.Current?.Line ?? "" : "";
        if (caption.Text != line) caption.Text = line;
        if (!player.IsOpen) return;
        var playing = player.Playing;
        var end = v.End ?? player.Length;
        if (playing && t > last && t - last < 5) progress.AddSeconds(t - last);
        if (end is { } stop)
        {
            // only when playback runs into the end, and only once, so skipping around doesn't count
            if (t >= stop - 1 && playing && last < stop - 1 && t - last < 5)
            {
                finished = true;
                progress.Watch(Lesson.Id, v.Start, stop - v.Start);
                progress.SetDone(Lesson.Id, true);
                progress.Save();
                finishedChanged();
                main.Courses();
                if (v.End is not null) player.Pause();
            }
            else if (t < stop - 1) finished = false;
        }
        if (Math.Abs(t - kept) > 5 && !finished)
        {
            Keep(t);
            progress.Save();
        }
        last = t;
    }

    /// Remembers where you are. Only reaching the end, or saying so, marks a lesson done.
    private void Keep(double t)
    {
        if (player is null || Lesson.Video is not { } v) return;
        kept = t;
        var done = progress.Done(Lesson.Id);
        var length = (v.End ?? player.Length) - v.Start;
        progress.Watch(Lesson.Id, t, length);
        if (!done) progress.SetDone(Lesson.Id, false);
    }

    // ---- presenting and full screen

    private void Present(bool on)
    {
        if (Lesson.Video is null) return;
        if (full) Full(false);
        presenting = on;
        main.Present(on);
        Dress();
    }

    private void Full(bool on)
    {
        if (on == full || player is null) return;
        full = on;
        if (on)
        {
            wasMaximized = main.AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Maximized };
            main.AppWindow.SetPresenter(AppWindowPresenterKind.FullScreen);
            main.Present(true);
        }
        else
        {
            main.AppWindow.SetPresenter(AppWindowPresenterKind.Overlapped);
            if (wasMaximized && main.AppWindow.Presenter is OverlappedPresenter p) p.Maximize();
            main.Present(presenting);
        }
        Dress();
    }

    private void Dress()
    {
        var bare = presenting || full ? Visibility.Collapsed : Visibility.Visible;
        controls.Visibility = videoGrip.Visibility = bare;
        if (below is not null) below.Visibility = bare;
        under.Visibility = full ? Visibility.Collapsed : Visibility.Visible;
        head.Visibility = full ? Visibility.Collapsed : Visibility.Visible;
        whole.Padding = full ? new Thickness(0) : new Thickness(20, 12, 20, 16);
        whole.RowSpacing = full ? 0 : 12;
        if (leaveFull is not null) leaveFull.Visibility = full ? Visibility.Visible : Visibility.Collapsed;
        if (presentButton is not null) presentButton.Content = presenting ? "Stop Presenting" : "Present";
        split?.ShowSecond(!full);
        DispatcherQueue.TryEnqueue(Fit);
    }

    // ---- tabs

    /// Adds a tab beside Transcript and Notes.
    public void AddPanel(string name, Func<UIElement> make)
    {
        panels.Add((name, make));
        if (tabsBuilt) FillTabs();
    }

    private Grid Tabs(string first)
    {
        var box = new Grid();
        box.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        box.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        box.Children.Add(tabBar);
        Grid.SetRow(tabBody, 1);
        box.Children.Add(tabBody);
        tabsBuilt = true;
        FillTabs();
        tabBar.SelectionChanged += (_, _) =>
        {
            if (choosing || tabBar.SelectedItem is not { } item) return;
            Show(item.Text);
            settings.Set("tab", item.Text);
        };
        Make("Notes");   // the editor is there from the start, so a time can be added from any tab
        Show(panels.Any(p => p.Name == first) ? first : panels[0].Name);
        return box;
    }

    private void FillTabs()
    {
        choosing = true;
        tabBar.Items.Clear();
        foreach (var (name, _) in panels) tabBar.Items.Add(new SelectorBarItem { Text = name });
        tabBar.SelectedItem = tabBar.Items.FirstOrDefault(i => i.Text == tab);
        tabBar.Visibility = panels.Count > 1 ? Visibility.Visible : Visibility.Collapsed;
        choosing = false;
    }

    private FrameworkElement? Make(string name)
    {
        if (made.TryGetValue(name, out var there)) return there;
        var make = panels.FirstOrDefault(p => p.Name == name).Make;
        if (make?.Invoke() is not FrameworkElement element) return null;
        made[name] = element;
        element.Opacity = 0;
        element.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(180) };
        tabBody.Children.Add(element);
        return element;
    }

    private void Show(string name)
    {
        if (Make(name) is null) return;
        tab = name;
        foreach (var (n, element) in made)
        {
            var on = n == tab;
            // The editor is only made see-through, not taken away, so it keeps working behind the other tabs.
            if (n != "Notes") element.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
            element.IsHitTestVisible = on;
            if (!on) element.Opacity = 0;
        }
        choosing = true;
        tabBar.SelectedItem = tabBar.Items.FirstOrDefault(i => i.Text == tab);
        choosing = false;
        // typing mustn't carry on into notes that can't be seen
        if (tab != "Notes" && XamlRoot is not null && ReferenceEquals(FocusManager.GetFocusedElement(XamlRoot), editor)) tabBar.Focus(FocusState.Programmatic);
        DispatcherQueue.TryEnqueue(() =>
        {
            if (made.TryGetValue(tab, out var element)) element.Opacity = 1;
            if (tab == "Transcript") transcript?.Reveal(false);
        });
    }

    private UIElement Summary()
    {
        var column = new StackPanel { Spacing = 12, Padding = new Thickness(16) };
        TextBlock Words(string s) { var t = Ui.Body(s); t.IsTextSelectionEnabled = true; return t; }
        if (Lesson.Summary.Length > 0) column.Children.Add(Words(Lesson.Summary));
        if (Lesson.Readings is { Count: > 0 } readings)
        {
            column.Children.Add(Ui.Strong("Suggested reading"));
            foreach (var r in readings)
            {
                var one = new StackPanel { Spacing = 2 };
                one.Children.Add(Words(r.Text));
                if (r.Url is { } u && Uri.TryCreate(u, UriKind.Absolute, out var address) && address.Scheme is "http" or "https")
                    one.Children.Add(new HyperlinkButton { Content = Ui.Body(u), NavigateUri = address, Padding = new Thickness(0) });
                column.Children.Add(one);
            }
        }
        return new ScrollViewer { Content = column };
    }

    // ---- notes

    private UIElement NotesPanel()
    {
        var labels = new List<TextBlock>();
        var bar = Ui.Row(6);
        Button Tool(Symbol symbol, string label, string tip, Action click)
        {
            var words = new TextBlock { Text = label };
            labels.Add(words);
            var b = new Button { Content = Ui.Row(6, new SymbolIcon(symbol), words), Padding = new Thickness(8, 4, 8, 4) };
            b.Click += (_, _) => click();
            ToolTipService.SetToolTip(b, tip);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, label);
            bar.Children.Add(b);
            return b;
        }
        if (Lesson.Video is not null) Tool(Symbol.Clock, "Add Time", "Add a link to this moment in the lecture (Ctrl+T)", AddTime);
        if (docs.Count > 0)
        {
            addPage = Tool(Symbol.Pictures, "Add Page", "Add a picture of the page you're on", () => _ = AddPage());
            addPage.IsEnabled = shownDoc is null or { Kind: "pdf" };
        }
        Tool(Symbol.Copy, "New Card", "Write a flashcard or formula linked to here (Ctrl+Shift+K)", () => NewCard(player?.Time));
        var others = new MenuFlyout();
        linkedButton = Tool(Symbol.Link, "Linked", "Other notes linked to this lesson", () => { });
        linkedButton.Flyout = others;
        linkedButton.Visibility = Visibility.Collapsed;
        others.Opening += (_, _) =>
        {
            others.Items.Clear();
            foreach (var n in linked)
            {
                var item = new MenuFlyoutItem { Text = n.Title };
                item.Click += (_, _) => main.OpenNotes(n.Path, Course);
                others.Items.Add(item);
            }
        };
        Tool(Symbol.OpenFile, "Obsidian", "Open this note in Obsidian", () => _ = Obsidian());

        var box = new Grid();
        box.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        box.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        bar.Margin = new Thickness(6, 4, 6, 6);
        box.Children.Add(bar);
        var page = new Grid();
        page.Children.Add(editorRing);
        page.Children.Add(editor);
        Grid.SetRow(page, 1);
        box.Children.Add(page);
        box.SizeChanged += (_, e) =>
        {
            var show = e.NewSize.Width >= 560 ? Visibility.Visible : Visibility.Collapsed;
            foreach (var l in labels) l.Visibility = show;
        };
        _ = Editor();
        return box;
    }

    private async Task Editor()
    {
        try
        {
            var opening = Task.Run(() =>
            {
                new Vault(Places.Vault).Prepare();   // so that Obsidian keeps pictures where this app does
                return Note.Open(Places.Vault, Course, Lesson);
            });
            editor.DefaultBackgroundColor = Theme.Current.Id == "system" ? Microsoft.UI.Colors.Transparent : Theme.Rgb(Theme.Current.Page);
            await editor.EnsureCoreWebView2Async();
            note = await opening;
            if (gone) return;
            Written();
            var core = editor.CoreWebView2;
            core.Settings.AreBrowserAcceleratorKeysEnabled = false;
            core.Profile.PreferredColorScheme = Theme.Current.Dark switch
            {
                true => CoreWebView2PreferredColorScheme.Dark,
                false => CoreWebView2PreferredColorScheme.Light,
                _ => CoreWebView2PreferredColorScheme.Auto,
            };
            core.SetVirtualHostNameToFolderMapping("editor.courseware", Path.Combine(Places.App, "web", "editor"), CoreWebView2HostResourceAccessKind.Allow);
            // pictures are served by hand: one may be beside the note, or named from the top of the vault
            core.AddWebResourceRequestedFilter("https://vault.courseware/*", CoreWebView2WebResourceContext.All);
            core.WebResourceRequested += Picture;
            // The editor is the Mac app's. This gives it the same way to talk to us as it has there, and passes on the lecture's keys.
            await core.AddScriptToExecuteOnDocumentCreatedAsync(
                "window.notePictures='https://vault.courseware/';window.webkit={messageHandlers:{note:{postMessage:m=>window.chrome.webview.postMessage(JSON.stringify(m))}}};" +
                "addEventListener('keydown',e=>{if(!e.ctrlKey)return;const c={'KeyK':'toggle','KeyJ':'back','KeyL':'on','KeyT':'time','shift+KeyK':'card','alt+ArrowLeft':'prev','alt+ArrowRight':'next','alt+KeyP':'present'}[(e.altKey?'alt+':'')+(e.shiftKey?'shift+':'')+e.code];" +
                "if(c){e.preventDefault();e.stopPropagation();window.chrome.webview.postMessage(JSON.stringify({key:c}))}},true);");
            core.WebMessageReceived += (_, a) => Message(a.TryGetWebMessageAsString());
            core.NewWindowRequested += (_, a) => a.Handled = true;
            editor.Source = new Uri("https://editor.courseware/index.html");
            await Others();
        }
        catch (Exception e)
        {
            Places.Log("Notes: " + e);
            editorRing.IsActive = false;
            noteShown.TrySetResult(false);
        }
    }

    private async void Picture(CoreWebView2 core, CoreWebView2WebResourceRequestedEventArgs a)
    {
        var deferral = a.GetDeferral();
        try
        {
            var address = new Uri(a.Request.Uri);
            var other = address.Query.StartsWith("?alt=", StringComparison.Ordinal) ? Uri.UnescapeDataString(address.Query[5..]) : null;
            var file = new Vault(Places.Vault).PictureFile(Uri.UnescapeDataString(address.AbsolutePath.TrimStart('/')), other);
            if (file is null) { a.Response = core.Environment.CreateWebResourceResponse(null, 404, "Not Found", ""); return; }
            var kind = Path.GetExtension(file).ToLowerInvariant() switch
            {
                ".jpg" or ".jpeg" => "image/jpeg", ".gif" => "image/gif", ".svg" => "image/svg+xml", ".webp" => "image/webp", _ => "image/png",
            };
            var bytes = await File.ReadAllBytesAsync(file);
            var stream = new InMemoryRandomAccessStream();
            using (var writer = new DataWriter(stream))
            {
                writer.WriteBytes(bytes);
                await writer.StoreAsync();
                writer.DetachStream();
            }
            stream.Seek(0);
            a.Response = core.Environment.CreateWebResourceResponse(stream, 200, "OK", "Content-Type: " + kind);
        }
        catch (Exception e) { Places.Log("A picture in a note: " + e.Message); }
        finally { deferral.Complete(); }
    }

    private async void Message(string json)
    {
        try
        {
            using var m = JsonDocument.Parse(json);
            var r = m.RootElement;
            if (r.TryGetProperty("loaded", out _)) await OpenInEditor();
            else if (r.TryGetProperty("ready", out _))
            {
                editorRing.IsActive = false;
                editor.Opacity = 1;
                noteShown.TrySetResult(true);
            }
            else if (r.TryGetProperty("text", out var text)) Save(text.GetString() ?? "");
            else if (r.TryGetProperty("image", out var n))
            {
                var ask = n.GetInt32();
                string? path = null;
                if (r.TryGetProperty("data", out var data) && data.GetString() is { } d)
                {
                    var name = r.TryGetProperty("name", out var x) ? x.GetString() ?? "Image.png" : "Image.png";
                    path = new Vault(Places.Vault).Attach(Convert.FromBase64String(d), name);
                }
                await Run($"note.image({ask},{(path is null ? "null" : Quoted(path))})");
            }
            else if (r.TryGetProperty("link", out var link) && link.GetString() is { } href) Follow(href);
            else if (r.TryGetProperty("key", out var key) && key.GetString() is { } k) Command(k);
        }
        catch (Exception e) { Places.Log("From the editor: " + e.Message); }
    }

    private async Task OpenInEditor()
    {
        if (note is null || editor.CoreWebView2 is not { } core) return;
        var css = Theme.Current.EditorCss;
        if (css.Length > 0) await core.ExecuteScriptAsync($"note.theme({Quoted(css)})");
        var folder = Path.GetRelativePath(Places.Vault, Path.GetDirectoryName(note.Path)!).Replace('\\', '/');
        _ = core.ExecuteScriptAsync($"note.open('lesson',{Quoted(note.Body)},{Quoted(folder == "." ? "" : folder)})");
        editorOpen = true;
        foreach (var js in waiting) _ = core.ExecuteScriptAsync(js);
        waiting.Clear();
    }

    /// Runs something in the editor, or keeps it until the editor is ready.
    private async Task Run(string js)
    {
        if (gone) return;
        if (!editorOpen || editor.CoreWebView2 is not { } core) { waiting.Add(js); return; }
        await core.ExecuteScriptAsync(js);
    }

    public async Task<string> Script(string js)
    {
        if (js.StartsWith("note.", StringComparison.Ordinal) && tabsBuilt) Show("Notes");
        return editor.CoreWebView2 is { } c ? await c.ExecuteScriptAsync(js) : "null";
    }

    /// What was typed in the last moment, if anything.
    private async Task<string?> Typed()
    {
        if (!editorOpen || editor.CoreWebView2 is not { } core) return null;
        var typed = await core.ExecuteScriptAsync("window.note&&window.note.save()");
        return typed == "null" ? null : JsonSerializer.Deserialize<string>(typed);
    }

    private void Save(string text)
    {
        if (note is null) return;
        try
        {
            note.Save(text);
            Written();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            Places.Log("This note couldn't be saved: " + e.Message);
            main.Say("This note couldn't be saved", e.Message, InfoBarSeverity.Error);
        }
    }

    private void Written() { if (note is not null && File.Exists(note.Path)) noteWritten = File.GetLastWriteTimeUtc(note.Path); }

    /// Shows what Obsidian changed, if the note was changed there.
    private async Task Reread()
    {
        if (reading || gone || !editorOpen || note is null || !File.Exists(note.Path)) return;
        var when = File.GetLastWriteTimeUtc(note.Path);
        if (when == noteWritten) return;
        reading = true;
        try
        {
            noteWritten = when;
            if (Note.Split(File.ReadAllText(note.Path)).Body == note.Body) return;
            if (await Typed() is { } typed) Save(typed);       // both changed: Save keeps both
            else
            {
                note = await Task.Run(() => Note.Open(Places.Vault, Course, Lesson));
                Written();
                await OpenInEditor();
            }
        }
        catch (Exception e) { Places.Log("Reading the note again: " + e.Message); }
        finally { reading = false; }
    }

    private static string Quoted(string s) => JsonSerializer.Serialize(s);
    private string Link(double t) => Vault.LessonLink(Lesson.Id, t);

    private async void AddTime()
    {
        if (player is null) return;
        var t = player.Time;
        if (tabsBuilt) Show("Notes");
        await Run($"note.stamp({Quoted(Text.Clock(t))},{Quoted(Link(t))})");
        if (presenting || full) Toast($"Added {Text.Clock(t)} to your notes");
    }

    /// A line of the transcript, into the notes with its time.
    private async void Quote(Cue c)
    {
        await Run("note.add('\\n',false)");
        await Run($"note.stamp({Quoted(Text.Clock(c.Time))},{Quoted(Link(c.Time))},{Quoted(" " + c.Line)})");
        Toast("Added to your notes");
    }

    private async Task AddPage()
    {
        if (shownDoc is not { Kind: "pdf" } d || pdf.Count == 0) return;
        var n = pdf.Page;
        var png = await pdf.PagePng(n, 1400);
        var path = png is null ? null : new Vault(Places.Vault).Attach(png, Vault.Safe($"{Lesson.Title} {d.Title} p{n + 1}") + ".png");
        if (path is null) { main.Say("The slide couldn't be saved to the vault.", "", InfoBarSeverity.Error); return; }
        if (tabsBuilt) Show("Notes");
        await Run($"note.add({Quoted($"![{d.Title}, page {n + 1}]({path})\n")},false)");
    }

    private void NewCard(double? t)
    {
        CardsPage.Edit(main, Deck.New(course: Course.Id, lesson: Lesson.Id, time: Lesson.Video is null ? null : t));
    }

    /// Notes other than the lesson's own that are linked to it.
    private async Task Others()
    {
        var own = note?.Path;
        var mark = $"lesson: \"{Lesson.Id}\"";
        var found = await Task.Run(() =>
        {
            var list = new List<(string, string, string)>();
            try
            {
                foreach (var file in Directory.EnumerateFiles(Places.Vault, "*.md", SearchOption.AllDirectories))
                {
                    if (file == own || Path.GetRelativePath(Places.Vault, file).StartsWith('.')) continue;
                    var (front, body) = Note.Split(File.ReadAllText(file));
                    var lines = front.Split('\n').Select(l => l.Trim()).ToList();
                    if (lines.Contains(mark) && !lines.Contains("courseware: cards"))
                        list.Add((file, Path.GetFileNameWithoutExtension(file), Text.Fold(Path.GetFileNameWithoutExtension(file) + " " + body)));
                }
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Places.Log("Linked notes: " + e.Message); }
            return list;
        });
        linked.Clear();
        linked.AddRange(found);
        if (linkedButton is null || linked.Count == 0) return;
        linkedButton.Visibility = Visibility.Visible;
        ToolTipService.SetToolTip(linkedButton, $"Linked ({linked.Count}): other notes linked to this lesson");
        if (linkedButton.Content is StackPanel row && row.Children.OfType<TextBlock>().FirstOrDefault() is { } words) words.Text = $"Linked ({linked.Count})";
    }

    private async Task Obsidian()
    {
        if (await Typed() is { } typed) Save(typed);
        var path = note is not null && File.Exists(note.Path) ? note.Path : Places.Vault;
        using var known = Microsoft.Win32.Registry.ClassesRoot.OpenSubKey("obsidian");
        if (known is not null) await Launcher.LaunchUriAsync(new Uri("obsidian://open?path=" + Uri.EscapeDataString(path)));
        else Reveal(path);
    }

    private void Follow(string href)
    {
        const string lessons = "courseware://lesson/";
        if (href.StartsWith(lessons, StringComparison.Ordinal))
        {
            var rest = href[lessons.Length..];
            var q = rest.IndexOf('?');
            var id = Uri.UnescapeDataString(q < 0 ? rest : rest[..q]);
            double? t = q >= 0 && rest[(q + 1)..].StartsWith("t=", StringComparison.Ordinal) && double.TryParse(rest[(q + 3)..], NumberStyles.Float, CultureInfo.InvariantCulture, out var s) ? s : null;
            if (id == Lesson.Id) { if (t is { } at) Seek(at); }
            else if (main.Library.Find(id) is var (course, lesson)) main.Open(course, lesson, t);
        }
        else if (Uri.TryCreate(href, UriKind.Absolute, out var address) && address.Scheme is "http" or "https" or "mailto" or "obsidian")
            _ = Launcher.LaunchUriAsync(address);
    }

    // ---- bookmarks

    private string Place(Bookmark b) => b.Time is { } t ? Text.Clock(t)
        : $"{docs.FirstOrDefault(d => d.Id == b.Doc)?.Title ?? "Page"}, page {(b.Page ?? 0) + 1}";

    private void Marks()
    {
        if (marks is null) return;
        var n = progress.Bookmarks.Count(b => b.Lesson == Lesson.Id);
        marks.Content = n.ToString();
        marks.Visibility = n > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void GoToMark(Bookmark b)
    {
        if (b.Time is { } t) Seek(t);
        else if (docs.FirstOrDefault(d => d.Id == b.Doc) is { } d)
        {
            if (d == shownDoc && d.Kind == "pdf") pdf.GoTo(b.Page ?? 0);
            else ShowDoc(d, b.Page);
        }
    }

    /// Adds a bookmark here and now, then offers to name it.
    private void Mark(FrameworkElement from, bool moment)
    {
        double? time = null;
        string? doc = null;
        int? page = null;
        string label;
        if (moment)
        {
            if (player is null) return;
            time = player.Time;
            var line = transcript?.Current?.Line ?? "";
            label = line.Length == 0 ? Lesson.Title : line[..Math.Min(line.Length, 90)];
        }
        else
        {
            if (shownDoc is not { Kind: "pdf" } d || pdf.Count == 0) return;
            doc = d.Id;
            page = pdf.Page;
            label = $"{d.Title}, page {pdf.Page + 1}";
        }
        var b = progress.Mark(Lesson.Id, time, doc, page, label);
        progress.Save();
        Marks();
        if (from.Visibility != Visibility.Visible || (moment && (presenting || full))) { Toast($"Bookmarked at {Place(b)}"); return; }

        var name = new TextBox { Text = b.Label, Width = 280, PlaceholderText = "Name" };
        var flyout = new Flyout();
        var removed = false;
        var remove = Ui.Button("Remove", () =>
        {
            removed = true;
            progress.Unmark(b.Id);
            progress.Save();
            Marks();
            flyout.Hide();
        });
        var done = Ui.Button("Done", () => flyout.Hide(), true);
        name.KeyDown += (_, e) => { if (e.Key == VirtualKey.Enter) { e.Handled = true; flyout.Hide(); } };
        var buttons = new Grid();
        buttons.Children.Add(remove);
        done.HorizontalAlignment = HorizontalAlignment.Right;
        buttons.Children.Add(done);
        var box = new StackPanel { Spacing = 10 };
        box.Children.Add(Ui.Strong($"Bookmarked at {Place(b)}"));
        box.Children.Add(name);
        box.Children.Add(buttons);
        flyout.Content = box;
        flyout.Closed += (_, _) =>
        {
            var words = name.Text.Trim();
            if (removed || words.Length == 0 || words == b.Label) return;
            progress.Relabel(b.Id, words);
            progress.Save();
        };
        flyout.ShowAt(from);
    }

    // ---- documents

    private Grid DocPane(string? wanted, int? page)
    {
        var chosen = docs.FirstOrDefault(d => d.Id == wanted) ?? docs[0];
        var pick = new ComboBox { ItemsSource = docs.Select(d => d.Title).ToList(), SelectedIndex = docs.IndexOf(chosen), HorizontalAlignment = HorizontalAlignment.Stretch };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(pick, "Document");
        pick.SelectionChanged += (_, _) => { if (pick.SelectedIndex >= 0 && docs[pick.SelectedIndex] != shownDoc) ShowDoc(docs[pick.SelectedIndex], null); };
        DocumentShown += d => pick.SelectedIndex = docs.IndexOf(d);

        pageMark = Ui.Icon(Symbol.Favorite, Lesson.Video is null ? "Bookmark this page (Ctrl+B)" : "Bookmark this page", () => Mark(pageMark!, false));
        docTools.Children.Insert(0, pageMark);
        if (Lesson.Video is null)
        {
            var count = new Button();
            var list = new MenuFlyout();
            list.Opening += (_, _) =>
            {
                list.Items.Clear();
                foreach (var b in progress.Bookmarks.Where(b => b.Lesson == Lesson.Id).OrderBy(b => b.Page ?? 0))
                {
                    var item = new MenuFlyoutItem { Text = $"{Place(b)}   {b.Label}" };
                    item.Click += (_, _) => GoToMark(b);
                    list.Items.Add(item);
                }
            };
            count.Flyout = list;
            ToolTipService.SetToolTip(count, "This lesson's bookmarks");
            marks = count;
            docTools.Children.Insert(1, count);
            Marks();
        }
        docTools.Children.Add(Ui.Icon(Symbol.OpenWith, "Open in its own app", () => { if (shownDoc is { } d) OpenOutside(Places.File(d.File)); }));
        docTools.Children.Add(Ui.Icon(Symbol.Folder, "Show in Explorer", () => { if (shownDoc is { } d) Reveal(Places.File(d.File)); }));

        var bar = new Grid { ColumnSpacing = 8, Padding = new Thickness(6, 0, 0, 6) };
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        bar.Children.Add(pick);
        Grid.SetColumn(docTools, 1);
        bar.Children.Add(docTools);

        pdf.PageChanged += n => { if (shownDoc is { Kind: "pdf" } d) progress.SetPage(d.Id, n); };
        docBody.Children.Add(pdf);
        docBody.Children.Add(docInfo);

        var pane = new Grid();
        pane.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        pane.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        pane.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        pane.Children.Add(bar);
        Grid.SetRow(docBars, 1);
        pane.Children.Add(docBars);
        Grid.SetRow(docBody, 2);
        pane.Children.Add(docBody);
        ShowDoc(chosen, page);
        return pane;
    }

    private async void ShowDoc(Doc d, int? page)
    {
        try
        {
            shownDoc = d;
            var isPdf = d.Kind == "pdf";
            var isPage = d.Kind == "html";
            pdf.Visibility = isPdf ? Visibility.Visible : Visibility.Collapsed;
            docInfo.Visibility = isPdf || isPage ? Visibility.Collapsed : Visibility.Visible;
            if (web is not null) web.Visibility = isPage ? Visibility.Visible : Visibility.Collapsed;
            if (pageMark is not null) pageMark.Visibility = isPdf ? Visibility.Visible : Visibility.Collapsed;
            if (addPage is not null) addPage.IsEnabled = isPdf;
            DocumentShown?.Invoke(d);
            var file = Places.File(d.File);
            if (isPdf)
            {
                await pdf.Load(file, page ?? progress.PageOf(d.Id));
                slidesShown.TrySetResult(pdf.Count > 0);
            }
            else if (isPage) await ShowPage(file);
            else
            {
                docInfo.Children.Clear();
                var name = Ui.Strong(d.Title);
                var what = Ui.Quiet(d.Kind == "zip" ? "A folder of code and data files." : $"This .{d.Kind} file opens in another app.");
                var open = Ui.Button("Open", () => OpenOutside(file), true);
                var show = Ui.Button("Show in Explorer", () => Reveal(file));
                name.TextAlignment = what.TextAlignment = TextAlignment.Center;
                var buttons = Ui.Row(8, open, show);
                buttons.HorizontalAlignment = HorizontalAlignment.Center;
                docInfo.Children.Add(name);
                docInfo.Children.Add(what);
                docInfo.Children.Add(buttons);
                slidesShown.TrySetResult(false);
            }
        }
        catch (Exception e)
        {
            Places.Log("Opening a document: " + e.Message);
            slidesShown.TrySetResult(false);
        }
    }

    /// MIT's own web page, read from disk. Links that leave it open in the browser.
    private async Task ShowPage(string file)
    {
        if (web is null)
        {
            var view = new WebView2();
            web = view;
            docBody.Children.Add(view);
            await view.EnsureCoreWebView2Async();
            var inner = view.CoreWebView2;
            inner.NavigationStarting += (sender, a) =>
            {
                if (Uri.TryCreate(a.Uri, UriKind.Absolute, out var to) && to.Scheme is "http" or "https" && to.Host != "page.courseware")
                {
                    a.Cancel = true;
                    if (a.IsUserInitiated) _ = Launcher.LaunchUriAsync(to);
                }
            };
            inner.NewWindowRequested += (sender, a) =>
            {
                a.Handled = true;
                if (Uri.TryCreate(a.Uri, UriKind.Absolute, out var to) && to.Scheme is "http" or "https") _ = Launcher.LaunchUriAsync(to);
            };
            view.NavigationCompleted += (_, a) => slidesShown.TrySetResult(a.IsSuccess);
        }
        if (gone || web.CoreWebView2 is not { } core) return;
        core.SetVirtualHostNameToFolderMapping("page.courseware", Path.GetDirectoryName(file)!, CoreWebView2HostResourceAccessKind.DenyCors);
        core.Navigate("https://page.courseware/" + Uri.EscapeDataString(Path.GetFileName(file)));
    }

    private void OpenOutside(string file)
    {
        if (!File.Exists(file)) { main.Say("That file isn't on this PC", Path.GetFileName(file), InfoBarSeverity.Warning); return; }
        if (Runs.Contains(Path.GetExtension(file).ToLowerInvariant())) { Reveal(file); return; }
        try { Process.Start(new ProcessStartInfo(file) { UseShellExecute = true }); }
        catch (System.ComponentModel.Win32Exception) { Reveal(file); }
    }

    private static void Reveal(string path)
    {
        try { Process.Start(new ProcessStartInfo("explorer.exe", Directory.Exists(path) ? $"\"{path}\"" : $"/select,\"{path}\"") { UseShellExecute = true }); }
        catch (System.ComponentModel.Win32Exception e) { Places.Log("Explorer: " + e.Message); }
    }

    // ---- search within the lesson

    public void Search(string words)
    {
        var asked = words.Trim();
        if (asked.Length == 0) { results.Visibility = Visibility.Collapsed; return; }
        var found = Courseware.Search.Find(main.Library.Passages.Where(p => p.L == Lesson.Id), asked, 200, 200);
        var parts = Text.Fold(asked).Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var notes = linked.Select(n => (n.Path, n.Title, n.Low)).ToList();
        if (note is not null && File.Exists(note.Path)) notes.Insert(0, (note.Path, Path.GetFileNameWithoutExtension(note.Path), Text.Fold(note.Body)));
        var mine = notes.Where(n => parts.All(w => n.Low.Contains(w, StringComparison.Ordinal))).ToList();

        var column = new StackPanel { Spacing = 8, Padding = new Thickness(8, 4, 8, 20), MaxWidth = 1000 };
        var close = Ui.Button("Close", () => results.Visibility = Visibility.Collapsed);
        column.Children.Add(Ui.Row(12, close, Ui.Quiet(found.Count == 0 && mine.Count == 0 ? $"No results for “{asked}”"
            : $"{found.Count} match{(found.Count == 1 ? "" : "es")}" + (mine.Count > 0 ? $", and {mine.Count} of your notes" : ""))));
        foreach (var n in mine)
        {
            var path = n.Path;
            column.Children.Add(Ui.Card(Ui.Column(2, Ui.Quiet("Your notes"), Ui.Strong(n.Title)), () => main.OpenNotes(path, Course), 10));
        }
        foreach (var p in found)
        {
            var d = docs.FirstOrDefault(x => x.Id == p.D);
            var where = p.T is { } t ? Text.Clock(t) : d is not null ? $"{d.Title}, page {(p.P ?? 0) + 1}" : "Title";
            var line = p.X.Length > 240 ? p.X[..240] + "…" : p.X;
            column.Children.Add(Ui.Card(Ui.Column(2, Ui.Quiet(where), Ui.Body(line)), () =>
            {
                results.Visibility = Visibility.Collapsed;
                if (p.T is { } at) Seek(at);
                else if (d is not null)
                {
                    if (d == shownDoc && d.Kind == "pdf") pdf.GoTo(p.P ?? 0);
                    else ShowDoc(d, p.P);
                }
            }, 10));
        }
        results.Background = Theme.Current.Id == "system"
            ? (Brush)Application.Current.Resources["SolidBackgroundFillColorBaseBrush"]
            : new SolidColorBrush(Theme.Rgb(Theme.Current.Page));
        results.Child = new ScrollViewer { Content = column };
        results.Visibility = Visibility.Visible;
    }

    // ---- keys

    private void Shortcuts()
    {
        KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
        void Key(VirtualKey key, VirtualKeyModifiers with, string name)
        {
            var k = new KeyboardAccelerator { Key = key, Modifiers = with };
            k.Invoked += (_, a) =>
            {
                // in the notes, Ctrl+B is bold
                if (name == "bookmark" && XamlRoot is not null && FocusManager.GetFocusedElement(XamlRoot) is WebView2) return;
                a.Handled = Command(name);
            };
            KeyboardAccelerators.Add(k);
        }
        const VirtualKeyModifiers ctrl = VirtualKeyModifiers.Control;
        Key(VirtualKey.K, ctrl, "toggle");
        Key(VirtualKey.J, ctrl, "back");
        Key(VirtualKey.L, ctrl, "on");
        Key(VirtualKey.T, ctrl, "time");
        Key(VirtualKey.B, ctrl, "bookmark");
        Key(VirtualKey.K, ctrl | VirtualKeyModifiers.Shift, "card");
        Key(VirtualKey.Left, ctrl | VirtualKeyModifiers.Menu, "prev");
        Key(VirtualKey.Right, ctrl | VirtualKeyModifiers.Menu, "next");
        Key(VirtualKey.P, ctrl | VirtualKeyModifiers.Menu, "present");
        Key(VirtualKey.Escape, VirtualKeyModifiers.None, "escape");
    }

    private bool Command(string name)
    {
        // a key pressed in the editor can arrive twice, once from the page and once from Windows
        var now = Environment.TickCount64;
        if (name == command && now - commandAt < 120) return true;
        command = name;
        commandAt = now;
        switch (name)
        {
            case "toggle": player?.Toggle(); return player is not null;
            case "back": Nudge(-10); return player is not null;
            case "on": Nudge(10); return player is not null;
            case "time": AddTime(); return player is not null;
            case "bookmark":
                if (player is not null) Mark(momentMark is { } m && controls.Visibility == Visibility.Visible ? m : (FrameworkElement)this, true);
                else if (pageMark is not null) Mark(pageMark, false);
                return true;
            case "card": NewCard(player?.Time); return true;
            case "prev": Step(-1); return true;
            case "next": Step(1); return true;
            case "present": Present(!presenting); return true;
            case "escape":
                if (results.Visibility == Visibility.Visible) { results.Visibility = Visibility.Collapsed; return true; }
                if (full) { Full(false); return true; }
                return false;
            default: return false;
        }
    }

    private void Toast(string what)
    {
        toastText.Text = what;
        toast.Opacity = 1;
        fading.Stop();
        fading.Start();
    }

    // ---- leaving

    public async Task Leave()
    {
        if (gone) return;
        timer.Stop();
        fading.Stop();
        try
        {
            // what was typed in the last moment
            if (await Typed() is { } typed) Save(typed);
        }
        catch (Exception e) { Places.Log("Saving on the way out: " + e.Message); }
        gone = true;
        if (player is not null && Lesson.Video is { } v && player.IsOpen) Keep(finished ? v.Start : player.Time);
        player?.Pause();
        progress.Save();
        foreach (var panel in made.Values.OfType<ILeave>()) await panel.Leave();
    }

    public void Release()
    {
        if (full) Full(false);
        if (presenting && main.Shown is not LessonPage)
        {
            presenting = false;
            main.Present(false);
        }
        foreach (var panel in made.Values.OfType<ILeave>()) panel.Release();
        if (downloaded is not null) Downloads.Changed -= downloaded;
        player?.Release();
        editor.Close();
        web?.Close();
        pdf.Close();
    }
}

/// One lesson's video, from the downloaded file, from MIT's recording online, or from YouTube, as if they were the same thing.
public sealed class LecturePlayer : UserControl
{
    public enum Source { File, Stream, YouTube }

    private readonly Video video;
    private readonly Grid screen = new() { Background = new SolidColorBrush(Microsoft.UI.Colors.Black) };
    private readonly ProgressRing ring = new() { Width = 48, Height = 48, IsActive = true, IsHitTestVisible = false, Foreground = new SolidColorBrush(Microsoft.UI.Colors.White), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly MediaPlayerElement element = new() { AreTransportControlsEnabled = true };
    private readonly DispatcherTimer patience = new() { Interval = TimeSpan.FromSeconds(30) };
    private MediaPlayer? media;
    private TypedEventHandler<MediaPlayer, object>? onOpen;
    private TypedEventHandler<MediaPlayer, MediaPlayerFailedEventArgs>? onFail;
    private WebView2? web;
    private Task? tube;
    private double at, rate, tubeTime, tubeLength;
    private bool wantPlay, tubePlaying, gone;
    private int turn;

    public Source From { get; private set; }
    /// Whether something is ready to play.
    public bool IsOpen { get; private set; }
    public event Action<bool>? Settled;
    public event Action<string>? Trouble;
    public event Action? Changed;
    public event Action<double>? Speed;

    public LecturePlayer(Video video, double speed)
    {
        this.video = video;
        rate = speed > 0 ? speed : 1;
        element.TransportControls.IsZoomButtonVisible = false;
        screen.Children.Add(element);
        screen.Children.Add(ring);
        Content = screen;
        patience.Tick += (_, _) =>
        {
            patience.Stop();
            if (IsOpen || gone) return;
            if (From != Source.YouTube) { Fail(turn); return; }
            ring.IsActive = false;
            if (web is not null) web.Opacity = 1;
            Trouble?.Invoke("YouTube can't be reached. Check your connection, or use the downloaded copy.");
            Settled?.Invoke(false);
        };
    }

    public double Time => !IsOpen ? at : From == Source.YouTube ? tubeTime : media?.PlaybackSession.Position.TotalSeconds ?? at;
    public bool Playing => IsOpen && (From == Source.YouTube ? tubePlaying : media?.PlaybackSession.PlaybackState == MediaPlaybackState.Playing);
    /// The whole recording's length, once known.
    public double? Length
    {
        get
        {
            var l = From == Source.YouTube ? tubeLength : media?.PlaybackSession.NaturalDuration.TotalSeconds ?? 0;
            return IsOpen && l > 0 ? l : null;
        }
    }
    public double Rate
    {
        get => rate;
        set
        {
            rate = value;
            if (!IsOpen) return;
            if (From == Source.YouTube) Js($"window.p&&p.setPlaybackRate&&p.setPlaybackRate({Number(value)})");
            else if (media is not null) media.PlaybackSession.PlaybackRate = value;
        }
    }

    public void Load(Source source, double from, bool play)
    {
        if (gone) return;
        var mine = ++turn;
        patience.Stop();
        media?.Pause();
        if (From == Source.YouTube) Js("window.p&&p.pauseVideo&&p.pauseVideo()");
        IsOpen = false;
        at = from;
        wantPlay = play;
        From = source;
        tubePlaying = false;
        tubeLength = 0;
        ring.IsActive = true;
        Changed?.Invoke();
        Unhook();
        if (source == Source.YouTube)
        {
            element.Visibility = Visibility.Collapsed;
            if (media is not null) media.Source = null;
            _ = Tube(mine);
            return;
        }
        if (web is not null) web.Visibility = Visibility.Collapsed;
        element.Visibility = Visibility.Visible;
        try
        {
            var address = source == Source.File ? new Uri(Places.File(video.File!)) : new Uri(video.Url);
            if (media is null)
            {
                media = new MediaPlayer { AutoPlay = false };
                element.SetMediaPlayer(media);
            }
            onOpen = (_, _) => DispatcherQueue.TryEnqueue(() => Opened(mine));
            onFail = (_, a) =>
            {
                var why = a.ErrorMessage;
                DispatcherQueue.TryEnqueue(() => { Places.Log("Video: " + why); Fail(mine); });
            };
            media.MediaOpened += onOpen;
            media.MediaFailed += onFail;
            media.Source = MediaSource.CreateFromUri(address);
            if (source == Source.Stream) patience.Start();
        }
        catch (Exception e)
        {
            Places.Log("Video: " + e.Message);
            DispatcherQueue.TryEnqueue(() => Fail(mine));
        }
    }

    private void Unhook()
    {
        if (media is not null)
        {
            if (onOpen is not null) media.MediaOpened -= onOpen;
            if (onFail is not null) media.MediaFailed -= onFail;
        }
        onOpen = null;
        onFail = null;
    }

    private void Opened(int mine)
    {
        if (gone || mine != turn || media is null) return;
        patience.Stop();
        IsOpen = true;
        ring.IsActive = false;
        media.PlaybackSession.Position = TimeSpan.FromSeconds(at);
        media.PlaybackSession.PlaybackRate = rate;
        if (wantPlay) media.Play();
        Settled?.Invoke(true);
    }

    /// The next best place to play it from.
    private void Fail(int mine)
    {
        if (gone || mine != turn) return;
        patience.Stop();
        var from = Time;
        var play = wantPlay || Playing;
        if (From == Source.File && video.Url.Length > 0)
        {
            Trouble?.Invoke("The downloaded copy couldn't be played, so this is the recording online.");
            Load(Source.Stream, from, play);
        }
        else if (From != Source.YouTube && video.Youtube.Length > 0)
        {
            Trouble?.Invoke("The recording couldn't be played, so this is YouTube.");
            Load(Source.YouTube, from, play);
        }
        else
        {
            ring.IsActive = false;
            Trouble?.Invoke("This video couldn't be played. Check your connection, or download the lecture.");
            Settled?.Invoke(false);
        }
    }

    public void Refresh()
    {
        if (From != Source.YouTube && IsOpen && media is not null)
            ring.IsActive = media.PlaybackSession.PlaybackState is MediaPlaybackState.Buffering or MediaPlaybackState.Opening;
    }

    public void Seek(double t, bool play)
    {
        at = t;
        if (!IsOpen) { wantPlay |= play; return; }
        if (From == Source.YouTube)
        {
            tubeTime = t;
            Js($"go({Number(t)},{(play ? "true" : "false")})");
        }
        else if (media is not null)
        {
            media.PlaybackSession.Position = TimeSpan.FromSeconds(t);
            if (play) media.Play();
        }
    }

    public void Play()
    {
        if (!IsOpen) wantPlay = true;
        else if (From == Source.YouTube) Js("window.p&&p.playVideo&&p.playVideo()");
        else media?.Play();
    }
    public void Pause()
    {
        wantPlay = false;
        if (From == Source.YouTube) Js("window.p&&p.pauseVideo&&p.pauseVideo()");
        else media?.Pause();
    }
    public void Toggle()
    {
        if (!IsOpen) wantPlay = !wantPlay;
        else if (From == Source.YouTube) Js("window.p&&p.getPlayerState&&(p.getPlayerState()===1?p.pauseVideo():p.playVideo())");
        else if (Playing) Pause();
        else Play();
    }

    public void Release()
    {
        gone = true;
        patience.Stop();
        Unhook();
        element.SetMediaPlayer(null);
        media?.Dispose();
        media = null;
        web?.Close();
    }

    private static string Number(double d) => d.ToString(CultureInfo.InvariantCulture);
    private void Js(string js) { if (!gone && web?.CoreWebView2 is { } core) _ = core.ExecuteScriptAsync(js); }

    // YouTube's own player, on a page of ours

    private async Task Tube(int mine)
    {
        try
        {
            tube ??= MakeTube();
            await tube;
            if (gone || mine != turn || web?.CoreWebView2 is not { } core) return;
            web.Visibility = Visibility.Visible;
            web.Opacity = 0;
            core.Navigate($"https://youtube.courseware/player.html?v={Uri.EscapeDataString(video.Youtube)}&t={Number(Math.Floor(at))}&play={(wantPlay ? 1 : 0)}");
            patience.Start();
        }
        catch (Exception e)
        {
            Places.Log("YouTube: " + e.Message);
            if (gone) return;
            ring.IsActive = false;
            Trouble?.Invoke("YouTube couldn't be shown here.");
            Settled?.Invoke(false);
        }
    }

    private async Task MakeTube()
    {
        web = new WebView2
        {
            DefaultBackgroundColor = Microsoft.UI.Colors.Black, Opacity = 0,
            OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(250) },
        };
        screen.Children.Insert(0, web);
        await web.EnsureCoreWebView2Async();
        var folder = Path.Combine(Places.Data, "youtube");
        Directory.CreateDirectory(folder);
        File.WriteAllText(Path.Combine(folder, "player.html"), Page);
        var core = web.CoreWebView2;
        core.Settings.AreBrowserAcceleratorKeysEnabled = false;
        // served as a page of its own, because YouTube wants to know what is embedding it
        core.SetVirtualHostNameToFolderMapping("youtube.courseware", folder, CoreWebView2HostResourceAccessKind.Allow);
        core.WebMessageReceived += (_, a) => FromTube(a.TryGetWebMessageAsString());
        core.NewWindowRequested += (sender, a) =>
        {
            a.Handled = true;
            if (Uri.TryCreate(a.Uri, UriKind.Absolute, out var to) && to.Scheme == "https") _ = Launcher.LaunchUriAsync(to);
        };
    }

    private void FromTube(string json)
    {
        if (gone || From != Source.YouTube) return;
        using var m = JsonDocument.Parse(json);
        var r = m.RootElement;
        double Value(string key) => r.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.Number ? v.GetDouble() : -1;
        if (r.TryGetProperty("ready", out _))
        {
            patience.Stop();
            IsOpen = true;
            tubeTime = at;
            ring.IsActive = false;
            if (web is not null) web.Opacity = 1;
            Js($"p.setPlaybackRate({Number(rate)});go({Number(at)},{(wantPlay ? "true" : "false")})");
            if (!wantPlay) Js("p.pauseVideo()");
            Settled?.Invoke(true);
        }
        if (Value("rate") is > 0 and var speed && IsOpen && Math.Abs(speed - rate) > 0.01)
        {
            rate = speed;
            Speed?.Invoke(speed);
        }
        if (Value("state") is >= 0 and var state) tubePlaying = state == 1;
        if (Value("length") is > 0 and var length) tubeLength = length;
        if (Value("t") is >= 0 and var t) tubeTime = t;
        if (r.TryGetProperty("ended", out _)) tubePlaying = false;
        if (Value("error") is >= 0 and var error)
        {
            patience.Stop();
            ring.IsActive = false;
            if (web is not null) web.Opacity = 1;
            Trouble?.Invoke(error == 0
                ? "YouTube can't be reached. Check your connection, or use the downloaded copy."
                : $"YouTube couldn't play this video (error {error}). Try the downloaded copy, or open it on youtube.com.");
            if (!IsOpen) Settled?.Invoke(false);
        }
    }

    private const string Page = """
        <!doctype html><meta charset="utf-8"><meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body,#p{margin:0;width:100%;height:100%;background:#000;overflow:hidden}</style><div id="p"></div>
        <script>
        var q=new URLSearchParams(location.search), p, want=null, last=-1, say=m=>window.chrome.webview.postMessage(JSON.stringify(m));
        function onYouTubeIframeAPIReady(){ p=new YT.Player('p',{width:'100%',height:'100%',videoId:q.get('v'),
          playerVars:{playsinline:1,rel:0,start:Number(q.get('t')),autoplay:Number(q.get('play')),iv_load_policy:3,fs:0,origin:location.origin},
          events:{onReady:()=>{ say({ready:1}); if(want) go(want[0],want[1]); nocc() },onApiChange:nocc,onStateChange:e=>{ if(e.data<=2&&e.data>=0) say({state:e.data}); if(e.data===0) say({ended:1}) },onPlaybackRateChange:e=>say({rate:e.data}),onError:e=>say({error:e.data})}});
          setInterval(()=>{ if(!p.getPlayerState) return; const s=p.getPlayerState(), t=p.getCurrentTime(); if(s===1||(s===2&&Math.abs(t-last)>0.3)){ last=t; say({t,state:s,length:p.getDuration()}) } },500); }
        function nocc(){ try{ p.setOption('captions','track',{}); p.unloadModule('captions') }catch(e){} }
        function go(t,play){ if(!p||!p.seekTo){ want=[t,play]; return } p.seekTo(t,true); if(play) p.playVideo() }
        </script><script src="https://www.youtube.com/iframe_api" onerror="say({error:0})"></script>
        """;
}
