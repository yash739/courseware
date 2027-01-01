using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;

namespace Courseware.App;

// Study rooms. Everyone's player follows the same lecture: whoever plays, pauses or skips moves the group. The apps talk straight
// to each other (WebRTC); PeerJS's public server only introduces them. Only the lecture position, names and the call link are sent.
// The page that does the talking and the messages are the Mac app's, so a Mac and a PC can share a room.

public sealed record Feed(string Lesson, string Title, string Youtube, double T, bool Playing, double Rate);

public sealed class Room(MainWindow main)
{
    public enum Phases { Idle, Connecting, Live, Ended }
    public Phases Phase { get; private set; }
    public string Why { get; private set; } = "";
    public string Code { get; private set; } = "";
    public bool Host { get; private set; }
    public List<string> People { get; private set; } = [];   // everyone else
    public Feed? Now { get; private set; }
    public bool Following { get; private set; } = true;
    public Uri? Call { get; private set; }
    public event Action? Changed;

    private DateTime at = DateTime.Now, settle = DateTime.MinValue, beat = DateTime.MinValue, lastAt = DateTime.Now;
    private double lastT;
    private bool check;
    private DispatcherQueueTimer? timer;
    private WebView2? web;

    public static string Tidy(string s)
    {
        var a = new string([.. s.ToLowerInvariant().Where("abcdefghjkmnpqrstuvwxyz23456789".Contains)]);
        return a.Length == 8 ? a[..4] + "-" + a[4..] : "";
    }

    public Task Start(string name)
    {
        const string letters = "abcdefghjkmnpqrstuvwxyz23456789";
        return Open(Tidy(new string([.. Enumerable.Range(0, 8).Select(_ => letters[System.Security.Cryptography.RandomNumberGenerator.GetInt32(letters.Length)])])), name, true);
    }
    public Task Join(string code, string name)
    {
        if (Tidy(code) is { Length: > 0 } c) return Open(c, name, false);
        Phase = Phases.Ended;
        Why = "That isn't a room code. Codes look like k7mx-p3qa.";
        Changed?.Invoke();
        return Task.CompletedTask;
    }

    private async Task Open(string code, string name, bool host)
    {
        Leave();
        Code = code; Host = host; Phase = Phases.Connecting; Following = true;
        Changed?.Invoke();
        try
        {
            var page = Path.Combine(Places.Data, "room-page");
            Directory.CreateDirectory(page);
            var script = File.ReadAllText(Path.Combine(Places.App, "web", "room", "room.js")).Replace("</script", "<\\/script");
            File.WriteAllText(Path.Combine(page, "index.html"), "<!doctype html><meta charset=utf-8><script>" + script + "</script>");
            // a web page has to be in the window to run, so this one is there but can't be seen or clicked
            var view = new WebView2 { Width = 1, Height = 1, Opacity = 0, IsHitTestVisible = false, IsTabStop = false, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Bottom };
            web = view;
            Grid.SetRow(view, 1);
            main.Root.Children.Add(view);
            await view.EnsureCoreWebView2Async();
            var core = view.CoreWebView2;
            core.SetVirtualHostNameToFolderMapping("room.courseware", page, CoreWebView2HostResourceAccessKind.Allow);
            await core.AddScriptToExecuteOnDocumentCreatedAsync("window.webkit={messageHandlers:{room:{postMessage:m=>window.chrome.webview.postMessage(JSON.stringify(m))}}};");
            core.WebMessageReceived += (sender, a) => { if (web == view) Got(a.TryGetWebMessageAsString()); };
            var who = name.Trim();
            who = who.Length == 0 ? "Guest" : who[..Math.Min(who.Length, 40)];
            core.NavigationCompleted += (sender, a) =>
                _ = sender.ExecuteScriptAsync($"room.open({JsonSerializer.Serialize(code)},{JsonSerializer.Serialize(who)},{(host ? "true" : "false")})");
            view.Source = new Uri("https://room.courseware/index.html?" + code);
        }
        catch (Exception e)
        {
            Places.Log("Study room: " + e);
            Leave();
            Phase = Phases.Ended;
            Why = "The room couldn't be opened on this PC.";
            Changed?.Invoke();
            return;
        }
        timer = DispatcherQueue.GetForCurrentThread().CreateTimer();
        timer.Interval = TimeSpan.FromSeconds(0.5);
        timer.Tick += (_, _) => Tick();
        timer.Start();
    }

    public void Leave()
    {
        timer?.Stop();
        timer = null;
        if (web is { } old)
        {
            web = null;
            _ = Close(old);
        }
        Phase = Phases.Idle; People = []; Now = null; Call = null; Code = "";
        Changed?.Invoke();
    }
    private async Task Close(WebView2 view)
    {
        try { if (view.CoreWebView2 is not null) { await view.ExecuteScriptAsync("window.room&&room.close()"); await Task.Delay(500); } }
        catch (Exception e) { Places.Log("Leaving the room: " + e.Message); }
        main.Root.Children.Remove(view);
        view.Close();
    }

    private void Send(object message)
    {
        if (web?.CoreWebView2 is { } core) _ = core.ExecuteScriptAsync($"room.send({JsonSerializer.Serialize(message)})");
    }

    /// Only links to call services are shared or opened.
    public static Uri? CallLink(string s)
    {
        var m = Regex.Match(s, "https://[^\\s<>\"]+");
        if (!m.Success || !Uri.TryCreate(m.Value, UriKind.Absolute, out var u)) return null;
        var h = u.Host.ToLowerInvariant();
        return new[] { "meet.google.com", "facetime.apple.com", "zoom.us", "teams.microsoft.com", "teams.live.com" }
            .Any(ok => h == ok || h.EndsWith("." + ok, StringComparison.Ordinal)) ? u : null;
    }
    public void Share(Uri? call) { Call = call; Send(new { call = call?.AbsoluteUri ?? "" }); Changed?.Invoke(); }

    public string Invite =>
        "Let's study together" + (Now is { } f ? ": " + f.Title : "") + $".\nRoom code: {Code}\nIn Courseware: courseware://join/{Code}" + (Call is { } c ? $"\nVideo call: {c.AbsoluteUri}" : "");

    // keeping in step
    private LessonPage? Player => main.Shown as LessonPage;
    private double Expected(Feed f) => f.Playing ? f.T + (DateTime.Now - at).TotalSeconds * f.Rate : f.T;

    private void Tell()
    {
        if (Player is not { } p || p.Lesson.Video is not { } v) return;
        var f = new Feed(p.Lesson.Id, p.Lesson.Title, v.Youtube, p.Time, p.Playing, p.Rate);
        Now = f; at = DateTime.Now; beat = at;
        Send(new { feed = new { lesson = f.Lesson, title = f.Title, youtube = f.Youtube, t = f.T, playing = f.Playing, rate = f.Rate } });
        Changed?.Invoke();
    }

    private void Tick()
    {
        if (Phase != Phases.Live || Player is not { } p) return;
        var now = DateTime.Now;
        double moved = p.Time - lastT, gone = (now - lastAt).TotalSeconds;
        (lastT, lastAt) = (p.Time, now);
        if (Now is not { } f) { if (p.Playing) Tell(); return; }
        if (p.Lesson.Id != f.Lesson)
        {
            // starting another lecture takes the group along; just looking around doesn't
            if (now < settle) return;
            if (p.Playing) { Following = true; Tell(); }
            else if (Following) { Following = false; Changed?.Invoke(); }
            return;
        }
        if (!Following || now < settle) return;
        if (check) { check = false; Put(f); return; }
        if (p.Playing != f.Playing || Math.Abs(p.Rate - f.Rate) > 0.01 || Math.Abs(moved - (p.Playing ? gone * p.Rate : 0)) > 1.6) Tell();
        else if (p.Playing && Math.Abs(p.Time - Expected(f)) > 2) { p.Seek(Expected(f)); Wait(1.5); }   // fell behind while loading
        else if (Host && (now - beat).TotalSeconds > 5) Tell();
    }
    private void Wait(double seconds) { settle = DateTime.Now.AddSeconds(seconds); (lastT, lastAt) = (Player?.Time ?? 0, DateTime.Now); }

    /// Make our player match the group.
    private void Put(Feed f)
    {
        if (Player is not { } p) return;
        if (Math.Abs(p.Rate - f.Rate) > 0.01) p.SetRate(f.Rate);
        if (Math.Abs(p.Time - Expected(f)) > 0.8) p.Seek(Expected(f), f.Playing);
        if (f.Playing != p.Playing) { if (f.Playing) p.Play(); else p.Pause(); }
        Wait(1);
    }
    public void Rejoin()
    {
        if (Now is not { } f || main.Library.Find(f.Lesson) is not var (course, lesson)) return;
        Following = true;
        if (Player?.Lesson.Id == f.Lesson) Put(f);
        else { main.Open(course, lesson, Expected(f)); Wait(3); check = true; }
        Changed?.Invoke();
    }
    private void Heard(Feed f)
    {
        var moved = Now?.Lesson != f.Lesson;
        var same = Now is { } old && old.Lesson == f.Lesson && old.Playing == f.Playing && old.Rate == f.Rate && Math.Abs(Expected(old) - f.T) < 1.5;
        Now = f; at = DateTime.Now;
        if (Following)
        {
            if (Player?.Lesson.Id == f.Lesson) { if (!same) Rejoin(); }
            else if (moved) Rejoin();                 // the group went to another lecture
            else if (!check) Following = false;       // you left this one: news from the group doesn't pull you back
        }
        Changed?.Invoke();
    }

    private void Got(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var b = doc.RootElement;
            if (b.TryGetProperty("status", out var status))
            {
                if (status.GetString() == "open") Phase = Phases.Live;
                else
                {
                    var was = Code;
                    var why = status.GetString() ?? "";
                    Leave();
                    Code = was; Phase = Phases.Ended; Why = why;
                }
                Changed?.Invoke();
            }
            if (b.TryGetProperty("people", out var people) && people.ValueKind == JsonValueKind.Array)
            {
                var list = people.EnumerateArray().Where(x => x.ValueKind == JsonValueKind.String).Take(12).Select(x => x.GetString()![..Math.Min(x.GetString()!.Length, 40)]).ToList();
                var more = list.Count > People.Count;
                People = list;
                if (more && Host) { if (Now is not null) Tell(); if (Call is not null) Share(Call); }
                Changed?.Invoke();
            }
            if (b.TryGetProperty("call", out var call) && call.ValueKind == JsonValueKind.String) { Call = CallLink(call.GetString()!); Changed?.Invoke(); }
            // what others send is checked before it's used
            if (b.TryGetProperty("feed", out var f) && f.ValueKind == JsonValueKind.Object
                && f.TryGetProperty("lesson", out var l) && l.ValueKind == JsonValueKind.String
                && f.TryGetProperty("t", out var t) && t.ValueKind == JsonValueKind.Number && t.GetDouble() >= 0 && double.IsFinite(t.GetDouble())
                && f.TryGetProperty("playing", out var playing) && playing.ValueKind is JsonValueKind.True or JsonValueKind.False
                && f.TryGetProperty("youtube", out var y) && y.ValueKind == JsonValueKind.String && Regex.IsMatch(y.GetString()!, @"^[\w-]{11}$"))
            {
                var title = f.TryGetProperty("title", out var tt) && tt.ValueKind == JsonValueKind.String ? tt.GetString()! : "";
                var rate = f.TryGetProperty("rate", out var r) && r.ValueKind == JsonValueKind.Number ? r.GetDouble() : 1;
                Heard(new Feed(l.GetString()!, title[..Math.Min(title.Length, 200)], y.GetString()!, t.GetDouble(), playing.GetBoolean(), Math.Clamp(rate, 0.25, 2)));
            }
        }
        catch (Exception e) { Places.Log("A room message: " + e.Message); }
    }
}
