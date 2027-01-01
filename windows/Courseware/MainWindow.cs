using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.System;

namespace Courseware.App;

/// A page that has something to save when you leave it, and things to let go of once it's gone.
public interface ILeave { Task Leave(); void Release(); }

public sealed class MainWindow : Window
{
    public Library Library { get; } = new();
    public Grid Root { get; } = new();
    public InfoBar Notice { get; } = new() { IsOpen = false, IsClosable = true };
    public UIElement? Shown => host.Content as UIElement;
    public Task Ready { get; }

    private readonly NavigationView nav = new()
    {
        IsBackButtonVisible = NavigationViewBackButtonVisible.Collapsed, IsSettingsVisible = false, PaneTitle = "Courseware", OpenPaneLength = 250,
    };
    private readonly ContentControl host = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch };
    private readonly Stack<Func<UIElement>> past = new();
    private Func<UIElement>? here;

    public MainWindow()
    {
        Title = "Courseware";
        SystemBackdrop = new MicaBackdrop();
        var search = new AutoSuggestBox { PlaceholderText = "Search everything", QueryIcon = new SymbolIcon(Symbol.Find) };
        search.QuerySubmitted += (_, a) => { if (a.QueryText.Trim().Length > 1) Go(() => new SearchPage(this, a.QueryText.Trim())); };
        nav.AutoSuggestBox = search;
        nav.ItemInvoked += (_, a) =>
        {
            switch (a.InvokedItemContainer?.Tag)
            {
                case "home": Home(); break;
                case Course c: Open(c); break;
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
        Root.Children.Add(nav);
        Content = Root;
        var back = new KeyboardAccelerator { Key = VirtualKey.Left, Modifiers = VirtualKeyModifiers.Menu };
        back.Invoked += (_, a) => { a.Handled = true; Back(); };
        Root.KeyboardAccelerators.Add(back);
        Root.PointerPressed += (_, a) => { if (a.GetCurrentPoint(Root).Properties.IsXButton1Pressed) Back(); };
        AppWindow.Closing += (window, a) => { a.Cancel = true; _ = Quit(); };
        Ready = Start();
    }

    private async Task Start()
    {
        await Library.Reload();
        Courses();
        Home();
    }

    public void Pane(bool open) => nav.IsPaneOpen = open;

    public void Courses()
    {
        nav.MenuItems.Clear();
        nav.MenuItems.Add(new NavigationViewItem { Content = "Home", Icon = new SymbolIcon(Symbol.Home), Tag = "home" });
        if (Library.Courses.Count > 0) nav.MenuItems.Add(new NavigationViewItemHeader { Content = "Courses" });
        foreach (var c in Library.Courses)
            nav.MenuItems.Add(new NavigationViewItem { Content = c.Title, Icon = new SymbolIcon(Symbol.Library), Tag = c });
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
            host.Content = page();
            leaving?.Release();       // only once it's off the screen
        }
        catch (Exception e) { Places.Log("Changing page: " + e); }
        finally { turn.Release(); }
    }
    private readonly SemaphoreSlim turn = new(1);
    /// Saves what's being typed and where you were, then ends the program. Closing the window alone can leave it running.
    public async Task Quit()
    {
        if (quitting) return;
        quitting = true;
        try
        {
            if (Shown is ILeave leaving) await leaving.Leave().WaitAsync(TimeSpan.FromSeconds(3));
            Library.Progress.Save();
        }
        catch (Exception e) { Places.Log("Closing: " + e.Message); }
        Environment.Exit(Environment.ExitCode);
    }
    private bool quitting;
    public void Back() { if (past.Count > 0) Go(past.Pop(), false); }
    public void Home() => Go(() => new HomePage(this));
    public void Open(Course c) => Go(() => new CoursePage(this, c));
    public void Open(Course c, Lesson l, double? time = null, string? doc = null, int? page = null) => Go(() => new LessonPage(this, c, l, time, doc, page));
}
