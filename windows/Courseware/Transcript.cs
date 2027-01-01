using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;

namespace Courseware.App;

/// What's said in the lecture. It follows along, a line can be clicked to jump there, and it can be searched.
public sealed class Transcript : UserControl
{
    private readonly ListView list = new() { SelectionMode = ListViewSelectionMode.None, IsItemClickEnabled = true };
    private readonly TextBox find = new() { PlaceholderText = "Find in this lecture" };
    private readonly CheckBox follow = new() { Content = "Follow", MinWidth = 0 };
    private readonly TextBlock empty = Ui.Quiet("");
    private readonly Settings settings;
    private readonly Action<Cue> addToNotes, newCard;
    private readonly bool published;
    private List<Cue> cues = [], shown = [];
    private Cue? now;
    private bool wide = true, loaded;

    public Transcript(Settings settings, bool published, Action<double> go, Action<Cue> addToNotes, Action<Cue> newCard)
    {
        this.settings = settings;
        this.published = published;
        this.addToNotes = addToNotes;
        this.newCard = newCard;

        follow.IsChecked = settings.On("follow", true);
        follow.Click += (_, _) => { settings.Set("follow", follow.IsChecked == true); Reveal(false); };
        ToolTipService.SetToolTip(follow, "Keep the current line in view");
        find.TextChanged += (_, _) => Fill();

        var bar = new Grid { Padding = new Thickness(8), ColumnSpacing = 10 };
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        bar.Children.Add(find);
        Grid.SetColumn(follow, 1);
        bar.Children.Add(follow);

        // every row is the same height, so a jump to a distant line lands in the right place
        var style = new Style(typeof(ListViewItem));
        style.Setters.Add(new Setter(FrameworkElement.MinHeightProperty, 0d));
        style.Setters.Add(new Setter(Control.PaddingProperty, new Thickness(0)));
        style.Setters.Add(new Setter(Control.HorizontalContentAlignmentProperty, HorizontalAlignment.Stretch));
        list.ItemContainerStyle = style;
        list.ItemTemplate = (DataTemplate)Microsoft.UI.Xaml.Markup.XamlReader.Load(
            "<DataTemplate xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\"><Grid Background=\"Transparent\"/></DataTemplate>");
        list.ContainerContentChanging += (_, a) =>
        {
            if (a.InRecycleQueue) return;
            if (a.ItemContainer.ContentTemplateRoot is Grid row && a.Item is Cue c) Row(row, c);
            a.Handled = true;
        };
        list.ItemClick += (_, a) => { if (a.ClickedItem is Cue c) go(c.Time); };

        empty.HorizontalAlignment = HorizontalAlignment.Center;
        empty.VerticalAlignment = VerticalAlignment.Center;
        empty.TextAlignment = TextAlignment.Center;
        empty.Margin = new Thickness(20);
        var body = new Grid();
        body.Children.Add(list);
        body.Children.Add(empty);

        var whole = new Grid();
        whole.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        whole.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        whole.Children.Add(bar);
        Grid.SetRow(body, 1);
        whole.Children.Add(body);
        Content = whole;

        SizeChanged += (_, e) =>
        {
            var roomy = e.NewSize.Width >= 540;
            if (roomy == wide || e.NewSize.Width <= 0) return;
            wide = roomy;
            Fill();
        };
        Loaded += (_, _) => Reveal(false);
    }

    /// The line being spoken now.
    public Cue? Current => now;

    /// The captions, once they've been read.
    public void Set(List<Cue> all)
    {
        cues = all;
        loaded = true;
        now = null;
        Fill();
    }

    private void Fill()
    {
        var words = find.Text.Trim();
        shown = words.Length == 0 ? cues : [.. cues.Where(c => c.Line.Contains(words, StringComparison.CurrentCultureIgnoreCase))];
        list.ItemsSource = null;
        list.ItemsSource = shown;
        empty.Text = !published ? "No transcript\nMIT didn't publish one for this recording."
            : loaded && words.Length > 0 && shown.Count == 0 ? $"No results for “{words}”" : "";
        if (words.Length == 0) Reveal(false);
    }

    private static Windows.UI.Color Tint()
    {
        var c = Theme.Current.Id == "system"
            ? new Windows.UI.ViewManagement.UISettings().GetColorValue(Windows.UI.ViewManagement.UIColorType.Accent)
            : Theme.Rgb(Theme.Current.Accent);
        c.A = 62;
        return c;
    }
    private static SolidColorBrush Paint(bool on) => new(on ? Tint() : Microsoft.UI.Colors.Transparent);

    private void Row(Grid row, Cue c)
    {
        row.Children.Clear();
        row.ColumnDefinitions.Clear();
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(52) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnSpacing = 12;
        row.Padding = new Thickness(10, 0, 10, 0);
        row.Height = wide ? 28 : 46;
        row.Background = Paint(c == now);
        var time = new TextBlock { Text = Text.Clock(c.Time), FontSize = 12, Opacity = 0.65, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
        var words = new TextBlock
        {
            Text = c.Line, TextWrapping = wide ? TextWrapping.NoWrap : TextWrapping.Wrap, MaxLines = wide ? 1 : 2,
            TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center,
        };
        Grid.SetColumn(words, 1);
        row.Children.Add(time);
        row.Children.Add(words);

        var menu = new MenuFlyout();
        void Item(string name, Action what)
        {
            var i = new MenuFlyoutItem { Text = name };
            i.Click += (_, _) => what();
            menu.Items.Add(i);
        }
        Item("Add to Notes", () => addToNotes(c));
        Item("New Flashcard", () => newCard(c));
        Item("Copy", () =>
        {
            var data = new DataPackage();
            data.SetText(c.Line);
            Clipboard.SetContent(data);
        });
        row.ContextFlyout = menu;
    }

    /// The line being spoken at `t` seconds: the last one to have started.
    private Cue? At(double t)
    {
        int a = 0, b = cues.Count;
        while (a < b)
        {
            var m = (a + b) / 2;
            if (cues[m].Time <= t + 0.25) a = m + 1; else b = m;
        }
        return a > 0 ? cues[a - 1] : null;
    }

    private void Repaint(Cue? c)
    {
        if (c is null) return;
        var i = shown.IndexOf(c);
        if (i >= 0 && list.ContainerFromIndex(i) is ListViewItem { ContentTemplateRoot: Grid row }) row.Background = Paint(c == now);
    }

    public void Now(double t)
    {
        var next = At(t);
        if (next == now) return;
        var old = now;
        now = next;
        Repaint(old);
        Repaint(next);
        // glide to the next line; jump straight there after a seek
        Reveal(old is not null && next is not null && Math.Abs(next.Time - old.Time) < 20);
    }

    /// Brings the current line to the middle, if following.
    public void Reveal(bool glide)
    {
        if (!IsLoaded || Visibility != Visibility.Visible || follow.IsChecked != true || find.Text.Trim().Length > 0 || now is null) return;
        var i = shown.IndexOf(now);
        if (i < 0) return;
        if (list.ContainerFromIndex(i) is not UIElement row)
        {
            list.ScrollIntoView(shown[i]);
            list.UpdateLayout();
            if (list.ContainerFromIndex(i) is not UIElement made) return;
            row = made;
        }
        row.StartBringIntoView(new BringIntoViewOptions { VerticalAlignmentRatio = 0.5, AnimationDesired = glide });
    }
}
