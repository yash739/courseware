using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using UglyToad.PdfPig;
using UglyToad.PdfPig.DocumentLayoutAnalysis.TextExtractor;

namespace Courseware.App;

public static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        var i = Array.IndexOf(args, "--pdf-text");
        if (i >= 0 && i + 1 < args.Length) return PdfText(args[i + 1]);
        var seal = Array.IndexOf(args, "--seal");
        if (seal >= 0 && seal + 1 < args.Length) return Leaving.Lock(args[seal + 1]);
        // however the app ends, short of being killed, an open locked space is locked behind it
        AppDomain.CurrentDomain.ProcessExit += (_, _) => Leaving.Now();
        WinRT.ComWrappersSupport.InitializeComWrappers();
        Application.Start(_ =>
        {
            SynchronizationContext.SetSynchronizationContext(new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread()));
            new App();
        });
        return Environment.ExitCode;
    }

    /// `Courseware.exe --pdf-text <file>`: a PDF's text, a form feed after each page. The course importer uses it.
    private static int PdfText(string path)
    {
        try
        {
            using var doc = PdfDocument.Open(path);
            using var o = Console.OpenStandardOutput();
            foreach (var page in doc.GetPages())
            {
                o.Write(System.Text.Encoding.UTF8.GetBytes(ContentOrderTextExtractor.GetText(page)));
                o.WriteByte(0x0C);
            }
            return 0;
        }
        catch (Exception e) { Console.Error.WriteLine(e.Message); return 1; }
    }
}

public partial class App : Application
{
    private Window? window;
    public App()
    {
        InitializeComponent();
        // Anything that goes wrong is written down, so a report can say what happened.
        UnhandledException += (_, e) => { Places.Log($"{e.Message} on {(window as MainWindow)?.Shown?.GetType().Name}: {e.Exception}"); e.Handled = true; };
    }
    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        var people = Places.Everyone.All(Places.FirstName);
        var wanted = Places.Argument("--person");
        var known = wanted is null ? null : people.FirstOrDefault(p => p.Id == wanted);
        if (Places.Alone) Open();
        else if (known is { Locked: false }) { Places.Enter(known); Open(); }
        else if (wanted is null && people is [{ Locked: false } only]) { Places.Enter(only); Open(); }
        else Ask(known);
    }

    /// "Who's studying?", in a window of its own, before anyone's space is opened.
    private void Ask(Person? chosen)
    {
        var who = new Window { Title = "Courseware", SystemBackdrop = new MicaBackdrop() };
        who.Content = new WhoPage(chosen, said =>
        {
            Open(said);
            who.Close();   // after the main window is up, so that the app doesn't end
        });
        who.AppWindow.Resize(new Windows.Graphics.SizeInt32(1100, 760));
        window = who;
        who.Activate();
    }

    private void Open(string? said = null)
    {
        NotesPage.Who = () => Places.Me.Name;
        var main = new MainWindow();
        window = main;
        main.Activate();
        if (Places.Argument("--shots") is { } folder) _ = Shots.Run(main, folder);
        else if (Places.Argument("--tour") is { } film) _ = Shots.Tour(main, film);
        else _ = Updates.Look(main);
        if (said is not null) _ = Tell();
        async Task Tell()
        {
            await main.Ready;
            main.Say("Something was set aside", said!, Microsoft.UI.Xaml.Controls.InfoBarSeverity.Warning);
        }
    }
}
