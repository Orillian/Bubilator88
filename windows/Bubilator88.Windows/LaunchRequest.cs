using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;

namespace Bubilator88.Windows;

/// <summary>An explicit boot strap (<c>-romboot</c> / <c>-diskboot</c>).</summary>
internal enum LaunchBootStrap { Rom, Disk }

/// <summary>One image given on the command line.</summary>
/// <param name="Path">Full path to the disk image or playlist.</param>
/// <param name="ImageIndex">An explicitly given image index, already 0-based;
/// null means it was omitted (automatic), QUASI88's <c>image_disk &lt; 0</c>.</param>
internal sealed record LaunchDiskSpec(string Path, int? ImageIndex);

/// <summary>A mount instruction for one drive, the output of
/// <see cref="LaunchRequest.ResolveMounts"/>.</summary>
internal sealed record LaunchMount(int Drive, string Path, int ImageIndex);

internal enum LaunchParseErrorKind { EmptyArgument, UnknownOption, BadImageNumber, PlaylistMustBeAlone, BadExtRam }

/// <summary>A command line that cannot be parsed. The message is the one the
/// macOS app shows for the same error.</summary>
internal sealed class LaunchParseException : Exception
{
    public LaunchParseErrorKind Kind { get; }
    /// <summary>The offending value as written, or the image number.</summary>
    public string? Value { get; }

    public LaunchParseException(LaunchParseErrorKind kind, string? value = null)
        : base(Describe(kind, value))
    {
        Kind = kind;
        Value = value;
    }

    private static string Describe(LaunchParseErrorKind kind, string? value) => kind switch
    {
        LaunchParseErrorKind.EmptyArgument => "The arguments contain an empty value.",
        LaunchParseErrorKind.UnknownOption => $"Unknown option \"{value}\".",
        LaunchParseErrorKind.BadImageNumber =>
            $"Image number {value} is out of range (1-{LaunchRequest.MaxImageNumber}).",
        LaunchParseErrorKind.PlaylistMustBeAlone =>
            "An m3u/m3u8 playlist must be the only image file (it cannot be combined with .d88 files or with another playlist).",
        LaunchParseErrorKind.BadExtRam when value is null =>
            "-extram needs a value: 0, 1 or 8 (none, 128KB or 1MB).",
        LaunchParseErrorKind.BadExtRam => $"-extram takes 0, 1 or 8 (none, 128KB or 1MB), not \"{value}\".",
        _ => "Invalid launch arguments.",
    };
}

/// <summary>
/// The parsed form of the launch command line. A port of the macOS
/// <c>LaunchRequest.swift</c>, so both apps accept the same arguments, in
/// QUASI88's format (the 書式 and オプション sections of its
/// <c>doc/manual.txt</c>):
/// <code>[-option ...] image-file [image-No] [image-file [image-No]]</code>
/// An argument not starting with <c>-</c> is an image file, and any number
/// directly following it is an image index (1-based).
/// </summary>
/// <remarks>
/// <see cref="Parse"/> is pure: it touches neither the file system nor the
/// machine. Whether a single file with no image index puts a second image in
/// drive 1 depends on how many images the file actually has, so the index stays
/// null and <see cref="ResolveMounts"/> decides once the counts are known.
/// </remarks>
internal sealed class LaunchRequest
{
    /// <summary>QUASI88's maximum images per file (<c>MAX_NR_IMAGE</c>).</summary>
    public const int MaxImageNumber = 32;
    /// <summary>Number of emulated drives (<c>NR_DRIVE</c>).</summary>
    public const int DriveCount = 2;

    private readonly List<LaunchDiskSpec> _disks = new();

    /// <summary>The first entry is drive 0 and the second drive 1; as in
    /// QUASI88, anything beyond the second is ignored.</summary>
    public IReadOnlyList<LaunchDiskSpec> Disks => _disks;
    /// <summary>Boot mode (<c>-v2</c>/<c>-v1h</c>/<c>-v1s</c>/<c>-n</c>). null keeps the setting.</summary>
    public EmulatorBootMode? System { get; private set; }
    /// <summary>CPU clock (<c>-8mhz</c>/<c>-4mhz</c>). null keeps the setting.</summary>
    public bool? Clock8MHz { get; private set; }
    /// <summary>Boot strap (<c>-romboot</c>/<c>-diskboot</c>). null decides from drive 0.</summary>
    public LaunchBootStrap? BootStrap { get; private set; }
    /// <summary>Monitor (<c>-24k</c>/<c>-15k</c>), as NativeApi.Monitor*. null keeps the setting.</summary>
    public int? MonitorType { get; private set; }
    /// <summary>Memory wait DIP (<c>-mem_wait</c>/<c>-mem_nowait</c>). null keeps the setting.</summary>
    public bool? MemoryWaitDip { get; private set; }
    /// <summary>Extended RAM in 128KB cards (<c>-extram &lt;n&gt;</c>/<c>-noextram</c>):
    /// 0, 1 or 8, the sizes the settings offer. null keeps the setting.</summary>
    public int? ExtRamCards { get; private set; }
    /// <summary>PCG-8800 (<c>-pcg</c>/<c>-nopcg</c>, as in QUASI88). null keeps the setting.</summary>
    public bool? PcgEnabled { get; private set; }

    /// <summary>Whether the image file is a playlist. The parser guarantees a
    /// playlist is given alone, so the first entry decides.</summary>
    public bool IsPlaylistLaunch => _disks.Count > 0 && M3UPlaylist.IsPlaylist(_disks[0].Path);

    /// <summary>Parses argv, excluding the program name, by the rules of
    /// QUASI88's <c>get_option()</c>. Relative paths resolve against
    /// <paramref name="baseDirectory"/>.</summary>
    /// <exception cref="LaunchParseException">The arguments are invalid.</exception>
    public static LaunchRequest Parse(IReadOnlyList<string> argv, string baseDirectory)
    {
        var req = new LaunchRequest();
        // Counts file arguments rather than drives: `p.m3u 2 4` is one file
        // argument yet two disk entries, and the "playlist alone" rule is
        // about file arguments.
        int fileArgCount = 0;
        int i = 0;
        while (i < argv.Count)
        {
            string arg = argv[i];
            if (arg.Equals("-extram", StringComparison.OrdinalIgnoreCase))
            {
                // QUASI88's one option that takes a value: the number of cards.
                if (i + 1 >= argv.Count) throw new LaunchParseException(LaunchParseErrorKind.BadExtRam);
                string value = argv[i + 1];
                int? cards = ImageNumber(value);
                if (cards is not (0 or 1 or 8))
                    throw new LaunchParseException(LaunchParseErrorKind.BadExtRam, value);
                req.ExtRamCards = cards;
                i += 2;
                continue;
            }
            if (arg.StartsWith('-'))
            {
                req.Apply(arg);
                i++;
                continue;
            }
            if (arg.Length == 0) throw new LaunchParseException(LaunchParseErrorKind.EmptyArgument);

            // Every number directly following a filename is an image index:
            // the first applies to the same drive, the second to the next one.
            var numbers = new List<int>();
            int j = i + 1;
            while (j < argv.Count && ImageNumber(argv[j]) is int n)
            {
                numbers.Add(n);
                j++;
            }

            string path = ResolvePath(arg, baseDirectory);
            fileArgCount++;
            // One check rejects both mixing with d88 files and giving several
            // playlists: two or more file arguments with any playlist among them.
            if (fileArgCount > 1 && (M3UPlaylist.IsPlaylist(path) || req._disks.Any(d => M3UPlaylist.IsPlaylist(d.Path))))
                throw new LaunchParseException(LaunchParseErrorKind.PlaylistMustBeAlone);

            if (numbers.Count == 0)
            {
                req.AppendDisk(new LaunchDiskSpec(path, null));
            }
            else
            {
                foreach (int number in numbers)
                {
                    if (number < 1 || number > MaxImageNumber)
                        throw new LaunchParseException(LaunchParseErrorKind.BadImageNumber,
                            number.ToString(CultureInfo.InvariantCulture));
                    req.AppendDisk(new LaunchDiskSpec(path, number - 1));
                }
            }
            i = j;
        }
        return req;
    }

    /// <summary>Builds a request from the process arguments, program name
    /// included. Returns null when there are none: an ordinary launch.</summary>
    public static LaunchRequest? FromCommandLine(IReadOnlyList<string> arguments, string currentDirectory)
    {
        if (arguments.Count <= 1) return null;
        return Parse(arguments.Skip(1).ToList(), currentDirectory);
    }

    /// <summary>As in QUASI88, image specifications beyond the second are
    /// silently discarded (manual.txt:30).</summary>
    private void AppendDisk(LaunchDiskSpec spec)
    {
        if (_disks.Count < DriveCount) _disks.Add(spec);
    }

    /// <summary>Options are case-insensitive; among exclusive ones the last wins.</summary>
    private void Apply(string option)
    {
        switch (option.ToLowerInvariant())
        {
            case "-v2": System = EmulatorBootMode.N88V2; break;
            case "-v1h": System = EmulatorBootMode.N88V1H; break;
            case "-v1s": System = EmulatorBootMode.N88V1S; break;
            case "-n": System = EmulatorBootMode.NBasic; break;
            case "-4mhz": Clock8MHz = false; break;
            case "-8mhz": Clock8MHz = true; break;
            case "-romboot": BootStrap = LaunchBootStrap.Rom; break;
            case "-diskboot": BootStrap = LaunchBootStrap.Disk; break;
            case "-24k": MonitorType = NativeApi.Monitor24kHz; break;
            case "-15k": MonitorType = NativeApi.Monitor15kHz; break;
            case "-mem_wait": MemoryWaitDip = true; break;
            case "-mem_nowait": MemoryWaitDip = false; break;
            case "-noextram": ExtRamCards = NativeApi.ExtRam_None; break;
            case "-pcg": PcgEnabled = true; break;
            case "-nopcg": PcgEnabled = false; break;
            default: throw new LaunchParseException(LaunchParseErrorKind.UnknownOption, option);
        }
    }

    /// <summary>The value if the whole argument is a number. QUASI88 uses
    /// <c>strtol(.., 0)</c>, so <c>0x</c> hex and <c>0</c>-prefixed octal are
    /// accepted too.</summary>
    private static int? ImageNumber(string s)
    {
        if (s.Length == 0) return null;
        ReadOnlySpan<char> body = s;
        int sign = 1;
        if (body[0] is '-' or '+')
        {
            sign = body[0] == '-' ? -1 : 1;
            body = body[1..];
        }
        if (body.Length == 0) return null;
        if (body.StartsWith("0x", StringComparison.OrdinalIgnoreCase))
        {
            return int.TryParse(body[2..], NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out int hex)
                ? sign * hex : null;
        }
        if (body.Length > 1 && body[0] == '0')
        {
            int octal = 0;
            foreach (char c in body[1..])
            {
                if (c is < '0' or > '7') return null;
                if (octal > (int.MaxValue >> 3)) return null;
                octal = octal * 8 + (c - '0');
            }
            return sign * octal;
        }
        return int.TryParse(body, NumberStyles.None, CultureInfo.InvariantCulture, out int value) ? sign * value : null;
    }

    private static string ResolvePath(string path, string baseDirectory) =>
        Path.GetFullPath(ExpandTilde(path), baseDirectory);

    /// <summary>Expands a leading <c>~</c> to the user's profile folder, as the
    /// macOS app does for its home folder.</summary>
    internal static string ExpandTilde(string path)
    {
        if (path == "~") return Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        if (path.StartsWith("~/", StringComparison.Ordinal) || path.StartsWith("~\\", StringComparison.Ordinal))
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), path[2..]);
        return path;
    }

    /// <summary>
    /// Settles the omitted image indices from how many images each file
    /// actually contains, by the rules of QUASI88 <c>fname.c: filename_init_disk()</c>:
    /// <list type="bullet">
    /// <item>One file, no index, two or more images: first image in drive 0,
    /// the second image of the same file in drive 1.</item>
    /// <item>The same path twice with no index on either: drive 1 gets the
    /// second image.</item>
    /// <item>Any other omitted index: the first image.</item>
    /// </list>
    /// For a playlist, entries stand in for images.
    /// </summary>
    /// <param name="imageCount">How many images the file at <c>specs[i]</c> contains.</param>
    public static IReadOnlyList<LaunchMount> ResolveMounts(IReadOnlyList<LaunchDiskSpec> specs, Func<int, int> imageCount)
    {
        if (specs.Count == 0) return [];

        if (specs.Count == 1)
        {
            LaunchDiskSpec spec = specs[0];
            if (spec.ImageIndex is int index) return [new LaunchMount(0, spec.Path, index)];
            var mounts = new List<LaunchMount> { new(0, spec.Path, 0) };
            if (imageCount(0) >= 2) mounts.Add(new LaunchMount(1, spec.Path, 1));
            return mounts;
        }

        bool sameFile = string.Equals(specs[0].Path, specs[1].Path, StringComparison.OrdinalIgnoreCase);
        bool bothAuto = specs[0].ImageIndex is null && specs[1].ImageIndex is null;
        int drive1Auto = sameFile && bothAuto && imageCount(1) >= 2 ? 1 : 0;
        return
        [
            new LaunchMount(0, specs[0].Path, specs[0].ImageIndex ?? 0),
            new LaunchMount(1, specs[1].Path, specs[1].ImageIndex ?? drive1Auto),
        ];
    }

    /// <summary>True if the process arguments (program name included) ask for
    /// usage help.</summary>
    public static bool WantsHelp(IReadOnlyList<string> arguments) =>
        arguments.Skip(1).Any(a => a.ToLowerInvariant() is "-h" or "-help" or "--help");

    /// <summary>Usage text for <c>-h</c>/<c>-help</c>/<c>--help</c>. Kept in
    /// step by hand with <see cref="Apply"/> and with the macOS text.</summary>
    public static string UsageText =>
        """
        Usage: Bubilator88 [-option ...] image-file [image-No] [image-file [image-No]]

        Options:
          -v2, -v1h, -v1s, -n    boot mode (default: keep current setting)
          -4mhz, -8mhz           CPU clock (default: keep current setting)
          -romboot, -diskboot    boot strap override (default: automatic)
          -24k, -15k             monitor frequency (default: keep current setting)
          -mem_wait, -mem_nowait memory wait (default: keep current setting)
          -extram <n>, -noextram extended RAM: 0 none, 1 128KB, 8 1MB (default: keep current setting)
          -pcg, -nopcg           PCG-8800 (default: keep current setting)
          -h, -help, --help      show this help and exit

        image-file is a .d88/.m3u/.m3u8 path. A number right after it selects the
        image/entry (1-based, first file -> drive 1:, second file -> drive 2:).
        Options and file arguments may be given in any order.

        """;
}
