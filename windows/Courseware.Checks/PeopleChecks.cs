using System.Security.Cryptography;
using System.Text;
using Courseware;

// People, and the locking of their files. Uses few key rounds, to be quick.

static class PeopleChecks
{
    public static void Run(Action<string, bool, string> ok, string temp)
    {
        var root = System.IO.Path.Combine(temp, "people-root");
        var people = new People(root, 1000);
        string Refused(Action what)
        {
            try { what(); return ""; }
            catch (PeopleException e) { return e.Message; }
        }

        ok("one person at first", people.All("Me") is [{ Id: "main", Name: "Me", Locked: false }], "");
        var open = people.Add("  Ada Lovelace ", 2, null, "Me");
        ok("someone added without a password", people.All("Me").Count == 2 && open.Initials == "AL" && Directory.Exists(people.VaultOf(open.Id)), open.ToString());
        var list = System.IO.Path.Combine(people.Dir, "people.json");
        File.WriteAllText(list, File.ReadAllText(list).Replace("\"name\":\"Me\"", "\"name\":\"Me\",\"extra\":7").Replace("]", ",{\"id\":\"../..\",\"name\":\"x\",\"tint\":0,\"locked\":false}]"));
        ok("a person whose id is a path is ignored", people.All("Me").Count == 2, "");
        ok("a name and a long enough password are needed", Refused(() => people.Add(" ", 0, null, "Me")) != "" && Refused(() => people.Add("B", 0, "12345", "Me")) != "", "");
        ok("the key takes many rounds", Secret.Iterations >= 600_000, "");

        const string word = "correct horse";
        var p = people.Add("Grace", 1, word, "Me");
        var archive = people.Archive(p.Id);
        var home = people.Home(p.Id);
        ok("unknown keys in people.json are kept", File.ReadAllText(list).Contains("\"extra\":7"), File.ReadAllText(list));
        ok("a locked person has a locked file and no folder", p.Locked && File.Exists(archive) && !Directory.Exists(home) && people.All("Me").Any(x => x.Id == p.Id && x.Locked), "");

        var before = File.ReadAllBytes(archive);
        var said = Refused(() => people.Unlock(p, "wrong password"));
        ok("a wrong password changes nothing", said == "That's not the right password." && !Directory.Exists(home) && before.SequenceEqual(File.ReadAllBytes(archive)), said);

        // a round trip, with a file bigger than one piece
        var big = RandomNumberGenerator.GetBytes(3 * 1024 * 1024 + 17);
        const string secretWords = "the private words of a note";
        Secret secret;
        using (var u = people.Unlock(p, word))
        {
            secret = u.Secret;
            ok("the right password opens the folder", !u.WasLeftOpen && people.LeftOpen(p.Id) && Directory.Exists(people.VaultOf(p.Id)), "");
            ok("an open space can't be opened twice", Refused(() => people.Unlock(p, word)) != "", "");
            ok("nor locked while someone has it", Refused(() => people.Seal(p.Id, u.Secret)) != "" && Directory.Exists(home), "");
            var course = System.IO.Path.Combine(people.VaultOf(p.Id), "Course – α");
            Directory.CreateDirectory(course);
            Directory.CreateDirectory(System.IO.Path.Combine(people.VaultOf(p.Id), "empty"));
            File.WriteAllText(System.IO.Path.Combine(course, "Note.md"), secretWords);
            File.WriteAllBytes(System.IO.Path.Combine(course, "big.bin"), big);
            File.WriteAllText(System.IO.Path.Combine(home, "Progress", "progress.json"), "{}");
        }
        var note = System.IO.Path.Combine(people.VaultOf(p.Id), "Course – α", "Note.md");
        var bigAt = System.IO.Path.Combine(people.VaultOf(p.Id), "Course – α", "big.bin");
        var line = Secret.FromLine(secret.ToLine());
        people.Seal(p.Id, line);
        var locked = File.ReadAllBytes(archive);
        ok("locking removes the folder", !Directory.Exists(home) && !Directory.Exists(home + ".sealed") && !File.Exists(archive + ".new"), "");
        ok("the locked file has nothing readable in it", Encoding.Latin1.GetString(locked).IndexOf(secretWords, StringComparison.Ordinal) < 0 && Encoding.Latin1.GetString(locked).IndexOf("Note.md", StringComparison.Ordinal) < 0, "");
        using (people.Unlock(p, word))
            ok("and everything comes back", File.ReadAllText(note) == secretWords && File.ReadAllBytes(bigAt).SequenceEqual(big) && Directory.Exists(System.IO.Path.Combine(people.VaultOf(p.Id), "empty")) && !File.Exists(System.IO.Path.Combine(home, ".opening")), "");
        people.Seal(p.Id, secret);
        locked = File.ReadAllBytes(archive);

        // tampering
        void Spoiled(string how, byte[] bytes)
        {
            File.WriteAllBytes(archive, bytes);
            var why = Refused(() => people.Unlock(p, word));
            ok(how + " is refused, and leaves no folder", why.Length > 0 && !Directory.Exists(home) && !Directory.Exists(home + ".opening"), why);
        }
        var flipped = (byte[])locked.Clone();
        flipped[^40] ^= 1;
        Spoiled("a changed byte", flipped);
        Spoiled("a cut-off file", locked[..(locked.Length / 2)]);
        Spoiled("a file with something added", [.. locked, 0]);
        var head = (byte[])locked.Clone();
        head[30] ^= 1;
        Spoiled("a changed header", head);
        File.WriteAllBytes(archive, locked);

        // a crash: the folder stays, and it is the newer copy
        using (people.Unlock(p, word)) File.WriteAllText(note, "written just before the crash");
        var why2 = Refused(() => people.Unlock(p, "wrong password"));
        ok("a wrong password leaves an open folder alone", why2 != "" && File.ReadAllText(note) == "written just before the crash" && locked.SequenceEqual(File.ReadAllBytes(archive)), why2);
        File.WriteAllText(archive + ".new", "half written");
        Directory.CreateDirectory(home + ".opening");
        using (var u = people.Unlock(p, word))
            ok("after a crash the newer files are used", u.WasLeftOpen && File.ReadAllText(note) == "written just before the crash" && !File.Exists(archive + ".new") && !Directory.Exists(home + ".opening"), File.ReadAllText(note));
        people.Seal(p.Id, secret);
        using (people.Unlock(p, word)) ok("and are locked again", File.ReadAllText(note) == "written just before the crash", "");
        people.Seal(p.Id, secret);
        locked = File.ReadAllBytes(archive);

        // a folder that Courseware didn't open
        Directory.CreateDirectory(System.IO.Path.Combine(home, "Notes"));
        File.WriteAllText(System.IO.Path.Combine(home, "Notes", "stray.md"), "stray");
        ok("a stray folder is never locked over the real one", Refused(() => people.Seal(p.Id, secret)) != "" && locked.SequenceEqual(File.ReadAllBytes(archive)), "");
        using (var u = people.Unlock(p, word))
            ok("it's set aside, not lost", u.SetAside is { } a && File.ReadAllText(System.IO.Path.Combine(a, "Notes", "stray.md")) == "stray" && File.ReadAllText(note) == "written just before the crash", "");

        var other = Secret.Derive("another one", RandomNumberGenerator.GetBytes(16), 1000);
        ok("the wrong key locks nothing", Refused(() => people.Seal(p.Id, other)) != "" && Directory.Exists(home) && locked.SequenceEqual(File.ReadAllBytes(archive)), "");
        people.Seal(p.Id, secret);

        // names that would escape
        var bad = System.IO.Path.Combine(temp, "bad.coursewarelock");
        var into = System.IO.Path.Combine(temp, "bad", "into");
        var tried = 0;
        foreach (var name in new[] { "../evil.txt", "a/../../evil.txt", "/evil.txt", "C:/evil.txt", "..\\evil.txt", "a//b", "CON", ".." })
        {
            Lockfile.Pack(bad, other, [(name, "x"u8.ToArray())]);
            if (Refused(() => Lockfile.Extract(bad, other, into)) != "") tried++;
        }
        ok("names that would escape the folder are refused", tried == 8 && !File.Exists(System.IO.Path.Combine(temp, "bad", "evil.txt")) && !File.Exists(System.IO.Path.Combine(temp, "evil.txt")), tried.ToString());

        void Gone(string path)
        {
            if (Directory.Exists(path)) Directory.Delete(path, true);
            else File.Delete(path);
        }
        people.Remove(p, Gone, "Me");
        people.Remove(people.All("Me")[0], Gone, "Me");
        ok("people can be taken out, but not the first", people.All("Me").Select(x => x.Id).SequenceEqual(["main", open.Id]) && !File.Exists(archive) && !Directory.Exists(home), "");
    }
}
