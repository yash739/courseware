using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.ApplicationModel.DataTransfer;
using Windows.System;

namespace Courseware.App;

/// Study Together: a room that keeps everyone's lecture in step, and a call to talk over it.
public sealed class TogetherPage : UserControl, ILeave
{
    private readonly MainWindow main;
    private readonly StackPanel room = Ui.Column(10);
    private readonly Action redraw;

    public TogetherPage(MainWindow main)
    {
        this.main = main;
        redraw = Draw;
        main.Room.Changed += redraw;

        var link = new TextBox { PlaceholderText = "Paste a Google Meet, Zoom or Teams link", Width = 380 };
        var call = Ui.Column(8, Ui.Heading("Video call"), Ui.Quiet("Start a meeting, then present the Courseware window so everyone sees the lecture. Turn on system audio so they hear it."),
            Ui.Row(8, Ui.Button("New Google Meet", () => _ = Launcher.LaunchUriAsync(new Uri("https://meet.new")), true)),
            Ui.Row(8, link, Ui.Button("Share with Room", () =>
            {
                if (Room.CallLink(link.Text) is { } u) { main.Room.Share(u); link.Text = ""; }
                else main.Say("That isn't a call link", "Paste a Google Meet, Zoom, Teams or FaceTime link.", InfoBarSeverity.Warning);
            })));

        Content = Ui.Page(Ui.Column(18, Ui.Head("Study Together", "Watch the same lecture, in step"), Ui.Panel(room), Ui.Panel(call)));
        Draw();
    }

    private void Draw()
    {
        var r = main.Room;
        room.Children.Clear();
        room.Children.Add(Ui.Heading("Study room"));
        if (r.Phase is Room.Phases.Idle or Room.Phases.Ended)
        {
            if (r.Phase == Room.Phases.Ended) room.Children.Add(Ui.Body(r.Why));
            room.Children.Add(Ui.Quiet("Whoever plays, pauses or skips moves the whole group. Nothing but the lecture position, names and the call link is sent."));
            var name = new TextBox { PlaceholderText = "Your name, as others will see it", Width = 300, HorizontalAlignment = HorizontalAlignment.Left, Text = main.Library.Settings.Text("roomName", Environment.UserName) };
            var code = new TextBox { PlaceholderText = "k7mx-p3qa", Width = 160 };
            room.Children.Add(name);
            room.Children.Add(Ui.Row(8, Ui.Button("Start a Room", () => { main.Library.Settings.Set("roomName", name.Text); _ = r.Start(name.Text); }, true),
                code, Ui.Button("Join", () => { main.Library.Settings.Set("roomName", name.Text); _ = r.Join(code.Text, name.Text); })));
            return;
        }
        var ring = new ProgressRing { IsActive = r.Phase == Room.Phases.Connecting, Width = 20, Height = 20, Visibility = r.Phase == Room.Phases.Connecting ? Visibility.Visible : Visibility.Collapsed };
        room.Children.Add(Ui.Row(10, ring, Ui.Title(r.Code)));
        room.Children.Add(Ui.Quiet(r.Phase == Room.Phases.Connecting ? "Connecting…" : r.People.Count == 0 ? "Send the code to the people you're studying with." : "With " + string.Join(", ", r.People)));
        if (r.Now is { } feed)
        {
            room.Children.Add(Ui.Body((r.Following ? "Watching together: " : "The group is watching: ") + feed.Title));
            room.Children.Add(Ui.Button(r.Following ? "Go to Lecture" : "Return to the Group", r.Rejoin, !r.Following));
        }
        else room.Children.Add(Ui.Quiet("Open any lecture and press play. The others follow."));
        if (r.Call is { } u) room.Children.Add(Ui.Button("Join Call", () => _ = Launcher.LaunchUriAsync(u), true));
        room.Children.Add(Ui.Row(8, Ui.Button("Copy Invite", () =>
        {
            var data = new DataPackage();
            data.SetText(r.Invite);
            Clipboard.SetContent(data);
        }), Ui.Button(r.Host ? "Close Room" : "Leave Room", r.Leave)));
    }

    public Task Leave() => Task.CompletedTask;
    public void Release() => main.Room.Changed -= redraw;   // the room itself stays open while you study
}
