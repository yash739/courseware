using System.Text.RegularExpressions;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.System;
using Windows.UI;

namespace Courseware.App;

/// A plain editor for LaTeX or Markdown: no autocorrect, with commands and maths picked out in colour and the failing
/// line marked. The Mac app's Notes/SourceEditor.swift.
public sealed class SourceEditor : UserControl
{
    private readonly RichEditBox box = new()
    {
        FontFamily = new FontFamily("Cascadia Mono, Consolas"), FontSize = 13.5, TextWrapping = TextWrapping.Wrap,
        IsSpellCheckEnabled = false, IsTextPredictionEnabled = false, Padding = new Thickness(10, 10, 10, 10),
        BorderThickness = new Thickness(0), ClipboardCopyFormat = RichEditClipboardFormat.PlainText,
        DisabledFormattingAccelerators = DisabledFormattingAccelerators.All,
    };
    private readonly DispatcherTimer paint = new() { Interval = TimeSpan.FromMilliseconds(180) };
    // the box's own undo would undo the colouring, so this keeps its own
    private readonly List<(string Text, int At)> back = [], forth = [];
    private (string Text, int At) now = ("", 0);
    private DateTime kept;
    private int? fault;
    private bool markdown;

    /// The person changed the text.
    public event Action? Edited;
    public event Action? Recompile;
    public string Value => now.Text;
    public bool Markdown
    {
        get => markdown;
        set { markdown = value; Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(box, value ? "Markdown source" : "LaTeX source"); }
    }

    public SourceEditor()
    {
        Content = box;
        box.TextChanged += (_, _) => Changed();
        box.PreviewKeyDown += Keys;
        box.Paste += async (_, e) =>
        {
            e.Handled = true;
            try
            {
                var data = Clipboard.GetContent();
                if (!data.Contains(StandardDataFormats.Text)) return;
                Type((await data.GetTextAsync()).Replace("\r\n", "\r").Replace('\n', '\r'));
            }
            catch (Exception ex) { Places.Log("Pasting: " + ex.Message); }
        };
        ActualThemeChanged += (_, _) => Colour();
        Loaded += (_, _) => Colour();
        paint.Tick += (_, _) => { paint.Stop(); Colour(); };
    }

    private void Type(string what)
    {
        var s = box.Document.Selection;
        s.SetText(TextSetOptions.None, what);
        s.SetRange(s.EndPosition, s.EndPosition);
    }

    private string Read()
    {
        box.Document.GetText(TextGetOptions.None, out var s);
        if (s.EndsWith('\r')) s = s[..^1];
        return s.Replace('\r', '\n').Replace('\v', '\n');
    }

    /// Puts text in the editor, as it is on disk.
    public void Load(string text)
    {
        box.Document.SetText(TextSetOptions.None, text.Replace("\r\n", "\n").Replace('\n', '\r'));
        now = (Read(), 0);
        back.Clear();
        forth.Clear();
        fault = null;
        paint.Stop();
        Colour();
    }

    private void Changed()
    {
        var text = Read();
        if (text == now.Text) return;   // only the colouring changed
        if ((DateTime.UtcNow - kept).TotalSeconds > 0.7 || Math.Abs(text.Length - now.Text.Length) > 1)
        {
            back.Add(now);
            if (back.Count > 300) back.RemoveAt(0);
            kept = DateTime.UtcNow;
        }
        forth.Clear();
        now = (text, box.Document.Selection.StartPosition);
        paint.Stop();
        paint.Start();
        Edited?.Invoke();
    }

    private void Step(List<(string Text, int At)> source, List<(string Text, int At)> target)
    {
        if (source.Count == 0) return;
        var next = source[^1];
        source.RemoveAt(source.Count - 1);
        target.Add(now);
        now = next;
        kept = DateTime.MinValue;
        box.Document.SetText(TextSetOptions.None, next.Text.Replace('\n', '\r'));
        var at = Math.Clamp(next.At, 0, next.Text.Length);
        box.Document.Selection.SetRange(at, at);
        Colour();
        Edited?.Invoke();
    }

    private void Keys(object sender, KeyRoutedEventArgs e)
    {
        bool Held(VirtualKey k) => Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(k).HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down);
        var control = Held(VirtualKey.Control) && !Held(VirtualKey.Menu);
        if (control && e.Key == VirtualKey.Z && !Held(VirtualKey.Shift)) Step(back, forth);
        else if (control && (e.Key == VirtualKey.Y || e.Key == VirtualKey.Z)) Step(forth, back);
        else if (control && e.Key == VirtualKey.R) Recompile?.Invoke();
        else if (control && e.Key is VirtualKey.E or VirtualKey.L or VirtualKey.J) { }   // these would set how the text is lined up
        else if (e.Key == VirtualKey.Tab && !control && !Held(VirtualKey.Shift)) Type("\t");
        else return;
        e.Handled = true;
    }

    /// Opens on the notes themselves, past the lines that only set up the page.
    public void ToNotes() => DispatcherQueue.TryEnqueue(() =>
    {
        var at = now.Text.IndexOf("% ---- page 1", StringComparison.Ordinal);
        if (at < 0) return;
        var end = now.Text.IndexOf('\n', at);
        if (end < 0) end = now.Text.Length;
        box.Document.Selection.SetRange(end, end);
        box.Document.GetRange(at, at).ScrollIntoView(PointOptions.Start);
    });

    /// Marks the line a typesetting problem is on, or none.
    public void Fault(int? line)
    {
        if (line == fault) return;
        fault = line;
        Colour();
    }

    private static readonly (Regex Find, int Kind)[] Marks =
    [
        (new Regex(@"(?m)^#{1,6} .*$"), 2), (new Regex(@"(?<!\\)\$[^$\n]+\$"), 1), (new Regex(@"(?s)\$\$.*?\$\$"), 1),
        (new Regex(@"!?\[[^\]\n]*\]\([^)\n]*\)"), 3), (new Regex(@"(?m)^\s*([-*+]|\d+[.)]|>)(?= )"), 2), (new Regex(@"\*\*[^*\n]+\*\*|`[^`\n]+`"), 2),
    ];
    private static readonly (Regex Find, int Kind)[] Rules =
    [
        (new Regex(@"(?<!\\)\$[^$\n]*(?<!\\)\$"), 1), (new Regex(@"(?s)(?<!\\)\\\[.*?\\\]"), 1), (new Regex(@"\\[a-zA-Z]+\*?|\\."), 2), (new Regex(@"(?m)(?<!\\)%.*$"), 3),
    ];

    private void Colour()
    {
        var dark = ActualTheme == ElementTheme.Dark;
        var ink = dark ? Color.FromArgb(255, 235, 235, 235) : Color.FromArgb(255, 28, 28, 30);
        var tint = Theme.Current.Id != "system" ? Theme.Rgb(Theme.Current.Glow ?? Theme.Current.Accent)
            : (Color)Application.Current.Resources[dark ? "SystemAccentColorLight2" : "SystemAccentColorDark1"];
        var maths = Color.FromArgb(255, (byte)((ink.R + tint.R) / 2), (byte)((ink.G + tint.G) / 2), (byte)((ink.B + tint.B) / 2));
        var quiet = Color.FromArgb(255, 138, 138, 142);
        var document = box.Document;
        var text = now.Text;
        document.BatchDisplayUpdates();
        try
        {
            var all = document.GetRange(0, TextConstants.MaxUnitCount);
            all.CharacterFormat.ForegroundColor = ink;
            all.CharacterFormat.BackgroundColor = TextConstants.AutoColor;
            foreach (var (find, kind) in markdown ? Marks : Rules)
                foreach (Match m in find.Matches(text))
                    document.GetRange(m.Index, m.Index + m.Length).CharacterFormat.ForegroundColor = kind == 1 ? maths : kind == 2 ? tint : quiet;
            if (fault is { } line)
            {
                var at = 0;
                for (var n = 1; n < line && at < text.Length; n++)
                {
                    var next = text.IndexOf('\n', at);
                    at = next < 0 ? text.Length : next + 1;
                }
                if (at < text.Length)
                {
                    var end = text.IndexOf('\n', at);
                    document.GetRange(at, end < 0 ? text.Length : end + 1).CharacterFormat.BackgroundColor =
                        dark ? Color.FromArgb(255, 104, 74, 28) : Color.FromArgb(255, 255, 224, 176);
                }
            }
        }
        finally { document.ApplyDisplayUpdates(); }
    }
}
