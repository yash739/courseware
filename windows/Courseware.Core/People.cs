using System.Buffers.Binary;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Courseware;

// Several people on one PC, each with courses, progress and notes of their own. The course files themselves are stored once.
// The first person keeps the usual folders. Others live in People/<id>; if they've set a password, that folder is kept as one
// encrypted file, People/<id>.coursewarelock, and is only there as a folder while they're using the app.
//
// What keeps the files safe:
//  - a plain folder (with its marker) means the person is still open, and it is newer than the locked file;
//  - the locked file is replaced only by one that has been written, read back, decrypted and compared;
//  - the plain folder is renamed out of the way before it's deleted, so it is never found half deleted;
//  - files are decrypted into a separate folder that only gets its real name once all of them are out.

public sealed record Person(string Id, string Name, int Tint, bool Locked)
{
    public string Initials => string.Concat(Name.Split(' ', StringSplitOptions.RemoveEmptyEntries).Take(2)
        .Select(w => StringInfo.GetNextTextElement(w))).ToUpperInvariant();
}

/// Something that couldn't be done, said in words for the person at the PC.
public sealed class PeopleException(string why, Exception? inner = null) : Exception(why, inner);

/// The key made from a password. The password itself is never stored or passed on.
public sealed class Secret
{
    public const int Iterations = 600_000;
    public int Rounds { get; }
    public byte[] Salt { get; }
    public byte[] Key { get; }
    private Secret(int rounds, byte[] salt, byte[] key) { Rounds = rounds; Salt = salt; Key = key; }

    public static Secret Derive(string password, byte[] salt, int rounds = Iterations) =>
        new(rounds, salt, Rfc2898DeriveBytes.Pbkdf2(Encoding.UTF8.GetBytes(password.Normalize(NormalizationForm.FormC)), salt, rounds, HashAlgorithmName.SHA256, 32));

    /// For handing to the process that locks up after the app has closed, over a private pipe.
    public string ToLine() => $"{Rounds}:{Convert.ToBase64String(Salt)}:{Convert.ToBase64String(Key)}";
    public static Secret FromLine(string line)
    {
        var p = line.Trim().Split(':');
        if (p.Length != 3) throw new PeopleException("The key didn't arrive.");
        return new(int.Parse(p[0], CultureInfo.InvariantCulture), Convert.FromBase64String(p[1]), Convert.FromBase64String(p[2]));
    }
}

/// A folder kept as one encrypted file: AES-256-GCM in pieces, so a large folder needn't fit in memory.
/// Each piece is numbered and the last one says so, so pieces can't be changed, moved or cut off unnoticed.
public static class Lockfile
{
    private static readonly byte[] Magic = "CWLOCK01"u8.ToArray();
    private const int Chunk = 1 << 20, HeadLength = 8 + 4 + 16 + 32 + 32;

    public sealed record Header(int Rounds, byte[] Salt, byte[] FileSalt, byte[] Check, byte[] Raw)
    {
        /// Whether this is the key the file was locked with.
        public bool Opens(Secret s) => s.Rounds == Rounds && s.Salt.AsSpan().SequenceEqual(Salt)
            && CryptographicOperations.FixedTimeEquals(CheckOf(s), Check);
    }

    public sealed record Item(string Name, bool Folder, long Length, DateTime Written);
    public sealed record Hashed(string Name, bool Folder, long Length, string Hash);

    private static byte[] CheckOf(Secret s) => HKDF.DeriveKey(HashAlgorithmName.SHA256, s.Key, 32, s.Salt, "courseware check"u8.ToArray());
    private static byte[] FileKey(Secret s, byte[] fileSalt) => HKDF.DeriveKey(HashAlgorithmName.SHA256, s.Key, 32, fileSalt, "courseware files"u8.ToArray());
    private static PeopleException Damaged(Exception? e = null) => new("The locked file is damaged, so nothing was opened.", e);

    public static Header Head(string path)
    {
        using var f = File.OpenRead(path);
        return Head(f);
    }

    private static Header Head(Stream f)
    {
        var raw = new byte[HeadLength];
        try { f.ReadExactly(raw); }
        catch (EndOfStreamException e) { throw Damaged(e); }
        if (!raw.AsSpan(0, 8).SequenceEqual(Magic)) throw Damaged();
        var rounds = BinaryPrimitives.ReadInt32LittleEndian(raw.AsSpan(8, 4));
        if (rounds is < 1000 or > 10_000_000) throw Damaged();
        return new(rounds, raw[12..28], raw[28..60], raw[60..92], raw);
    }

    // writing

    private static Hashed Put(BinaryWriter w, string name, long length, DateTime written, Stream from)
    {
        w.Write((byte)1);
        w.Write(name);
        w.Write(written.Ticks);
        w.Write(length);
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        var buffer = new byte[81920];
        var left = length;
        while (left > 0)
        {
            var n = from.Read(buffer, 0, (int)Math.Min(left, buffer.Length));
            if (n == 0) throw new PeopleException($"{name} changed while it was being locked.");
            hash.AppendData(buffer, 0, n);
            w.Write(buffer, 0, n);
            left -= n;
        }
        return new(name, false, length, Convert.ToHexString(hash.GetHashAndReset()));
    }

    private static void Create(string path, Secret secret, Action<BinaryWriter> fill)
    {
        var head = new byte[HeadLength];
        Magic.CopyTo(head, 0);
        BinaryPrimitives.WriteInt32LittleEndian(head.AsSpan(8, 4), secret.Rounds);
        secret.Salt.CopyTo(head, 12);
        var fileSalt = RandomNumberGenerator.GetBytes(32);
        fileSalt.CopyTo(head, 28);
        CheckOf(secret).CopyTo(head, 60);
        using var f = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.None);
        f.Write(head);
        using var aes = new AesGcm(FileKey(secret, fileSalt), 16);
        var sealer = new Sealer(f, aes, head);
        using (var w = new BinaryWriter(sealer, Encoding.UTF8, true))
        {
            fill(w);
            w.Write((byte)0);
        }
        sealer.Finish();
        f.Flush(true);   // on the disk, not just on its way there
    }

    /// Writes a locked file holding these files, whatever their names. (Extract is what refuses bad names.)
    public static void Pack(string path, Secret secret, IEnumerable<(string Name, byte[] Bytes)> files) =>
        Create(path, secret, w =>
        {
            foreach (var (name, bytes) in files) Put(w, name, bytes.Length, DateTime.UtcNow, new MemoryStream(bytes));
        });

    /// Locks a folder's contents, and returns what went in.
    public static List<Hashed> Write(string path, Secret secret, string folder, IReadOnlyList<Item> items)
    {
        var wrote = new List<Hashed>();
        Create(path, secret, w =>
        {
            foreach (var i in items)
            {
                if (i.Folder)
                {
                    w.Write((byte)2);
                    w.Write(i.Name);
                    wrote.Add(new(i.Name, true, 0, ""));
                    continue;
                }
                using var from = File.OpenRead(Path.Combine(folder, i.Name));
                if (from.Length != i.Length) throw new PeopleException($"{i.Name} changed while it was being locked.");
                wrote.Add(Put(w, i.Name, i.Length, i.Written, from));
            }
        });
        return wrote;
    }

    /// What's in a folder. Refuses anything that couldn't be put back exactly, so that it is never locked away.
    public static List<Item> Scan(string folder, string skip = "")
    {
        var all = new List<Item>();
        void Walk(DirectoryInfo d, string under)
        {
            foreach (var x in d.GetFileSystemInfos().OrderBy(i => i.Name, StringComparer.Ordinal))
            {
                var name = under + x.Name;
                if (name == skip) continue;
                if (x.LinkTarget is not null) throw new PeopleException($"There's a link in the folder ({name}). Move it out, then try again.");
                Parts(name);
                if (x is DirectoryInfo sub)
                {
                    all.Add(new(name, true, 0, default));
                    Walk(sub, name + "/");
                }
                else if (x is FileInfo file) all.Add(new(name, false, file.Length, file.LastWriteTimeUtc));
            }
        }
        Walk(new DirectoryInfo(folder), "");
        return all;
    }

    // reading

    private static string[] Parts(string name)
    {
        PeopleException Bad() => new($"A file name isn't allowed ({name}).");
        if (name.Length is 0 or > 2000) throw Bad();
        var parts = name.Split('/');
        foreach (var p in parts)
        {
            if (p is "" or "." or ".." || p.EndsWith('.') || p.EndsWith(' ') || p.Any(c => c < 32 || c == '\\' || c == ':')) throw Bad();
            var stem = p.Split('.')[0].TrimEnd().ToUpperInvariant();
            if (stem is "CON" or "PRN" or "AUX" or "NUL" || (stem.Length == 4 && (stem.StartsWith("COM", StringComparison.Ordinal) || stem.StartsWith("LPT", StringComparison.Ordinal)) && char.IsAsciiDigit(stem[3]))) throw Bad();
        }
        return parts;
    }

    /// Where an entry goes, which is always inside the folder.
    private static string Inside(string folder, string name)
    {
        var root = Path.GetFullPath(folder);
        var full = Path.GetFullPath(Path.Combine([root, .. Parts(name)]));
        if (!full.StartsWith(root + Path.DirectorySeparatorChar, StringComparison.Ordinal)) throw new PeopleException($"A file name isn't allowed ({name}).");
        return full;
    }

    /// Goes through every entry, authenticating the whole file. With a folder, puts them there.
    private static List<Hashed> Read(string path, Secret secret, string? into)
    {
        using var f = File.OpenRead(path);
        var head = Head(f);
        if (!head.Opens(secret)) throw new PeopleException("That's not the right password.");
        using var aes = new AesGcm(FileKey(secret, head.FileSalt), 16);
        var opener = new Opener(f, aes, head.Raw);
        var found = new List<Hashed>();
        try
        {
            using var r = new BinaryReader(opener, Encoding.UTF8, true);
            var buffer = new byte[81920];
            while (true)
            {
                var kind = r.ReadByte();
                if (kind == 0) break;
                if (kind is not (1 or 2)) throw Damaged();
                var name = r.ReadString();
                var target = into is null ? null : Inside(into, name);
                if (kind == 2)
                {
                    if (target is not null) Directory.CreateDirectory(target);
                    found.Add(new(name, true, 0, ""));
                    continue;
                }
                var ticks = r.ReadInt64();
                var length = r.ReadInt64();
                if (length < 0) throw Damaged();
                using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                if (target is not null) Directory.CreateDirectory(Path.GetDirectoryName(target)!);
                using (Stream to = target is null ? Stream.Null : new FileStream(target, FileMode.CreateNew, FileAccess.Write))
                {
                    var left = length;
                    while (left > 0)
                    {
                        var n = r.Read(buffer, 0, (int)Math.Min(left, buffer.Length));
                        if (n == 0) throw Damaged();
                        hash.AppendData(buffer, 0, n);
                        to.Write(buffer, 0, n);
                        left -= n;
                    }
                    to.Flush();
                }
                if (target is not null && ticks > 0 && ticks <= DateTime.MaxValue.Ticks) File.SetLastWriteTimeUtc(target, new DateTime(ticks, DateTimeKind.Utc));
                found.Add(new(name, false, length, Convert.ToHexString(hash.GetHashAndReset())));
            }
            if (opener.ReadByte() != -1) throw Damaged();   // and this checks that the end is really the end
        }
        catch (EndOfStreamException e) { throw Damaged(e); }
        return found;
    }

    public static void Extract(string path, Secret secret, string folder)
    {
        Directory.CreateDirectory(folder);
        Read(path, secret, folder);
    }

    /// Reads a locked file back and compares it with what was meant to go in.
    public static void Verify(string path, Secret secret, IReadOnlyList<Hashed> wrote)
    {
        if (!Read(path, secret, null).SequenceEqual(wrote)) throw new PeopleException("The locked copy didn't match the files, so they were left as they are.");
    }

    // the pieces

    private abstract class OneWay : Stream
    {
        public override bool CanSeek => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() { }
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
    }

    private static byte[] Nonce(long counter)
    {
        var n = new byte[12];
        BinaryPrimitives.WriteInt64LittleEndian(n.AsSpan(4), counter);
        return n;
    }

    private sealed class Sealer(Stream to, AesGcm aes, byte[] head) : OneWay
    {
        private readonly byte[] plain = new byte[Chunk];
        private int used;
        private long counter;
        public override bool CanRead => false;
        public override bool CanWrite => true;
        public override int Read(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => Write(buffer.AsSpan(offset, count));
        public override void Write(ReadOnlySpan<byte> buffer)
        {
            while (buffer.Length > 0)
            {
                if (used == Chunk) Emit(false);
                var n = Math.Min(buffer.Length, Chunk - used);
                buffer[..n].CopyTo(plain.AsSpan(used));
                used += n;
                buffer = buffer[n..];
            }
        }
        public void Finish() => Emit(true);
        private void Emit(bool last)
        {
            var flag = (byte)(last ? 1 : 0);
            var cipher = new byte[used];
            var tag = new byte[16];
            var length = new byte[4];
            BinaryPrimitives.WriteInt32LittleEndian(length, used);
            byte[] about = [.. head, flag];
            aes.Encrypt(Nonce(counter++), plain.AsSpan(0, used), cipher, tag, about);
            to.WriteByte(flag);
            to.Write(length);
            to.Write(cipher);
            to.Write(tag);
            used = 0;
        }
    }

    private sealed class Opener(Stream from, AesGcm aes, byte[] head) : OneWay
    {
        private byte[] plain = [];
        private int at;
        private long counter;
        private bool ended;
        public override bool CanRead => true;
        public override bool CanWrite => false;
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override int Read(byte[] buffer, int offset, int count) => Read(buffer.AsSpan(offset, count));
        public override int Read(Span<byte> buffer)
        {
            while (at == plain.Length)
            {
                if (ended) return 0;
                Next();
            }
            var n = Math.Min(buffer.Length, plain.Length - at);
            plain.AsSpan(at, n).CopyTo(buffer);
            at += n;
            return n;
        }
        private void Next()
        {
            var flag = from.ReadByte();
            if (flag is not (0 or 1)) throw Damaged();
            var length = new byte[4];
            from.ReadExactly(length);
            var size = BinaryPrimitives.ReadInt32LittleEndian(length);
            if (size is < 0 or > Chunk) throw Damaged();
            var cipher = new byte[size];
            var tag = new byte[16];
            from.ReadExactly(cipher);
            from.ReadExactly(tag);
            plain = new byte[size];
            at = 0;
            byte[] about = [.. head, (byte)flag];
            try { aes.Decrypt(Nonce(counter++), cipher, tag, plain, about); }
            catch (CryptographicException e) { throw Damaged(e); }
            if (flag == 1)
            {
                ended = true;
                if (from.ReadByte() != -1) throw Damaged();
            }
        }
    }
}

/// A locked space that has been opened. Holding it keeps anyone else from opening or locking it.
public sealed class Unlocked(string id, Secret secret, FileStream hold) : IDisposable
{
    public string Id => id;
    public Secret Secret => secret;
    /// It had been left open, after a crash say, so what's on the disk was used.
    public bool WasLeftOpen { get; init; }
    /// A folder found where none should be, moved here and not touched.
    public string? SetAside { get; init; }
    public void Dispose() => hold.Dispose();
}

/// Everyone who studies on this PC: the list in People/people.json, and their folders.
public sealed class People(string root, int rounds = Secret.Iterations)
{
    public const string First = "main", Marker = ".courseware-open";

    public string Dir => Path.Combine(root, "People");
    private string ListFile => Path.Combine(Dir, "people.json");
    public string Home(string id) => Path.Combine(Dir, id);
    public string Archive(string id) => Path.Combine(Dir, id + ".coursewarelock");
    /// What the Mac app locks a person with. Windows can't open one.
    public string MacImage(string id) => Path.Combine(Dir, id + ".sparsebundle");

    public string VaultOf(string id) => id == First ? Path.Combine(root, "Courseware Notes") : Path.Combine(Home(id), "Notes");
    public string DataOf(string id, string firstData) => id == First ? firstData : Path.Combine(Home(id), "Progress");
    public string PdfsOf(string id, string firstData) => id == First ? Path.Combine(firstData, "pdfs") : Path.Combine(Home(id), "PDFs");

    /// Their folder is there in the open because they are using it, or the app didn't close properly.
    public bool LeftOpen(string id) => File.Exists(Path.Combine(Home(id), Marker));

    private static bool Safe(string id) => id.Length is > 0 and <= 64 && id.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_');

    private static string? Word(JsonNode? n) => n is JsonValue v && v.TryGetValue(out string? s) ? s : null;

    private Person? Of(JsonNode? n)
    {
        if (n is not JsonObject o || Word(o["id"]) is not { } id || !Safe(id)) return null;
        var tint = o["tint"] is JsonValue t && t.TryGetValue(out int i) ? Math.Max(i, 0) : 0;
        var locked = o["locked"] is JsonValue l && l.TryGetValue(out bool b) && b;
        return new(id, Word(o["name"]) ?? "Someone", tint, id != First && (locked || File.Exists(Archive(id))));
    }

    private static JsonObject Record(string id, string name, int tint, bool locked) =>
        new() { ["id"] = id, ["name"] = name, ["tint"] = tint, ["locked"] = locked };

    /// The list as it is on the disk, to be changed. Refuses rather than writing over one that can't be read.
    private JsonArray ForChange(string firstName)
    {
        var a = new JsonArray();
        if (File.Exists(ListFile))
        {
            try { a = JsonNode.Parse(File.ReadAllText(ListFile)) as JsonArray ?? throw new JsonException(); }
            catch (JsonException e) { throw new PeopleException($"The list of people can't be read, so nothing was changed. ({ListFile})", e); }
        }
        if (!a.Any(n => Of(n)?.Id == First)) a.Insert(0, Record(First, firstName, 0, false));
        return a;
    }

    private void Save(JsonArray a)
    {
        Directory.CreateDirectory(Dir);
        var next = ListFile + ".new";
        File.WriteAllText(next, a.ToJsonString());
        File.Move(next, ListFile, true);
    }

    public List<Person> All(string firstName)
    {
        var found = new List<Person>();
        try
        {
            if (File.Exists(ListFile) && JsonNode.Parse(File.ReadAllText(ListFile)) is JsonArray a)
                foreach (var n in a)
                    if (Of(n) is { } p && !found.Any(x => x.Id == p.Id)) found.Add(p);
        }
        catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { }
        if (!found.Any(p => p.Id == First)) found.Insert(0, new(First, firstName, 0, false));
        return found;
    }

    public Person Add(string name, int tint, string? password, string firstName)
    {
        name = name.Trim();
        if (name.Length > 40) name = name[..40].Trim();
        if (name.Length == 0) throw new PeopleException("Give them a name.");
        if (password is { Length: < 6 }) throw new PeopleException("Use at least six characters.");
        var list = ForChange(firstName);
        var id = "p" + Guid.NewGuid().ToString("N")[..8];
        Directory.CreateDirectory(Dir);
        if (password is null)
        {
            foreach (var sub in new[] { "Notes", "Progress", "PDFs" }) Directory.CreateDirectory(Path.Combine(Home(id), sub));
        }
        else
        {
            var secret = Secret.Derive(password, RandomNumberGenerator.GetBytes(16), rounds);
            var next = Archive(id) + ".new";
            Lockfile.Pack(next, secret, []);
            Lockfile.Verify(next, secret, []);
            File.Move(next, Archive(id));
        }
        list.Add(Record(id, name, tint, password is not null));
        Save(list);
        return new(id, name, tint, password is not null);
    }

    private FileStream Hold(string id, TimeSpan wait)
    {
        Directory.CreateDirectory(Dir);
        var end = DateTime.UtcNow + wait;
        while (true)
        {
            try { return new FileStream(Path.Combine(Dir, id + ".lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
            catch (IOException e)
            {
                if (DateTime.UtcNow >= end) throw new PeopleException("That space is in use: it's open in another window, or still being locked.", e);
                Thread.Sleep(200);
            }
        }
    }

    /// Opens a locked space. A wrong password changes nothing.
    public Unlocked Unlock(Person p, string password)
    {
        if (!Safe(p.Id) || p.Id == First) throw new PeopleException("That space has no password.");
        var hold = Hold(p.Id, TimeSpan.Zero);
        try
        {
            var archive = Archive(p.Id);
            var home = Home(p.Id);
            if (!File.Exists(archive))
                throw new PeopleException(Directory.Exists(MacImage(p.Id))
                    ? "This space was locked on a Mac, and can only be opened there."
                    : $"Their locked file is missing, so nothing was opened. ({archive})");
            var head = Lockfile.Head(archive);
            var secret = Secret.Derive(password, head.Salt, head.Rounds);
            if (!head.Opens(secret)) throw new PeopleException("That's not the right password.");
            var left = LeftOpen(p.Id);
            string? aside = null;
            var opening = home + ".opening";
            if (!left)
            {
                Delete(opening);   // an earlier go that didn't finish: the locked file still has it all
                try
                {
                    Lockfile.Extract(archive, secret, opening);
                    File.WriteAllText(Path.Combine(opening, Marker), "This folder is open in Courseware.\n");
                }
                catch { Delete(opening); throw; }
                if (Directory.Exists(home))
                {
                    if (!Directory.EnumerateFileSystemEntries(home).Any()) Directory.Delete(home);
                    else
                    {
                        aside = $"{home}.set-aside-{DateTime.Now:yyyyMMdd-HHmmss-fff}";
                        Directory.Move(home, aside);
                    }
                }
                Move(opening, home);
            }
            // leftovers of a run that was cut short; the locked file has just been read, or the folder is newer
            Quietly(() => Delete(home + ".sealed"));
            Quietly(() => Delete(opening));
            Quietly(() => File.Delete(archive + ".new"));
            foreach (var sub in new[] { "Notes", "Progress", "PDFs" }) Directory.CreateDirectory(Path.Combine(home, sub));
            return new(p.Id, secret, hold) { WasLeftOpen = left, SetAside = aside };
        }
        catch
        {
            hold.Dispose();
            throw;
        }
    }

    /// Locks an open space again. The plain files are only deleted once the locked copy has been read back and matches.
    public void Seal(string id, Secret secret, TimeSpan wait = default)
    {
        if (!Safe(id) || id == First) return;
        using var hold = Hold(id, wait);
        var home = Home(id);
        if (!Directory.Exists(home)) return;
        if (!LeftOpen(id)) throw new PeopleException($"That folder wasn't opened by Courseware, so it was left alone. ({home})");
        var archive = Archive(id);
        if (!Lockfile.Head(archive).Opens(secret)) throw new PeopleException("That isn't this space's key, so it was left as it is.");
        var next = archive + ".new";
        try
        {
            var items = Lockfile.Scan(home, Marker);
            var wrote = Lockfile.Write(next, secret, home, items);
            Lockfile.Verify(next, secret, wrote);
            if (!Lockfile.Scan(home, Marker).SequenceEqual(items)) throw new PeopleException("Their files changed while they were being locked.");
        }
        catch
        {
            Quietly(() => File.Delete(next));
            throw;
        }
        File.Move(next, archive, true);
        var old = home + ".sealed";
        Delete(old);
        Move(home, old);
        for (var go = 0; ; go++)
        {
            try { Delete(old); return; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                if (go == 10) throw new PeopleException($"The locked copy was saved, but some plain files couldn't be deleted. They're in {old}", e);
                Thread.Sleep(500);
            }
        }
    }

    /// Takes someone out. `trash` moves a file or folder to the Recycle Bin.
    public void Remove(Person p, Action<string> trash, string firstName)
    {
        if (p.Id == First || !Safe(p.Id)) return;
        var list = ForChange(firstName);
        using (Hold(p.Id, TimeSpan.Zero))
        {
            var home = Home(p.Id);
            if (Directory.Exists(Dir))
                foreach (var path in Directory.GetFileSystemEntries(Dir))
                {
                    var name = Path.GetFileName(path);
                    if (name == p.Id || (name.StartsWith(p.Id + ".", StringComparison.Ordinal) && name != p.Id + ".lock")) trash(path);
                }
            for (var i = list.Count - 1; i >= 0; i--)
                if (Of(list[i])?.Id == p.Id) list.RemoveAt(i);
            Save(list);
        }
        Quietly(() => File.Delete(Path.Combine(Dir, p.Id + ".lock")));
    }

    private static void Quietly(Action what)
    {
        try { what(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    /// Renames a folder, waiting a little for other programs to let go of it.
    private static void Move(string from, string to)
    {
        for (var go = 0; ; go++)
        {
            try { Directory.Move(from, to); return; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                if (go == 30) throw new PeopleException($"Another program is using files in {from}. Close it, then try again.", e);
                Thread.Sleep(500);
            }
        }
    }

    private static void Delete(string folder)
    {
        if (!Directory.Exists(folder)) return;
        static void Writable(DirectoryInfo d)
        {
            if ((d.Attributes & FileAttributes.ReadOnly) != 0) d.Attributes &= ~FileAttributes.ReadOnly;
            foreach (var x in d.GetFileSystemInfos())
            {
                if (x.LinkTarget is not null) continue;
                if (x is DirectoryInfo sub) Writable(sub);
                else if ((x.Attributes & FileAttributes.ReadOnly) != 0) x.Attributes &= ~FileAttributes.ReadOnly;
            }
        }
        Writable(new DirectoryInfo(folder));
        Directory.Delete(folder, true);
    }
}
