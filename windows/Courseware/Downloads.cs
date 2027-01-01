using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Courseware.App;

/// Lecture recordings kept on this PC: three at a time, whatever page you're on. Everything here is called on the UI thread.
public static class Downloads
{
    private sealed class Job
    {
        public readonly CancellationTokenSource Stop = new();
        public double Share;
        public Task Running = Task.CompletedTask;
    }

    private static readonly HttpClient http = new() { Timeout = Timeout.InfiniteTimeSpan };
    private static readonly SemaphoreSlim slots = new(3);
    private static readonly Dictionary<string, Job> jobs = [];      // by the video's file in the library
    private static readonly Dictionary<string, Task> stopped = [];  // cancelled ones still letting go of their file
    private static readonly Dictionary<string, string> failed = [];

    /// A download moved on, finished or failed, or a file came or went. It names the file, or "" for any of them.
    public static event Action<string>? Changed;
    public static int Active => jobs.Count;

    public static bool Has(Video v) => Library.Has(v);
    public static double? Share(Video v) => v.File is { } f && jobs.TryGetValue(f, out var j) ? j.Share : null;
    public static string? Failed(Video v) => v.File is { } f && failed.TryGetValue(f, out var why) ? why : null;
    public static void Refresh() => Changed?.Invoke("");

    public static string Size(long bytes) =>
        bytes >= 1_000_000_000 ? $"{bytes / 1e9:0.##} GB" : bytes >= 1_000_000 ? $"{bytes / 1e6:0.#} MB" : $"{bytes / 1000} KB";

    public static void Start(Video v)
    {
        if (v.File is not { } f || jobs.ContainsKey(f) || Has(v)) return;
        if (!Uri.TryCreate(v.Url, UriKind.Absolute, out var url)) return;
        var ui = DispatcherQueue.GetForCurrentThread();
        var job = new Job();
        jobs[f] = job;
        failed.Remove(f);
        stopped.Remove(f, out var before);
        var final = Path.GetFullPath(Places.File(f));
        job.Running = Task.Run(() => Fetch(url, f, final, v.Bytes, job, before, ui));
        Changed?.Invoke(f);
    }

    public static void Cancel(Video v)
    {
        if (v.File is not { } f || !jobs.Remove(f, out var job)) return;
        job.Stop.Cancel();
        stopped[f] = job.Running;
        Changed?.Invoke(f);
    }

    /// Cancels these and waits until their files are let go of, before a folder is moved.
    public static async Task Stop(IEnumerable<Video> videos)
    {
        var list = videos.ToList();
        foreach (var v in list) Cancel(v);
        await Task.WhenAll(list.Where(v => v.File is not null && stopped.ContainsKey(v.File)).Select(v => stopped[v.File!]).ToList());
    }

    /// To the Recycle Bin.
    public static void Remove(Video v)
    {
        if (v.File is not { } f || !Has(v)) return;
        try
        {
            Microsoft.VisualBasic.FileIO.FileSystem.DeleteFile(Path.GetFullPath(Places.File(f)),
                Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs, Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin);
        }
        catch (Exception e) { Places.Log("Removing a recording: " + e.Message); failed[f] = e.Message; }
        Changed?.Invoke(f);
    }

    private static async Task Fetch(Uri url, string file, string final, long expected, Job job, Task? before, DispatcherQueue ui)
    {
        string? problem = null;
        var part = final + ".part";
        try
        {
            if (before is not null) await before;
            await slots.WaitAsync(job.Stop.Token);
            try
            {
                // gives up if the server says nothing for a minute
                using var quiet = CancellationTokenSource.CreateLinkedTokenSource(job.Stop.Token);
                quiet.CancelAfter(TimeSpan.FromMinutes(1));
                using var request = new HttpRequestMessage(HttpMethod.Get, url);
                request.Headers.UserAgent.ParseAdd("Courseware");
                using var answer = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, quiet.Token);
                if (!answer.IsSuccessStatusCode) problem = $"The server answered {(int)answer.StatusCode}.";
                else
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(final)!);
                    var length = answer.Content.Headers.ContentLength;
                    var all = length ?? expected;
                    long had = 0;
                    await using (var arriving = await answer.Content.ReadAsStreamAsync(quiet.Token))
                    await using (var saved = new FileStream(part, FileMode.Create, FileAccess.Write, FileShare.None, 1 << 16, true))
                    {
                        var buffer = new byte[1 << 16];
                        var told = 0.0;
                        int n;
                        while ((n = await arriving.ReadAsync(buffer, quiet.Token)) > 0)
                        {
                            await saved.WriteAsync(buffer.AsMemory(0, n), job.Stop.Token);
                            quiet.CancelAfter(TimeSpan.FromMinutes(1));
                            had += n;
                            var share = all > 0 ? Math.Min(Math.Floor(had * 100.0 / all) / 100, 1) : 0;
                            if (share == told) continue;
                            told = share;
                            ui.TryEnqueue(() =>
                            {
                                if (jobs.GetValueOrDefault(file) != job) return;
                                job.Share = share;
                                Changed?.Invoke(file);
                            });
                        }
                    }
                    if (length is { } whole && had != whole) problem = "The download stopped early.";
                    else File.Move(part, final, true);
                }
            }
            finally { slots.Release(); }
        }
        catch (OperationCanceledException) when (job.Stop.IsCancellationRequested) { }
        catch (OperationCanceledException) { problem = "The server stopped answering."; }
        catch (Exception e) { problem = e.Message; Places.Log("Downloading: " + e.Message); }
        try { File.Delete(part); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        ui.TryEnqueue(() =>
        {
            if (jobs.GetValueOrDefault(file) == job)
            {
                jobs.Remove(file);
                if (problem is not null) failed[file] = problem;
            }
            Changed?.Invoke(file);
        });
    }

    /// Keeps a control current for as long as it's on screen.
    private static void Follow(FrameworkElement e, Video v, Action paint)
    {
        void On(string file) { if (file.Length == 0 || file == v.File) paint(); }
        e.Loaded += (_, _) => { Changed -= On; Changed += On; paint(); };
        e.Unloaded += (_, _) => Changed -= On;
        paint();
    }

    private static string State(Video v) => Share(v) is not null ? "busy" : Has(v) ? "have" : Failed(v) is not null ? "failed" : "none";

    /// One lesson's recording, as a small button at the end of its row.
    public static FrameworkElement Dot(Video v)
    {
        var holder = new Grid { Width = 40, Height = 34, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), VerticalAlignment = VerticalAlignment.Center };
        var state = "";
        ProgressRing? ring = null;
        Button Small(UIElement content, string tip, Action click)
        {
            var b = Bits.Plain(content, click, tip, new Thickness(4));
            b.HorizontalContentAlignment = HorizontalAlignment.Center;
            ToolTipService.SetToolTip(b, tip);
            return b;
        }
        Follow(holder, v, () =>
        {
            var now = State(v);
            if (now == state)
            {
                if (ring is not null && Share(v) is { } s) ring.Value = s;
                return;
            }
            state = now;
            ring = null;
            holder.Children.Clear();
            holder.ContextFlyout = null;
            ToolTipService.SetToolTip(holder, null);
            switch (now)
            {
                case "busy":
                    ring = new ProgressRing { IsIndeterminate = false, Maximum = 1, Value = Share(v) ?? 0, Width = 20, Height = 20, MinWidth = 0, MinHeight = 0 };
                    var both = new Grid { Width = 20, Height = 20 };
                    both.Children.Add(ring);
                    both.Children.Add(new FontIcon { Glyph = "\uE71A", FontSize = 8 });
                    holder.Children.Add(Small(both, "Stop downloading", () => Cancel(v)));
                    break;
                case "have":
                    holder.Children.Add(new FontIcon { Glyph = "\uE896", FontSize = 16, Foreground = Bits.Accent });
                    ToolTipService.SetToolTip(holder, "Downloaded, on this PC");
                    var bin = new MenuFlyoutItem { Text = "Move recording to Recycle Bin" };
                    bin.Click += (_, _) => Remove(v);
                    var menu = new MenuFlyout();
                    menu.Items.Add(bin);
                    holder.ContextFlyout = menu;
                    break;
                case "failed":
                    var warn = new FontIcon { Glyph = "\uE783", FontSize = 16, Foreground = (Brush)Application.Current.Resources["SystemFillColorCriticalBrush"] };
                    holder.Children.Add(Small(warn, Failed(v)!, () => Start(v)));
                    break;
                default:
                    holder.Children.Add(Small(new FontIcon { Glyph = "\uE896", FontSize = 16, Opacity = 0.6 }, $"Download ({Size(v.Bytes)})", () => Start(v)));
                    break;
            }
        });
        return holder;
    }

    /// The same, in words, for a lecture's own page.
    public static FrameworkElement Status(Video v)
    {
        var row = Ui.Row(8);
        var state = "";
        ProgressBar? bar = null;
        if (v.File is null) return row;
        Follow(row, v, () =>
        {
            var now = State(v);
            if (now == state)
            {
                if (bar is not null && Share(v) is { } s) bar.Value = s;
                return;
            }
            state = now;
            bar = null;
            row.Children.Clear();
            if (now == "busy")
            {
                bar = new ProgressBar { Maximum = 1, Value = Share(v) ?? 0, Width = 90, VerticalAlignment = VerticalAlignment.Center };
                row.Children.Add(bar);
                row.Children.Add(Ui.Button("Cancel", () => Cancel(v)));
                return;
            }
            if (now == "have")
            {
                var there = Ui.Quiet("On this PC");
                there.TextWrapping = TextWrapping.NoWrap;
                there.VerticalAlignment = VerticalAlignment.Center;
                row.Children.Add(there);
                return;
            }
            if (Failed(v) is { } why)
            {
                var failure = Ui.Quiet("Download failed");
                failure.VerticalAlignment = VerticalAlignment.Center;
                ToolTipService.SetToolTip(failure, why);
                row.Children.Add(failure);
            }
            row.Children.Add(Ui.Button($"Download {Size(v.Bytes)}", () => Start(v)));
        });
        return row;
    }
}
