using System.Diagnostics;
using Microsoft.UI.Xaml.Controls;

namespace Courseware.App;

/// Updates come from the code's own git repository, as on the Mac: look, then let install.ps1 fetch and rebuild.
public static class Updates
{
    public static async Task Look(MainWindow main)
    {
        var note = Path.Combine(Places.App, "source.txt");   // written by install.ps1
        if (!File.Exists(note)) return;
        var source = File.ReadAllText(note).Trim();
        if (!Directory.Exists(Path.Combine(source, ".git"))) return;
        try
        {
            if ((await Git(source, "fetch", "--quiet")).Code != 0) return;
            var (code, text) = await Git(source, "log", "--format=%s", "HEAD..@{upstream}", "--", "windows", "tools", "install.ps1", "app/Resources/editor");
            var news = text.Split('\n', StringSplitOptions.RemoveEmptyEntries);
            if (code != 0 || news.Length == 0) return;
            var update = new Button { Content = "Update" };
            update.Click += (_, _) =>
            {
                var start = new ProcessStartInfo("powershell.exe") { UseShellExecute = true };
                foreach (var a in new[] { "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", Path.Combine(source, "install.ps1"), "-Update" }) start.ArgumentList.Add(a);
                Process.Start(start);
                _ = main.Quit();
            };
            main.Notice.Title = "An update is ready";
            main.Notice.Message = string.Join("\n", news.Take(4));
            main.Notice.ActionButton = update;
            main.Notice.IsOpen = true;
        }
        catch (System.ComponentModel.Win32Exception) { }   // no git on this PC
    }

    private static async Task<(int Code, string Text)> Git(string source, params string[] args)
    {
        var start = new ProcessStartInfo("git") { RedirectStandardOutput = true, UseShellExecute = false, CreateNoWindow = true };
        start.ArgumentList.Add("-C");
        start.ArgumentList.Add(source);
        foreach (var a in args) start.ArgumentList.Add(a);
        start.Environment["GIT_TERMINAL_PROMPT"] = "0";
        using var p = Process.Start(start)!;
        var text = await p.StandardOutput.ReadToEndAsync();
        await p.WaitForExitAsync();
        return (p.ExitCode, text);
    }
}
