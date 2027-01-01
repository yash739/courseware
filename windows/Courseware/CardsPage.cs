using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.Web.WebView2.Core;
using Windows.System;

namespace Courseware.App;

/// Draws Markdown and maths with the Mac app's card page: a card being studied, the list, the formula sheet or a preview.
internal sealed class CardView
{
    private const string Shim =
        "window.notePictures='https://vault.courseware/';" +
        "window.webkit={messageHandlers:{cards:{postMessage:m=>window.chrome.webview.postMessage(JSON.stringify(m))}}};" +
        // the study keys still work after the card has been clicked
        "addEventListener('keydown',e=>{if(!e.ctrlKey&&!e.altKey&&!e.metaKey&&document.body&&document.body.className==='card'&&['1','2','3','4',' ','Escape'].includes(e.key)){e.preventDefault();window.webkit.messageHandlers.cards.postMessage({key:e.key})}});";

    public WebView2 Web { get; } = new()
    {
        DefaultBackgroundColor = Microsoft.UI.Colors.Transparent, Opacity = 0,
        OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(220) },
    };
    public event Action<JsonElement>? Heard;
    private string last = "";
    private bool ready, closed;

    public CardView(MainWindow main) => _ = Start(main);

    private async Task Start(MainWindow main)
    {
        try
        {
            await Web.EnsureCoreWebView2Async();
            if (closed) return;
            var core = Web.CoreWebView2;
            core.SetVirtualHostNameToFolderMapping("cards.courseware", Path.Combine(Places.App, "web", "cards"), CoreWebView2HostResourceAccessKind.Allow);
            Directory.CreateDirectory(Places.Vault);
            core.SetVirtualHostNameToFolderMapping("vault.courseware", Places.Vault, CoreWebView2HostResourceAccessKind.Allow);
            core.Profile.PreferredColorScheme = main.Root.ActualTheme == ElementTheme.Dark ? CoreWebView2PreferredColorScheme.Dark : CoreWebView2PreferredColorScheme.Light;
            core.Settings.AreBrowserAcceleratorKeysEnabled = false;
            await core.AddScriptToExecuteOnDocumentCreatedAsync(Shim);
            core.WebMessageReceived += (_, a) =>
            {
                try
                {
                    using var m = JsonDocument.Parse(a.TryGetWebMessageAsString());
                    Heard?.Invoke(m.RootElement.Clone());
                }
                catch (Exception e) { Places.Log("Cards: " + e.Message); }
            };
            core.NewWindowRequested += (_, a) => a.Handled = true;
            core.NavigationStarting += (_, a) => { if (!a.Uri.StartsWith("https://cards.courseware/", StringComparison.Ordinal)) a.Cancel = true; };
            core.NavigationCompleted += async (_, _) =>
            {
                ready = true;
                await Draw();
                Web.Opacity = 1;
            };
            Web.Source = new Uri("https://cards.courseware/index.html");
        }
        catch (Exception e) { Places.Log("Cards: " + e); }
    }

    /// `what` is the message cards.show takes.
    public void Show(object what)
    {
        var json = JsonSerializer.Serialize(what);
        if (json == last) return;
        last = json;
        if (ready) _ = Draw();
    }

    private async Task Draw()
    {
        if (closed || last.Length == 0 || Web.CoreWebView2 is null) return;
        try { await Web.CoreWebView2.ExecuteScriptAsync($"cards.show({last})"); }
        catch (Exception e) { Places.Log("Cards: " + e.Message); }
    }

    /// Only once it's off the screen.
    public void Close()
    {
        if (closed) return;
        closed = true;
        Web.Close();
    }
}

/// Flashcards and the formula sheet. Cards are Markdown files in the vault, one a course.
public sealed class CardsPage : UserControl, ILeave, ISearch
{
    private static bool editing;

    private readonly MainWindow main;
    private readonly CardView view;
    private List<Card> cards = [];
    private bool ready;
    private string? course;          // null: every course; "": general
    private string words = "";
    private List<Card>? queue;       // what's being studied
    private bool open;
    private int count;

    private readonly TextBlock about = Ui.Quiet(""), left = Ui.Quiet("");
    private readonly StackPanel actions = Ui.Row(8), footer = Ui.Column(8), empty = new() { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
    private readonly Grid head, studyHead = new(), body = new();
    private readonly StackPanel filters;
    private readonly Border frame = new() { CornerRadius = new CornerRadius(14) };
    private readonly Button end;
    private string emptyShows = "";
    private FileSystemWatcher? watcher;
    private readonly DispatcherTimer settle = new() { Interval = TimeSpan.FromMilliseconds(500) };

    public string Hint => "Search your cards";

    public CardsPage(MainWindow main)
    {
        this.main = main;
        view = new CardView(main);
        view.Heard += Heard;

        var sheet = main.Library.Settings.On("cardsSheet", false);
        var views = new SelectorBar();
        var flashcards = new SelectorBarItem { Text = "Flashcards" };
        var formulas = new SelectorBarItem { Text = "Formula Sheet" };
        views.Items.Add(flashcards);
        views.Items.Add(formulas);
        views.SelectedItem = sheet ? formulas : flashcards;
        views.SelectionChanged += (_, _) =>
        {
            main.Library.Settings.Set("cardsSheet", views.SelectedItem == formulas);
            Refresh();
        };
        var ids = new List<string?> { null };
        var names = new List<string> { "All courses" };
        foreach (var c in main.Library.Courses) { ids.Add(c.Id); names.Add(c.Title); }
        ids.Add("");
        names.Add("General");
        var pick = Ui.Pick(names, 0, i => { if (i >= 0) { course = ids[i]; Refresh(); } });
        pick.MinWidth = 220;
        pick.MaxWidth = 360;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(pick, "Course");

        head = Ui.Head("Flashcards & Formulas", "", actions);
        ((StackPanel)head.Children[0]).Children.Add(about);
        filters = Ui.Row(16, views, pick);

        end = Ui.Button("End", End);
        studyHead.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        studyHead.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        end.HorizontalAlignment = HorizontalAlignment.Left;
        left.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(left, 1);
        studyHead.Children.Add(end);
        studyHead.Children.Add(left);

        frame.Child = view.Web;
        body.Children.Add(frame);
        body.Children.Add(empty);
        footer.HorizontalAlignment = HorizontalAlignment.Center;

        var page = new Grid { Padding = new Thickness(32, 20, 32, 20), RowSpacing = 14 };
        foreach (var h in new[] { GridLength.Auto, GridLength.Auto, new GridLength(1, GridUnitType.Star), GridLength.Auto })
            page.RowDefinitions.Add(new RowDefinition { Height = h });
        var top = new Grid();
        top.Children.Add(head);
        top.Children.Add(studyHead);
        page.Children.Add(top);
        Grid.SetRow(filters, 1);
        page.Children.Add(filters);
        Grid.SetRow(body, 2);
        page.Children.Add(body);
        Grid.SetRow(footer, 3);
        page.Children.Add(footer);
        Content = page;

        // so that the keys reach the page while studying
        IsTabStop = true;
        UseSystemFocusVisuals = false;
        PreviewKeyDown += (_, e) => { if (Press(e.Key)) e.Handled = true; };
        Loaded += (_, _) => Focus(FocusState.Programmatic);

        settle.Tick += (_, _) => { settle.Stop(); _ = Reload(); };
        Watch();
        Refresh();
        _ = Reload();
    }

    /// Cards typed into these files in Obsidian are picked up too.
    private void Watch()
    {
        try
        {
            Directory.CreateDirectory(Places.Vault);
            var ui = DispatcherQueue;
            watcher = new FileSystemWatcher(Places.Vault, "*.md") { IncludeSubdirectories = true };
            void Changed(object s, FileSystemEventArgs e)
            {
                if (e.FullPath.Contains("Flashcards", StringComparison.OrdinalIgnoreCase))
                    ui.TryEnqueue(() => { settle.Stop(); settle.Start(); });
            }
            watcher.Changed += Changed;
            watcher.Created += Changed;
            watcher.Deleted += Changed;
            watcher.Renamed += (s, e) => Changed(s, e);
            watcher.EnableRaisingEvents = true;
        }
        catch (Exception e) { Places.Log("Watching the cards: " + e.Message); }
    }

    private async Task Reload()
    {
        try
        {
            var deck = main.Library.Deck;
            var found = await Task.Run(() => deck.All());
            var changed = !ready || !found.SequenceEqual(cards);
            cards = found;
            ready = true;
            if (changed && queue is null) Refresh();
        }
        catch (Exception e) { Places.Log("The cards couldn't be read: " + e.Message); }
    }

    public void Search(string text)
    {
        words = Text.Fold(text).Trim();
        if (queue is null) Refresh();
    }

    private bool Sheet => main.Library.Settings.On("cardsSheet", false);

    private List<Card> Filtered()
    {
        var only = main.Library.Locked;
        var sheet = Sheet;
        return [.. cards.Where(c => (only is null || c.Course == only || c.Course.Length == 0) && (course is null || c.Course == course)
            && (!sheet || c.Formula) && (words.Length == 0 || Text.Fold(c.Front + " " + c.Back).Contains(words, StringComparison.Ordinal)))];
    }

    private List<Card> Due()
    {
        var today = Progress.Today;
        return [.. cards.Where(c => (course is null || c.Course == course) && c.Front.Length > 0
            && string.CompareOrdinal(main.Library.Progress.RecallOf(c.Id)?.Due ?? "", today) <= 0)];
    }

    /// Puts on screen whatever the page is doing now.
    private void Refresh()
    {
        var studying = queue is not null;
        head.Visibility = filters.Visibility = studying ? Visibility.Collapsed : Visibility.Visible;
        studyHead.Visibility = footer.Visibility = studying ? Visibility.Visible : Visibility.Collapsed;
        frame.MaxWidth = studying ? 760 : double.PositiveInfinity;
        frame.Padding = new Thickness(studying ? 8 : 0);
        frame.Background = studying ? (Brush)Application.Current.Resources["CardBackgroundFillColorDefaultBrush"] : null;
        if (studying) ShowStudy(); else ShowList();
    }

    private void ShowList()
    {
        var due = Due();
        var sheet = Sheet;
        about.Text = cards.Count == 0 ? "" : $"{cards.Count} card{(cards.Count == 1 ? "" : "s")}, {due.Count} to study";

        actions.Children.Clear();
        if (sheet) actions.Children.Add(Ui.Button("New Formula", () => _ = New(true)));
        else
        {
            actions.Children.Add(Ui.Button("New Card", () => _ = New(false)));
            if (cards.Count > 0)
            {
                var study = Ui.Button(due.Count == 0 ? "All Caught Up" : $"Study {due.Count}", StudyNow, true);
                study.IsEnabled = due.Count > 0;
                actions.Children.Add(study);
            }
        }

        var shown = Filtered();
        if (shown.Count == 0 && ready)
        {
            var title = words.Length > 0 ? "Nothing matches" : sheet ? "No formulas yet" : "No cards yet";
            var say = words.Length > 0 ? "" : sheet
                ? "Add the formulas you want on one page. Each is also a flashcard."
                : "Write a question and its answer. You'll be asked again just before you're likely to forget.";
            if (emptyShows != title)
            {
                emptyShows = title;
                var heading = Ui.Heading(title);
                heading.HorizontalAlignment = HorizontalAlignment.Center;
                var saying = Ui.Quiet(say);
                saying.TextAlignment = TextAlignment.Center;
                saying.MaxWidth = 420;
                var column = Ui.Column(10, heading, saying);
                if (words.Length == 0)
                {
                    var add = Ui.Button(sheet ? "New Formula" : "New Card", () => _ = New(sheet), true);
                    add.HorizontalAlignment = HorizontalAlignment.Center;
                    column.Children.Add(add);
                }
                empty.Children.Clear();
                empty.Children.Add(column);
            }
            empty.Visibility = Visibility.Visible;
            frame.Visibility = Visibility.Collapsed;
            return;
        }
        emptyShows = "";
        empty.Children.Clear();
        empty.Visibility = Visibility.Collapsed;
        frame.Visibility = Visibility.Visible;
        if (!ready) return;
        view.Show(new
        {
            mode = "sheet",
            items = shown.Select(c => new
            {
                id = c.Id, front = c.Front, back = c.Back,
                foot = sheet ? Array.Empty<string>() : new[] { main.Library.Everyones.FirstOrDefault(x => x.Id == c.Course)?.Title ?? "General", When(c) },
            }).ToList(),
            css = Theme.Current.CardCss,
        });
    }

    private string When(Card c)
    {
        if (main.Library.Progress.RecallOf(c.Id) is not { } r
            || !DateTime.TryParseExact(r.Due, "yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.None, out var due)) return "New";
        var n = (due - DateTime.Today).Days;
        return n <= 0 ? "Due" : n == 1 ? "Tomorrow" : $"In {n} days";
    }

    // studying

    private void StudyNow()
    {
        var due = Due().ToArray();
        if (due.Length == 0) return;
        Random.Shared.Shuffle(due);
        queue = [.. due];
        open = false;
        count = 0;
        Refresh();
        Focus(FocusState.Programmatic);
    }

    private void End()
    {
        queue = null;
        footer.Children.Clear();
        Refresh();
        _ = Reload();
    }

    private void ShowStudy()
    {
        if (queue is null) return;
        footer.Children.Clear();
        left.Text = queue.Count == 0 ? "" : $"{queue.Count} left";
        if (queue.Count == 0)
        {
            frame.Visibility = Visibility.Collapsed;
            var heading = Ui.Heading("All caught up");
            heading.HorizontalAlignment = HorizontalAlignment.Center;
            var said = Ui.Quiet($"You studied {count} card{(count == 1 ? "" : "s")}.");
            said.HorizontalAlignment = HorizontalAlignment.Center;
            var done = Ui.Button("Done", End, true);
            done.HorizontalAlignment = HorizontalAlignment.Center;
            done.Loaded += (_, _) => done.Focus(FocusState.Programmatic);
            empty.Children.Clear();
            empty.Children.Add(Ui.Column(10, heading, said, done));
            empty.Visibility = Visibility.Visible;
            return;
        }
        empty.Children.Clear();
        empty.Visibility = Visibility.Collapsed;
        frame.Visibility = Visibility.Visible;
        var card = queue[0];
        view.Show(new { mode = "card", front = card.Front, back = card.Back, open, css = Theme.Current.CardCss + "body{background:transparent}" });

        var buttons = Ui.Row(12);
        buttons.HorizontalAlignment = HorizontalAlignment.Center;
        buttons.MinHeight = 56;
        if (!open)
        {
            var show = Ui.Button("Show Answer", Reveal, true);
            show.Width = 200;
            show.Height = 48;
            ToolTipService.SetToolTip(show, "Press Space");
            buttons.Children.Add(show);
        }
        else
        {
            foreach (var g in new[] { Grade.Again, Grade.Hard, Grade.Good, Grade.Easy })
            {
                var days = (int)Recalls.Next(g, main.Library.Progress.RecallOf(card.Id), DateTime.Now).Days;
                var name = Ui.Strong(g.ToString());
                name.HorizontalAlignment = HorizontalAlignment.Center;
                var wait = Ui.Quiet(days == 0 ? "soon" : days == 1 ? "1 day" : $"{days} days");
                wait.FontSize = 12;
                wait.HorizontalAlignment = HorizontalAlignment.Center;
                var both = new StackPanel();
                both.Children.Add(name);
                both.Children.Add(wait);
                var b = new Button { Content = both, Width = 112, Height = 52 };
                ToolTipService.SetToolTip(b, $"Press {(int)g}");
                b.Click += (_, _) => Answer(g);
                buttons.Children.Add(b);
            }
        }
        footer.Children.Add(buttons);
        if (card.Lesson is { } id && main.Library.Find(id) is var (c, lesson))
        {
            var go = new HyperlinkButton { Content = "Go to Lesson", HorizontalAlignment = HorizontalAlignment.Center };
            go.Click += (_, _) => main.Open(c, lesson, card.Time);
            footer.Children.Add(go);
        }
    }

    private void Reveal()
    {
        if (queue is not { Count: > 0 } || open) return;
        open = true;
        ShowStudy();
        Focus(FocusState.Programmatic);
    }

    private void Answer(Grade g)
    {
        if (queue is not { Count: > 0 } || !open) return;
        var card = queue[0];
        var progress = main.Library.Progress;
        progress.SetRecall(card.Id, Recalls.Next(g, progress.RecallOf(card.Id), DateTime.Now));
        try { progress.Save(); }
        catch (Exception e) { Places.Log("Saving the schedule: " + e.Message); }
        if (g != Grade.Again) count++;
        queue.RemoveAt(0);
        if (g == Grade.Again) queue.Insert(Math.Min(queue.Count, 4), card);
        open = false;
        ShowStudy();
        Focus(FocusState.Programmatic);
    }

    private bool Press(VirtualKey key)
    {
        if (queue is null) return false;
        if (key == VirtualKey.Escape) { End(); return true; }
        if (queue.Count == 0) return false;
        if (key == VirtualKey.Space && !open) { Reveal(); return true; }
        Grade? g = key switch
        {
            VirtualKey.Number1 or VirtualKey.NumberPad1 => Grade.Again,
            VirtualKey.Number2 or VirtualKey.NumberPad2 => Grade.Hard,
            VirtualKey.Number3 or VirtualKey.NumberPad3 => Grade.Good,
            VirtualKey.Number4 or VirtualKey.NumberPad4 => Grade.Easy,
            _ => null,
        };
        if (g is not { } grade || !open) return false;
        Answer(grade);
        return true;
    }

    private void Heard(JsonElement m)
    {
        if (m.TryGetProperty("edit", out var id) && id.GetString() is { } which && cards.FirstOrDefault(c => c.Id == which) is { } card)
            _ = EditAndReload(card);
        else if (m.TryGetProperty("link", out var link) && link.GetString() is { } href) Follow(main, href);
        else if (m.TryGetProperty("key", out var key))
            Press(key.GetString() switch
            {
                "1" => VirtualKey.Number1, "2" => VirtualKey.Number2, "3" => VirtualKey.Number3, "4" => VirtualKey.Number4,
                " " => VirtualKey.Space, "Escape" => VirtualKey.Escape, _ => VirtualKey.None,
            });
    }

    private static void Follow(MainWindow main, string href)
    {
        if (!Uri.TryCreate(href, UriKind.Absolute, out var u)) return;
        if (u.Scheme == "courseware" && u.Host == "lesson")
        {
            if (main.Library.Find(Uri.UnescapeDataString(u.AbsolutePath.TrimStart('/'))) is not var (course, lesson)) return;
            double? at = u.Query.StartsWith("?t=", StringComparison.Ordinal) && double.TryParse(u.Query[3..], System.Globalization.CultureInfo.InvariantCulture, out var t) ? t : null;
            main.Open(course, lesson, at);
        }
        else if (u.Scheme is "http" or "https" or "obsidian") _ = Launcher.LaunchUriAsync(u);
    }

    // writing cards

    private Task New(bool formula) => EditAndReload(Deck.New(formula));

    private async Task EditAndReload(Card card)
    {
        await Edit(main, card);
        await Reload();
    }

    /// The card editor, with the card drawn beside it as you type. Also how a lesson makes a card from a moment.
    public static async Task Edit(MainWindow main, Card card)
    {
        if (editing) return;
        editing = true;
        CardView? preview = null;
        try
        {
            var lib = main.Library;
            var deck = lib.Deck;
            var isNew = await Task.Run(() => deck.All().All(c => c.Id != card.Id));

            var front = new TextBox { Text = card.Front };
            var back = new TextBox { Text = card.Back, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Height = 170, FontFamily = new FontFamily("Consolas") };
            ScrollViewer.SetVerticalScrollBarVisibility(back, ScrollBarVisibility.Auto);
            var ids = new List<string> { "" };
            var names = new List<string> { "General" };
            foreach (var c in lib.Courses) { ids.Add(c.Id); names.Add(c.Title); }
            if (!ids.Contains(card.Course)) { ids.Add(card.Course); names.Add(lib.Everyones.FirstOrDefault(c => c.Id == card.Course)?.Title ?? card.Course); }
            var courses = new ComboBox { Header = "Course", ItemsSource = names, SelectedIndex = ids.IndexOf(card.Course), MinWidth = 260, MaxWidth = 320 };
            var formula = new CheckBox { Content = "On the formula sheet", IsChecked = card.Formula, VerticalAlignment = VerticalAlignment.Bottom };

            var math = Ui.Quiet(@"Markdown works, and maths goes between dollar signs: $E[r] = r_f + \beta(E[r_m]-r_f)$");
            math.FontSize = 12;
            math.IsTextSelectionEnabled = true;
            var writing = new StackPanel { Spacing = 8, Width = 330 };
            writing.Children.Add(front);
            writing.Children.Add(back);
            writing.Children.Add(math);

            preview = new CardView(main);
            preview.Web.Height = 260;
            var looking = new StackPanel { Spacing = 8, Width = 300 };
            looking.Children.Add(Ui.Quiet("Preview"));
            looking.Children.Add(Ui.Panel(preview.Web, 8));

            var content = new StackPanel { Spacing = 14 };
            content.Children.Add(Ui.Row(18, writing, looking));
            content.Children.Add(Ui.Row(18, courses, formula));

            var d = new ContentDialog
            {
                XamlRoot = main.Root.XamlRoot, RequestedTheme = main.Root.RequestedTheme, PrimaryButtonText = "Save", CloseButtonText = "Cancel",
                SecondaryButtonText = isNew ? "" : "Delete",
                Content = new ScrollViewer { Content = content, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto },
            };
            d.Resources["ContentDialogMaxWidth"] = 780.0;

            var go = false;
            if (!isNew && card.Lesson is { } lessonId && lib.Find(lessonId) is not null)
            {
                var link = new HyperlinkButton { Content = "Go to Lesson" };
                link.Click += (_, _) => { go = true; d.Hide(); };
                content.Children.Add(link);
            }

            static string Lines(string s) => s.Replace("\r\n", "\n").Replace('\r', '\n');
            void Draw() => preview.Show(new { mode = "preview", front = front.Text, back = Lines(back.Text), open = true, css = Theme.Current.CardCss + "body{background:transparent}" });
            void Name()
            {
                var f = formula.IsChecked == true;
                d.Title = isNew ? (f ? "New formula" : "New card") : "Edit card";
                front.Header = f ? "Name" : "Front";
                front.PlaceholderText = f ? "Capital asset pricing model" : "What does beta measure?";
                back.Header = f ? "Formula and notes" : "Back";
            }
            void Allow() => d.IsPrimaryButtonEnabled = front.Text.Trim().Length > 0;
            front.TextChanged += (_, _) => { Allow(); Draw(); };
            back.TextChanged += (_, _) => Draw();
            formula.Click += (_, _) => Name();
            Name();
            Allow();
            Draw();
            front.Loaded += (_, _) => front.Focus(FocusState.Programmatic);

            // Ctrl+Enter saves
            var saveNow = false;
            content.PreviewKeyDown += (_, e) =>
            {
                var ctrl = Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down);
                if (e.Key != VirtualKey.Enter || !ctrl || !d.IsPrimaryButtonEnabled) return;
                e.Handled = true;
                saveNow = true;
                d.Hide();
            };

            var result = await d.ShowAsync();
            Func<string, string> title = id => lib.Everyones.FirstOrDefault(c => c.Id == id)?.Title ?? "";
            if (go)
            {
                if (card.Lesson is { } l && lib.Find(l) is var (c, lesson)) main.Open(c, lesson, card.Time);
            }
            else if (result == ContentDialogResult.Primary || saveNow)
            {
                var i = courses.SelectedIndex;
                var made = card with
                {
                    Front = front.Text.Trim(), Back = Lines(back.Text).Trim(), Formula = formula.IsChecked == true,
                    Course = i >= 0 ? ids[i] : card.Course,
                };
                try { deck.Save(made, title); }
                catch (Exception e) { main.Say("The card couldn't be saved", e.Message, InfoBarSeverity.Error); }
            }
            else if (result == ContentDialogResult.Secondary)
            {
                try { deck.Delete(card, title); }
                catch (Exception e) { main.Say("The card couldn't be deleted", e.Message, InfoBarSeverity.Error); }
            }
        }
        catch (Exception e) { Places.Log("The card editor: " + e); }
        finally
        {
            editing = false;
            if (preview is not null) _ = CloseLater(preview);
        }
    }

    /// A WebView2 mustn't be closed while it's still on screen, and a dialog takes a moment to go.
    private static async Task CloseLater(CardView view)
    {
        await Task.Delay(700);
        view.Close();
    }

    public Task Leave()
    {
        settle.Stop();
        watcher?.Dispose();
        watcher = null;
        return Task.CompletedTask;
    }

    public void Release() => view.Close();
}
