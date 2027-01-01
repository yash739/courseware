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
    public static readonly string Data = Argument("--data") ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Courseware");
    public static string Library => Path.Combine(Root, "library");
    public static string Vault => Path.Combine(Root, "Courseware Notes");
    public static string App => AppContext.BaseDirectory;
    public static string File(string inLibrary) => Path.Combine(Library, inLibrary.Replace('/', Path.DirectorySeparatorChar));
    public static void Log(string what)
    {
        try
        {
            Directory.CreateDirectory(Data);
            System.IO.File.AppendAllText(Path.Combine(Data, "errors.log"), $"{DateTime.Now:s} {what}\n");
        }
        catch (IOException) { }
    }
}
