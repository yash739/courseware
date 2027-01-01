using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Windows.System;

namespace Courseware.App;

// Choosing who's studying, adding people, and locking up afterwards.

/// A person's initials on their colour, with a lock if they have a password.
internal static class Avatar
{
    public static readonly uint[] Tints = [0xF08A00, 0x1673E6, 0xE0457B, 0x28A046, 0x9747C9, 0x148F9E, 0xDB3B32, 0x5751C9];

    public static Brush Fill(int tint)
    {
        var c = Theme.Rgb(Tints[tint % Tints.Length]);
        var light = Windows.UI.Color.FromArgb(255, (byte)(c.R + (255 - c.R) / 4), (byte)(c.G + (255 - c.G) / 4), (byte)(c.B + (255 - c.B) / 4));
        var fill = new LinearGradientBrush { StartPoint = new Windows.Foundation.Point(0.5, 0), EndPoint = new Windows.Foundation.Point(0.5, 1) };
        fill.GradientStops.Add(new GradientStop { Color = light, Offset = 0 });
        fill.GradientStops.Add(new GradientStop { Color = c, Offset = 1 });
        return fill;
    }

    public static Grid Of(Person p, double size)
    {
        var g = new Grid { Width = size, Height = size, HorizontalAlignment = HorizontalAlignment.Center };
        g.Children.Add(new Border
        {
            CornerRadius = new CornerRadius(size / 2), Background = Fill(p.Tint),
            Child = new TextBlock
            {
                Text = p.Initials, FontSize = size * 0.4, FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                Foreground = new SolidColorBrush(Microsoft.UI.Colors.White), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            },
        });
        if (p.Locked)
            g.Children.Add(new Border
            {
                Width = size * 0.36, Height = size * 0.36, CornerRadius = new CornerRadius(size * 0.18), Background = new SolidColorBrush(Windows.UI.Color.FromArgb(225, 40, 40, 44)),
                HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom,
                Child = new FontIcon { Glyph = "\uE72E", FontSize = size * 0.2, Foreground = new SolidColorBrush(Microsoft.UI.Colors.White) },
            });
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(g, p.Name);
        return g;
    }
}

/// "Who's studying?"
internal sealed class WhoPage : UserControl
{
    private readonly Action<string?> entered;
    private readonly StackPanel faces = new() { Spacing = 24, ChildrenTransitions = [new EntranceThemeTransition { IsStaggeringEnabled = true }] };
    private readonly StackPanel below = new()
    {
        Spacing = 10, MinHeight = 150, HorizontalAlignment = HorizontalAlignment.Center, Width = 440,
        ChildrenTransitions = [new EntranceThemeTransition { FromVerticalOffset = 8, FromHorizontalOffset = 0 }],
    };
    private readonly List<(Person Person, Button Face)> shown = [];
    private bool busy;

    /// `entered` is told anything worth saying once the app is open.
    public WhoPage(Person? chosen, Action<string?> entered)
    {
        this.entered = entered;
        var title = new TextBlock { Text = "Who's studying?", FontSize = 40, FontWeight = Microsoft.UI.Text.FontWeights.Bold, HorizontalAlignment = HorizontalAlignment.Center };
        var all = Ui.Column(40, title, faces, below);
        all.VerticalAlignment = VerticalAlignment.Center;
        all.Padding = new Thickness(40);
        Content = new ScrollViewer { Content = all };
        Fill();
        if (chosen is { Locked: true }) Loaded += (_, _) => Pick(chosen);
    }

    private void Fill()
    {
        faces.Children.Clear();
        shown.Clear();
        var buttons = new List<Button>();
        foreach (var p in Places.Everyone.All(Places.FirstName))
        {
            var inside = new StackPanel { Spacing = 12, Width = 130 };
            inside.Children.Add(Avatar.Of(p, 104));
            inside.Children.Add(Name(p.Name));
            if (p.Locked && Places.Everyone.LeftOpen(p.Id))
            {
                var left = Ui.Quiet("Left unlocked");
                left.HorizontalAlignment = HorizontalAlignment.Center;
                inside.Children.Add(left);
            }
            var face = Face(inside, p.Name, () => Pick(p));
            shown.Add((p, face));
            buttons.Add(face);
        }
        var plus = new Border
        {
            Width = 104, Height = 104, CornerRadius = new CornerRadius(52), Background = Bits.Faint, HorizontalAlignment = HorizontalAlignment.Center,
            Child = new FontIcon { Glyph = "\uE710", FontSize = 32 },
        };
        var add = new StackPanel { Spacing = 12, Width = 130 };
        add.Children.Add(plus);
        add.Children.Add(Name("Add Person"));
        buttons.Add(Face(add, "Add Person", () => _ = Add()));
        foreach (var five in buttons.Chunk(5))
        {
            var row = Ui.Row(24, five);
            row.HorizontalAlignment = HorizontalAlignment.Center;
            faces.Children.Add(row);
        }
    }

    private static TextBlock Name(string s) => new()
    {
        Text = s, FontSize = 20, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, HorizontalAlignment = HorizontalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis,
    };

    private static Button Face(UIElement content, string name, Action click)
    {
        var b = Bits.Plain(content, click, name, new Thickness(14));
        b.VerticalAlignment = VerticalAlignment.Top;
        b.CornerRadius = new CornerRadius(12);
        b.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(220) };
        return b;
    }

    private async Task Add()
    {
        if (busy || XamlRoot is null) return;
        try
        {
            if (await NewPerson.Ask(XamlRoot, ActualTheme) is null) return;
            below.Children.Clear();
            Fill();
        }
        catch (Exception e) { Places.Log("Adding a person: " + e); }
    }

    private void Pick(Person p)
    {
        if (busy) return;
        if (!p.Locked)
        {
            busy = true;
            Places.Enter(p);
            entered(null);
            return;
        }
        foreach (var (person, face) in shown) face.Opacity = person.Id == p.Id ? 1 : 0.35;
        below.Children.Clear();
        var word = new PasswordBox { PlaceholderText = $"{p.Name}'s password", Width = 320 };
        var ring = new ProgressRing { Width = 22, Height = 22, IsActive = false };
        var wrong = new TextBlock { TextWrapping = TextWrapping.Wrap, HorizontalAlignment = HorizontalAlignment.Center, TextAlignment = TextAlignment.Center, Foreground = NewPerson.Red };
        async Task Go()
        {
            if (busy || word.Password.Length == 0) return;
            busy = true;
            ring.IsActive = true;
            wrong.Text = "";
            var w = word.Password;
            word.Password = "";
            try
            {
                var open = await Task.Run(() => Places.Everyone.Unlock(p, w));
                Leaving.Open = open;
                Places.Enter(p);
                entered(open.SetAside is { } aside ? $"A folder Courseware didn't make was where {p.Name}'s files go. Nothing in it was changed: it's now {aside}" : null);
                return;
            }
            catch (PeopleException e) { wrong.Text = e.Message; }
            catch (Exception e)
            {
                Places.Log("Opening a space: " + e);
                wrong.Text = $"The space couldn't be opened. ({e.Message})";
            }
            busy = false;
            ring.IsActive = false;
            word.Focus(FocusState.Programmatic);
        }
        word.KeyDown += (_, a) => { if (a.Key == VirtualKey.Enter) { a.Handled = true; _ = Go(); } };
        word.Loaded += (_, _) => word.Focus(FocusState.Programmatic);
        var row = Ui.Row(8, word, Ui.Button("Open", () => _ = Go(), true), ring);
        row.HorizontalAlignment = HorizontalAlignment.Center;
        below.Children.Add(row);
        below.Children.Add(wrong);
        var about = Ui.Quiet(Places.Everyone.LeftOpen(p.Id)
            ? "The app didn't close properly, so these files were left unlocked and can be read on this PC. Open the space, then close the app, to lock them again."
            : "While you're signed in, your files can be read on this PC. They're locked again when you close the app. A forgotten password can't be recovered.");
        about.TextAlignment = TextAlignment.Center;
        below.Children.Add(about);
    }
}

/// Name, colour and, if they want one, a password.
internal static class NewPerson
{
    public static Brush Red => (Brush)Application.Current.Resources["SystemFillColorCriticalBrush"];

    public static async Task<Person?> Ask(XamlRoot root, ElementTheme theme)
    {
        var tint = Random.Shared.Next(1, Avatar.Tints.Length);
        var name = new TextBox { PlaceholderText = "Name", MaxLength = 40, Width = 300, VerticalAlignment = VerticalAlignment.Center };
        var face = new Border { Width = 62, Height = 62 };
        var lockIt = new CheckBox { Content = "Lock with a password" };
        var word = new PasswordBox { PlaceholderText = "Password" };
        var again = new PasswordBox { PlaceholderText = "The same password again" };
        var wrong = new TextBlock { TextWrapping = TextWrapping.Wrap, Foreground = Red };
        var ring = new ProgressRing { Width = 22, Height = 22, IsActive = false, HorizontalAlignment = HorizontalAlignment.Left };
        var secrets = new StackPanel { Spacing = 10, MinHeight = 140, ChildrenTransitions = [new EntranceThemeTransition { FromVerticalOffset = 8, FromHorizontalOffset = 0 }] };
        var swatches = Ui.Row(4);
        var dots = new List<Border>();
        var dialog = new ContentDialog
        {
            XamlRoot = root, RequestedTheme = theme, Title = "Add Person", PrimaryButtonText = "Add Person", CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary, IsPrimaryButtonEnabled = false,
        };
        var busy = false;
        Person? made = null;

        void Draw()
        {
            var n = name.Text.Trim();
            face.Child = Avatar.Of(new Person("", n.Length == 0 ? "?" : n, tint, lockIt.IsChecked == true), 62);
            for (var i = 0; i < dots.Count; i++) dots[i].BorderThickness = new Thickness(i == tint ? 3 : 0);
            dialog.IsPrimaryButtonEnabled = !busy && n.Length > 0 && (lockIt.IsChecked != true || word.Password.Length > 0);
        }
        void Secrets()
        {
            secrets.Children.Clear();
            if (lockIt.IsChecked == true)
            {
                secrets.Children.Add(word);
                secrets.Children.Add(again);
                secrets.Children.Add(Ui.Quiet("Notes and progress are encrypted with this password. It isn't stored anywhere, so if it's forgotten, nobody can get them back. While you're signed in, the files can be read on this PC."));
            }
            else secrets.Children.Add(Ui.Quiet("Without a password, others using this PC account could open their notes in File Explorer."));
            wrong.Text = "";
            Draw();
        }

        for (var i = 0; i < Avatar.Tints.Length; i++)
        {
            var which = i;
            var dot = new Border
            {
                Width = 26, Height = 26, CornerRadius = new CornerRadius(13), Background = Avatar.Fill(i),
                BorderBrush = new SolidColorBrush(theme == ElementTheme.Dark ? Microsoft.UI.Colors.White : Microsoft.UI.Colors.Black),
            };
            dots.Add(dot);
            swatches.Children.Add(Bits.Plain(dot, () => { tint = which; Draw(); }, $"Colour {i + 1}", new Thickness(3)));
        }
        name.TextChanged += (_, _) => Draw();
        word.PasswordChanged += (_, _) => Draw();
        lockIt.Checked += (_, _) => Secrets();
        lockIt.Unchecked += (_, _) => Secrets();

        var all = new StackPanel { Spacing = 14, Width = 400 };
        foreach (var item in new UIElement[] { Ui.Row(16, face, name), swatches, lockIt, secrets, wrong, ring }) all.Children.Add(item);
        dialog.Content = all;
        Secrets();

        dialog.PrimaryButtonClick += async (_, a) =>
        {
            if (busy) { a.Cancel = true; return; }
            var locked = lockIt.IsChecked == true;
            if (locked && word.Password.Length < 6) { wrong.Text = "Use at least six characters."; a.Cancel = true; return; }
            if (locked && word.Password != again.Password) { wrong.Text = "The two passwords aren't the same."; a.Cancel = true; return; }
            var wait = a.GetDeferral();
            busy = true;
            ring.IsActive = true;
            wrong.Text = "";
            Draw();
            var (n, t, w) = (name.Text, tint, locked ? word.Password : null);
            try { made = await Task.Run(() => Places.Everyone.Add(n, t, w, Places.FirstName)); }
            catch (Exception e)
            {
                Places.Log("Adding a person: " + e.Message);
                wrong.Text = e.Message;
                a.Cancel = true;
            }
            finally
            {
                busy = false;
                ring.IsActive = false;
                Draw();
                wait.Complete();
            }
        };
        await dialog.ShowAsync();
        return made;
    }
}

/// Whose space this is, on Home, and the way to someone else's.
internal static class PeopleMenu
{
    public static Button For(MainWindow main)
    {
        var me = Places.Me;
        var all = Places.Everyone.All(Places.FirstName);
        var button = Bits.Plain(Avatar.Of(me, 30), () => { }, $"{me.Name}. Switch to someone else, or add a person", new Thickness(3));
        button.CornerRadius = new CornerRadius(19);
        button.HorizontalAlignment = HorizontalAlignment.Right;
        ToolTipService.SetToolTip(button, $"{me.Name}. Switch to someone else, or add a person");

        var menu = new MenuFlyout { Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.BottomEdgeAlignedRight };
        MenuFlyoutItem Item(string text, Action what)
        {
            var i = new MenuFlyoutItem { Text = text };
            i.Click += (_, _) => what();
            return i;
        }
        var head = new MenuFlyoutItem { Text = me.Name + (me.Locked ? ", locked" : ""), IsEnabled = false };
        menu.Items.Add(head);
        menu.Items.Add(new MenuFlyoutSeparator());
        var others = all.Where(p => p.Id != me.Id).ToList();
        if (!Places.Alone)
            foreach (var p in others) menu.Items.Add(Item($"Switch to {p.Name}" + (p.Locked ? " (password)" : ""), () => Leave(main, p.Id)));
        menu.Items.Add(Item("Add Person…", () => _ = Add(main)));
        if (all.Count > 1 || me.Locked)
        {
            menu.Items.Add(new MenuFlyoutSeparator());
            if (!Places.Alone) menu.Items.Add(Item(me.Locked ? "Lock and Close My Space" : "Who's Studying?", () => Leave(main, "who")));
            var remove = new MenuFlyoutSubItem { Text = "Remove Person" };
            foreach (var p in others.Where(p => p.Id != People.First)) remove.Items.Add(Item(p.Name, () => _ = Remove(main, p)));
            if (remove.Items.Count > 0) menu.Items.Add(remove);
        }
        button.Flyout = menu;
        return button;
    }

    /// Saves, closes, locks a locked space, and starts again for someone, or at the question of who it is.
    private static void Leave(MainWindow main, string next)
    {
        Leaving.Then = next;
        _ = main.Quit();
    }

    private static async Task Add(MainWindow main)
    {
        try
        {
            main.Library.SettleCourses();
            if (await NewPerson.Ask(main.Root.XamlRoot, main.Root.ActualTheme) is { } p)
            {
                main.Home();
                main.Say($"{p.Name} was added", "Switch to them from your picture on Home.", InfoBarSeverity.Success);
            }
        }
        catch (Exception e)
        {
            Places.Log("Adding a person: " + e);
            main.Say("They couldn't be added", e.Message, InfoBarSeverity.Error);
        }
    }

    private static async Task Remove(MainWindow main, Person p)
    {
        try
        {
            if (!await Ui.Ask(main, $"Remove {p.Name}?", "Their notes and progress move to the Recycle Bin. Courses stay on this PC.", "Move to Recycle Bin")) return;
            Places.Everyone.Remove(p, RecycleBin.Take, Places.FirstName);
            main.Home();
        }
        catch (Exception e)
        {
            Places.Log("Removing a person: " + e);
            main.Say($"{p.Name} couldn't be removed", e.Message, InfoBarSeverity.Error);
        }
    }
}

/// Once this app has closed: shut a locked space, then open the app again if someone asked for that. A second copy of the
/// app does it, so that nothing here still has a file open. It gets the key, never the password, down a private pipe.
internal static class Leaving
{
    public static Unlocked? Open;
    public static string? Then;
    private static bool done;

    private static ProcessStartInfo Again(params string[] args)
    {
        var start = new ProcessStartInfo(Environment.ProcessPath!) { UseShellExecute = false, WorkingDirectory = Places.App };
        start.ArgumentList.Add("--root");
        start.ArgumentList.Add(Places.Root);
        foreach (var a in args) start.ArgumentList.Add(a);
        start.Environment.Remove("WEBVIEW2_USER_DATA_FOLDER");
        return start;
    }

    private static string[] For(string? then) => then is null or "who" ? [] : ["--person", then];

    public static void Now()
    {
        if (done) return;
        done = true;
        try
        {
            if (Open is { } open)
            {
                var start = Again(["--seal", open.Id, "--after", Environment.ProcessId.ToString(), .. Then is null ? [] : new[] { "--then", Then }]);
                start.RedirectStandardInput = true;
                start.StandardInputEncoding = new System.Text.UTF8Encoding(false);
                using var helper = Process.Start(start)!;
                helper.StandardInput.WriteLine(open.Secret.ToLine());
                helper.StandardInput.Close();
            }
            else if (Then is not null) Process.Start(Again(For(Then)))?.Dispose();
        }
        catch (Exception e) { Places.Log("Locking up: " + e); }
    }

    /// `Courseware.exe --seal <id>`: waits for the app to end, then locks that person's folder. No window.
    public static int Lock(string id)
    {
        var code = 0;
        try
        {
            using var input = new StreamReader(Console.OpenStandardInput());
            var secret = Secret.FromLine(input.ReadLine() ?? "");
            if (int.TryParse(Places.Argument("--after"), out var app))
            {
                try { using var before = Process.GetProcessById(app); before.WaitForExit(30000); }
                catch (ArgumentException) { }   // already gone
            }
            Places.Everyone.Seal(id, secret, TimeSpan.FromSeconds(20));
        }
        catch (Exception e)
        {
            code = 1;
            Places.Log("Locking a space: " + e);
            var name = Places.Everyone.All(Places.FirstName).FirstOrDefault(p => p.Id == id)?.Name ?? "This";
            MessageBoxW(0, $"{e.Message}\n\nOpen the space and close the app again to lock it.", $"{name}'s space wasn't locked", 0x30);
        }
        try { if (Directory.Exists(Places.WebFiles(id))) Directory.Delete(Places.WebFiles(id), true); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }   // the web views haven't quite gone
        if (Places.Argument("--then") is { } then)
        {
            try { Process.Start(Again(For(then)))?.Dispose(); }
            catch (Exception e) { Places.Log("Starting again: " + e.Message); }
        }
        return code;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int MessageBoxW(nint window, string text, string title, uint type);
}

internal static class RecycleBin
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Operation
    {
        public nint Window;
        public uint What;
        public nint From, To;
        public ushort Flags;
        public int Aborted;
        public nint Mappings, Title;
    }

    [DllImport("shell32.dll")]
    private static extern int SHFileOperationW(ref Operation operation);

    /// Moves a file or folder to the Recycle Bin. Windows asks first if it could only be deleted for good.
    public static void Take(string path)
    {
        var from = Marshal.StringToHGlobalUni(Path.GetFullPath(path) + "\0\0");
        try
        {
            // delete; undoable, no question, no progress window, warn if it can't be undone
            var op = new Operation { What = 3, From = from, Flags = 0x0040 | 0x0010 | 0x0004 | 0x4000 };
            if (SHFileOperationW(ref op) != 0 || op.Aborted != 0) throw new PeopleException("It couldn't be moved to the Recycle Bin.");
        }
        finally { Marshal.FreeHGlobal(from); }
    }
}
