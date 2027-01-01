namespace Courseware.App;

/// Where things are kept. Courses and notes are in %USERPROFILE%\Courseware, laid out as on a Mac, so a folder can be shared.
public static class Places
{
    private static readonly string[] Args = Environment.GetCommandLineArgs();
    public static string? Argument(string name)
    {
        var i = Array.IndexOf(Args, name);
        return i >= 0 && i + 1 < Args.Length ? Args[i + 1] : null;
    }
    public static readonly string Root = Argument("--root") ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Courseware");
    /// This PC's own folder: the first person's progress and settings, and the log.
    public static readonly string MachineData = Argument("--data") ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Courseware");

    // who's studying: settled before the main window is made, and changed only by starting again
    public static readonly People Everyone = new(Root);
    public static readonly string FirstName = Environment.UserName.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? "Me";
    public static Person Me { get; private set; } = new(People.First, FirstName, 0, false);
    /// A folder or a check was given on the command line, so nobody is asked anything.
    public static bool Alone => Argument("--data") is not null || Argument("--shots") is not null || Argument("--tour") is not null;

    public static string Data => Everyone.DataOf(Me.Id, MachineData);
    public static string Library => Path.Combine(Root, "library");
    public static string Vault => Everyone.VaultOf(Me.Id);
    /// PDFs made from Markdown notes: a cache, kept with its owner so it's as private as the notes.
    public static string Pdfs => Everyone.PdfsOf(Me.Id, MachineData);
    public static string App => AppContext.BaseDirectory;
    public static string File(string inLibrary) => Path.Combine(Library, inLibrary.Replace('/', Path.DirectorySeparatorChar));
    // Never in a person's own folder: writing there after it has been locked would leave a folder behind.
    public static void Log(string what)
    {
        try
        {
            Directory.CreateDirectory(MachineData);
            System.IO.File.AppendAllText(Path.Combine(MachineData, "errors.log"), $"{DateTime.Now:s} {what}\n");
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    /// Where web views keep their caches, for anyone but the first person.
    public static string WebFiles(string person) => Path.Combine(MachineData, "webview", person);

    public static void Enter(Person p)
    {
        Me = p;
        const string key = "WEBVIEW2_USER_DATA_FOLDER";
        if (p.Id != People.First)
        {
            Directory.CreateDirectory(Data);
            Directory.CreateDirectory(Vault);
            Environment.SetEnvironmentVariable(key, WebFiles(p.Id));
        }
        else if (Environment.GetEnvironmentVariable(key)?.StartsWith(Path.Combine(MachineData, "webview"), StringComparison.OrdinalIgnoreCase) == true)
            Environment.SetEnvironmentVariable(key, null);
    }
}
