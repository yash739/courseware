using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.System;

namespace Courseware.App;

/// A page that has something to save when you leave it, and things to let go of once it's gone.
public interface ILeave { Task Leave(); void Release(); }
/// A page with its own search: what the box says there, and what to do with what's typed.
public interface ISearch { string Hint { get; } void Search(string words); }

public sealed class MainWindow : Window
{
    public Library Library { get; } = new();
    public Focus Focus { get; }
    public Room Room { get; }
    public Grid Root { get; } = new();
    public InfoBar Notice { get; } = new() { IsOpen = false, IsClosable = true };
    public UIElement? Shown => host.Content as UIElement;
    public Task Ready { get; }

    private readonly NavigationView nav = new()
    {
        IsBackButtonVisible = NavigationViewBackButtonVisible.Collapsed, IsSettingsVisible = false, PaneTitle = "Courseware", OpenPaneLength = 290,
    };
    private readonly ContentControl host = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch };
    private readonly AutoSuggestBox search = new() { QueryIcon = new SymbolIcon(Symbol.Find) };
    private readonly Stack<Func<UIElement>> past = new();
    private Func<UIElement>? here;

    public MainWindow()
    {
        Title = "Courseware";
        SystemBackdrop = new MicaBackdrop();
        Focus = new Focus(this);
        Room = new Room(this);
        search.TextChanged += (_, a) => { if (a.Reason == AutoSuggestionBoxTextChangeReason.UserInput && Shown is ISearch s && Shown is not HomePage) s.Search(search.Text); };
        search.QuerySubmitted += (_, a) =>
        {
            if (Shown is ISearch s && Shown is not HomePage) s.Search(a.QueryText);
            else if (a.QueryText.Trim().Length > 1) Go(() => new SearchPage(this, a.QueryText.Trim()));
        };
        nav.AutoSuggestBox = search;
        nav.PaneFooter = Focus.Bar;
        // folded down to icons, the sidebar has no room for the timer
        void Fit() => Focus.Bar.Visibility = nav.IsPaneOpen ? Visibility.Visible : Visibility.Collapsed;
        nav.RegisterPropertyChangedCallback(NavigationView.IsPaneOpenProperty, (_, _) => Fit());
        nav.Loaded += (_, _) => Fit();
        nav.ItemInvoked += (_, a) =>
        {
            switch (a.InvokedItemContainer?.Tag)
            {
                case "home": Home(); break;
                case "calendar": Go(() => new CalendarPage(this)); break;
                case "cards": Go(() => new CardsPage(this)); break;
                case "notes": OpenNotes(); break;
                case "together": Go(() => new TogetherPage(this)); break;
                case "work": Go(() => new WorkPage(this)); break;
                case "bookmarks": Go(() => new BookmarksPage(this)); break;
                case "store": OpenStore(); break;
                case Course c: Open(c); break;
                case (Course c, Lesson l): Open(c, l); break;
            }
        };
        // each new page rises gently into place
        host.ContentTransitions = [new Microsoft.UI.Xaml.Media.Animation.EntranceThemeTransition { FromVerticalOffset = 28, FromHorizontalOffset = 0 }];
        var content = new Grid();
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        content.Children.Add(Notice);
        Grid.SetRow(host, 1);
        content.Children.Add(host);
        nav.Content = content;
        Root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(32) });
        Root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var bar = new Grid { Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
        bar.Children.Add(new TextBlock { Text = "Courseware", FontSize = 12, Opacity = 0.7, Margin = new Thickness(16, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center });
        Root.Children.Add(bar);
        zoom = new Zoomer(nav);
        zoom.Set(Library.Settings.Number("zoom", 1));
        Grid.SetRow(zoom, 1);
        Root.Children.Add(zoom);
        // Ctrl with plus, minus and zero, from the main keys or the number pad
        foreach (var key in new[] { (VirtualKey)187, VirtualKey.Add }) Shortcut(key, VirtualKeyModifiers.Control, () => Size(1));
        foreach (var key in new[] { (VirtualKey)189, VirtualKey.Subtract }) Shortcut(key, VirtualKeyModifiers.Control, () => Size(-1));
        foreach (var key in new[] { VirtualKey.Number0, VirtualKey.NumberPad0 }) Shortcut(key, VirtualKeyModifiers.Control, () => Size(0));
        nav.PaneTitle = "";
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(bar);
        Content = Root;
        Shortcut(VirtualKey.Left, VirtualKeyModifiers.Menu, Back);
        Shortcut(VirtualKey.Number1, VirtualKeyModifiers.Control, Home);
        Shortcut(VirtualKey.C, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift, () => Go(() => new CalendarPage(this)));
        Shortcut(VirtualKey.F, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift, () => Go(() => new CardsPage(this)));
        Shortcut(VirtualKey.P, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift, () => Go(() => new WorkPage(this)));
        Shortcut(VirtualKey.B, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift, () => Go(() => new BookmarksPage(this)));
        Shortcut(VirtualKey.N, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift, () => OpenNotes());
        Shortcut(VirtualKey.G, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift, () => Go(() => new TogetherPage(this)));
        Shortcut(VirtualKey.M, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift, OpenStore);
        Root.PointerPressed += (_, a) => { if (a.GetCurrentPoint(Root).Properties.IsXButton1Pressed) Back(); };
        AppWindow.Closing += (window, a) => { a.Cancel = true; _ = Quit(); };
        Root.Loaded += (_, _) => Theme.Apply(Theme.Named(Library.Settings.Text("theme", "system")), this);
        Ready = Start();
    }

    private void Shortcut(VirtualKey key, VirtualKeyModifiers with, Action what)
    {
        var k = new KeyboardAccelerator { Key = key, Modifiers = with };
        k.Invoked += (_, a) => { a.Handled = true; what(); };
        Root.KeyboardAccelerators.Add(k);
    }

    private async Task Start()
    {
        await Library.Reload();
        if (!Root.IsLoaded)
        {
            var loaded = new TaskCompletionSource();
            Root.Loaded += (_, _) => loaded.TrySetResult();
            await loaded.Task;
        }
        Theme.Apply(Theme.Named(Library.Settings.Text("theme", "system")), this);
        Courses();
        Home();
    }

    /// Changes the theme and makes everything again in its colours.
    public void Wear(string id)
    {
        Library.Settings.Set("theme", id);
        Theme.Apply(Theme.Named(id), this);
        Courses();
        Focus.Redraw();
        if (here is not null) Go(here, false);
    }

    public void Pane(bool open) => nav.IsPaneOpen = open;

    private readonly Zoomer zoom;
    /// Larger (1), smaller (-1) or actual size (0), remembered for next time.
    public void Size(int by)
    {
        if (by == 0) zoom.Set(1); else zoom.Step(by);
        Library.Settings.Set("zoom", zoom.Amount);
    }

    /// The window's own buttons sit on the theme's colour.
    public void TitleColours(Theme t)
    {
        var bar = AppWindow.TitleBar;
        var ink = t.Dark == true ? Microsoft.UI.Colors.White : Microsoft.UI.Colors.Black;
        bar.ButtonBackgroundColor = Microsoft.UI.Colors.Transparent;
        bar.ButtonInactiveBackgroundColor = Microsoft.UI.Colors.Transparent;
        if (t.Id == "system") { bar.ButtonForegroundColor = null; bar.ButtonHoverForegroundColor = null; bar.ButtonHoverBackgroundColor = null; return; }
        bar.ButtonForegroundColor = ink;
        bar.ButtonHoverForegroundColor = ink;
        bar.ButtonHoverBackgroundColor = Windows.UI.Color.FromArgb(70, Theme.Rgb(t.Accent).R, Theme.Rgb(t.Accent).G, Theme.Rgb(t.Accent).B);
    }

    /// The sidebar: where you can go, then the courses used this week and the ones finished.
    public void Courses()
    {
        var open = new HashSet<string>(nav.MenuItems.OfType<NavigationViewItem>().Where(i => i.IsExpanded).Select(i => (i.Tag as Course)?.Id ?? (string?)i.Tag ?? ""));
        nav.MenuItems.Clear();
        NavigationViewItem Place(string name, Symbol icon, string tag) => new() { Content = name, Icon = new SymbolIcon(icon), Tag = tag };
        foreach (var item in new[]
        {
            Place("Home", Symbol.Home, "home"), Place("Calendar", Symbol.Calendar, "calendar"), Place("Notes", Symbol.Edit, "notes"), Place("Flashcards & Formulas", Symbol.Copy, "cards"),
            Place("Problem Sets & Exams", Symbol.List, "work"), Place("Bookmarks", Symbol.Favorite, "bookmarks"), Place("Study Together", Symbol.People, "together"), Place("Get More Courses", Symbol.Add, "store"),
        }) nav.MenuItems.Add(item);
        NavigationViewItem Row(Course c)
        {
            var shut = Library.Shut(c);
            var item = new NavigationViewItem
            {
                Content = new TextBlock { Text = c.Title, TextTrimming = TextTrimming.CharacterEllipsis }, Tag = c,
                Icon = new SymbolIcon(shut ? Symbol.ProtectedDocument : Symbol.Library), Opacity = shut ? 0.45 : 1,
            };
            if (!shut)
                foreach (var l in c.Lessons)
                    item.MenuItems.Add(new NavigationViewItem
                    {
                        Content = new TextBlock { Text = l.Title, TextTrimming = TextTrimming.CharacterEllipsis }, Tag = (c, l),
                        Icon = new SymbolIcon(Library.Progress.Done(l.Id) ? Symbol.Accept : l.Video is null ? Symbol.Document : Symbol.Play),
                    });
            ToolTipService.SetToolTip(item, c.Title);
            item.IsExpanded = open.Contains(c.Id);
            return item;
        }
        var recent = Library.Recent;
        var finished = Library.Courses.Where(Library.Completed).ToList();
        if (recent.Count > 0) { nav.MenuItems.Add(new NavigationViewItemHeader { Content = "Recent" }); foreach (var c in recent) nav.MenuItems.Add(Row(c)); }
        if (finished.Count > 0) { nav.MenuItems.Add(new NavigationViewItemHeader { Content = "Completed" }); foreach (var c in finished) nav.MenuItems.Add(Row(c)); }
        if (Library.Courses.Count > 0)
        {
            var all = new NavigationViewItem { Content = $"All {Library.Courses.Count} courses", Icon = new SymbolIcon(Symbol.AllApps), Tag = "all", SelectsOnInvoked = false, IsExpanded = open.Contains("all") || recent.Count + finished.Count == 0 };
            foreach (var c in Library.Courses) all.MenuItems.Add(Row(c));
            nav.MenuItems.Add(all);
        }
    }

    public async void Go(Func<UIElement> page, bool remember = true)
    {
        await turn.WaitAsync();   // one change of page at a time
        try
        {
            var leaving = Shown as ILeave;
            if (leaving is not null) await leaving.Leave();
            Library.Progress.Save();
            if (remember && here is not null) past.Push(here);
            here = page;
            var next = page();
            search.Text = "";
            search.PlaceholderText = next is ISearch s ? s.Hint : "Search everything";
            host.Content = next;
            leaving?.Release();       // only once it's off the screen
        }
        catch (Exception e) { Places.Log("Changing page: " + e); }
        finally { turn.Release(); }
    }
    private readonly SemaphoreSlim turn = new(1);

    /// The Notes page: on one note, or on one course's.
    public void OpenNotes(string? note = null, Course? course = null) => Go(() => new NotesPage(this, note, course));

    /// A line at the top of the window for something worth knowing.
    public void Say(string title, string message = "", InfoBarSeverity severity = InfoBarSeverity.Informational)
    {
        Notice.ActionButton = null;
        Notice.Severity = severity;
        Notice.Title = title;
        Notice.Message = message;
        Notice.IsOpen = true;
    }

    /// Present mode: only the page, for sharing on a call.
    public void Present(bool on)
    {
        nav.IsPaneVisible = !on;
    }

    /// Says why something didn't open, and offers the way out.
    private bool Knock(Course c)
    {
        if (!Library.Shut(c)) return false;
        var stop = new Button { Content = "Stop Focusing" };
        stop.Click += (_, _) => { Focus.Stop(); Notice.IsOpen = false; };
        Notice.Severity = InfoBarSeverity.Informational;
        Notice.Title = $"{c.Title} is locked while you focus";
        Notice.Message = "It opens when you finish or stop.";
        Notice.ActionButton = stop;
        Notice.IsOpen = true;
        return true;
    }

    /// Saves what's being typed and where you were, then ends the program. Closing the window alone can leave it running.
    public async Task Quit()
    {
        if (quitting) return;
        quitting = true;
        try
        {
            if (Shown is ILeave leaving) await leaving.Leave().WaitAsync(TimeSpan.FromSeconds(3));
            await Reader.Shut();   // before a locked space is sealed, so nothing is still holding its files
            if (Room.Phase != Room.Phases.Idle) { Room.Leave(); await Task.Delay(600); }   // tell the others
            Library.Progress.Save();
        }
        catch (Exception e) { Places.Log("Closing: " + e.Message); }
        Environment.Exit(Environment.ExitCode);
    }
    private bool quitting;
    public void Back() { if (past.Count > 0) Go(past.Pop(), false); }
    public void Home() => Go(() => new HomePage(this));
    public void OpenStore()
    {
        if (Library.Locked is { } id && Library.Courses.FirstOrDefault(c => c.Id != id) is { } other) { Knock(other); return; }
        Go(() => new StorePage(this));
    }
    public void Open(Course c)
    {
        if (Knock(c)) return;
        Library.Progress.Open(c.Id);
        Go(() => new CoursePage(this, c));
    }
    public void Open(Course c, Lesson l, double? time = null, string? doc = null, int? page = null)
    {
        if (Knock(c)) return;
        Library.Progress.Open(c.Id);
        // coming back to it later resumes where you were, not where a search or bookmark first pointed
        var first = true;
        Go(() =>
        {
            var lesson = first ? new LessonPage(this, c, l, time, doc, page) : new LessonPage(this, c, l, null, null, null);
            first = false;
            return lesson;
        });
    }
}
