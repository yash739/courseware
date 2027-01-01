using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Windows.System;

namespace Courseware.App;

/// Moments in lectures and pages in documents that you've marked.
public sealed class BookmarksPage : UserControl, ISearch
{
    private readonly MainWindow main;
    private string words = "";
    private string? naming;
    private readonly TextBlock about = Ui.Quiet("");
    private readonly StackPanel list = new() { Spacing = 28, ChildrenTransitions = [new EntranceThemeTransition { IsStaggeringEnabled = true }] };

    public string Hint => "Search your bookmarks";

    public BookmarksPage(MainWindow main)
    {
        this.main = main;
        var head = Ui.Head("Bookmarks", "");
        ((StackPanel)head.Children[0]).Children.Add(about);
        Content = Ui.Page(StudyUi.Stack(20, head, list));
        Draw();
        // only the first drawing makes an entrance
        Loaded += (_, _) => DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => list.ChildrenTransitions = []);
    }

    public void Search(string text)
    {
        words = Text.Fold(text).Trim();
        Draw();
    }

    private void Draw()
    {
        var wanted = words.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var all = new List<(Bookmark Mark, Course Course, Lesson Lesson)>();
        foreach (var b in main.Library.Progress.Bookmarks)
        {
            if (main.Library.Find(b.Lesson) is not var (course, lesson)) continue;
            var t = Text.Fold(b.Label + " " + lesson.Title);
            if (wanted.All(w => t.Contains(w, StringComparison.Ordinal))) all.Add((b, course, lesson));
        }
        about.Text = all.Count == 0 ? "" : $"{all.Count} saved";

        list.Children.Clear();
        foreach (var c in main.Library.Near)
        {
            var mine = all.Where(x => x.Course.Id == c.Id).OrderByDescending(x => x.Mark.Made).ToList();
            if (mine.Count == 0) continue;
            var title = Ui.Heading(c.Title);
            title.TextWrapping = TextWrapping.NoWrap;
            title.TextTrimming = TextTrimming.CharacterEllipsis;
            var rows = new StackPanel();
            for (var i = 0; i < mine.Count; i++)
            {
                var line = new Border { BorderBrush = StudyUi.Line, BorderThickness = new Thickness(0, i == 0 ? 0 : 1, 0, 0) };
                line.Child = Row(mine[i].Mark, mine[i].Course, mine[i].Lesson, line);
                rows.Children.Add(line);
            }
            list.Children.Add(StudyUi.Stack(10, title, Ui.Panel(rows, 6)));
        }
        if (all.Count == 0)
        {
            var none = Ui.Heading("No bookmarks yet");
            none.HorizontalAlignment = HorizontalAlignment.Center;
            var how = Ui.Quiet("Press Ctrl+B during a lecture to keep a moment, or use the bookmark button above any slides to keep a page.");
            how.TextAlignment = TextAlignment.Center;
            how.MaxWidth = 420;
            var nothing = StudyUi.Stack(10, none, how);
            nothing.Margin = new Thickness(0, 60, 0, 0);
            list.Children.Add(nothing);
        }
    }

    private static string Place(Bookmark b, Lesson l) =>
        b.Time is { } t ? Text.Clock(t) : $"{l.Docs.FirstOrDefault(d => d.Id == b.Doc)?.Title ?? "Page"}, page {(b.Page ?? 0) + 1}";

    private Grid Row(Bookmark b, Course c, Lesson l, FrameworkElement line)
    {
        var icon = new FontIcon { Glyph = b.Time is not null ? "\uE768" : "\uE8A5", FontSize = 18, Width = 28 };
        icon.Foreground = (Brush)Application.Current.Resources["AccentTextFillColorPrimaryBrush"];

        FrameworkElement middle;
        if (naming == b.Id) middle = Naming(b);
        else
        {
            var label = Ui.Strong(b.Label);
            label.MaxLines = 2;
            label.TextTrimming = TextTrimming.CharacterEllipsis;
            var where = Ui.Quiet(l.Title);
            where.TextWrapping = TextWrapping.NoWrap;
            where.TextTrimming = TextTrimming.CharacterEllipsis;
            middle = StudyUi.Plain(StudyUi.Stack(2, label, where), () => main.Open(c, l, b.Time, b.Doc, b.Page));
        }

        var place = Ui.Quiet(Place(b, l));
        place.VerticalAlignment = VerticalAlignment.Center;
        place.MaxWidth = 280;
        place.TextWrapping = TextWrapping.NoWrap;
        place.TextTrimming = TextTrimming.CharacterEllipsis;

        var more = new Button
        {
            Content = new FontIcon { Glyph = "\uE712", FontSize = 14 }, Flyout = Menu(b, line), VerticalAlignment = VerticalAlignment.Center,
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0),
        };
        ToolTipService.SetToolTip(more, "More");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(more, "More");

        var row = StudyUi.Columns("a*aa", 10, icon, middle, place, more);
        row.Padding = new Thickness(10, 9, 6, 9);
        row.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        row.ContextFlyout = Menu(b, line);
        return row;
    }

    private MenuFlyout Menu(Bookmark b, FrameworkElement line)
    {
        var menu = new MenuFlyout();
        var rename = false;
        menu.Items.Add(StudyUi.Item("Rename", () => rename = true));
        menu.Items.Add(StudyUi.Item("Delete", () => _ = Delete(b, line)));
        // once the menu has gone, so it doesn't take the typing back
        menu.Closed += (_, _) =>
        {
            if (!rename) return;
            rename = false;
            DispatcherQueue.TryEnqueue(() => { naming = b.Id; Draw(); });
        };
        return menu;
    }

    private TextBox Naming(Bookmark b)
    {
        var box = new TextBox { Text = b.Label, PlaceholderText = "Name", VerticalAlignment = VerticalAlignment.Center };
        void Finish(bool keep)
        {
            if (naming != b.Id) return;
            naming = null;
            var t = box.Text.Trim();
            if (keep && t.Length > 0 && t != b.Label)
            {
                main.Library.Progress.Relabel(b.Id, t);
                main.Library.Progress.Save();
            }
            DispatcherQueue.TryEnqueue(Draw);
        }
        box.Loaded += (_, _) => { box.Focus(FocusState.Programmatic); box.SelectAll(); };
        box.KeyDown += (_, e) =>
        {
            if (e.Key == VirtualKey.Enter) { e.Handled = true; Finish(true); }
            else if (e.Key == VirtualKey.Escape) { e.Handled = true; Finish(false); }
        };
        box.LostFocus += (_, _) =>
        {
            if (XamlRoot is { } root && Microsoft.UI.Xaml.Input.FocusManager.GetFocusedElement(root) != (object)box) Finish(true);
        };
        return box;
    }

    private async Task Delete(Bookmark b, FrameworkElement line)
    {
        try
        {
            await StudyUi.Collapse(line);
            main.Library.Progress.Unmark(b.Id);
            main.Library.Progress.Save();
            Draw();
        }
        catch (Exception e) { Places.Log("Deleting a bookmark: " + e.Message); }
    }
}
