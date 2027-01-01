using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Courseware.App;

/// The focus timer at the foot of the sidebar. Focusing locks every other course until the time is up or you stop.
public sealed class Focus
{
    private enum Phase { Idle, Work, Rest, Over }
    private readonly MainWindow main;
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromSeconds(1) };
    private Phase phase = Phase.Idle;
    private DateTime? ends;
    private double left;
    private readonly TextBlock label = Ui.Strong("Focus"), sub = Ui.Quiet("");
    public StackPanel Bar { get; } = new() { Padding = new Thickness(12, 8, 12, 10), Spacing = 6 };
    private readonly StackPanel buttons = Ui.Row(6);

    public Focus(MainWindow main)
    {
        this.main = main;
        timer.Tick += (_, _) => { if (ends is { } e && DateTime.Now >= e) Ring(); else Say(); };
        Bar.Children.Add(label);
        Bar.Children.Add(sub);
        Bar.Children.Add(buttons);
        Redraw();
    }

    private double Minutes(string key, double otherwise) => main.Library.Settings.Number(key, otherwise) * 60;

    public void Redraw()
    {
        buttons.Children.Clear();
        switch (phase)
        {
            case Phase.Idle:
                buttons.Children.Add(Ui.Button("Start", () => Start(Phase.Work), true));
                buttons.Children.Add(Ui.Icon(Symbol.Setting, "Focus settings", () => _ = Options()));
                break;
            case Phase.Over:
                buttons.Children.Add(Ui.Button("Take a break", () => Start(Phase.Rest), true));
                buttons.Children.Add(Ui.Button("Done", Stop));
                break;
            default:
                buttons.Children.Add(Ui.Button(ends is null ? "Resume" : "Pause", () => { if (ends is null) Resume(); else Pause(); }));
                buttons.Children.Add(Ui.Button("Stop", Stop));
                break;
        }
        Say();
    }

    private void Say()
    {
        var remaining = ends is { } e ? Math.Max((e - DateTime.Now).TotalSeconds, 0) : left;
        label.Text = phase switch { Phase.Idle => "Focus", Phase.Over => "Well done", Phase.Rest => $"Break  {Text.Clock(remaining)}", _ => $"Focusing  {Text.Clock(remaining)}" };
        var today = main.Library.Progress.Sessions(Progress.Today);
        var locked = main.Library.Courses.FirstOrDefault(c => c.Id == main.Library.Locked);
        sub.Text = phase == Phase.Work && locked is not null ? $"Only {locked.Title} is open"
            : phase == Phase.Idle ? $"{main.Library.Settings.Number("focusMinutes", 25):0} min" + (today > 0 ? $" · {today} done today" : "")
            : today > 0 ? $"{today} done today" : "";
    }

    private void Start(Phase p)
    {
        if (p == Phase.Work && main.Library.Settings.On("focusLock", true))
        {
            // the course you're in, or else the last one you used
            var current = main.Shown switch { LessonPage l => l.Course, CoursePage c => c.Course, _ => null }
                ?? main.Library.Courses.Where(c => main.Library.Used(c) > 0).MaxBy(main.Library.Used);
            Lock(current?.Id);
        }
        else Lock(null);
        phase = p;
        left = p == Phase.Rest ? Minutes("restMinutes", 5) : Minutes("focusMinutes", 25);
        Resume();
    }
    private void Resume() { ends = DateTime.Now.AddSeconds(left); timer.Start(); Redraw(); }
    private void Pause() { left = ends is { } e ? Math.Max((e - DateTime.Now).TotalSeconds, 0) : left; ends = null; timer.Stop(); Redraw(); }
    public void Stop() { timer.Stop(); phase = Phase.Idle; ends = null; left = 0; Lock(null); Redraw(); }
    private void Lock(string? course)
    {
        if (main.Library.Locked == course) return;
        main.Library.Locked = course;
        main.Courses();
    }
    private void Ring()
    {
        timer.Stop();
        if (phase == Phase.Work)
        {
            main.Library.Progress.Focused();
            main.Library.Progress.Save();
            Lock(null);
            phase = Phase.Over;
        }
        else phase = Phase.Idle;
        ends = null;
        left = 0;
        if (main.Library.Settings.On("focusSound", true)) ElementSoundPlayer.State = ElementSoundPlayerState.On;
        if (main.Library.Settings.On("focusSound", true)) ElementSoundPlayer.Play(ElementSoundKind.Show);
        Redraw();
    }

    private async Task Options()
    {
        var s = main.Library.Settings;
        var work = new NumberBox { Header = "Focus, minutes", Value = s.Number("focusMinutes", 25), Minimum = 5, Maximum = 180, SmallChange = 5, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline };
        var rest = new NumberBox { Header = "Break, minutes", Value = s.Number("restMinutes", 5), Minimum = 1, Maximum = 60, SmallChange = 1, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline };
        var locking = new CheckBox { Content = "Lock my other courses", IsChecked = s.On("focusLock", true) };
        var sound = new CheckBox { Content = "Play a sound at the end", IsChecked = s.On("focusSound", true) };
        if (!await Ui.Form(main, "Focus", Ui.Column(12, work, rest, locking, sound), "Save")) return;
        if (!double.IsNaN(work.Value)) s.Set("focusMinutes", work.Value);
        if (!double.IsNaN(rest.Value)) s.Set("restMinutes", rest.Value);
        s.Set("focusLock", locking.IsChecked == true);
        s.Set("focusSound", sound.IsChecked == true);
        Redraw();
    }
}
