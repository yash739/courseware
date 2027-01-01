using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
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
        UnhandledException += (_, e) => { Places.Log(e.Exception.ToString()); e.Handled = true; };
    }
    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        var main = new MainWindow();
        window = main;
        main.Activate();
        if (Places.Argument("--shots") is { } folder) _ = Shots.Run(main, folder);
        else if (Places.Argument("--tour") is { } film) _ = Shots.Tour(main, film);
        else _ = Updates.Look(main);
    }
}
